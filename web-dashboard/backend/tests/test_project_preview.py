"""Signed, sandboxed previews of a completed project's generated interface."""

from __future__ import annotations

from pathlib import Path
from uuid import uuid4

import pytest
from fastapi import FastAPI
from httpx import ASGITransport, AsyncClient

from app.api.v1.router import api_router
from app.core.auth import current_user
from app.core.config import settings
from app.db.base import SessionLocal
from app.db.models import ProjectExecution
from app.services.project_preview import (
    PREVIEW_TTL_SECONDS,
    PreviewTokenInvalid,
    issue_preview_token,
    preview_file,
    preview_source_root,
    verify_preview_token,
)
from tests.test_project_execution_runtime import _actor, _cleanup, _create_project_tenant

SECRET = "x" * 40
ROOT = Path(__file__).resolve().parents[3]


def test_preview_token_is_bound_signed_and_short_lived() -> None:
    execution_id = str(uuid4())
    token, expires = issue_preview_token(execution_id, secret=SECRET, now_epoch=1000)
    assert expires == 1000 + PREVIEW_TTL_SECONDS
    grant = verify_preview_token(token, secret=SECRET, now_epoch=1001)
    assert grant.execution_id == execution_id

    with pytest.raises(PreviewTokenInvalid):
        verify_preview_token(token, secret=SECRET, now_epoch=expires + 1)
    with pytest.raises(PreviewTokenInvalid):
        verify_preview_token(token, secret="y" * 40, now_epoch=1001)
    encoded, signature = token.split(".")
    with pytest.raises(PreviewTokenInvalid):
        verify_preview_token(f"{encoded}A.{signature}", secret=SECRET, now_epoch=1001)
    with pytest.raises(PreviewTokenInvalid):
        verify_preview_token("not-a-token", secret=SECRET)
    with pytest.raises(ValueError):
        issue_preview_token("../etc", secret=SECRET)
    with pytest.raises(ValueError):
        issue_preview_token(execution_id, secret="short")


def test_preview_serves_only_reviewed_files_inside_the_source_folder(tmp_path: Path) -> None:
    evidence = tmp_path / "cycle"
    source = evidence / "delivery-package" / "source"
    (source / "nested").mkdir(parents=True)
    (source / "index.html").write_text("<!doctype html><title>x</title>", encoding="utf-8")
    (source / "server.py").write_text("SECRET = 1", encoding="utf-8")
    (source / "nested" / "app.js").write_text("1", encoding="utf-8")
    (tmp_path / "outside.css").write_text("body{}", encoding="utf-8")
    (source / "link.css").symlink_to(tmp_path / "outside.css")
    (source / "big.js").write_bytes(b"0" * (2 * 1024 * 1024 + 1))

    root = preview_source_root(str(evidence))
    assert root == source.resolve()
    assert preview_source_root(None) is None
    assert preview_source_root(str(tmp_path / "missing")) is None

    body, content_type = preview_file(root, "index.html")
    assert body.startswith(b"<!doctype html>")
    assert content_type == "text/html; charset=utf-8"
    for name in ("server.py", "README.md", "nested/app.js", "../outside.css", "link.css", "big.js", ".env"):
        assert preview_file(root, name) is None, name


@pytest.mark.asyncio
async def test_preview_link_is_tenant_scoped_and_served_sandboxed(tmp_path: Path) -> None:
    suffix = uuid4().hex[:12]
    organization, user, _, project = await _create_project_tenant(suffix)
    evidence = tmp_path / "cycle"
    source = evidence / "delivery-package" / "source"
    source.mkdir(parents=True)
    (source / "index.html").write_text(
        '<!doctype html><html lang="ar" dir="rtl"><link rel="stylesheet" href="styles.css">'
        '<script src="app.js" defer></script></html>',
        encoding="utf-8",
    )
    (source / "styles.css").write_text("body{color:#DC2626}", encoding="utf-8")
    (source / "server.py").write_text("SECRET = 1", encoding="utf-8")
    execution_id = str(uuid4())
    async with SessionLocal() as session:
        session.add(
            ProjectExecution(
                id=execution_id,
                organization_id=organization.id,
                workspace_id=project.workspace_id,
                project_id=project.id,
                requested_by_id=user.id,
                mode="full",
                provider="ollama",
                status="completed",
                stage="rework_required",
                progress=100,
                objective=project.description or project.name,
                external_processing_confirmed=True,
                budget_cap_usd=0.0,
                approved=False,
                readiness_score=0.8,
                result_summary={},
                evidence_path=str(evidence),
                attempts=1,
                max_attempts=1,
            )
        )
        await session.commit()

    actor_holder = {"actor": _actor(user.id, organization.id, organization.name)}
    app = FastAPI()
    app.include_router(api_router, prefix="/api/v1")
    app.dependency_overrides[current_user] = lambda: actor_holder["actor"]
    base = f"/api/v1/projects/{project.id}/executions/{execution_id}/preview"
    try:
        async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
            issued = await client.post(base)
            assert issued.status_code == 200, issued.text
            path = issued.json()["path"]
            assert path.startswith("/project-previews/") and path.endswith("/index.html")
            assert issued.json()["expires_at"]

            page = await client.get(f"/api/v1{path}")
            assert page.status_code == 200, page.text
            assert page.text.startswith("<!doctype html>")
            csp = page.headers["content-security-policy"]
            assert csp.startswith("sandbox allow-scripts allow-forms;")
            assert "allow-same-origin" not in csp
            assert "connect-src 'none'" in csp
            assert page.headers["cache-control"] == "private, no-store"
            assert page.headers["x-content-type-options"] == "nosniff"

            folder = path.rsplit("/", 1)[0]
            styles = await client.get(f"/api/v1{folder}/styles.css")
            assert styles.status_code == 200
            assert styles.headers["content-type"].startswith("text/css")
            assert (await client.get(f"/api/v1{folder}/server.py")).status_code == 404
            token = folder.rsplit("/", 1)[1]
            tampered = token[:-1] + ("0" if token[-1] != "0" else "1")
            assert (await client.get(f"/api/v1/project-previews/{tampered}/index.html")).status_code == 404

            actor_holder["actor"] = _actor("other-user", f"other-org-{suffix}", "Other Tenant")
            assert (await client.post(base)).status_code == 404

            actor_holder["actor"] = _actor(user.id, organization.id, organization.name)
            async with SessionLocal() as session:
                row = await session.get(ProjectExecution, execution_id)
                row.status = "running"
                await session.commit()
            assert (await client.post(base)).status_code == 404
            assert (await client.get(f"/api/v1{path}")).status_code == 404
    finally:
        await _cleanup(organization.id)


def test_gateway_serves_previews_get_only_without_credentials() -> None:
    nginx = (ROOT / "web-dashboard" / "docker" / "nginx.conf").read_text(encoding="utf-8")
    start = nginx.index('location ~ "^/api/v1/project-previews/')
    block = nginx[start : nginx.index("}\n", nginx.index("proxy_hide_header Server;", start))]
    assert "limit_except GET { deny all; }" in block
    assert 'proxy_set_header Cookie "";' in block
    assert 'proxy_set_header Authorization "";' in block
    assert "proxy_set_header X-AIOS-Auth-Channel public;" in block
    assert "limit_req zone=api_per_ip" in block
    assert settings.SECRET_KEY
