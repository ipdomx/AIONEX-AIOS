import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
FRONTEND = ROOT / "web-dashboard" / "frontend"


def _package() -> dict:
    return json.loads((FRONTEND / "package.json").read_text(encoding="utf-8"))


def _floor(spec: str) -> str:
    return spec.lstrip("^~=")


def test_postcss_direct_dependency_matches_override() -> None:
    # The override forces every nested postcss onto the reviewed direct pin, so
    # the two must move together (Dependabot bumps both in one group update).
    package = _package()
    pin = package["dependencies"]["postcss"]
    assert pin == package["overrides"]["postcss"]
    assert pin[0].isdigit(), "postcss stays an exact pin"


def test_frontend_runtime_group_resolves_expected_versions() -> None:
    package = _package()
    packages = json.loads((FRONTEND / "package-lock.json").read_text(encoding="utf-8"))["packages"]
    assert packages["node_modules/postcss"]["version"] == package["dependencies"]["postcss"]
    for name in ("posthog-js", "react-hook-form"):
        resolved = tuple(int(x) for x in packages[f"node_modules/{name}"]["version"].split("."))
        floor = tuple(int(x) for x in _floor(package["dependencies"][name]).split("."))
        # The lock satisfies the caret range: same major, at least the floor.
        assert resolved[0] == floor[0] and resolved >= floor
