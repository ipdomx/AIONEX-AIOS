"""Short-lived, signed previews of a completed project's generated interface.

The preview is served from the API host, but every response carries a CSP
``sandbox`` directive without ``allow-same-origin``: the generated page runs in
an opaque origin, so its scripts can read no cookie, storage or response of the
platform, and ``connect-src 'none'`` stops it calling anything. It shows the
design (layout, colours, language, logo); data features of the generated
server are not connected in a preview.

A link is bound to one execution and expires after 30 minutes. Only regular
files of the delivered ``source`` folder with a reviewed extension are served.
"""
from __future__ import annotations

import base64
import hashlib
import hmac
import json
import re
import time
from dataclasses import dataclass
from pathlib import Path

PREVIEW_DOMAIN = "aionex.project-preview.v1"
PREVIEW_TTL_SECONDS = 1800
MAX_PREVIEW_FILE_BYTES = 2 * 1024 * 1024
_EXECUTION_ID = re.compile(r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$")
_FILE_NAME = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,80}$")
CONTENT_TYPES = {
    ".html": "text/html; charset=utf-8",
    ".css": "text/css; charset=utf-8",
    ".js": "text/javascript; charset=utf-8",
    ".svg": "image/svg+xml",
    ".json": "application/json",
    ".webmanifest": "application/manifest+json",
    ".png": "image/png",
}
# The generated page runs sandboxed in an opaque origin, offline.
PREVIEW_CSP = (
    "sandbox allow-scripts allow-forms; default-src 'none'; script-src 'self'; "
    "style-src 'self'; img-src 'self' data:; media-src 'self' blob:; font-src 'self'; "
    "manifest-src 'self'; connect-src 'none'; form-action 'none'; base-uri 'none'; "
    "frame-ancestors 'none'"
)


class PreviewTokenInvalid(Exception):
    """The preview link is unknown, altered or expired."""


@dataclass(frozen=True)
class PreviewGrant:
    execution_id: str
    expires_at: int


def _b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).decode("ascii").rstrip("=")


def _b64url_decode(text: str) -> bytes:
    return base64.urlsafe_b64decode(text + "=" * (-len(text) % 4))


def _signature(secret: str, encoded: str) -> str:
    return hmac.new(
        secret.encode("utf-8"), f"{PREVIEW_DOMAIN}|{encoded}".encode("ascii"), hashlib.sha256
    ).hexdigest()


def issue_preview_token(execution_id: str, *, secret: str, now_epoch: int | None = None) -> tuple[str, int]:
    if len(secret or "") < 32:
        raise ValueError("preview signing secret is too short")
    if not _EXECUTION_ID.fullmatch(execution_id or ""):
        raise ValueError("execution id is invalid")
    expires = (int(time.time()) if now_epoch is None else int(now_epoch)) + PREVIEW_TTL_SECONDS
    payload = json.dumps({"v": 1, "e": execution_id, "x": expires}, separators=(",", ":"), sort_keys=True)
    encoded = _b64url(payload.encode("ascii"))
    return f"{encoded}.{_signature(secret, encoded)}", expires


def verify_preview_token(token: str, *, secret: str, now_epoch: int | None = None) -> PreviewGrant:
    text = str(token or "")
    if len(secret or "") < 32 or len(text) > 400 or text.count(".") != 1:
        raise PreviewTokenInvalid()
    encoded, supplied = text.split(".", 1)
    if len(supplied) != 64 or not hmac.compare_digest(_signature(secret, encoded), supplied):
        raise PreviewTokenInvalid()
    try:
        payload = json.loads(_b64url_decode(encoded))
        execution_id = str(payload["e"])
        expires = int(payload["x"])
    except (ValueError, KeyError, TypeError) as exc:
        raise PreviewTokenInvalid() from exc
    now = int(time.time()) if now_epoch is None else int(now_epoch)
    if payload.get("v") != 1 or not _EXECUTION_ID.fullmatch(execution_id):
        raise PreviewTokenInvalid()
    if expires < now or expires > now + PREVIEW_TTL_SECONDS:
        raise PreviewTokenInvalid()
    return PreviewGrant(execution_id=execution_id, expires_at=expires)


def preview_source_root(evidence_path: str | None) -> Path | None:
    """The delivered interface folder of a completed execution, or None.

    A model-written interface that passed the isolated sandbox (Builder C1,
    ``delivery-package/ai-web``) is preferred; otherwise the governed source.
    """
    if not evidence_path:
        return None
    try:
        evidence = Path(evidence_path).resolve(strict=True)
    except (OSError, RuntimeError):
        return None
    for folder in ("ai-web", "source"):
        candidate = evidence / "delivery-package" / folder
        try:
            if candidate.is_symlink():
                continue
            source = candidate.resolve(strict=True)
        except (OSError, RuntimeError):
            continue
        if evidence not in source.parents or not source.is_dir():
            continue
        if folder == "ai-web" and not (source / "index.html").is_file():
            continue
        return source
    return None


def preview_file(source: Path, name: str) -> tuple[bytes, str] | None:
    """One reviewed file directly inside the source folder (no folders, links or other types)."""
    if not _FILE_NAME.fullmatch(name or "") or ".." in name:
        return None
    suffix = Path(name).suffix.lower()
    content_type = CONTENT_TYPES.get(suffix)
    if content_type is None:
        return None
    # The path is never built from the requested name: the name only selects
    # one of the entries the folder already lists.
    try:
        candidate = next((entry for entry in source.iterdir() if entry.name == name), None)
        if candidate is None or candidate.is_symlink() or not candidate.is_file():
            return None
        resolved = candidate.resolve(strict=True)
        if resolved.parent != source or resolved.stat().st_size > MAX_PREVIEW_FILE_BYTES:
            return None
        return resolved.read_bytes(), content_type
    except OSError:
        return None
