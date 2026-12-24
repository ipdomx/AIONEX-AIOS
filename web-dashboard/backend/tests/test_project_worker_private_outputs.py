"""2026-12-24: scheduled backups failed for 35 days (since 2026-11-19).

The backup refuses a private asset tree whose folders are not 0700 / files not 0600
(three_d_asset_backup._metadata_is_allowed). The project worker ran with umask 022, so
every governed build under project-executions/governed-phase36c came out 0755/0644 and
the whole backup, database included, stopped. The worker must start with umask 077.
"""
import os
import stat

import app.services.project_execution_worker as worker


def test_worker_main_sets_private_umask_before_running(monkeypatch, tmp_path):
    seen = {}

    async def fake_run_worker():
        probe_dir = tmp_path / "out" / "nested"
        probe_dir.mkdir(parents=True)
        probe_file = probe_dir / "manifest.json"
        probe_file.write_text("{}")
        seen["dir"] = stat.S_IMODE(probe_dir.stat().st_mode)
        seen["file"] = stat.S_IMODE(probe_file.stat().st_mode)

    monkeypatch.setattr(worker, "run_worker", fake_run_worker)
    monkeypatch.setattr(worker.settings, "PROJECT_EXECUTION_ENABLED", True)
    monkeypatch.setattr(worker.sys, "argv", ["project_execution_worker"])
    previous = os.umask(0o022)
    try:
        assert worker.main() == 0
    finally:
        os.umask(previous)
    assert seen == {"dir": 0o700, "file": 0o600}


def test_academy_course_worker_main_sets_private_umask(monkeypatch, tmp_path):
    # Same backup refusal for the Academy course package tree (failed 2026-11-19..29 and again 12-24).
    import app.services.academy_course_worker as academy

    seen = {}

    async def fake_loop():
        probe_dir = tmp_path / "aionex-org" / "course"
        probe_dir.mkdir(parents=True)
        probe_file = probe_dir / "course-v1.zip"
        probe_file.write_bytes(b"zip")
        seen["dir"] = stat.S_IMODE(probe_dir.stat().st_mode)
        seen["file"] = stat.S_IMODE(probe_file.stat().st_mode)

    monkeypatch.setattr(academy, "loop", fake_loop)
    monkeypatch.setenv("ACADEMY_COURSE_WORKER_ENABLED", "true")
    monkeypatch.setattr(academy.sys if hasattr(academy, "sys") else __import__("sys"), "argv", ["academy_course_worker"])
    previous = os.umask(0o022)
    try:
        assert academy.main() == 0
    finally:
        os.umask(previous)
    assert seen == {"dir": 0o700, "file": 0o600}
