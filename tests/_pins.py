"""Helpers for dependency contract tests.

Weekly Dependabot updates move exact pins forward, so contracts assert that a
package stays exactly pinned at or above its reviewed floor (same major line)
instead of hard-coding one version.
"""
from __future__ import annotations

import re


def pinned_version(requirements: str, name: str) -> tuple[int, ...]:
    match = re.search(rf"^{re.escape(name)}(?:\[[^\]]*\])?==([0-9][0-9.]*)\s*$", requirements, re.M | re.I)
    assert match is not None, f"{name} must stay exactly pinned"
    return tuple(int(part) for part in match.group(1).split("."))


def assert_pin_at_least(requirements: str, name: str, floor: str) -> None:
    version = pinned_version(requirements, name)
    minimum = tuple(int(part) for part in floor.split("."))
    assert version[0] == minimum[0], f"{name} major upgrades are planned by hand"
    assert version >= minimum, f"{name} {version} is below the reviewed floor {floor}"
