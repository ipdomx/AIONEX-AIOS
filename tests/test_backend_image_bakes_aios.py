"""L-01 (2026-12-24): the backend image must carry its own aios.

Production images only had aios because the rollout script copied it into
/app/aios-src; an image built from the Dockerfile fell back to /workspace/src
(= the October checkout in /opt/AIOS), the same class of failure as the
2026-12-04 `requirements_coverage` outage. Text checks only (no PyYAML in CI root).
"""
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DOCKERFILE = ROOT / "web-dashboard/backend/Dockerfile"
COMPOSE = [ROOT / "web-dashboard/docker-compose.production.yml", ROOT / "web-dashboard/docker-compose.yml"]


def test_runtime_stage_copies_aios_before_ownership_fix():
    text = DOCKERFILE.read_text()
    runtime = text.split(" AS runtime", 1)[1].split("\nFROM ", 1)[0]
    copy = "COPY --from=aios_src aios /app/aios-src/aios"
    assert copy in runtime
    assert runtime.index(copy) < runtime.index("chown -R aionex:aionex /app")


def test_every_backend_build_passes_the_aios_context():
    for path in COMPOSE:
        lines = path.read_text().splitlines()
        hits = [i for i, l in enumerate(lines) if re.match(r"\s+context:\s+\./backend\s*$", l)]
        assert hits, path
        for i in hits:
            block = "\n".join(lines[i - 1:i + 8])
            assert re.search(r"additional_contexts:\s*\n\s+aios_src:\s+\.\./src", block), (path.name, i + 1)


def test_production_pythonpath_prefers_the_baked_aios():
    for line in COMPOSE[0].read_text().splitlines():
        # project-sandbox keeps PYTHONPATH=/app on purpose (isolated, needs no aios).
        if "PYTHONPATH:" in line and "/workspace/src" in line:
            assert line.split("PYTHONPATH:", 1)[1].strip().startswith("/app/aios-src:"), line


def test_plain_docker_builds_pass_the_aios_context():
    for wf in (ROOT / ".github/workflows").glob("*.yml"):
        for line in wf.read_text().splitlines():
            if "docker build" in line and "web-dashboard/backend" in line and "security-tools" not in line:
                assert "--build-context aios_src=src" in line, (wf.name, line.strip())


def test_security_tools_image_bakes_aios_too():
    # security-scan-worker imports aios; its image comes from Dockerfile.security-tools.
    # The rollout script copied aios in; a clean build fell back to /workspace/src (2026-12-24 import check).
    text = (ROOT / "web-dashboard/backend/Dockerfile.security-tools").read_text()
    copy = "COPY --from=aios_src aios /app/aios-src/aios"
    assert copy in text
    assert text.index(copy) < text.index("chown -R aionex:aionex /app")


def test_ci_security_tools_build_passes_the_aios_context():
    text = (ROOT / ".github/workflows/final-validation.yml").read_text()
    block = text.split("file: ./web-dashboard/backend/Dockerfile.security-tools", 1)[1][:600]
    assert "build-contexts: aios_src=./src" in text.split("file: ./web-dashboard/backend/Dockerfile.security-tools", 1)[0][-400:] + block


def test_fr06c4_reconstruction_builds_pass_the_aios_context():
    text = (ROOT / "scripts/security/fr06c4_candidate_runtime.py").read_text()
    body = text.split("def build_one(", 1)[1].split("\ndef ", 1)[0]
    assert "aios_src=" in body and "--build-context" in body
