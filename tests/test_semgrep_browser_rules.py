"""Security Lab semgrep ruleset must cover browser JavaScript.

Found 2026-12-23 while scanning the model-written project interfaces: the
Owner ruleset had only Python/PHP/Node server rules, so a page with innerHTML,
eval or document.write scanned as clean. These rules close that gap.
"""
from __future__ import annotations

import json
import shutil
import subprocess
from pathlib import Path

import re

import pytest

ROOT = Path(__file__).resolve().parents[1]
RULESET = ROOT / "web-dashboard/backend/security-rules/semgrep/aionex.yml"
FIXTURES = ROOT / "tests/fixtures/semgrep_browser"
BROWSER_RULES = {
    "aionex.javascript.dom-xss-sink",
    "aionex.javascript.dynamic-code",
    "aionex.javascript.postmessage-wildcard",
    "aionex.javascript.insecure-http-request",
}


def _rules() -> dict[str, dict]:
    """Minimal reader for the flat rule list (the root test env has no PyYAML)."""
    rules: dict[str, dict] = {}
    for block in re.split(r"^  - id: ", RULESET.read_text(encoding="utf-8"), flags=re.MULTILINE)[1:]:
        rule_id = block.splitlines()[0].strip()
        languages = re.search(r"^    languages: \[([^\]]*)\]", block, re.MULTILINE)
        severity = re.search(r"^    severity: (\w+)", block, re.MULTILINE)
        rules[rule_id] = {
            "languages": [x.strip() for x in languages.group(1).split(",")] if languages else [],
            "severity": severity.group(1) if severity else "",
        }
    return rules


def test_ruleset_has_browser_javascript_rules() -> None:
    rules = _rules()
    assert BROWSER_RULES <= set(rules)
    for rule_id in BROWSER_RULES:
        assert set(rules[rule_id]["languages"]) >= {"javascript"}
        assert rules[rule_id]["severity"] in {"ERROR", "WARNING"}
    # the existing server rules stay
    assert {"aionex.python.dynamic-eval", "aionex.javascript.child-process-exec"} <= set(rules)


@pytest.mark.skipif(shutil.which("semgrep") is None, reason="semgrep runs in the security-tools image")
def test_browser_rules_flag_every_unsafe_line_and_nothing_safe(tmp_path: Path) -> None:
    for name in ("vulnerable", "safe"):
        shutil.copyfile(FIXTURES / f"{name}.js.txt", tmp_path / f"{name}.js")
    out = subprocess.run(
        ["semgrep", "scan", "--config", str(RULESET), "--json", "--quiet", "--metrics=off", str(tmp_path)],
        capture_output=True, text=True, check=False, timeout=300,
    )
    results = json.loads(out.stdout)["results"]
    by_file: dict[str, set[tuple[str, int]]] = {}
    for item in results:
        by_file.setdefault(Path(item["path"]).name, set()).add((item["check_id"].split(".")[-1], item["start"]["line"]))
    assert "safe.js" not in by_file, by_file.get("safe.js")
    flagged_lines = {line for _rule, line in by_file.get("vulnerable.js", set())}
    expected = {
        n for n, text in enumerate((FIXTURES / "vulnerable.js.txt").read_text().splitlines(), 1)
        if "// " in text and not text.lstrip().startswith("//")
    }
    assert expected <= flagged_lines, sorted(expected - flagged_lines)
    assert {rule for rule, _ in by_file["vulnerable.js"]} == {r.split(".")[-1] for r in BROWSER_RULES}
