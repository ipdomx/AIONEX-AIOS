"""Phase 36C deterministic ProjectExecution integration foundation.

This module is deliberately not the production default runner.  It adapts the
protected durable routing authority to the existing synchronous Project Worker
runner contract using only explicitly injected provider invokers.  It also uses
organization/project-scoped ``ScopedMemory`` records and never falls back to the
legacy project-only SQLite memory store.

No provider credential is read here and no network call exists unless a caller
explicitly injects an invoker that performs one.  Production keeps
``ProjectPlanningRunner`` as the default until a later controlled rollout gate.
"""
from __future__ import annotations

import asyncio
import hashlib
import json
import os
from pathlib import Path
from collections.abc import Awaitable, Callable, Mapping
from dataclasses import dataclass, field
from datetime import UTC, datetime
from typing import Any
from uuid import uuid4

import redis.asyncio as aioredis
from sqlalchemy import or_, select
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker

from aios.controlled_project_builder import ControlledProjectBuildError, ControlledProjectBuilder
from aios.project_ai_governed_compiler import (
    ProjectAIGovernedBuildError,
    ProjectAIGovernedCompiler,
)

from app.core.config import settings
from app.services import project_sandbox
from app.services.project_codegen import (
    CODEGEN_MAX_TOKENS,
    CodegenFormatError,
    codegen_enabled,
    codegen_max_rounds,
    run_codegen_loop,
    write_ai_web,
)
from app.services.three_d_project_delivery import ThreeDProjectDeliveryError
from app.db.models import (
    AuditEvent,
    Project,
    ProjectAIRoutePlanRecord,
    ProjectAIRouteTaskRecord,
    ProjectExecution,
    ScopedMemory,
    User,
)
from app.services.project_execution_routing import (
    ProjectAIProviderPolicy,
    ProjectAIScope,
    ProjectAITaskSpec,
)
from app.services.project_execution_routing_durable import (
    DurableProjectAIAuthority,
    DurableProjectAIRouteStore,
    ProjectAIBudgetExceeded,
    ProjectAIProviderCircuitOpen,
    ProjectAIProviderConcurrencyLimited,
    ProjectAIProviderRateLimited,
    ProjectAISharedCoordinator,
    usd_to_microusd,
)


class ProjectAIIntegrationError(RuntimeError):
    """The deterministic integrated Project AI cycle cannot continue safely."""


@dataclass(frozen=True, slots=True)
class ProjectAIInvocation:
    scope: ProjectAIScope
    task_id: str
    role: str
    task: str
    provider_id: str
    provider: str
    model: str
    evidence_ref: str
    prompt: str = field(repr=False)
    system_prompt: str = field(default="", repr=False)
    memory: tuple[dict[str, Any], ...] = ()
    # Immutable per-task budget from the reviewed route plan. The Ollama
    # Project AI adapter must not silently use the general chat 1024-token cap.
    max_tokens: int = 1024


@dataclass(frozen=True, slots=True)
class ProjectAIInvocationResult:
    text: str = field(repr=False)
    cost_usd: float = 0.0
    latency_ms: float = 0.0
    input_tokens: int = 0
    output_tokens: int = 0
    memory_note: str | None = field(default=None, repr=False)

    def __post_init__(self) -> None:
        if self.cost_usd < 0 or self.latency_ms < 0:
            raise ValueError("provider result cost/latency must be non-negative")
        if self.input_tokens < 0 or self.output_tokens < 0:
            raise ValueError("provider result token counts must be non-negative")
        if self.memory_note is not None and len(self.memory_note) > 1000:
            raise ValueError("provider memory note exceeds the bounded memory limit")


class ProjectAIInvocationFailure(RuntimeError):
    def __init__(
        self,
        error_code: str,
        *,
        cost_usd: float = 0.0,
        latency_ms: float = 0.0,
    ) -> None:
        normalized = str(error_code or "").strip()
        if not normalized or len(normalized) > 120:
            raise ValueError("provider invocation error_code is invalid")
        if cost_usd < 0 or latency_ms < 0:
            raise ValueError("provider invocation failure cost/latency must be non-negative")
        super().__init__(normalized)
        self.error_code = normalized
        self.cost_usd = float(cost_usd)
        self.latency_ms = float(latency_ms)


ProjectAIInvoker = Callable[[ProjectAIInvocation], Awaitable[ProjectAIInvocationResult]]
ProjectAIPolicyResolver = Callable[
    [ProjectAIScope],
    ProjectAIProviderPolicy | Awaitable[ProjectAIProviderPolicy],
]
ProjectAITaskFactory = Callable[
    [str, str],
    tuple[ProjectAITaskSpec, ...],
]
ProjectAIPolicyTaskFactory = Callable[
    [str, str, ProjectAIProviderPolicy],
    tuple[ProjectAITaskSpec, ...],
]


def default_project_ai_tasks(
    project_name: str,
    objective: str,
) -> tuple[ProjectAITaskSpec, ...]:
    """Build a bounded four-role deterministic integration task graph."""

    normalized_project = str(project_name or "").strip()[:240]
    normalized_objective = str(objective or "").strip()[:6000]
    if len(normalized_project) < 2 or len(normalized_objective) < 10:
        raise ProjectAIIntegrationError("project name and objective are required")
    return (
        ProjectAITaskSpec(
            task_id="planner",
            role="planner",
            task="reasoning",
            prompt=f"Plan {normalized_project}: {normalized_objective}",
            max_tokens=1000,
        ),
        ProjectAITaskSpec(
            task_id="researcher",
            role="researcher",
            task="reasoning",
            prompt=f"Research constraints for {normalized_project}: {normalized_objective}",
            max_tokens=1200,
        ),
        ProjectAITaskSpec(
            task_id="coder",
            role="coder",
            task="coding",
            prompt=(
                f"Create the validated product SPECIFICATION (not executable model-generated code) "
                f"for {normalized_project}: {normalized_objective}. "
                "Return one JSON object with precisely these required keys and types. "
                "Do not add Markdown fences, scripts, URLs, credentials, or claim tests. "
                "The AIONEX compiler generates the executable files using reviewed templates. "
                "Strict JSON schema: "
                + json.dumps(ControlledProjectBuilder._schema(), separators=(",", ":"))
            ),
            max_tokens=3000,
            require_tools=False,
        ),
        ProjectAITaskSpec(
            task_id="reviewer",
            role="reviewer",
            task="reasoning",
            prompt=f"Review {normalized_project}: {normalized_objective}",
            max_tokens=1000,
        ),
    )


class ProjectAIProjectMemoryAdapter:
    """Organization/project-scoped worker memory with prompt-free audit evidence."""

    def __init__(self, session_factory: async_sessionmaker[AsyncSession]) -> None:
        self.session_factory = session_factory

    async def verify_scope(
        self,
        scope: ProjectAIScope,
        *,
        requested_by_id: str | None = None,
    ) -> ProjectExecution:
        async with self.session_factory() as session:
            execution = await session.scalar(
                select(ProjectExecution).where(
                    ProjectExecution.id == scope.execution_id,
                    ProjectExecution.organization_id == scope.organization_id,
                    ProjectExecution.workspace_id == scope.workspace_id,
                    ProjectExecution.project_id == scope.project_id,
                )
            )
            if execution is None:
                raise ProjectAIIntegrationError(
                    "Project AI memory scope does not match ProjectExecution"
                )
            project = await session.scalar(
                select(Project).where(
                    Project.id == scope.project_id,
                    Project.organization_id == scope.organization_id,
                    Project.workspace_id == scope.workspace_id,
                    Project.status != "deleted",
                )
            )
            if project is None:
                raise ProjectAIIntegrationError(
                    "Project AI memory project is outside the organization scope"
                )
            actor_id = requested_by_id or execution.requested_by_id
            actor = await session.scalar(
                select(User).where(
                    User.id == actor_id,
                    User.organization_id == scope.organization_id,
                    User.deleted_at.is_(None),
                )
            )
            if actor is None:
                raise ProjectAIIntegrationError(
                    "Project AI memory actor is outside the organization scope"
                )
            return execution

    async def recall(
        self,
        scope: ProjectAIScope,
        *,
        role: str | None = None,
        limit: int = 12,
    ) -> tuple[dict[str, Any], ...]:
        await self.verify_scope(scope)
        bounded_limit = max(1, min(int(limit), 50))
        now = datetime.now(UTC)
        async with self.session_factory() as session:
            statement = select(ScopedMemory).where(
                ScopedMemory.organization_id == scope.organization_id,
                ScopedMemory.scope_type == "project",
                ScopedMemory.scope_id == scope.project_id,
                ScopedMemory.status == "active",
                ScopedMemory.key.like("project-ai:%"),
                or_(ScopedMemory.expires_at.is_(None), ScopedMemory.expires_at > now),
            )
            rows = list(
                (
                    await session.scalars(
                        statement.order_by(ScopedMemory.updated_at.desc()).limit(
                            bounded_limit
                        )
                    )
                ).all()
            )
        values = []
        normalized_role = str(role or "").strip().lower()
        for row in rows:
            value = dict(row.value or {})
            if normalized_role and str(value.get("role") or "").lower() != normalized_role:
                continue
            values.append(value)
        return tuple(values)

    async def remember_success(
        self,
        scope: ProjectAIScope,
        *,
        requested_by_id: str,
        task_id: str,
        role: str,
        provider_id: str,
        provider: str,
        model: str,
        evidence_ref: str,
        result: ProjectAIInvocationResult,
    ) -> ScopedMemory:
        await self.verify_scope(scope, requested_by_id=requested_by_id)
        task_id = str(task_id or "").strip()
        role = str(role or "").strip().lower()
        if not task_id or not role:
            raise ProjectAIIntegrationError("Project AI memory task/role is required")
        memory_note = (result.memory_note or "").strip() or None
        fingerprint = hashlib.sha256(
            f"{scope.execution_id}\0{task_id}\0{role}".encode("utf-8")
        ).hexdigest()[:24]
        memory_key = f"project-ai:{role}:{fingerprint}"
        value = {
            "schema_version": 1,
            "execution_id": scope.execution_id,
            "task_id": task_id,
            "role": role,
            "provider_id": provider_id,
            "provider": provider,
            "model": model,
            "evidence_ref": evidence_ref,
            "outcome": "success",
            "actual_microusd": usd_to_microusd(result.cost_usd),
            "latency_ms": float(result.latency_ms),
            "result_sha256": hashlib.sha256(result.text.encode("utf-8")).hexdigest(),
            "memory_note": memory_note,
        }
        async with self.session_factory() as session:
            async with session.begin():
                item = await session.scalar(
                    select(ScopedMemory)
                    .where(
                        ScopedMemory.organization_id == scope.organization_id,
                        ScopedMemory.scope_type == "project",
                        ScopedMemory.scope_id == scope.project_id,
                        ScopedMemory.key == memory_key,
                    )
                    .with_for_update()
                )
                if item is None:
                    item = ScopedMemory(
                        id=str(__import__("uuid").uuid4()),
                        organization_id=scope.organization_id,
                        created_by_id=requested_by_id,
                        scope_type="project",
                        scope_id=scope.project_id,
                        key=memory_key,
                        version=1,
                    )
                    session.add(item)
                else:
                    item.version += 1
                item.value = value
                item.summary = memory_note
                item.confidence = 1.0
                item.status = "active"
                item.revoked_at = None
                session.add(
                    AuditEvent(
                        organization_id=scope.organization_id,
                        user_id=requested_by_id,
                        action="project.ai.memory.upserted",
                        resource_type="scoped_memory",
                        resource_id=item.id,
                        details={
                            "project_id": scope.project_id,
                            "execution_id": scope.execution_id,
                            "task_id": task_id,
                            "role": role,
                            "provider_id": provider_id,
                            "provider": provider,
                            "model": model,
                            "evidence_ref": evidence_ref,
                            "memory_key": memory_key,
                            "version": item.version,
                        },
                    )
                )
            return item


class DeterministicProjectAIIntegrationRunner:
    """Test/integration-only runner compatible with ``ProjectExecutionWorker``."""

    def __init__(
        self,
        *,
        session_factory: async_sessionmaker[AsyncSession],
        redis_url: str,
        policy_resolver: ProjectAIPolicyResolver,
        invokers: Mapping[tuple[str, str], ProjectAIInvoker] | None = None,
        default_invoker: ProjectAIInvoker | None = None,
        task_factory: ProjectAITaskFactory = default_project_ai_tasks,
        policy_task_factory: ProjectAIPolicyTaskFactory | None = None,
        governed_compiler: ProjectAIGovernedCompiler | None = None,
        three_d_builder: Any | None = None,
        redis_key_prefix: str = "aionex:project-ai:integration:v1",
        sandbox_checker: Callable[[Mapping[str, str]], dict[str, Any]] | None = None,
    ) -> None:
        self.session_factory = session_factory
        self.redis_url = str(redis_url or "").strip()
        self.policy_resolver = policy_resolver
        self.invokers = dict(invokers or {})
        self.default_invoker = default_invoker
        self.task_factory = task_factory
        self.policy_task_factory = policy_task_factory
        self.governed_compiler = governed_compiler
        self.three_d_builder = three_d_builder
        self.redis_key_prefix = str(redis_key_prefix or "").strip()
        self.sandbox_checker = sandbox_checker or project_sandbox.submit_job
        if not self.redis_url or not self.redis_key_prefix:
            raise ValueError("deterministic Project AI Redis configuration is required")
        if not self.invokers and self.default_invoker is None:
            raise ValueError("at least one deterministic Project AI invoker is required")

    def run(
        self,
        *,
        job_id: str,
        project_name: str,
        objective: str,
        tenant_id: str = "platform",
        requested_by_id: str = "system",
        execution_mode: str = "full",
        project_id: str | None = None,
        three_d_asset_manifest: str | None = None,
        stage_callback: Callable[[str, int], None] | None = None,
    ) -> dict[str, Any]:
        if execution_mode not in {"full", "planning", "3d_full"}:
            raise ProjectAIIntegrationError(
                "deterministic Project AI supports planning/full/3d_full only"
            )
        if execution_mode == "3d_full":
            if not project_id or self.three_d_builder is None or self.governed_compiler is None:
                raise ProjectAIIntegrationError("3D full delivery requires an authorized compiler and builder")
            if three_d_asset_manifest:
                raw = Path(three_d_asset_manifest)
                expected = (
                    Path(settings.PROJECT_EXECUTION_OUTPUT_ROOT)
                    / job_id / "three-d-input" / "manifest.json"
                )
                if (
                    not raw.is_absolute()
                    or raw.is_symlink()
                    or not raw.is_file()
                    or raw.resolve(strict=True) != expected.resolve(strict=False)
                ):
                    raise ProjectAIIntegrationError(
                        "3D asset evidence is not staged under the authorized job identity"
                    )
        elif three_d_asset_manifest:
            raise ProjectAIIntegrationError("3D asset evidence is only admitted for 3d_full")
        return asyncio.run(
            self._run_async(
                job_id=job_id,
                project_name=project_name,
                objective=objective,
                tenant_id=tenant_id,
                requested_by_id=requested_by_id,
                execution_mode=execution_mode,
                project_id=project_id,
                stage_callback=stage_callback,
                three_d_asset_manifest=three_d_asset_manifest,
            )
        )

    async def _run_async(
        self,
        *,
        job_id: str,
        project_name: str,
        objective: str,
        tenant_id: str,
        requested_by_id: str,
        execution_mode: str,
        project_id: str | None,
        stage_callback: Callable[[str, int], None] | None,
        three_d_asset_manifest: str | None = None,
    ) -> dict[str, Any]:
        compiler_requested = (
            execution_mode in {"full", "3d_full"}
            and self.governed_compiler is not None
        )

        def stage(name: str, progress: int) -> None:
            if stage_callback is not None:
                bounded = max(0, min(100, int(progress)))
                # AI route tasks are only the first half of an actual build.
                # The original foundation-only runner retains legacy progress.
                stage_callback(name, bounded // 2 if compiler_requested else bounded)

        def build_stage(name: str, progress: int) -> None:
            if stage_callback is not None:
                bounded = max(0, min(100, int(progress)))
                stage_callback(name, min(98, 50 + round(bounded * 0.48)))

        scope = await self._load_scope(
            job_id=job_id,
            tenant_id=tenant_id,
            requested_by_id=requested_by_id,
            project_id=project_id,
        )
        async with self.session_factory() as session:
            execution_record = await session.get(ProjectExecution, scope.execution_id)
            if execution_record is None:
                raise ProjectAIIntegrationError("ProjectExecution disappeared during admission")
            external_confirmed = execution_record.external_processing_confirmed is True
        resolved_policy = self.policy_resolver(scope)
        policy = (
            resolved_policy
            if isinstance(resolved_policy, ProjectAIProviderPolicy)
            else await resolved_policy
        )
        if not policy.offline_only and not external_confirmed:
            raise ProjectAIIntegrationError(
                "external processing was not authorized by the requesting user"
            )
        tasks = (
            self.policy_task_factory(project_name, objective, policy)
            if self.policy_task_factory is not None
            else self.task_factory(project_name, objective)
        )
        if not tasks:
            raise ProjectAIIntegrationError("deterministic Project AI task graph is empty")
        memory = ProjectAIProjectMemoryAdapter(self.session_factory)
        await memory.verify_scope(scope, requested_by_id=requested_by_id)

        stage("ai_route_plan", 12)
        async with self.session_factory() as session:
            plan_record = await DurableProjectAIRouteStore(session).create_plan(
                scope, tasks, policy
            )
            await session.commit()
            plan_id = plan_record.id

        redis_client = aioredis.from_url(
            self.redis_url,
            decode_responses=True,
            max_connections=16,
        )
        coordinator = ProjectAISharedCoordinator(
            redis_client, key_prefix=self.redis_key_prefix
        )
        authority = DurableProjectAIAuthority(self.session_factory, coordinator)
        results: list[dict[str, Any]] = []
        requests_count = 0
        retries_count = 0
        input_tokens = 0
        output_tokens = 0
        total_cost = 0.0
        coder_text: str | None = None
        try:
            route_rows = await self._task_routes(plan_id)
            route_by_task = {row.task_id: row for row in route_rows}
            for index, spec in enumerate(tasks):
                route = route_by_task.get(spec.task_id)
                if route is None:
                    raise ProjectAIIntegrationError(
                        f"durable route is missing for task {spec.task_id}"
                    )
                remembered = await memory.recall(scope, limit=12)
                selected: dict[str, Any] | None = None
                failures: list[dict[str, Any]] = []
                for candidate_index in range(len(route.candidates)):
                    try:
                        permit = await authority.begin_attempt(
                            scope,
                            task_id=spec.task_id,
                            candidate_index=candidate_index,
                        )
                    except (
                        ProjectAIProviderRateLimited,
                        ProjectAIProviderConcurrencyLimited,
                        ProjectAIProviderCircuitOpen,
                        ProjectAIBudgetExceeded,
                    ) as exc:
                        failures.append(
                            {
                                "candidate_index": candidate_index,
                                "error_code": type(exc).__name__,
                            }
                        )
                        if candidate_index + 1 < len(route.candidates):
                            retries_count += 1
                            continue
                        raise ProjectAIIntegrationError(
                            f"no approved route is currently available for task {spec.task_id}"
                        ) from exc

                    invoker = self.invokers.get(
                        (permit.provider_type, permit.model)
                    ) or self.default_invoker
                    requests_count += 1
                    invocation = ProjectAIInvocation(
                        scope=scope,
                        task_id=spec.task_id,
                        role=spec.role,
                        task=spec.task,
                        provider_id=permit.provider_id,
                        provider=permit.provider_type,
                        model=permit.model,
                        evidence_ref=str(
                            route.candidates[candidate_index].get("evidence_ref") or ""
                        ),
                        prompt=spec.prompt,
                        system_prompt=spec.system_prompt,
                        memory=remembered,
                        max_tokens=spec.max_tokens,
                    )
                    if invoker is None:
                        failure = ProjectAIInvocationFailure(
                            "provider_adapter_unavailable"
                        )
                    else:
                        try:
                            response = await invoker(invocation)
                        except ProjectAIInvocationFailure as exc:
                            failure = exc
                        except Exception:
                            failure = ProjectAIInvocationFailure("provider_transport")
                        else:
                            await authority.finish_attempt(
                                permit,
                                success=True,
                                actual_cost_usd=response.cost_usd,
                                latency_ms=response.latency_ms,
                            )
                            await memory.remember_success(
                                scope,
                                requested_by_id=requested_by_id,
                                task_id=spec.task_id,
                                role=spec.role,
                                provider_id=permit.provider_id,
                                provider=permit.provider_type,
                                model=permit.model,
                                evidence_ref=(
                                    str(route.candidates[candidate_index].get("evidence_ref") or "")
                                ),
                                result=response,
                            )
                            total_cost += response.cost_usd
                            input_tokens += response.input_tokens
                            output_tokens += response.output_tokens
                            if spec.role == "coder":
                                coder_text = response.text
                            selected = {
                                "task_id": spec.task_id,
                                "role": spec.role,
                                "provider": permit.provider_type,
                                "model": permit.model,
                                "fallback_used": candidate_index > 0,
                                "candidate_index": candidate_index,
                                "evidence_ref": str(
                                    route.candidates[candidate_index].get("evidence_ref")
                                    or ""
                                ),
                                "cost_usd": response.cost_usd,
                                "latency_ms": response.latency_ms,
                                "memory_items_seen": len(remembered),
                                "result_sha256": hashlib.sha256(
                                    response.text.encode("utf-8")
                                ).hexdigest(),
                            }
                            break

                    await authority.finish_attempt(
                        permit,
                        success=False,
                        actual_cost_usd=failure.cost_usd,
                        latency_ms=failure.latency_ms,
                        error_code=failure.error_code,
                    )
                    total_cost += failure.cost_usd
                    failures.append(
                        {
                            "candidate_index": candidate_index,
                            "provider": permit.provider_type,
                            "model": permit.model,
                            "error_code": failure.error_code,
                        }
                    )
                    if candidate_index + 1 < len(route.candidates):
                        retries_count += 1
                        continue
                    raise ProjectAIIntegrationError(
                        f"all approved provider routes failed for task {spec.task_id}"
                    )
                if selected is None:
                    raise ProjectAIIntegrationError(
                        f"Project AI task {spec.task_id} did not produce a result"
                    )
                selected["prior_failures"] = failures
                results.append(selected)
                stage(
                    f"ai_{spec.role}_completed",
                    20 + round(((index + 1) / len(tasks)) * 70),
                )
        finally:
            closer = getattr(redis_client, "aclose", None) or redis_client.close
            await closer()

        providers = sorted({item["provider"] for item in results})
        final = results[-1]
        stage("ai_integration_complete", 96)
        delivery: dict[str, Any] | None = None
        compile_blocker: str | None = None
        if execution_mode == "planning" and self.governed_compiler is not None:
            try:
                planned = await asyncio.to_thread(
                    self.governed_compiler.plan_only,
                    job_id=job_id,
                    project_name=project_name,
                    objective=objective,
                    tenant_id=tenant_id,
                    requested_by_id=requested_by_id,
                    route_results=tuple(results),
                    total_cost_usd=total_cost,
                    external_processing_authorized=external_confirmed,
                )
            except ProjectAIGovernedBuildError:
                compile_blocker = "The six-department engineering plan failed validation"
            else:
                return {
                    "success": True,
                    "phase": 36,
                    "mode": "planning",
                    "status": "rework_required",
                    "approved": False,
                    "planning_approved": planned.planning_approved,
                    "readiness_score": planned.readiness_score,
                    "all_governance_layers_executed": False,
                    "release_approval_withheld": True,
                    "release_approval_withheld_reason": "planning_only",
                    "blocking_findings": [
                        "Reviewed engineering plan exists, but no executable product and full governance were run."
                    ],
                    "rework_plan": [
                        "Run full implementation, actual tests, rollback and complete release governance."
                    ],
                    "delivery_package": planned.package,
                    "output_directory": str(planned.output_directory),
                    "manifest_path": str(planned.manifest_path),
                    "model_claims_used_as_execution_proof": False,
                    "production_modified": False,
                    "provider": providers[0] if len(providers) == 1 else "multi-provider",
                    "model": final["model"],
                    "requests_count": requests_count,
                    "retries_count": retries_count,
                    "input_tokens": input_tokens,
                    "output_tokens": output_tokens,
                    "total_tokens": input_tokens + output_tokens,
                    "calculated_cost": round(total_cost, 8),
                    "provider_plan": results,
                    "integration_foundation": False,
                }
        if execution_mode in {"full", "3d_full"} and self.governed_compiler is not None:
            if coder_text is None:
                compile_blocker = "No verified coder specification was produced"
            else:
                try:
                    compiled = await asyncio.to_thread(
                        self.governed_compiler.compile,
                        job_id=job_id,
                        project_name=project_name,
                        objective=objective,
                        tenant_id=tenant_id,
                        requested_by_id=requested_by_id,
                        coder_text=coder_text,
                        route_results=tuple(results),
                        total_cost_usd=total_cost,
                        external_processing_authorized=external_confirmed,
                        stage_callback=build_stage,
                    )
                except (ProjectAIGovernedBuildError, ControlledProjectBuildError):
                    # Model format or compiler policy failures are rework outcomes,
                    # not successful releases or retryable provider transport faults.
                    compile_blocker = "Provider specification or governed build did not pass validation"
                else:
                    three_d: dict[str, Any] | None = None
                    three_d_error: str | None = None
                    if execution_mode == "3d_full":
                        build_stage("three_d_build_and_browser_QA", 99)
                        # Rebind after the asynchronous provider route so static
                        # and runtime checks both fail closed if the injected
                        # builder is absent or was replaced while awaiting.
                        three_d_builder = self.three_d_builder
                        if three_d_builder is None:
                            raise ProjectAIIntegrationError(
                                "3D full delivery requires an authorized builder"
                            )
                        # The durable worker has already staged and SHA-verified
                        # any project-scoped GLB assets before invoking this route.
                        # The existing 3D builder performs its *own* source build,
                        # browser QA, performance and rollback checks.
                        try:
                            # The existing 3D builder accepts no per-execution
                            # budget argument. When its configured Tripo key
                            # might incur credits, do NOT call it for a user
                            # who explicitly declined external processing.
                            if not external_confirmed and os.environ.get("TRIPO_API_KEY", "").strip():
                                raise ThreeDProjectDeliveryError(
                                    "3D external provider call lacks user authorization"
                                )
                            three_d = await asyncio.to_thread(
                                three_d_builder.build,
                                project_id=project_id,
                                project_name=project_name,
                                objective=objective,
                                execution_root=compiled.output_directory,
                                asset_manifest_path=three_d_asset_manifest,
                            )
                        except ThreeDProjectDeliveryError:
                            # The separately verified application source remains
                            # deliverable, but 3D staging/browsers cannot claim
                            # success. Never surface provider secrets or paths.
                            three_d_error = "3D build or browser verification did not complete"
                            three_d = {
                                "mode": "3d_full",
                                "release_ready": False,
                                "release_reasons": [three_d_error],
                                "production_build_passed": False,
                                "browser_qa_passed": False,
                                "performance_passed": False,
                                "asset_count": 0,
                            }
                        if not isinstance(three_d, dict) or type(three_d.get("release_ready")) is not bool:
                            raise ProjectAIIntegrationError("the 3D builder returned no verifiable release status")
                        digest = str(three_d.get("aggregate_sha256") or "")
                        path = str(three_d.get("delivery_path") or "")
                        required_checks = ("production_build_passed", "browser_qa_passed", "performance_passed")
                        if three_d_error is None and (
                            len(digest) != 64
                            or any(char not in "0123456789abcdefABCDEF" for char in digest)
                            or path != "delivery-package/3d-web"
                            or not (Path(compiled.output_directory) / path).is_dir()
                            or any(type(three_d.get(name)) is not bool for name in required_checks)
                            or (
                                three_d["release_ready"]
                                and not all(three_d[name] for name in required_checks)
                            )
                        ):
                            raise ProjectAIIntegrationError(
                                "3D release evidence contradicts the build and browser checks"
                            )
                    blockers = list(compiled.blocking_findings)
                    rework_steps = list(compiled.rework_plan)
                    approved = compiled.approved
                    package = dict(compiled.delivery_package)
                    release_review = dict(compiled.release_review)
                    if three_d is not None:
                        if three_d_error is None:
                            package["three_d_web"] = three_d["delivery_path"]
                            package["three_d_web_sha256"] = three_d["aggregate_sha256"]
                        release_review["three_d_web"] = {
                            "release_ready": three_d["release_ready"],
                            "browser_qa_passed": three_d.get("browser_qa_passed") is True,
                            "performance_passed": three_d.get("performance_passed") is True,
                            "asset_count": int(three_d.get("asset_count") or 0),
                        }
                        if not three_d["release_ready"]:
                            approved = False
                            for reason in three_d.get("release_reasons") or ["3D runtime release gate incomplete"]:
                                blockers.append(f"3D web: {str(reason)[:220]}")
                                rework_steps.append("Rebuild 3D web and pass browser/performance checks")
                    ai_web: dict[str, Any] | None = None
                    if (
                        execution_mode == "full"
                        and codegen_enabled()
                        and coder_text is not None
                    ):
                        build_stage("ai_web_codegen", 99)
                        ai_web = await self._web_codegen(
                            scope=scope,
                            policy=policy,
                            project_name=project_name,
                            objective=objective,
                            specification=coder_text,
                            output_directory=Path(compiled.output_directory),
                            identity={
                                "name": project_name,
                                "colours": list(
                                    (getattr(compiled, "requirements_coverage", None) or {}).get("colours") or []
                                ),
                                "language": (getattr(compiled, "requirements_coverage", None) or {}).get("language"),
                            },
                        )
                        requests_count += int(ai_web.pop("_requests", 0))
                        total_cost += float(ai_web.pop("_cost_usd", 0.0))
                        input_tokens += int(ai_web.pop("_input_tokens", 0))
                        output_tokens += int(ai_web.pop("_output_tokens", 0))
                        if ai_web.get("path"):
                            package["ai_web"] = ai_web["path"]
                            package["ai_web_sha256"] = ai_web["aggregate_sha256"]
                        release_review["ai_web"] = {
                            "passed": ai_web.get("passed") is True,
                            "rounds": len(ai_web.get("rounds") or []),
                        }
                    release_review["approved"] = approved
                    release_review["status"] = "approved" if approved else "rework_required"
                    release_review["blocking_findings"] = blockers
                    release_review["rework_plan"] = list(dict.fromkeys(rework_steps))
                    delivery = {
                        "status": "approved" if approved else "rework_required",
                        "approved": approved,
                        "readiness_score": compiled.readiness_score,
                        "release_approval_withheld": not approved,
                        "release_approval_withheld_reason": (
                            "institutional_review_blockers" if not approved else None
                        ),
                        "all_governance_layers_executed": compiled.governance_layers_executed,
                        "blocking_findings": blockers,
                        "rework_plan": list(dict.fromkeys(rework_steps)),
                        "workforce": list(compiled.workforce),
                        "delivery_package": package,
                        "three_d_web": three_d,
                        "ai_web": ai_web,
                        "implementation": compiled.implementation,
                        "governance": compiled.governance,
                        "release_review": release_review,
                        "engineering_review": compiled.engineering_review,
                        "security_review": compiled.security_review,
                        "integration_review": compiled.integration_review,
                        "application_type": compiled.application_type,
                        "implementation_capabilities": compiled.implementation_capabilities,
                        "requirements_coverage": compiled.requirements_coverage,
                        "fallback_used": False,
                        "output_directory": str(compiled.output_directory),
                        "manifest_path": str(compiled.manifest_path),
                        "project_archive_path": str(compiled.archive_path),
                    }
        if delivery is not None:
            return {
                "success": True,
                "phase": 36,
                "mode": execution_mode,
                "provider": providers[0] if len(providers) == 1 else "multi-provider",
                "model": final["model"],
                "requests_count": requests_count,
                "retries_count": retries_count,
                "input_tokens": input_tokens,
                "output_tokens": output_tokens,
                "total_tokens": input_tokens + output_tokens,
                "calculated_cost": round(total_cost, 8),
                "provider_plan": results,
                "integration_foundation": False,
                "model_claims_used_as_execution_proof": False,
                "production_modified": False,
                **delivery,
            }
        if compile_blocker is not None:
            stage("project_rework_required", 96)
        return {
            "success": True,
            "phase": 36,
            "mode": execution_mode,
            "provider": providers[0] if len(providers) == 1 else "multi-provider",
            "model": final["model"],
            "requests_count": requests_count,
            "retries_count": retries_count,
            "input_tokens": input_tokens,
            "output_tokens": output_tokens,
            "total_tokens": input_tokens + output_tokens,
            "calculated_cost": round(total_cost, 8),
            # Model routing and generated text are not the full human/Owner/
            # safety/release governance cycle. Do not mark this project
            # approved on an AI-only integration result.
            "approved": False,
            "readiness_score": 0.0,
            "release_approval_withheld": True,
            "release_approval_withheld_reason": "governance_incomplete",
            "status": "rework_required",
            "blocking_findings": [
                *([compile_blocker] if compile_blocker else []),
                "Model inference and route receipts do not constitute a verified executable project.",
                "Independent implementation tests and the complete AIOS governance release cycle have not run.",
            ],
            "rework_plan": [
                "Build and test executable source with retained rollback evidence.",
                "Run the full institutional project lifecycle and explicit Owner release review.",
            ],
            "delivery_package": {"contains_executable_product": False},
            "workforce": [],
            "provider_plan": results,
            "integration_foundation": True,
            "all_governance_layers_executed": False,
            "model_claims_used_as_execution_proof": False,
            "production_modified": False,
        }

    async def _web_codegen(
        self,
        *,
        scope: ProjectAIScope,
        policy: ProjectAIProviderPolicy,
        project_name: str,
        objective: str,
        specification: str,
        output_directory: Path,
        identity: Mapping[str, Any] | None = None,
    ) -> dict[str, Any]:
        """Builder C1: model-written web files, checked only in the sandbox.

        Each round is its own durable route plan (one coder task), so the
        execution budget, provider limits and circuit breakers apply exactly as
        for the governed tasks. Any failure keeps the governed delivery as is.
        """
        totals = {"_requests": 0, "_cost_usd": 0.0, "_input_tokens": 0, "_output_tokens": 0}
        redis_client = aioredis.from_url(self.redis_url, decode_responses=True, max_connections=4)
        coordinator = ProjectAISharedCoordinator(redis_client, key_prefix=self.redis_key_prefix)
        authority = DurableProjectAIAuthority(self.session_factory, coordinator)

        async def generate(prompt: str, number: int) -> str:
            spec = ProjectAITaskSpec(
                # Unique per plan: a retried execution must never reuse a finished task id.
                task_id=f"web_coder_{number}_{uuid4().hex[:8]}",
                role="coder",
                task="coding",
                prompt=prompt,
                max_tokens=CODEGEN_MAX_TOKENS,
                require_tools=False,
                allow_failover=policy.max_fallbacks > 0,
                max_fallbacks=policy.max_fallbacks,
            )
            async with self.session_factory() as session:
                plan_record = await DurableProjectAIRouteStore(session).create_plan(
                    scope, (spec,), policy
                )
                await session.commit()
                plan_id = plan_record.id
            routes = {row.task_id: row for row in await self._task_routes(plan_id)}
            route = routes.get(spec.task_id)
            if route is None:
                raise ProjectAIIntegrationError("codegen route is missing")
            for candidate_index in range(len(route.candidates)):
                try:
                    permit = await authority.begin_attempt(
                        scope, task_id=spec.task_id, candidate_index=candidate_index
                    )
                except (
                    ProjectAIProviderRateLimited,
                    ProjectAIProviderConcurrencyLimited,
                    ProjectAIProviderCircuitOpen,
                    ProjectAIBudgetExceeded,
                ):
                    continue
                invoker = self.invokers.get((permit.provider_type, permit.model)) or self.default_invoker
                totals["_requests"] += 1
                invocation = ProjectAIInvocation(
                    scope=scope,
                    task_id=spec.task_id,
                    role=spec.role,
                    task=spec.task,
                    provider_id=permit.provider_id,
                    provider=permit.provider_type,
                    model=permit.model,
                    evidence_ref=str(route.candidates[candidate_index].get("evidence_ref") or ""),
                    prompt=spec.prompt,
                    system_prompt=spec.system_prompt,
                    memory=(),
                    max_tokens=spec.max_tokens,
                )
                try:
                    if invoker is None:
                        raise ProjectAIInvocationFailure("provider_adapter_unavailable")
                    response = await invoker(invocation)
                except ProjectAIInvocationFailure as exc:
                    failure = exc
                except Exception:
                    failure = ProjectAIInvocationFailure("provider_transport")
                else:
                    await authority.finish_attempt(
                        permit,
                        success=True,
                        actual_cost_usd=response.cost_usd,
                        latency_ms=response.latency_ms,
                    )
                    totals["_cost_usd"] += response.cost_usd
                    totals["_input_tokens"] += response.input_tokens
                    totals["_output_tokens"] += response.output_tokens
                    return response.text
                await authority.finish_attempt(
                    permit,
                    success=False,
                    actual_cost_usd=failure.cost_usd,
                    latency_ms=failure.latency_ms,
                    error_code=failure.error_code,
                )
                totals["_cost_usd"] += failure.cost_usd
            raise ProjectAIIntegrationError("no approved provider route produced web files")

        async def check(files: Mapping[str, str]) -> dict[str, Any]:
            return await asyncio.to_thread(self.sandbox_checker, dict(files))

        try:
            outcome = await run_codegen_loop(
                generate=generate,
                check=check,
                project_name=project_name,
                objective=objective,
                specification=specification,
                max_rounds=codegen_max_rounds(),
                identity=identity,
            )
        finally:
            closer = getattr(redis_client, "aclose", None) or redis_client.close
            await closer()
        evidence: dict[str, Any] = {"enabled": True, **outcome.evidence(), **totals}
        if outcome.passed:
            try:
                written = await asyncio.to_thread(write_ai_web, output_directory, outcome.files)
            except (CodegenFormatError, OSError):
                evidence["passed"] = False
                evidence["stopped_reason"] = "write_failed"
            else:
                evidence.update(written)
        return evidence

    async def _load_scope(
        self,
        *,
        job_id: str,
        tenant_id: str,
        requested_by_id: str,
        project_id: str | None,
    ) -> ProjectAIScope:
        async with self.session_factory() as session:
            execution = await session.get(ProjectExecution, job_id)
            if execution is None:
                raise ProjectAIIntegrationError("ProjectExecution was not found")
            if (
                execution.organization_id != tenant_id
                or execution.requested_by_id != requested_by_id
                or execution.project_id != project_id
            ):
                raise ProjectAIIntegrationError(
                    "deterministic Project AI runner payload is outside execution scope"
                )
            return ProjectAIScope(
                organization_id=execution.organization_id,
                workspace_id=execution.workspace_id,
                project_id=execution.project_id,
                execution_id=execution.id,
            )

    async def _task_routes(
        self,
        plan_id: str,
    ) -> tuple[ProjectAIRouteTaskRecord, ...]:
        async with self.session_factory() as session:
            rows = list(
                (
                    await session.scalars(
                        select(ProjectAIRouteTaskRecord)
                        .where(ProjectAIRouteTaskRecord.plan_id == plan_id)
                        .order_by(ProjectAIRouteTaskRecord.created_at.asc())
                    )
                ).all()
            )
            plan = await session.get(ProjectAIRoutePlanRecord, plan_id)
            if plan is None:
                raise ProjectAIIntegrationError("durable Project AI route plan disappeared")
            return tuple(rows)
