"""Public, signed preview files of a completed project (see services.project_preview)."""
from __future__ import annotations

from fastapi import APIRouter, Depends, HTTPException
from fastapi.responses import Response
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.config import settings
from app.db.base import get_db
from app.db.models import ProjectExecution
from app.services.project_preview import (
    PREVIEW_CSP,
    PreviewTokenInvalid,
    preview_file,
    preview_source_root,
    verify_preview_token,
)

router = APIRouter(prefix="/project-previews", tags=["Project Previews"])

_UNAVAILABLE = "Project preview is unavailable"


@router.get("/{token}/{filename}")
async def project_preview_file(
    token: str,
    filename: str,
    session: AsyncSession = Depends(get_db),
) -> Response:
    try:
        grant = verify_preview_token(token, secret=settings.SECRET_KEY)
    except PreviewTokenInvalid as exc:
        raise HTTPException(status_code=404, detail=_UNAVAILABLE) from exc
    record = await session.scalar(
        select(ProjectExecution).where(
            ProjectExecution.id == grant.execution_id,
            ProjectExecution.status == "completed",
        )
    )
    source = preview_source_root(record.evidence_path if record is not None else None)
    found = preview_file(source, filename) if source is not None else None
    if found is None:
        raise HTTPException(status_code=404, detail=_UNAVAILABLE)
    body, content_type = found
    return Response(
        content=body,
        media_type=content_type,
        headers={
            "Content-Security-Policy": PREVIEW_CSP,
            "Cache-Control": "private, no-store",
            "X-Content-Type-Options": "nosniff",
            "Referrer-Policy": "no-referrer",
            # The sandboxed page has an opaque ("null") origin, so its own
            # styles, script and logo are cross-origin loads: "same-origin"
            # would block them. Access is bound to the signed link instead.
            "Cross-Origin-Resource-Policy": "cross-origin",
            "X-Robots-Tag": "noindex, nofollow",
        },
    )
