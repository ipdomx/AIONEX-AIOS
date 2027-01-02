"""Installed-version contracts that follow the reviewed requirement pins.

Weekly Dependabot updates move exact pins forward; a contract checks that the
installed package is exactly the pinned one, on the reviewed major line,
instead of hard-coding a version that the next update changes.
"""
from __future__ import annotations

import re
from importlib.metadata import version
from pathlib import Path

_BACKEND = Path(__file__).resolve().parents[1]


def pinned(name: str, requirements: str = "requirements-runtime.txt") -> str:
    text = (_BACKEND / requirements).read_text(encoding="utf-8")
    match = re.search(rf"^{re.escape(name)}(?:\[[^\]]*\])?==([0-9][0-9.]*)\s*$", text, re.M | re.I)
    assert match is not None, f"{name} must stay exactly pinned in {requirements}"
    return match.group(1)


def assert_installed_pin(name: str, major: int, requirements: str = "requirements-runtime.txt") -> None:
    expected = pinned(name, requirements)
    assert int(expected.split(".")[0]) == major, f"{name} major upgrades are planned by hand"
    assert version(name) == expected
