"""Builder plan C1: model-written files are only ever checked inside the sandbox."""

from __future__ import annotations

import shutil
import threading
from pathlib import Path

import pytest

from app.services import project_sandbox as sb

GOOD = {
    "index.html": (
        '<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8">'
        "<title>متجر</title><link rel=\"stylesheet\" href=\"styles.css\"></head>"
        '<body><a href="about.html">من نحن</a><img src="assets/logo.svg" alt="">'
        '<script src="app.js" defer></script></body></html>'
    ),
    "about.html": '<!doctype html><html lang="ar"><head><title>من نحن</title></head><body><a href="./">رجوع</a></body></html>',
    "styles.css": "body{color:#DC2626}",
    "app.js": "document.querySelector('a').addEventListener('click', () => {});\n",
    "assets/logo.svg": '<svg xmlns="http://www.w3.org/2000/svg"></svg>',
    "data.json": '{"items": []}',
}
HAS_NODE = shutil.which("node") is not None


def _check(tmp_path: Path, files: dict[str, str]) -> dict:
    root = tmp_path / "site"
    root.mkdir()
    sb.write_files(root, files)
    return sb.check_static_project(root, browser=False)


def test_clean_static_project_passes(tmp_path: Path) -> None:
    assert sb.validate_files(GOOD) == []
    result = _check(tmp_path, GOOD)
    assert result["passed"] is True, result["findings"]
    assert result["pages"] == 2 and result["files"] == 6


@pytest.mark.parametrize(
    "path",
    ["../escape.html", "/abs.html", "a/b/c/d.html", "Index.HTML", "server.py", "run.sh", ".env", "x\\y.js"],
)
def test_file_allow_list_rejects_paths(path: str) -> None:
    findings = sb.validate_files({"index.html": GOOD["index.html"], path: "x"})
    assert any(f.kind == "path" for f in findings), path


def test_size_count_and_index_limits() -> None:
    assert any(f.kind == "structure" for f in sb.validate_files({"app.js": "1"}))
    big = "x" * (sb.MAX_FILE_BYTES + 1)
    assert any(f.kind == "size" for f in sb.validate_files({"index.html": big}))
    many = {f"p{i}.css": "a{}" for i in range(sb.MAX_FILES + 1)} | {"index.html": "<html></html>"}
    assert any(f.kind == "files" for f in sb.validate_files(many))
    assert sb.validate_files({}) and sb.validate_files({"index.html": "\x00"})


def test_preview_policy_problems_are_reported(tmp_path: Path) -> None:
    files = dict(GOOD)
    files["index.html"] = (
        "<html><head></head><body onload=\"go()\"><script>alert(1)</script>"
        '<script src="https://cdn.example.com/lib.js"></script>'
        '<link rel="stylesheet" href="missing.css">'
        '<script type="application/json">{"ok":true}</script></body></html>'
    )
    result = _check(tmp_path, files)
    kinds = {f["kind"] for f in result["findings"]}
    assert {"csp", "network", "missing", "html"} <= kinds
    assert result["passed"] is False


def test_unsafe_javascript_and_json_are_reported(tmp_path: Path) -> None:
    files = dict(GOOD)
    files["app.js"] = "eval('1');\nconst f = new Function('a','return a');\nsetTimeout('x()', 5);\n"
    files["data.json"] = "{bad json"
    result = _check(tmp_path, files)
    kinds = [f["kind"] for f in result["findings"]]
    assert kinds.count("unsafe") == 3 and "json" in kinds
    assert result["passed"] is False


@pytest.mark.skipif(not HAS_NODE, reason="node is only in the sandbox/project-worker image")
def test_javascript_syntax_error_is_caught_by_node(tmp_path: Path) -> None:
    files = dict(GOOD)
    files["app.js"] = "function broken( {\n"
    result = _check(tmp_path, files)
    assert any(f["kind"] == "syntax" and f["file"] == "app.js" for f in result["findings"])
    assert str(tmp_path) not in str(result)


def test_local_reference_resolution_is_pure_string_work() -> None:
    assert sb._local_target("index.html", "about.html") == "about.html"
    assert sb._local_target("pages/a.html", "../index.html") == "index.html"
    assert sb._local_target("pages/a.html", "./") == "pages/index.html"
    assert sb._local_target("index.html", "/assets/logo.svg") == "assets/logo.svg"
    assert sb._local_target("index.html", "https://x.test/a.js") is None
    assert sb._local_target("index.html", "#top") is None
    assert sb._local_target("index.html", "../../../etc/passwd") == "etc/passwd"


def test_job_queue_round_trip(tmp_path: Path) -> None:
    jobs = tmp_path / "jobs"
    jobs.mkdir()
    result: dict = {}

    def submit() -> None:
        result.update(sb.submit_job(GOOD, jobs_root=jobs, timeout=20, poll=0.05))

    thread = threading.Thread(target=submit)
    thread.start()
    for _ in range(200):
        if list(jobs.glob("*.ready")):
            break
        threading.Event().wait(0.02)
    sb.run_worker(jobs, once=True, browser=False)
    thread.join(timeout=25)
    assert result["passed"] is True, result
    assert list(jobs.iterdir()) == []  # nothing left behind


def test_rejected_files_never_reach_the_queue(tmp_path: Path) -> None:
    jobs = tmp_path / "jobs"
    jobs.mkdir()
    result = sb.submit_job({"index.html": "<html></html>", "../x.js": "1"}, jobs_root=jobs, timeout=1)
    assert result["passed"] is False and result["rejected_before_sandbox"] is True
    assert list(jobs.iterdir()) == []


def test_submit_times_out_cleanly_without_a_sandbox(tmp_path: Path) -> None:
    jobs = tmp_path / "jobs"
    jobs.mkdir()
    result = sb.submit_job(GOOD, jobs_root=jobs, timeout=0.3, poll=0.05)
    assert result["passed"] is False and result["timed_out"] is True


def test_sandbox_service_is_isolated_in_both_compose_files() -> None:
    import yaml

    root = Path(__file__).resolve().parents[3]
    for compose in ("web-dashboard/docker-compose.production.yml", "deploy/production/docker-compose.production.yml"):
        services = yaml.safe_load((root / compose).read_text(encoding="utf-8"))["services"]
        sandbox = services["project-sandbox"]
        assert sandbox["network_mode"] == "none"
        assert sandbox["read_only"] is True and sandbox["cap_drop"] == ["ALL"]
        assert sandbox["user"] == "1000:1000"
        assert "env_file" not in sandbox and "networks" not in sandbox
        assert [v.split(":")[0] for v in sandbox["volumes"]] == ["project_sandbox_jobs"]
        assert not any("SECRET" in key or "KEY" in key or "PASSWORD" in key for key in sandbox["environment"])
        assert "project_sandbox_jobs:/var/lib/aionex/project-sandbox-jobs" in services["project-worker"]["volumes"]


def test_dom_xss_sinks_match_the_security_lab_rules(tmp_path: Path) -> None:
    """Same browser-JS rules as Security Lab's semgrep set (2026-12-23): the
    benchmark's flower shop and clinic built pages with innerHTML templates."""
    unsafe = {
        **GOOD,
        "js/app.js": (
            "const list = document.getElementById('l');\n"
            "list.innerHTML = items.map(i => `<li>${i.name}</li>`).join('');\n"
            "list.insertAdjacentHTML('beforeend', label);\n"
            "window.parent.postMessage({ a: 1 }, '*');\n"
            "fetch('http://api.example.com/x');\n"
        ),
    }
    sb.write_files(tmp_path, unsafe)
    messages = " ".join(f["message"] for f in sb.check_static_project(tmp_path, browser=False)["findings"] if f["kind"] == "javascript")
    for expected in ("innerHTML", "insertAdjacentHTML", "postMessage", "http://"):
        assert expected in messages, expected

    safe_root = tmp_path / "safe"
    safe_root.mkdir()
    safe = {
        **GOOD,
        "js/app.js": (
            "const list = document.getElementById('l');\n"
            "list.innerHTML = '';\n"
            "list.innerHTML = \"<b>static</b>\";\n"
            "const li = document.createElement('li'); li.textContent = name; list.append(li);\n"
            "window.parent.postMessage({ a: 1 }, 'https://app.example.com');\n"
            "fetch('/api/x');\n"
        ),
    }
    sb.write_files(safe_root, safe)
    assert [f for f in sb.check_static_project(safe_root, browser=False)["findings"] if f["kind"] == "javascript"] == []
