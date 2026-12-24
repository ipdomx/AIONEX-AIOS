"""2026-12-24: scheduled backups failed silently for 35 days (2026-11-19..12-24).

A failed backup must alert the platform owner (in-app + Telegram) once the last
completed backup is older than BACKUP_FAILURE_ALERT_HOURS (default 26), at most once
per UTC day, and must never alert while a recent backup exists.
"""

from __future__ import annotations

import asyncio
from datetime import UTC, datetime, timedelta
from types import SimpleNamespace
from uuid import uuid4

import pytest

from app.db.models import BackupRecord
from app.services import backup_worker as worker_module
from app.services.backup_executor import BackupExecutionError
from tests.test_fr06c5d2_backup_worker_database import (  # noqa: F401  (fixture)
    WAIT_SECONDS,
    _seed_job,
    backup_case,
)


async def _seed_completed(case, hours_ago):
    async with case.sessions() as session:
        when = datetime.now(UTC) - timedelta(hours=hours_ago)
        session.add(
            BackupRecord(
                id=str(uuid4()), kind="synthetic", scope="platform", status="completed",
                completed_at=when, created_at=when, updated_at=when,
            )
        )
        await session.commit()


async def _fail_once(case, monkeypatch):
    job_id = await _seed_job(case, "backup", "pending")

    async def fail_executor(received_id, lease_token):
        raise BackupExecutionError(
            "asset backup", "The private Project execution output tree has unsafe directory permissions"
        )

    async def nothing(*_a, **_k):
        return False

    monkeypatch.setattr(case.worker, "_executor", SimpleNamespace(create_backup=fail_executor))
    monkeypatch.setattr(case.worker, "_three_d_executor", SimpleNamespace(enabled=False))
    monkeypatch.setattr(case.worker, "_offsite", SimpleNamespace(enabled=False))
    monkeypatch.setattr(case.worker, "_ensure_capacity", nothing)
    monkeypatch.setattr(case.worker, "_enqueue_latest_scheduled_restore_validation_if_needed", nothing)
    monkeypatch.setattr(case.worker, "_apply_retention", nothing)
    assert await asyncio.wait_for(case.worker.run_once(), timeout=WAIT_SECONDS) is True
    async with case.sessions() as session:
        row = await session.get(BackupRecord, job_id)
        assert row.status == "failed"


def _capture(monkeypatch):
    calls = []

    async def fake_notify(session, **kwargs):
        calls.append(kwargs)
        return []

    monkeypatch.setattr(worker_module.communications, "notify_audience", fake_notify)
    return calls


@pytest.mark.asyncio
async def test_failure_alerts_owner_when_last_good_backup_is_stale(backup_case, monkeypatch):  # noqa: F811 (imported fixture)
    calls = _capture(monkeypatch)
    await _seed_completed(backup_case, hours_ago=30)
    await _fail_once(backup_case, monkeypatch)
    assert len(calls) == 1
    call = calls[0]
    assert call["audience"] == "platform_owner"
    assert call["event_key"] == "operations.backup.failing"
    assert call["severity"] == "critical"
    assert "telegram" in call["channels"]
    assert call["respect_preferences"] is False
    assert call["dedupe_prefix"] == "backup-failing:" + datetime.now(UTC).date().isoformat()
    assert "unsafe directory permissions" in call["message"]


@pytest.mark.asyncio
async def test_failure_alerts_when_no_backup_ever_completed(backup_case, monkeypatch):  # noqa: F811 (imported fixture)
    calls = _capture(monkeypatch)
    await _fail_once(backup_case, monkeypatch)
    assert len(calls) == 1


@pytest.mark.asyncio
async def test_no_alert_while_a_recent_backup_exists(backup_case, monkeypatch):  # noqa: F811 (imported fixture)
    calls = _capture(monkeypatch)
    await _seed_completed(backup_case, hours_ago=2)
    await _fail_once(backup_case, monkeypatch)
    assert calls == []


@pytest.mark.asyncio
async def test_alert_problem_never_hides_the_recorded_failure(backup_case, monkeypatch):  # noqa: F811 (imported fixture)
    async def broken_notify(session, **kwargs):
        raise RuntimeError("telegram down")

    monkeypatch.setattr(worker_module.communications, "notify_audience", broken_notify)
    await _fail_once(backup_case, monkeypatch)  # asserts the row is still 'failed'
