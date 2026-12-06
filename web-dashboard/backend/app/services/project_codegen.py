"""Builder C1 part 2: the model writes the web interface, the sandbox checks it.

The governed compiler still produces the reviewed, template-based delivery
(``delivery-package/source``). When the Owner turns this on
(``PROJECT_CODEGEN_ENABLED``), the coder model is additionally asked to write
the static web interface itself. Every round is checked in the isolated
``project-sandbox`` service (no network, no secrets): file policy, HTML policy,
``node --check`` and a headless Chromium load. Blocking findings are returned to
the model, which gets up to ``PROJECT_CODEGEN_MAX_ROUNDS`` attempts. Only a
round that passes is written, to ``delivery-package/ai-web``, beside the
governed source. Model output is never executed on the AIOS server.
"""
from __future__ import annotations

import hashlib
import json
import os
import re
from collections.abc import Awaitable, Callable, Mapping
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

CODEGEN_PREFIX = "AIONEX_WEB_CODEGEN_V1:"
CODEGEN_MAX_TOKENS = 6144
CODEGEN_MAX_FILES = 12
AI_WEB_DIR = "delivery-package/ai-web"
_FLAT_NAME = re.compile(r"^[a-z0-9][a-z0-9_-]{0,40}\.(?:html|css|js|svg|json|webmanifest)$")
_MAX_FEEDBACK_FINDINGS = 25
_MAX_PREVIOUS_CHARS = 40_000


class CodegenFormatError(ValueError):
    """The model answer is not a usable set of files."""


def codegen_enabled() -> bool:
    return os.environ.get("PROJECT_CODEGEN_ENABLED", "").strip().lower() in {"1", "true", "yes", "on"}


def codegen_max_rounds() -> int:
    try:
        value = int(os.environ.get("PROJECT_CODEGEN_MAX_ROUNDS", "3"))
    except ValueError:
        value = 3
    return max(1, min(5, value))


def codegen_schema() -> dict[str, Any]:
    return {
        "type": "object",
        "additionalProperties": False,
        "required": ["files"],
        "properties": {
            "files": {
                "type": "array",
                "minItems": 1,
                "maxItems": CODEGEN_MAX_FILES,
                "items": {
                    "type": "object",
                    "additionalProperties": False,
                    "required": ["path", "content"],
                    "properties": {
                        "path": {"type": "string"},
                        "content": {"type": "string"},
                    },
                },
            }
        },
    }


RULES = (
    "Rules: a static website only (HTML, CSS, JavaScript, SVG). "
    "All files in one flat folder with lowercase names, e.g. index.html, styles.css, app.js, logo.svg; "
    "index.html is required. "
    "Every page: <html lang=...> (and dir=\"rtl\" for Arabic), a <title>, styles only in .css files "
    "linked with <link rel=\"stylesheet\">, scripts only in .js files loaded with <script src>. "
    "No inline <script>, no <style> blocks, no style= attributes, no onclick= or other on* attributes "
    "(use addEventListener). "
    "No external resources at all: no CDN, web fonts, remote images, analytics or API calls; draw icons and "
    "the logo as inline-file SVG. "
    "No eval, new Function, document.write or string timers. "
    "Every local link must point to a file you return. "
    "Use the exact brand name, language and colours of the specification. "
    "Answer with one JSON object {\"files\": [{\"path\": ..., \"content\": ...}]} and nothing else."
)


def build_prompt(
    *,
    project_name: str,
    objective: str,
    specification: str,
    previous: Mapping[str, str] | None = None,
    findings: list[dict[str, Any]] | None = None,
) -> str:
    parts = [
        CODEGEN_PREFIX,
        f"Write the complete web interface for the project {str(project_name).strip()[:240]}.",
        f"Objective: {str(objective).strip()[:4000]}",
        f"Reviewed product specification (JSON): {str(specification).strip()[:6000]}",
        RULES,
    ]
    if previous or findings:
        parts.append(
            "Your previous answer failed the automatic checks. Fix every problem below and return the "
            "COMPLETE corrected set of files (all files, not only the changed ones)."
        )
        parts.append("Problems: " + json.dumps(_feedback(findings or []), ensure_ascii=False))
    if previous:
        budget = _MAX_PREVIOUS_CHARS
        shown: dict[str, str] = {}
        for name in sorted(previous):
            content = previous[name][: max(0, budget)]
            budget -= len(content)
            shown[name] = content
        parts.append("Previous files: " + json.dumps(shown, ensure_ascii=False))
    return "\n".join(parts)


def _feedback(findings: list[dict[str, Any]]) -> list[dict[str, str]]:
    blocking = [item for item in findings if str(item.get("kind")) != "environment"]
    return [
        {
            "file": str(item.get("file", "-"))[:80],
            "kind": str(item.get("kind", "-"))[:20],
            "message": str(item.get("message", ""))[:300],
        }
        for item in blocking[:_MAX_FEEDBACK_FINDINGS]
    ]


def parse_files(text: str) -> dict[str, str]:
    """Strictly parse the model answer into ``{name: content}``."""
    raw = str(text or "").strip()
    fenced = re.fullmatch(r"```(?:json)?\s*(.*?)\s*```", raw, flags=re.DOTALL)
    if fenced:
        raw = fenced.group(1)
    try:
        payload = json.loads(raw)
    except ValueError as exc:
        raise CodegenFormatError("answer is not valid JSON") from exc
    items = payload.get("files") if isinstance(payload, dict) else None
    if not isinstance(items, list) or not 1 <= len(items) <= CODEGEN_MAX_FILES:
        raise CodegenFormatError("answer must contain 1 to 12 files")
    files: dict[str, str] = {}
    for item in items:
        if not isinstance(item, dict):
            raise CodegenFormatError("every file must be an object with path and content")
        name = str(item.get("path") or "").strip().removeprefix("./")
        content = item.get("content")
        if not _FLAT_NAME.fullmatch(name):
            raise CodegenFormatError(f"file name is not allowed: {name[:60]}")
        if not isinstance(content, str) or not content.strip():
            raise CodegenFormatError(f"file is empty: {name}")
        if name in files:
            raise CodegenFormatError(f"file is repeated: {name}")
        files[name] = content
    if "index.html" not in files:
        raise CodegenFormatError("index.html is required")
    return files


@dataclass
class CodegenOutcome:
    passed: bool
    files: dict[str, str] = field(default_factory=dict, repr=False)
    rounds: list[dict[str, Any]] = field(default_factory=list)
    final_findings: list[dict[str, str]] = field(default_factory=list)
    stopped_reason: str | None = None

    def evidence(self) -> dict[str, Any]:
        return {
            "passed": self.passed,
            "rounds": list(self.rounds),
            "final_findings": list(self.final_findings),
            "stopped_reason": self.stopped_reason,
        }


Generate = Callable[[str, int], Awaitable[str]]
Check = Callable[[Mapping[str, str]], Awaitable[dict[str, Any]]]


async def run_codegen_loop(
    *,
    generate: Generate,
    check: Check,
    project_name: str,
    objective: str,
    specification: str,
    max_rounds: int,
) -> CodegenOutcome:
    """Write → sandbox check → fix, until the files pass or the rounds run out.

    ``generate(prompt, round_number)`` returns the model text and may raise to stop
    the loop (no provider route left, budget exhausted). ``check(files)``
    returns the sandbox verdict.
    """
    outcome = CodegenOutcome(passed=False)
    previous: dict[str, str] | None = None
    findings: list[dict[str, Any]] = []
    for number in range(1, max(1, min(5, max_rounds)) + 1):
        prompt = build_prompt(
            project_name=project_name,
            objective=objective,
            specification=specification,
            previous=previous,
            findings=findings,
        )
        try:
            text = await generate(prompt, number)
        except Exception as exc:  # provider route exhausted: keep the governed delivery
            outcome.rounds.append({"round": number, "result": "provider_failed", "error": type(exc).__name__})
            outcome.stopped_reason = "provider_failed"
            break
        try:
            files = parse_files(text)
        except CodegenFormatError as exc:
            findings = [{"file": "-", "kind": "format", "message": str(exc)}]
            outcome.rounds.append({"round": number, "result": "format_error", "findings": 1})
            outcome.final_findings = _feedback(findings)
            continue
        verdict = await check(files)
        findings = list(verdict.get("findings") or [])
        blocking = _feedback(findings)
        outcome.rounds.append(
            {
                "round": number,
                "result": "passed" if verdict.get("passed") is True else "failed",
                "files": len(files),
                "findings": len(blocking),
                "browser_checked": verdict.get("browser_checked") is True,
            }
        )
        outcome.final_findings = blocking
        if verdict.get("passed") is True:
            outcome.passed = True
            outcome.files = files
            outcome.stopped_reason = "passed"
            return outcome
        if verdict.get("timed_out") is True:
            outcome.stopped_reason = "sandbox_unavailable"
            return outcome
        previous = files
    if outcome.stopped_reason is None:
        outcome.stopped_reason = "rounds_exhausted"
    return outcome


def write_ai_web(output_directory: Path, files: Mapping[str, str]) -> dict[str, Any]:
    """Write passed files beside the governed source; return path and digests."""
    package = Path(output_directory) / "delivery-package"
    if not package.is_dir() or package.is_symlink():
        raise CodegenFormatError("governed delivery package is missing")
    target = package / "ai-web"
    if target.exists():
        raise CodegenFormatError("ai-web already exists for this delivery")
    target.mkdir(mode=0o700)
    hashes: dict[str, str] = {}
    for name in sorted(files):
        if not _FLAT_NAME.fullmatch(name):
            raise CodegenFormatError(f"file name is not allowed: {name[:60]}")
        data = files[name].encode("utf-8")
        path = target / name
        path.write_bytes(data)
        os.chmod(path, 0o600)
        hashes[name] = hashlib.sha256(data).hexdigest()
    aggregate = hashlib.sha256(
        json.dumps(hashes, sort_keys=True, separators=(",", ":")).encode("ascii")
    ).hexdigest()
    return {"path": AI_WEB_DIR, "files": hashes, "aggregate_sha256": aggregate}
