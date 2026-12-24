"""Durable database-backed worker for backup and restore-validation jobs."""

from __future__ import annotations

import asyncio
import re
import shutil
import signal
import sys
from collections.abc import Callable, Coroutine
from contextlib import AbstractAsyncContextManager
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta
from typing import Any, Protocol
from uuid import uuid4

from app.core.config import settings
from app.core.logging import get_logger, setup_logging
from app.db.base import SessionLocal
from app.db.models import AuditEvent, BackupRecord, DisasterRecoveryRun
from app.services.backup_executor import (
    BackupCleanupIncomplete,
    BackupExecutionError,
    BackupExecutor,
    acquire_enqueue_lock,
    get_backup_executor,
    restore_scratch_database_name,
)
from app.services.three_d_asset_backup import (
    ThreeDAssetSnapshot,
    ThreeDAssetSnapshotExecutor,
)
from app.services.offsite_backup import OffsiteBackupReplicator
from app.services import communications, host_maintenance_cycles
from app.services.host_maintenance_admission import (
    HostMaintenanceClosed,
    HostMaintenanceUnavailable,
    is_admission_open,
    read_admission_snapshot,
)
from app.services.host_maintenance_cycles import CycleOwnership
from sqlalchemy import and_, func, or_, select, text
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.exc import SQLAlchemyError

logger = get_logger(__name__)
SessionFactory = Callable[[], AbstractAsyncContextManager[AsyncSession]]
MAINTENANCE_INTERVAL_SECONDS = 300
RESTORE_SCRATCH_DATABASES_KEY = "_restore_scratch_databases"

class AdmissionCheck(Protocol):
    async def __call__(
        self, session: AsyncSession, *, required_scope: str
    ) -> bool: ...


class BackupCycleService(Protocol):
    async def begin_backup_cycle(
        self, *, worker_incarnation: str, phase: str, session_factory: SessionFactory
    ) -> CycleOwnership: ...

    async def heartbeat_backup_cycle(
        self,
        ownership: CycleOwnership,
        *,
        phase: str | None = None,
        job_id: str | None = None,
        session_factory: SessionFactory,
    ) -> None: ...

    async def mark_backup_cycle_unresolved(
        self,
        ownership: CycleOwnership,
        *,
        reason: str,
        session_factory: SessionFactory,
    ) -> None: ...

    async def finish_backup_cycle(
        self, ownership: CycleOwnership, *, session_factory: SessionFactory
    ) -> None: ...



def _now() -> datetime:
    return datetime.now(UTC)


def _system_audit(
    action: str,
    resource_type: str,
    resource_id: str,
    details: dict[str, Any],
) -> AuditEvent:
    return AuditEvent(
        organization_id=None,
        user_id=None,
        action=action,
        resource_type=resource_type,
        resource_id=resource_id,
        details=details,
    )


class LeaseLostError(RuntimeError):
    """The durable job was reclaimed and this worker must stop publishing."""


@dataclass(frozen=True)
class ClaimedJob:
    id: str
    lease_token: str
    reclaimed: bool
    stale_scratch_databases: tuple[str, ...] = ()
    backup_scope: str | None = None


def _as_utc(value: datetime | None) -> datetime:
    if value is None:
        return datetime.min.replace(tzinfo=UTC)
    if value.tzinfo is None:
        return value.replace(tzinfo=UTC)
    return value.astimezone(UTC)


def retention_candidate_ids(
    backups: list[BackupRecord],
    recovery_runs: list[DisasterRecoveryRun],
    *,
    now: datetime,
    keep_count: int,
    keep_days: int,
    current_backup_id: str | None = None,
    pressure: bool = False,
) -> list[str]:
    """Choose oldest safe artifacts without deleting audit evidence."""

    completed = [
        record for record in backups if record.status == "completed" and record.location
    ]
    protected = {current_backup_id} if current_backup_id else set()
    by_scope: dict[str, list[BackupRecord]] = {}
    for record in completed:
        by_scope.setdefault(record.scope, []).append(record)
    for records in by_scope.values():
        records.sort(
            key=lambda item: _as_utc(item.completed_at or item.created_at),
            reverse=True,
        )
        if records:
            protected.add(records[0].id)

    validated_runs = []
    for run in recovery_runs:
        backup_id = str((run.details or {}).get("backup_id", "")).strip()
        if not backup_id:
            continue
        if run.status in {"pending", "running"}:
            protected.add(backup_id)
        if run.status == "completed" and (run.details or {}).get("validated") is True:
            validated_runs.append(run)
            if _as_utc(run.completed_at or run.updated_at or run.created_at) >= (
                now - timedelta(hours=24)
            ):
                protected.add(backup_id)
    if validated_runs:
        latest_validation = max(
            validated_runs,
            key=lambda item: _as_utc(
                item.completed_at or item.updated_at or item.created_at
            ),
        )
        protected.add(str((latest_validation.details or {})["backup_id"]))

    cutoff = now - timedelta(days=keep_days)
    candidates: list[BackupRecord] = []
    for records in by_scope.values():
        for index, record in enumerate(records):
            if record.id in protected:
                continue
            completed_at = _as_utc(record.completed_at or record.created_at)
            if pressure or index >= keep_count or completed_at < cutoff:
                candidates.append(record)
    candidates.sort(key=lambda item: _as_utc(item.completed_at or item.created_at))
    return [record.id for record in candidates]


class BackupJobWorker:
    """Claim jobs atomically and persist terminal execution evidence."""

    def __init__(
        self,
        *,
        executor: BackupExecutor | None = None,
        three_d_executor: ThreeDAssetSnapshotExecutor | None = None,
        offsite_replicator: OffsiteBackupReplicator | None = None,
        session_factory: SessionFactory = SessionLocal,
        admission_check: AdmissionCheck | None = None,
        cycle_service: BackupCycleService | None = None,
    ) -> None:
        self._executor = executor or get_backup_executor()
        self._three_d_executor = three_d_executor or ThreeDAssetSnapshotExecutor()
        self._offsite = offsite_replicator or OffsiteBackupReplicator()
        self._session_factory = session_factory
        self._next_maintenance_at = 0.0
        self._admission_check = admission_check or is_admission_open
        self._cycle_service = cycle_service or host_maintenance_cycles
        self._worker_incarnation = str(uuid4())
        self._cycle_lock = asyncio.Lock()
        self._active_cycle: CycleOwnership | None = None
        self._cycle_uncertain_reason: str | None = None
        self._startup_complete = False

    @property
    def _stale_before(self) -> datetime:
        return _now() - timedelta(seconds=settings.BACKUP_JOB_LEASE_SECONDS)

    @staticmethod
    def _uses_database_clock(session: AsyncSession) -> bool:
        get_bind = getattr(session, "get_bind", None)
        if not callable(get_bind):
            return False
        bind = get_bind()
        return getattr(getattr(bind, "dialect", None), "name", None) == "postgresql"

    def _lease_timestamp(self, session: AsyncSession) -> Any:
        return func.now() if self._uses_database_clock(session) else _now()

    def _lease_stale_before(self, session: AsyncSession) -> Any:
        if self._uses_database_clock(session):
            return func.now() - timedelta(seconds=settings.BACKUP_JOB_LEASE_SECONDS)
        return self._stale_before

    async def claim_backup(self) -> ClaimedJob | None:
        """Claim one pending or safely expired backup job with SKIP LOCKED."""

        async with self._session_factory() as session:
            if not await self._admission_check(
                session, required_scope="backup_cycles"
            ):
                return None
            record = await session.scalar(
                select(BackupRecord)
                .where(
                    or_(
                        BackupRecord.status == "pending",
                        and_(
                            BackupRecord.status == "running",
                            BackupRecord.updated_at < self._lease_stale_before(session),
                        ),
                    )
                )
                .order_by(BackupRecord.created_at)
                .with_for_update(skip_locked=True)
                .limit(1)
            )
            if record is None:
                return None
            reclaimed = record.status == "running"
            lease_token = str(uuid4())
            record.status = "running"
            record.lease_token = lease_token
            record.updated_at = self._lease_timestamp(session)
            session.add(
                _system_audit(
                    "backup.worker.claimed",
                    "backup",
                    record.id,
                    {"status": "running", "reclaimed": reclaimed},
                )
            )
            await session.commit()
            return ClaimedJob(
                record.id,
                lease_token,
                reclaimed,
                backup_scope=record.scope,
            )

    async def claim_restore_validation(self) -> ClaimedJob | None:
        """Claim one durable restore-validation or DR-drill job."""

        async with self._session_factory() as session:
            if not await self._admission_check(
                session, required_scope="backup_cycles"
            ):
                return None
            record = await session.scalar(
                select(DisasterRecoveryRun)
                .where(
                    DisasterRecoveryRun.operation.in_({"restore_validation", "test"}),
                    or_(
                        DisasterRecoveryRun.status == "pending",
                        and_(
                            DisasterRecoveryRun.status == "running",
                            DisasterRecoveryRun.updated_at
                            < self._lease_stale_before(session),
                        ),
                    ),
                )
                .order_by(DisasterRecoveryRun.created_at)
                .with_for_update(skip_locked=True)
                .limit(1)
            )
            if record is None:
                return None
            reclaimed = record.status == "running"
            lease_token = str(uuid4())
            scratch_database = restore_scratch_database_name(
                record.id,
                lease_token,
            )
            details = dict(record.details or {})
            persisted_scratch_databases = details.get(
                RESTORE_SCRATCH_DATABASES_KEY,
                [],
            )
            scratch_databases = (
                [
                    value
                    for value in persisted_scratch_databases
                    if isinstance(value, str)
                ]
                if isinstance(persisted_scratch_databases, list)
                else []
            )
            if scratch_database not in scratch_databases:
                scratch_databases.append(scratch_database)
            details[RESTORE_SCRATCH_DATABASES_KEY] = scratch_databases
            record.details = details
            record.status = "running"
            record.lease_token = lease_token
            record.updated_at = self._lease_timestamp(session)
            session.add(
                _system_audit(
                    "dr.worker.claimed",
                    "disaster_recovery_run",
                    record.id,
                    {
                        "status": "running",
                        "operation": record.operation,
                        "backup_id": (record.details or {}).get("backup_id"),
                        "reclaimed": reclaimed,
                    },
                )
            )
            await session.commit()
            return ClaimedJob(
                record.id,
                lease_token,
                reclaimed,
                tuple(
                    database_name
                    for database_name in scratch_databases
                    if database_name != scratch_database
                ),
            )

    async def _renew_lease(self, model: Any, claim: ClaimedJob) -> None:
        async with self._session_factory() as session:
            record = await session.scalar(
                select(model)
                .where(
                    model.id == claim.id,
                    model.status == "running",
                    model.lease_token == claim.lease_token,
                )
                .with_for_update()
            )
            if record is None:
                raise LeaseLostError(f"Lease for {claim.id} was lost")
            record.updated_at = self._lease_timestamp(session)
            await session.commit()

    async def _heartbeat_lease(
        self,
        model: Any,
        claim: ClaimedJob,
        stop_event: asyncio.Event,
    ) -> None:
        interval = min(
            settings.BACKUP_WORKER_HEARTBEAT_SECONDS,
            max(1, settings.BACKUP_JOB_LEASE_SECONDS // 3),
        )
        while not stop_event.is_set():
            await self._wait_for_stop(stop_event, interval)
            if stop_event.is_set():
                return
            await self._renew_lease(model, claim)

    async def _run_with_heartbeat(
        self,
        model: Any,
        claim: ClaimedJob,
        operation: Callable[[ClaimedJob], Coroutine[Any, Any, None]],
    ) -> None:
        stop_event = asyncio.Event()
        operation_task = asyncio.create_task(operation(claim))
        heartbeat_task = asyncio.create_task(
            self._heartbeat_lease(model, claim, stop_event)
        )
        try:
            done, _ = await asyncio.wait(
                {operation_task, heartbeat_task},
                return_when=asyncio.FIRST_COMPLETED,
            )
            if heartbeat_task in done and not operation_task.done():
                await heartbeat_task
                raise LeaseLostError("The backup lease heartbeat stopped early")
            await operation_task
            stop_event.set()
            if heartbeat_task.done():
                try:
                    await heartbeat_task
                except LeaseLostError:
                    # Terminal publication clears the running token. A renewal can
                    # observe that terminal state before this waiter resumes. The
                    # operation already completed; a genuinely lost publication is
                    # recorded by the fenced completion/failure paths themselves.
                    pass
            else:
                # A renewal may be waiting behind terminal publication. Stop this
                # DB-only heartbeat; the completed operation no longer needs it.
                heartbeat_task.cancel()
                await asyncio.gather(heartbeat_task, return_exceptions=True)
        except BaseException:
            stop_event.set()
            # Cancellation of this waiter must never detach its operation task.
            # Blocking threads may outlive task cancellation; the enclosing durable
            # cycle remains unresolved instead of claiming completion.
            await self._cancel_and_settle(operation_task, heartbeat_task)
            raise

    async def _database_size_bytes(self) -> int:
        async with self._session_factory() as session:
            return int(
                await session.scalar(
                    text("SELECT pg_database_size(current_database())")
                )
            )

    async def _snapshot_evidence_for_backup(
        self,
        session: AsyncSession,
        backup_id: str,
    ) -> dict[str, Any] | None:
        event = await session.scalar(
            select(AuditEvent)
            .where(
                AuditEvent.action == "backup.worker.completed",
                AuditEvent.resource_type == "backup",
                AuditEvent.resource_id == backup_id,
            )
            .order_by(AuditEvent.created_at.desc())
            .limit(1)
        )
        if event is None:
            return None
        evidence = (event.details or {}).get("three_d_snapshot")
        return evidence if isinstance(evidence, dict) else None

    async def _delete_expired_artifact(
        self,
        backup_id: str,
        *,
        reason: str,
    ) -> None:
        location: str | None = None
        async with self._session_factory() as session:
            await acquire_enqueue_lock(session, "restore-validation")
            record = await session.scalar(
                select(BackupRecord)
                .where(BackupRecord.id == backup_id)
                .with_for_update()
            )
            if record is None or record.status not in {"completed", "expired"}:
                return
            protected_reference = await session.scalar(
                select(DisasterRecoveryRun.id)
                .where(
                    DisasterRecoveryRun.details["backup_id"].as_string() == backup_id,
                    or_(
                        DisasterRecoveryRun.status.in_({"pending", "running"}),
                        and_(
                            DisasterRecoveryRun.status == "completed",
                            DisasterRecoveryRun.completed_at
                            >= self._lease_timestamp(session) - timedelta(hours=24),
                            DisasterRecoveryRun.details["validated"]
                            .as_boolean()
                            .is_(True),
                        ),
                    ),
                )
                .limit(1)
            )
            if protected_reference is not None:
                return
            if record.status == "completed":
                record.status = "expired"
                session.add(
                    _system_audit(
                        "backup.worker.expired",
                        "backup",
                        record.id,
                        {
                            "status": "expired",
                            "reason": reason,
                            "checksum": record.checksum,
                            "size_bytes": record.size_bytes,
                        },
                    )
                )
            location = record.location
            await session.commit()

        if not location:
            return
        await asyncio.to_thread(self._three_d_executor.delete_snapshot, location)
        await asyncio.to_thread(self._executor.delete_artifact, location)
        async with self._session_factory() as session:
            record = await session.scalar(
                select(BackupRecord)
                .where(
                    BackupRecord.id == backup_id,
                    BackupRecord.status == "expired",
                    BackupRecord.location == location,
                )
                .with_for_update()
            )
            if record is None:
                return
            # Keep checksum, byte size, timestamps, and audit rows as durable
            # evidence while removing only the no-longer-present path.
            record.location = None
            session.add(
                _system_audit(
                    "backup.worker.artifact_deleted",
                    "backup",
                    record.id,
                    {"status": "expired", "reason": reason},
                )
            )
            await session.commit()

    async def _apply_retention(
        self,
        *,
        current_backup_id: str | None,
        pressure: bool,
        required_free_bytes: int | None = None,
    ) -> None:
        async with self._session_factory() as session:
            referenced_locations = {
                str(location)
                for location in (
                    await session.scalars(
                        select(BackupRecord.location).where(
                            BackupRecord.location.is_not(None)
                        )
                    )
                ).all()
                if location
            }
            expired = list(
                (
                    await session.scalars(
                        select(BackupRecord).where(
                            BackupRecord.status == "expired",
                            BackupRecord.location.is_not(None),
                        )
                    )
                ).all()
            )
            active_attempts = {
                (record.id, str(record.lease_token))
                for record in (
                    await session.scalars(
                        select(BackupRecord).where(
                            BackupRecord.status == "running",
                            BackupRecord.lease_token.is_not(None),
                        )
                    )
                ).all()
                if record.lease_token
            }
        await asyncio.to_thread(
            self._executor.cleanup_orphan_artifacts,
            referenced_locations,
            settings.BACKUP_JOB_LEASE_SECONDS,
            active_attempts,
        )
        await asyncio.to_thread(
            self._three_d_executor.cleanup_stale_partials,
            settings.BACKUP_JOB_LEASE_SECONDS,
        )
        await asyncio.to_thread(
            self._three_d_executor.cleanup_orphan_snapshots,
            settings.BACKUP_JOB_LEASE_SECONDS,
        )
        for record in expired:
            await self._delete_expired_artifact(
                record.id,
                reason="retention recovery",
            )

        async with self._session_factory() as session:
            backups = list(
                (
                    await session.scalars(
                        select(BackupRecord).where(
                            BackupRecord.status == "completed",
                            BackupRecord.location.is_not(None),
                        )
                    )
                ).all()
            )
            recovery_runs = list(
                (await session.scalars(select(DisasterRecoveryRun))).all()
            )

        candidates = retention_candidate_ids(
            backups,
            recovery_runs,
            now=_now(),
            keep_count=settings.BACKUP_RETENTION_COUNT,
            keep_days=settings.BACKUP_RETENTION_DAYS,
            current_backup_id=current_backup_id,
            pressure=pressure,
        )
        reason = "low storage capacity" if pressure else "retention policy"
        for backup_id in candidates:
            await self._delete_expired_artifact(backup_id, reason=reason)
            if required_free_bytes is not None and (
                await asyncio.to_thread(self._executor.available_bytes)
                >= required_free_bytes
            ):
                break

    async def _ensure_capacity(
        self,
        backup_id: str,
        *,
        extra_required_bytes: int = 0,
    ) -> None:
        await self._apply_retention(
            current_backup_id=backup_id,
            pressure=False,
        )
        required_free_bytes = (
            await self._database_size_bytes()
            + max(0, extra_required_bytes)
            + settings.BACKUP_MIN_FREE_BYTES
        )
        free_bytes = await asyncio.to_thread(self._executor.available_bytes)
        if free_bytes < required_free_bytes:
            await self._apply_retention(
                current_backup_id=backup_id,
                pressure=True,
                required_free_bytes=required_free_bytes,
            )
            free_bytes = await asyncio.to_thread(self._executor.available_bytes)
        if free_bytes < required_free_bytes:
            raise BackupExecutionError(
                "backup capacity check",
                "The protected backup volume does not have enough safe free space",
                status_code=507,
            )

    async def _cleanup_uncommitted_backup(self, database_location: str) -> None:
        try:
            await asyncio.to_thread(
                self._three_d_executor.delete_snapshot,
                database_location,
            )
        finally:
            await asyncio.to_thread(self._executor.delete_artifact, database_location)

    async def execute_backup(self, claim: ClaimedJob) -> None:
        artifact = None
        snapshot: ThreeDAssetSnapshot | None = None
        scope = claim.backup_scope or "platform"
        snapshot_required = scope == "platform" and self._three_d_executor.enabled
        try:
            if claim.reclaimed:
                await asyncio.to_thread(
                    self._executor.cleanup_backup_partials,
                    claim.id,
                )
                await asyncio.to_thread(
                    self._three_d_executor.cleanup_backup_partials,
                    claim.id,
                )
            if snapshot_required:
                extra_required_bytes = await asyncio.to_thread(
                    self._three_d_executor.estimated_snapshot_bytes
                )
                await self._ensure_capacity(
                    claim.id,
                    extra_required_bytes=extra_required_bytes,
                )
            else:
                await self._ensure_capacity(claim.id)
            artifact = await self._executor.create_backup(
                claim.id,
                claim.lease_token,
            )
            if snapshot_required:
                snapshot = await asyncio.to_thread(
                    self._three_d_executor.create_snapshot,
                    artifact.location,
                )
                if snapshot is None:
                    raise BackupExecutionError(
                        "3D asset backup",
                        "The required 3D asset snapshot was not created",
                    )
            offsite_evidence: dict[str, Any] = {"enabled": False}
            offsite_error: BackupExecutionError | None = None
            if self._offsite.enabled:
                try:
                    offsite_evidence = await asyncio.to_thread(
                        self._offsite.replicate,
                        backup_id=claim.id,
                        database_location=artifact.location,
                        database_checksum=artifact.checksum,
                        database_size=artifact.size_bytes,
                        snapshot=snapshot,
                    )
                except BackupExecutionError as exc:
                    if isinstance(exc, BackupCleanupIncomplete):
                        self._record_cycle_uncertainty("backup-cleanup-incomplete")
                    offsite_error = exc
        except asyncio.CancelledError:
            if artifact is not None:
                await self._cleanup_uncommitted_backup(artifact.location)
            raise
        except (SQLAlchemyError, LeaseLostError):
            self._record_cycle_uncertainty("job-database-or-lease-uncertain")
            raise
        except BackupExecutionError as exc:
            if isinstance(exc, BackupCleanupIncomplete):
                self._record_cycle_uncertainty("backup-cleanup-incomplete")
            if artifact is not None:
                try:
                    await self._cleanup_uncommitted_backup(artifact.location)
                except BackupExecutionError:
                    self._record_cycle_uncertainty("backup-cleanup-incomplete")
                    logger.exception("Failed to clean an uncommitted backup artifact")
            await self._finish_backup_failure(claim, exc)
            return
        except Exception:
            if artifact is not None:
                try:
                    await self._cleanup_uncommitted_backup(artifact.location)
                except BackupExecutionError:
                    self._record_cycle_uncertainty("backup-cleanup-incomplete")
                    logger.exception("Failed to clean an uncommitted backup artifact")
            await self._finish_backup_failure(
                claim,
                BackupExecutionError(
                    "platform backup",
                    "PostgreSQL backup failed unexpectedly",
                ),
            )
            return

        async with self._session_factory() as session:
            record = await session.scalar(
                select(BackupRecord)
                .where(
                    BackupRecord.id == claim.id,
                    BackupRecord.status == "running",
                    BackupRecord.lease_token == claim.lease_token,
                )
                .with_for_update()
            )
            if record is None:
                self._record_cycle_uncertainty("job-ownership-lost")
                await self._cleanup_uncommitted_backup(artifact.location)
                return
            record.status = "completed"
            record.lease_token = None
            record.location = artifact.location
            record.checksum = artifact.checksum
            record.size_bytes = artifact.size_bytes
            record.completed_at = _now()
            if self._offsite.enabled:
                record.offsite_status = "failed" if offsite_error is not None else "completed"
                record.offsite_evidence = offsite_evidence if offsite_error is None else {"enabled": True}
                record.offsite_completed_at = None if offsite_error is not None else _now()
            else:
                record.offsite_status = "disabled"
                record.offsite_evidence = {"enabled": False}
                record.offsite_completed_at = None
            snapshot_evidence: dict[str, Any] = {"required": snapshot_required}
            if snapshot is not None:
                snapshot_evidence.update(
                    {
                        "checksum": snapshot.checksum,
                        "size_bytes": snapshot.size_bytes,
                        "file_count": snapshot.file_count,
                        "payload_bytes": snapshot.payload_bytes,
                    }
                )
                if snapshot.roots:
                    snapshot_evidence["roots"] = snapshot.roots
            session.add(
                _system_audit(
                    "backup.worker.completed",
                    "backup",
                    claim.id,
                    {
                        "status": "completed",
                        "scope": record.scope,
                        "checksum": artifact.checksum,
                        "size_bytes": artifact.size_bytes,
                        "three_d_snapshot": snapshot_evidence,
                        "offsite_status": record.offsite_status,
                        "offsite_verified": record.offsite_status == "completed",
                    },
                )
            )
            previous_offsite_status = None
            if self._offsite.enabled:
                previous_offsite_status = await session.scalar(
                    select(BackupRecord.offsite_status)
                    .where(
                        BackupRecord.id != claim.id,
                        BackupRecord.scope == record.scope,
                        BackupRecord.completed_at.is_not(None),
                    )
                    .order_by(BackupRecord.completed_at.desc())
                    .limit(1)
                )
            if offsite_error is not None:
                session.add(
                    _system_audit(
                        "backup.offsite.failed",
                        "backup",
                        claim.id,
                        {"status": "failed", "reason": offsite_error.public_message},
                    )
                )
                await communications.notify_audience(
                    session,
                    organization_id="platform",
                    audience="platform_owner",
                    event_key="operations.backup.offsite_failed",
                    category="operations",
                    title="Off-site backup needs attention / النسخ الخارجي يحتاج تدخل",
                    message=(
                        "The local platform backup completed, but verified replication to the "
                        "private Cloudflare R2 backup bucket failed. Local recovery remains "
                        "available; investigate the off-site authority or network path."
                    ),
                    severity="critical",
                    channels=["in_app", "telegram"],
                    source_type="offsite_backup",
                    source_id=claim.id,
                    correlation_id="offsite-backup:r2",
                    dedupe_prefix=f"offsite-backup:r2:failed:{claim.id}",
                    payload={"backup_id": claim.id, "offsite_status": "failed"},
                    respect_preferences=False,
                )
            elif self._offsite.enabled:
                session.add(
                    _system_audit(
                        "backup.offsite.completed",
                        "backup",
                        claim.id,
                        {"status": "completed", "verified": True},
                    )
                )
                if previous_offsite_status == "failed":
                    await communications.notify_audience(
                        session,
                        organization_id="platform",
                        audience="platform_owner",
                        event_key="operations.backup.offsite_recovered",
                        category="operations",
                        title="Off-site backup recovered / النسخ الخارجي عاد للعمل",
                        message=(
                            "A new platform backup was replicated to Cloudflare R2 and passed "
                            "full remote checksum readback after the previous off-site failure."
                        ),
                        severity="info",
                        channels=["in_app", "telegram"],
                        source_type="offsite_backup",
                        source_id=claim.id,
                        correlation_id="offsite-backup:r2",
                        dedupe_prefix=f"offsite-backup:r2:recovered:{claim.id}",
                        payload={"backup_id": claim.id, "offsite_status": "completed"},
                        respect_preferences=False,
                    )
            await session.commit()

    async def _finish_backup_failure(
        self,
        claim: ClaimedJob,
        exc: BackupExecutionError,
    ) -> None:
        async with self._session_factory() as session:
            record = await session.scalar(
                select(BackupRecord)
                .where(
                    BackupRecord.id == claim.id,
                    BackupRecord.status == "running",
                    BackupRecord.lease_token == claim.lease_token,
                )
                .with_for_update()
            )
            if record is None:
                self._record_cycle_uncertainty("job-ownership-lost")
                return
            record.status = "failed"
            record.lease_token = None
            record.completed_at = _now()
            session.add(
                _system_audit(
                    "backup.worker.failed",
                    "backup",
                    claim.id,
                    {
                        "status": "failed",
                        "operation": exc.operation,
                        "reason": exc.public_message,
                    },
                )
            )
            await session.commit()
        await self._alert_if_backups_stale(exc)

    async def _alert_if_backups_stale(self, exc: BackupExecutionError) -> None:
        """Tell the owner when backups keep failing (2026-12-24: 35 silent days).

        Alerts only when the last completed backup is older than
        BACKUP_FAILURE_ALERT_HOURS (or none exists), at most once per UTC day.
        The failure itself is already committed; an alert problem never hides it.
        """
        hours = float(getattr(settings, "BACKUP_FAILURE_ALERT_HOURS", 26))
        try:
            async with self._session_factory() as session:
                last_good = await session.scalar(
                    select(func.max(BackupRecord.completed_at)).where(
                        BackupRecord.status == "completed"
                    )
                )
                now = _now()
                if last_good is not None and _as_utc(last_good) > now - timedelta(hours=hours):
                    return
                since = (
                    _as_utc(last_good).strftime("%Y-%m-%d %H:%M UTC")
                    if last_good is not None
                    else "never"
                )
                await communications.notify_audience(
                    session,
                    organization_id="platform",
                    audience="platform_owner",
                    event_key="operations.backup.failing",
                    category="operations",
                    title="Backups are failing / النسخ الاحتياطي بيفشل",
                    message=(
                        f"No platform backup has completed since {since}. "
                        f"Latest failure ({exc.operation}): {exc.public_message}"
                    ),
                    severity="critical",
                    channels=["in_app", "telegram"],
                    source_type="backup",
                    correlation_id="backup:failing",
                    dedupe_prefix=f"backup-failing:{now.date().isoformat()}",
                    payload={"last_completed_at": since, "operation": exc.operation},
                    respect_preferences=False,
                )
                await session.commit()
        except Exception:  # noqa: BLE001 - alerting must never mask the failure record
            logger.exception("Could not send the backup failure alert")

    async def execute_restore_validation(self, claim: ClaimedJob) -> None:
        backup: BackupRecord | None = None
        operation = "restore validation"
        snapshot_required = False
        snapshot_evidence: dict[str, Any] | None = None
        snapshot_validation: ThreeDAssetSnapshot | None = None
        offsite_validation = None
        offsite_snapshot_validation: ThreeDAssetSnapshot | None = None
        offsite_artifacts = None
        try:
            async with self._session_factory() as session:
                run = await session.scalar(
                    select(DisasterRecoveryRun).where(
                        DisasterRecoveryRun.id == claim.id,
                        DisasterRecoveryRun.status == "running",
                        DisasterRecoveryRun.lease_token == claim.lease_token,
                    )
                )
                if run is None:
                    self._record_cycle_uncertainty("job-ownership-lost")
                    return
                operation = run.operation
                backup_id = str((run.details or {}).get("backup_id", ""))
                backup = (
                    await session.scalar(
                        select(BackupRecord).where(
                            BackupRecord.id == backup_id,
                            BackupRecord.status == "completed",
                        )
                    )
                    if backup_id
                    else None
                )
                if backup is not None:
                    snapshot_required = (
                        backup.scope == "platform" and self._three_d_executor.enabled
                    )
                    if snapshot_required:
                        snapshot_evidence = await self._snapshot_evidence_for_backup(
                            session, backup.id
                        )
            if backup is None or not backup.location or not backup.checksum:
                raise BackupExecutionError(
                    "restore validation",
                    "The selected completed backup has no protected artifact",
                    status_code=409,
                )
            if snapshot_required:
                if (
                    snapshot_evidence is None
                    or snapshot_evidence.get("required") is not True
                ):
                    raise BackupExecutionError(
                        "3D asset restore validation",
                        "The selected platform backup has no durable 3D snapshot evidence",
                        status_code=409,
                    )
                try:
                    expected_snapshot_checksum = str(snapshot_evidence["checksum"])
                    expected_snapshot_size = int(snapshot_evidence["size_bytes"])
                    expected_snapshot_files = int(snapshot_evidence["file_count"])
                    expected_snapshot_payload = int(snapshot_evidence["payload_bytes"])
                except (KeyError, TypeError, ValueError) as exc:
                    raise BackupExecutionError(
                        "3D asset restore validation",
                        "The durable 3D snapshot evidence is incomplete",
                        status_code=409,
                    ) from exc
                snapshot_validation = await asyncio.to_thread(
                    self._three_d_executor.validate_snapshot,
                    backup.location,
                    expected_checksum=expected_snapshot_checksum,
                    expected_size_bytes=expected_snapshot_size,
                    expected_file_count=expected_snapshot_files,
                    expected_payload_bytes=expected_snapshot_payload,
                )
            validation = await self._executor.validate_restore(
                backup.location,
                backup.checksum,
                claim.id,
                claim.lease_token,
                stale_scratch_databases=claim.stale_scratch_databases,
                expected_size_bytes=backup.size_bytes,
            )
            if self._offsite.enabled:
                if backup.offsite_status != "completed" or not backup.offsite_evidence:
                    raise BackupExecutionError(
                        "off-site restore validation",
                        "The selected backup has no verified R2 replication evidence",
                        status_code=409,
                    )
                offsite_artifacts = await asyncio.to_thread(
                    self._offsite.download_for_validation,
                    backup.offsite_evidence,
                    validation_id=claim.id,
                    attempt_token=claim.lease_token,
                )
                remote_database = (backup.offsite_evidence or {}).get("database") or {}
                remote_snapshot = (backup.offsite_evidence or {}).get("three_d_snapshot")
                if snapshot_required:
                    if not remote_snapshot or not offsite_artifacts.snapshot_location:
                        raise BackupExecutionError(
                            "off-site restore validation",
                            "The R2 backup is missing its required 3D snapshot",
                            status_code=409,
                        )
                    offsite_snapshot_validation = await asyncio.to_thread(
                        self._three_d_executor.validate_snapshot,
                        offsite_artifacts.database_location,
                        expected_checksum=str(remote_snapshot["sha256"]),
                        expected_size_bytes=int(remote_snapshot["size_bytes"]),
                        expected_file_count=int(remote_snapshot["file_count"]),
                        expected_payload_bytes=int(remote_snapshot["payload_bytes"]),
                    )
                offsite_validation = await self._executor.validate_restore(
                    offsite_artifacts.database_location,
                    str(remote_database["sha256"]),
                    f"{claim.id}:offsite",
                    claim.lease_token,
                    expected_size_bytes=int(remote_database["size_bytes"]),
                )
        except asyncio.CancelledError:
            raise
        except (SQLAlchemyError, LeaseLostError):
            self._record_cycle_uncertainty("job-database-or-lease-uncertain")
            raise
        except BackupExecutionError as exc:
            if isinstance(exc, BackupCleanupIncomplete):
                self._record_cycle_uncertainty("restore-cleanup-incomplete")
            await self._finish_restore_failure(claim, operation, exc)
            return
        except Exception:
            await self._finish_restore_failure(
                claim,
                operation,
                BackupExecutionError(
                    "restore validation",
                    "Restore validation failed unexpectedly",
                ),
            )
            return
        finally:
            pending_error = sys.exception()
            if offsite_artifacts is not None:
                try:
                    await asyncio.to_thread(
                        self._offsite.cleanup_validation,
                        offsite_artifacts.database_location,
                        offsite_artifacts.snapshot_location,
                    )
                except BackupCleanupIncomplete:
                    self._record_cycle_uncertainty("restore-cleanup-incomplete")
                    if isinstance(pending_error, BaseException) and not isinstance(
                        pending_error, Exception
                    ):
                        pending_error.add_note(
                            "Offsite restore cleanup could not be verified"
                        )
                    else:
                        raise

        async with self._session_factory() as session:
            await acquire_enqueue_lock(session, "restore-validation")
            run = await session.scalar(
                select(DisasterRecoveryRun)
                .where(
                    DisasterRecoveryRun.id == claim.id,
                    DisasterRecoveryRun.status == "running",
                    DisasterRecoveryRun.lease_token == claim.lease_token,
                )
                .with_for_update()
            )
            if run is None:
                self._record_cycle_uncertainty("job-ownership-lost")
                return
            three_d_validated = not snapshot_required or snapshot_validation is not None
            offsite_required = self._offsite.enabled
            offsite_three_d_validated = (
                not snapshot_required or offsite_snapshot_validation is not None
            )
            offsite_validated = (
                not offsite_required
                or (
                    offsite_validation is not None
                    and offsite_validation.restored
                    and offsite_three_d_validated
                )
            )
            overall_validated = validation.restored and three_d_validated and offsite_validated
            run.status = "completed" if overall_validated else "failed"
            run.lease_token = None
            run.completed_at = _now()
            details = dict(run.details or {})
            details.pop(RESTORE_SCRATCH_DATABASES_KEY, None)
            validation_details: dict[str, Any] = {
                **details,
                "validated": overall_validated,
                "checksum": validation.checksum,
                "size_bytes": validation.size_bytes,
                "three_d_snapshot_required": snapshot_required,
                "three_d_snapshot_validated": three_d_validated,
                "offsite_required": offsite_required,
                "offsite_validated": offsite_validated,
                "offsite_database_checksum": (offsite_validation.checksum if offsite_validation is not None else None),
                "offsite_database_size_bytes": (offsite_validation.size_bytes if offsite_validation is not None else None),
                "offsite_three_d_snapshot_validated": offsite_three_d_validated if offsite_required else False,
            }
            if snapshot_validation is not None:
                validation_details.update(
                    {
                        "three_d_snapshot_checksum": snapshot_validation.checksum,
                        "three_d_snapshot_size_bytes": snapshot_validation.size_bytes,
                        "three_d_snapshot_file_count": snapshot_validation.file_count,
                        "three_d_snapshot_payload_bytes": snapshot_validation.payload_bytes,
                    }
                )
                if snapshot_validation.roots:
                    validation_details["asset_snapshot_roots"] = snapshot_validation.roots
            run.details = validation_details
            session.add(
                _system_audit(
                    "dr.worker.completed",
                    "disaster_recovery_run",
                    claim.id,
                    {
                        "status": run.status,
                        "operation": run.operation,
                        "backup_id": backup.id,
                        "checksum": validation.checksum,
                        "size_bytes": validation.size_bytes,
                        "three_d_snapshot_required": snapshot_required,
                        "three_d_snapshot_validated": three_d_validated,
                        "offsite_required": offsite_required,
                        "offsite_validated": offsite_validated,
                    },
                )
            )
            await session.commit()

    async def _finish_restore_failure(
        self,
        claim: ClaimedJob,
        operation: str,
        exc: BackupExecutionError,
    ) -> None:
        async with self._session_factory() as session:
            await acquire_enqueue_lock(session, "restore-validation")
            run = await session.scalar(
                select(DisasterRecoveryRun)
                .where(
                    DisasterRecoveryRun.id == claim.id,
                    DisasterRecoveryRun.status == "running",
                    DisasterRecoveryRun.lease_token == claim.lease_token,
                )
                .with_for_update()
            )
            if run is None:
                self._record_cycle_uncertainty("job-ownership-lost")
                return
            run.status = "failed"
            run.lease_token = None
            run.completed_at = _now()
            run.details = {
                **(run.details or {}),
                "validated": False,
                "reason": exc.public_message,
            }
            session.add(
                _system_audit(
                    "dr.worker.failed",
                    "disaster_recovery_run",
                    claim.id,
                    {
                        "status": "failed",
                        "operation": operation,
                        "backup_id": (run.details or {}).get("backup_id"),
                        "reason": exc.public_message,
                    },
                )
            )
            await session.commit()

    async def _enqueue_latest_scheduled_restore_validation_if_needed(self) -> bool:
        """Queue one restore validation for the latest scheduled platform backup.

        The release backup gate is intentionally tied to the newest backup.  This
        helper closes the scheduler gap without retry storms: a backup receives at
        most one automatic validation record, while a failed validation remains a
        visible operator incident that requires an explicit decision.
        """
        if (
            not settings.BACKUP_SCHEDULE_ENABLED
            or not settings.BACKUP_AUTO_RESTORE_VALIDATION_ENABLED
        ):
            return False
        async with self._session_factory() as session:
            if not await self._admission_check(
                session, required_scope="backup_cycles"
            ):
                return False
            await acquire_enqueue_lock(session, "restore-validation")
            active = await session.scalar(
                select(DisasterRecoveryRun.id)
                .where(
                    DisasterRecoveryRun.status.in_({"pending", "running"}),
                    DisasterRecoveryRun.operation.in_({"restore_validation", "test"}),
                )
                .limit(1)
            )
            if active is not None:
                return False
            backup = await session.scalar(
                select(BackupRecord)
                .where(
                    BackupRecord.kind == "scheduled-production",
                    BackupRecord.scope == "platform",
                    BackupRecord.status == "completed",
                    BackupRecord.location.is_not(None),
                    BackupRecord.checksum.is_not(None),
                    BackupRecord.size_bytes.is_not(None),
                    BackupRecord.size_bytes > 0,
                )
                .order_by(BackupRecord.completed_at.desc(), BackupRecord.created_at.desc())
                .limit(1)
                .with_for_update()
            )
            if backup is None:
                return False
            existing = await session.scalar(
                select(DisasterRecoveryRun.id)
                .where(
                    DisasterRecoveryRun.operation == "restore_validation",
                    DisasterRecoveryRun.details["backup_id"].as_string() == backup.id,
                )
                .limit(1)
            )
            if existing is not None:
                return False
            run = DisasterRecoveryRun(
                operation="restore_validation",
                status="pending",
                details={
                    "backup_id": backup.id,
                    "dry_run": True,
                    "requested_by": "scheduled-backup-worker",
                    "auto_enqueued": True,
                },
            )
            session.add(run)
            await session.flush()
            session.add(
                _system_audit(
                    "dr.schedule.restore_validation.queued",
                    "disaster_recovery_run",
                    run.id,
                    {
                        "backup_id": backup.id,
                        "automatic": True,
                    },
                )
            )
            await session.commit()
            return True

    async def _enqueue_scheduled_backup_if_due(self) -> bool:
        """Queue one protected platform backup when the production schedule is due."""
        if not settings.BACKUP_SCHEDULE_ENABLED:
            return False
        async with self._session_factory() as session:
            if not await self._admission_check(
                session, required_scope="backup_cycles"
            ):
                return False
            await acquire_enqueue_lock(session, "scheduled-platform-backup")
            active = await session.scalar(
                select(BackupRecord.id)
                .where(
                    BackupRecord.scope == "platform",
                    BackupRecord.status.in_({"pending", "running"}),
                )
                .limit(1)
            )
            if active is not None:
                return False
            latest = await session.scalar(
                select(BackupRecord.completed_at)
                .where(
                    BackupRecord.scope == "platform",
                    BackupRecord.status == "completed",
                    BackupRecord.completed_at.is_not(None),
                )
                .order_by(BackupRecord.completed_at.desc())
                .limit(1)
            )
            if latest is not None and _as_utc(latest) > _now() - timedelta(
                hours=settings.BACKUP_SCHEDULE_INTERVAL_HOURS
            ):
                return False
            record = BackupRecord(
                kind="scheduled-production",
                scope="platform",
                status="pending",
            )
            session.add(record)
            await session.flush()
            session.add(
                _system_audit(
                    "backup.schedule.queued",
                    "backup",
                    record.id,
                    {
                        "scope": "platform",
                        "interval_hours": settings.BACKUP_SCHEDULE_INTERVAL_HOURS,
                    },
                )
            )
            await session.commit()
            return True

    @staticmethod
    async def _cancel_and_settle(*tasks: asyncio.Task[Any]) -> None:
        for task in tasks:
            if not task.done():
                task.cancel()
        joined = asyncio.gather(*tasks, return_exceptions=True)
        while not joined.done():
            try:
                await asyncio.shield(joined)
            except asyncio.CancelledError:
                # Repeated cancellation cannot detach children that are cleaning up.
                continue
        joined.result()

    def _record_cycle_uncertainty(self, reason: str) -> None:
        if self._active_cycle is not None and self._cycle_uncertain_reason is None:
            self._cycle_uncertain_reason = reason

    async def _persist_cycle_uncertainty(
        self, ownership: CycleOwnership, reason: str
    ) -> None:
        try:
            await self._cycle_service.mark_backup_cycle_unresolved(
                ownership, reason=reason, session_factory=self._session_factory
            )
        except BaseException as exc:
            # The committed row remains even if uncertainty cannot be persisted.
            # Log only the exception class, never connection details.
            logger.error(
                "Backup cycle uncertainty could not be persisted",
                error_type=type(exc).__name__,
            )

    async def _update_cycle_phase(
        self, phase: str, job_id: str | None = None
    ) -> None:
        if self._active_cycle is not None:
            await self._cycle_service.heartbeat_backup_cycle(
                self._active_cycle,
                phase=phase,
                job_id=job_id,
                session_factory=self._session_factory,
            )

    async def _heartbeat_cycle(
        self, ownership: CycleOwnership, stop_event: asyncio.Event
    ) -> None:
        interval = min(
            settings.BACKUP_WORKER_HEARTBEAT_SECONDS,
            max(1, host_maintenance_cycles.CYCLE_LEASE_SECONDS // 3),
        )
        while not stop_event.is_set():
            await self._wait_for_stop(stop_event, interval)
            if stop_event.is_set():
                return
            await self._cycle_service.heartbeat_backup_cycle(
                ownership, session_factory=self._session_factory
            )

    async def _run_owned_cycle(
        self, phase: str, operation: Callable[[], Coroutine[Any, Any, bool]]
    ) -> bool:
        async with self._cycle_lock:
            try:
                ownership = await self._cycle_service.begin_backup_cycle(
                    worker_incarnation=self._worker_incarnation,
                    phase=phase,
                    session_factory=self._session_factory,
                )
            except (HostMaintenanceClosed, HostMaintenanceUnavailable):
                return False
            self._active_cycle = ownership
            self._cycle_uncertain_reason = None
            stop_event = asyncio.Event()
            operation_task = asyncio.create_task(operation())
            heartbeat_task = asyncio.create_task(
                self._heartbeat_cycle(ownership, stop_event)
            )
            try:
                done, _ = await asyncio.wait(
                    {operation_task, heartbeat_task},
                    return_when=asyncio.FIRST_COMPLETED,
                )
                if heartbeat_task in done:
                    await heartbeat_task
                    if not operation_task.done():
                        raise LeaseLostError("The backup cycle heartbeat stopped early")
                result = await operation_task
                stop_event.set()
                await heartbeat_task
                if self._cycle_uncertain_reason is not None:
                    await self._persist_cycle_uncertainty(
                        ownership, self._cycle_uncertain_reason
                    )
                else:
                    # Never finally cleanup: canceled tasks can leave blocking I/O
                    # alive. Only an explicitly settled cycle may release ownership.
                    await self._cycle_service.finish_backup_cycle(
                        ownership, session_factory=self._session_factory
                    )
                return result
            except BaseException as exc:
                reason = (
                    "cycle-cancelled"
                    if isinstance(exc, asyncio.CancelledError)
                    else "cycle-failed-or-ownership-uncertain"
                )
                self._record_cycle_uncertainty(reason)
                stop_event.set()
                await self._cancel_and_settle(operation_task, heartbeat_task)
                await self._persist_cycle_uncertainty(
                    ownership, self._cycle_uncertain_reason or reason
                )
                raise
            finally:
                self._active_cycle = None
                self._cycle_uncertain_reason = None

    async def _startup_owned(self) -> bool:
        await self._update_cycle_phase("startup-storage")
        await asyncio.to_thread(self._executor.verify_storage)
        await asyncio.to_thread(self._three_d_executor.verify_source)
        await asyncio.to_thread(self._offsite.preflight)
        await self._update_cycle_phase("startup-partial-cleanup")
        await asyncio.to_thread(
            self._executor.cleanup_stale_partials, settings.BACKUP_JOB_LEASE_SECONDS
        )
        await asyncio.to_thread(
            self._three_d_executor.cleanup_stale_partials,
            settings.BACKUP_JOB_LEASE_SECONDS,
        )
        return True

    async def _ensure_startup(self) -> bool:
        if not self._startup_complete:
            self._startup_complete = await self._run_owned_cycle(
                "startup", self._startup_owned
            )
        return self._startup_complete

    async def run_once(self) -> bool:
        return await self._run_owned_cycle("run_once", self._run_once_owned)

    async def _run_once_owned(self) -> bool:
        await self._update_cycle_phase("claim-backup")
        backup = await self.claim_backup()
        if backup is not None:
            await self._update_cycle_phase("execute-backup", backup.id)
            await self._run_with_heartbeat(
                BackupRecord,
                backup,
                self.execute_backup,
            )
            await self._update_cycle_phase("post-backup-scheduling")
            await self._enqueue_latest_scheduled_restore_validation_if_needed()
            await self._update_cycle_phase("post-backup-retention")
            await self._apply_retention(
                current_backup_id=backup.id,
                pressure=False,
            )
            self._next_maintenance_at = (
                asyncio.get_running_loop().time() + MAINTENANCE_INTERVAL_SECONDS
            )
            return True
        await self._update_cycle_phase("claim-restore-validation")
        recovery_run = await self.claim_restore_validation()
        if recovery_run is not None:
            await self._update_cycle_phase("execute-restore-validation", recovery_run.id)
            await self._run_with_heartbeat(
                DisasterRecoveryRun,
                recovery_run,
                self.execute_restore_validation,
            )
            return True
        now = asyncio.get_running_loop().time()
        if now < self._next_maintenance_at:
            return False
        self._next_maintenance_at = now + MAINTENANCE_INTERVAL_SECONDS
        await self._update_cycle_phase("idle-scheduling")
        restore_queued = await self._enqueue_latest_scheduled_restore_validation_if_needed()
        if not restore_queued:
            await self._enqueue_scheduled_backup_if_due()
        await self._update_cycle_phase("idle-retention")
        await self._apply_retention(
            current_backup_id=None,
            pressure=False,
        )
        return True

    async def preflight(self, *, require_heartbeat: bool = False) -> None:
        """Check schema/client compatibility; gated startup owns storage writes."""

        required_tools = ("pg_dump", "pg_restore", "createdb", "dropdb", "psql")
        missing = [tool for tool in required_tools if shutil.which(tool) is None]
        if missing:
            raise RuntimeError("Required PostgreSQL client utilities are unavailable")

        process = await asyncio.create_subprocess_exec(
            "pg_dump",
            "--version",
            stdin=asyncio.subprocess.DEVNULL,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.DEVNULL,
        )
        try:
            stdout, _ = await asyncio.wait_for(process.communicate(), timeout=10)
        except TimeoutError as exc:
            process.kill()
            await process.communicate()
            raise RuntimeError("PostgreSQL client version probe timed out") from exc
        match = re.search(rb"PostgreSQL\)\s+(\d+)", stdout)
        if process.returncode != 0 or match is None:
            raise RuntimeError("PostgreSQL client version could not be determined")
        client_major = int(match.group(1))

        async with self._session_factory() as session:
            server_version_num = int(
                await session.scalar(text("SHOW server_version_num"))
            )
            schema_ready = bool(
                await session.scalar(
                    text(
                        "SELECT "
                        "to_regclass('backup_records') IS NOT NULL "
                        "AND to_regclass('disaster_recovery_runs') IS NOT NULL "
                        "AND EXISTS ("
                        "SELECT 1 FROM information_schema.columns "
                        "WHERE table_name = 'backup_records' "
                        "AND column_name = 'size_bytes' "
                        "AND data_type = 'bigint'"
                        ") AND EXISTS ("
                        "SELECT 1 FROM information_schema.columns "
                        "WHERE table_name = 'backup_records' "
                        "AND column_name = 'lease_token'"
                        ") AND EXISTS ("
                        "SELECT 1 FROM information_schema.columns "
                        "WHERE table_name = 'backup_records' "
                        "AND column_name = 'offsite_status'"
                        ") AND EXISTS ("
                        "SELECT 1 FROM information_schema.columns "
                        "WHERE table_name = 'backup_records' "
                        "AND column_name = 'offsite_evidence'"
                        ") AND EXISTS ("
                        "SELECT 1 FROM information_schema.columns "
                        "WHERE table_name = 'disaster_recovery_runs' "
                        "AND column_name = 'lease_token'"
                        ") AND to_regclass('host_maintenance_work_cycles') IS NOT NULL "
                        "AND (SELECT count(*) FROM pg_catalog.pg_attribute "
                        "WHERE attrelid = to_regclass('host_maintenance_work_cycles') "
                        "AND NOT attisdropped AND attname IN ("
                        "'id', 'resource_id', 'consumer', 'worker_incarnation', "
                        "'admitted_generation', 'ownership_nonce', 'state', 'phase', "
                        "'job_id', 'started_at', 'heartbeat_at', 'lease_expires_at', "
                        "'unresolved_reason')) = 13"
                    )
                )
            )
            # Readiness accepts valid closed authority, but rejects a worker
            # image whose migrated admission coverage or registry is missing.
            await read_admission_snapshot(session, required_scope="backup_cycles")
        server_major = server_version_num // 10000
        if client_major != server_major:
            raise RuntimeError(
                "PostgreSQL backup client and database server major versions "
                "must match"
            )
        if not schema_ready:
            raise RuntimeError("Backup worker database schema is not current")

        if require_heartbeat:
            self._executor.verify_heartbeat()

    @staticmethod
    async def _wait_for_stop(stop_event: asyncio.Event, timeout: int) -> None:
        try:
            await asyncio.wait_for(stop_event.wait(), timeout=timeout)
        except TimeoutError:
            return

    async def _heartbeat_forever(self, stop_event: asyncio.Event) -> None:
        # Control-plane liveness continues while backup admission is closed;
        # these heartbeat writes are outside the partial backup-cycle snapshot.
        while not stop_event.is_set():
            self._executor.write_heartbeat()
            await self._wait_for_stop(
                stop_event,
                settings.BACKUP_WORKER_HEARTBEAT_SECONDS,
            )

    async def _process_forever(self, stop_event: asyncio.Event) -> None:
        while not stop_event.is_set():
            try:
                startup_ready = await self._ensure_startup()
                if stop_event.is_set():
                    return
                processed = await self.run_once() if startup_ready else False
            except asyncio.CancelledError:
                raise
            except Exception as exc:
                # Driver errors may contain a connection URL.  Log only the
                # exception class and retry after the normal poll interval.
                logger.error(
                    "Backup worker cycle failed",
                    error_type=type(exc).__name__,
                )
                processed = False
            if not processed:
                await self._wait_for_stop(
                    stop_event,
                    settings.BACKUP_WORKER_POLL_SECONDS,
                )

    async def run_forever(self, stop_event: asyncio.Event | None = None) -> None:
        await self.preflight()
        stop_event = stop_event or asyncio.Event()
        async with asyncio.TaskGroup() as tasks:
            tasks.create_task(self._heartbeat_forever(stop_event))
            tasks.create_task(self._process_forever(stop_event))


async def _main(*, healthcheck: bool = False) -> None:
    worker = BackupJobWorker()
    if healthcheck:
        await worker.preflight(require_heartbeat=True)
        return

    stop_event = asyncio.Event()
    loop = asyncio.get_running_loop()
    installed_signals: list[signal.Signals] = []
    for termination_signal in (signal.SIGTERM, signal.SIGINT):
        try:
            loop.add_signal_handler(termination_signal, stop_event.set)
            installed_signals.append(termination_signal)
        except NotImplementedError:  # pragma: no cover - non-POSIX fallback
            continue
    try:
        await worker.run_forever(stop_event)
    finally:
        for termination_signal in installed_signals:
            loop.remove_signal_handler(termination_signal)


if __name__ == "__main__":
    setup_logging()
    try:
        asyncio.run(_main(healthcheck="--healthcheck" in sys.argv[1:]))
    except KeyboardInterrupt:
        pass
    except Exception as exc:
        logger.error(
            "Backup worker startup or healthcheck failed",
            error_type=type(exc).__name__,
        )
        raise SystemExit(1) from None
