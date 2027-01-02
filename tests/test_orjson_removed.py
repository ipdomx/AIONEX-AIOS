"""orjson 3.13.0 carries PYSEC-2026-4403..4406 (no fixed release on 2026-12-22).

It was a direct pin but nothing imports it: FastAPI and cattrs list it only as an
optional extra, and the app never uses ORJSONResponse. Keep it out.
"""
from __future__ import annotations

from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def test_unused_orjson_is_not_a_direct_backend_runtime_dependency() -> None:
    requirements = (ROOT / "web-dashboard/backend/requirements-runtime.txt").read_text(encoding="utf-8")
    assert not any(
        line.strip().lower().startswith("orjson")
        for line in requirements.splitlines()
        if line.strip() and not line.lstrip().startswith("#")
    )
    references: list[str] = []
    for base in (ROOT / "web-dashboard/backend/app", ROOT / "src/aios"):
        for path in base.rglob("*.py"):
            text = path.read_text(encoding="utf-8")
            if "import orjson" in text or "from orjson" in text or "ORJSONResponse" in text:
                references.append(str(path.relative_to(ROOT)))
    assert references == []
