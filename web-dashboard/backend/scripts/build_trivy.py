"""Pinned local Trivy rebuild with an explicit, offline-tested scanner subset.

Only dependency resolution and the link-time version differ from upstream.
No parser, detector, rule or test assertion is patched. This is not a full
upstream test suite, public-feed certificate or whole-image deployment approval.
"""
from __future__ import annotations

import argparse
import json
import math
import os
import platform
import re
import shutil
import signal
import subprocess
import time
from pathlib import Path
from typing import Any

from build_gitleaks import extract_verified, fetch, run, sha, source_fingerprint

TEST_PACKAGES = (
    "./pkg/detector/ospkg/debian", "./pkg/detector/library", "./pkg/db", "./pkg/report",
    "./pkg/fanal/analyzer/pkg/dpkg", "./pkg/fanal/analyzer/language/nodejs/npm",
    "./pkg/fanal/analyzer/secret",
)
MODULES = {"google.golang.org/grpc", "golang.org/x/crypto", "golang.org/x/net",
           "golang.org/x/mod", "github.com/go-git/go-git/v5", "oras.land/oras-go/v2"}


def read_lock(folder: Path) -> dict[str, Any]:
    path = folder / "lock.json"
    if path.is_symlink() or not path.is_file():
        raise ValueError("Regular lock file required")
    lock = json.loads(path.read_text())
    fields = {"upstream_version", "local_version", "upstream_commit", "source_url", "source_sha256",
              "toolchain_version", "toolchain_url", "toolchain_sha256", "files", "upstream_files",
              "modules", "expected_binary_sha256"}
    if not isinstance(lock, dict) or set(lock) != fields:
        raise ValueError("Complete immutable Trivy lock required")
    if lock["upstream_version"] != "0.74.0" or lock["local_version"] != "0.74.0+aios.2":
        raise ValueError("Explicit local Trivy identity required")
    if not isinstance(lock["upstream_commit"], str) or not re.fullmatch(r"[a-f0-9]{40}", lock["upstream_commit"]):
        raise ValueError("Immutable source commit required")
    if lock["source_url"] != "https://codeload.github.com/aquasecurity/trivy/tar.gz/" + lock["upstream_commit"]:
        raise ValueError("Unexpected Trivy source URL")
    if lock["toolchain_version"] != "go1.26.8" or lock["toolchain_url"] != "https://go.dev/dl/go1.26.8.linux-amd64.tar.gz":
        raise ValueError("Reviewed compiler required")
    for field in ("files", "upstream_files"):
        if not isinstance(lock[field], dict) or set(lock[field]) != {"go.mod", "go.sum"}:
            raise ValueError("Complete module fingerprints required")
    for digest in (lock["source_sha256"], lock["toolchain_sha256"], lock["expected_binary_sha256"],
                   *lock["files"].values(), *lock["upstream_files"].values()):
        if not isinstance(digest, str) or not re.fullmatch(r"[a-f0-9]{64}", digest):
            raise ValueError("SHA256 pins required")
    if not isinstance(lock["modules"], dict) or set(lock["modules"]) != MODULES:
        raise ValueError("Complete reviewed linked-module set required")
    for version in lock["modules"].values():
        if not isinstance(version, str) or not re.fullmatch(r"v\d+\.\d+\.\d+", version):
            raise ValueError("Pinned stable module required")
    if lock["modules"]["google.golang.org/grpc"] != "v1.83.2":
        raise ValueError("Corrected gRPC required")
    for name, digest in lock["files"].items():
        p = folder / name
        if p.is_symlink() or not p.is_file() or sha(p) != digest:
            raise ValueError("Reviewed module file drift")
    require_archive_floor((folder / 'go.mod').read_text())
    return lock


def require_archive_floor(modfile: str) -> None:
    """Reject a rehashed old or redirected extraction dependency before build."""
    entries = re.findall(r'(?m)^\s*github\.com/moby/go-archive\s+(\S+)(?:\s+//[^\n]*)?\s*$', modfile)
    if entries != ['v0.3.0'] or re.search(r'(?m)^\s*replace(?:\s|\()', modfile):
        raise ValueError('Reviewed go-archive v0.3.0 without replacements required')


def prepare_modules(source: Path, folder: Path, lock: dict[str, Any]) -> None:
    # Verify every input first; no partial patch is written on ordinary drift.
    for name, digest in lock["upstream_files"].items():
        p = source / name
        if p.is_symlink() or not p.is_file() or sha(p) != digest:
            raise ValueError("Pristine upstream module files differ")
    for name, digest in lock["files"].items():
        p = folder / name
        if p.is_symlink() or not p.is_file() or sha(p) != digest:
            raise ValueError("Corrected module files differ")
    for name in ("go.mod", "go.sum"):
        shutil.copyfile(folder / name, source / name)


def build_environment(toolchain: Path) -> dict[str, str]:
    return {**os.environ, "PATH": str(toolchain / "bin") + ":" + os.environ.get("PATH", "/usr/bin:/bin"),
            "GOTOOLCHAIN": "local", "GOSUMDB": "sum.golang.org", "GONOSUMDB": "", "GOPRIVATE": "",
            "GONOPROXY": "", "CGO_ENABLED": "0", "GOMAXPROCS": "2", "GOFLAGS": "-mod=readonly", "GOEXPERIMENT": "jsonv2"}


def build_command(go: str, binary: Path, lock: dict[str, Any]) -> list[str]:
    return [go, "build", "-p=2", "-trimpath", "-buildvcs=false", "-ldflags",
            "-s -w -X github.com/aquasecurity/trivy/pkg/version/app.ver=" + lock["local_version"],
            "-o", str(binary), "./cmd/trivy"]



# Go's package-test timeout does not include compilation. The first CI build
# exhausted the generic 600-second *outer* command budget. Keep Go's 120-second
# test limit and complete test selection, but bound cold compilation separately.
COLD_COMMAND_TIMEOUT_SECONDS = 1800
FAILURE_LOG_TAIL_BYTES = 16384


def wait_cold_leader(pid: int, args: list[str], timeout: float) -> None:
    """Observe, but do not reap, this command's leader until group cleanup.

    WNOWAIT retains the leader PID even if it exits between observation and
    signaling, so cleanup cannot target a newly recycled process-group ID.
    This dedicated synchronous builder must be its child's sole reaper.
    """
    deadline = time.monotonic() + timeout
    while True:
        observed = os.waitid(os.P_PID, pid, os.WEXITED | os.WNOWAIT | os.WNOHANG)
        if observed is not None:
            return
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            raise subprocess.TimeoutExpired(args, timeout)
        time.sleep(min(0.05, remaining))


def run_cold_process(args: list[str], cwd: Path, env: dict[str, str], output: Path,
                     timeout: float) -> None:
    """Bound one trusted compiler/test process group, not the host or a cgroup.

    Descendants inheriting the new session are signaled before the direct child
    is reaped, on success, failure, timeout or a caught Python interruption.
    Detached sessions, abrupt supervisor death and kernel-I/O drain are outside
    this local guarantee; the surrounding disposable build remains required.
    """
    if isinstance(timeout, bool) or not math.isfinite(timeout) or timeout <= 0:
        raise ValueError("Positive finite build timeout required")
    if platform.system() != "Linux" or signal.getsignal(signal.SIGCHLD) != signal.SIG_DFL:
        raise RuntimeError("Linux build with default child-reaping policy required")
    with output.open("x") as log:
        process = subprocess.Popen(args, cwd=cwd, env=env, stdin=subprocess.DEVNULL,
                                   stdout=log, stderr=subprocess.STDOUT, start_new_session=True)
        owned = True
        try:
            wait_cold_leader(process.pid, args, timeout)
        except ChildProcessError as error:
            # Another reaper invalidates ownership. Never signal a reusable ID.
            owned = False
            raise RuntimeError("Build leader ownership lost; cleanup unverified") from error
        finally:
            if owned:
                try:
                    os.killpg(process.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
                finally:
                    # Reaping follows the signal, never the other way around.
                    # A failed cleanup cannot silently become build acceptance.
                    process.wait(timeout=10)
        if process.returncode:
            raise RuntimeError("Pinned build step failed; retained log: " + output.name)


def run_cold_build_step(args: list[str], cwd: Path, env: dict[str, str], output: Path) -> None:
    started = time.monotonic()
    status = "FAILED"
    try:
        run_cold_process(args, cwd, env, output, timeout=COLD_COMMAND_TIMEOUT_SECONDS)
        status = "PASSED"
    except subprocess.TimeoutExpired:
        status = "TIMED_OUT"
        raise
    finally:
        record: dict[str, Any] = {
            "status": status, "command": args,
            "outer_timeout_seconds": COLD_COMMAND_TIMEOUT_SECONDS,
            "elapsed_seconds": round(time.monotonic() - started, 3),
            "log_file": output.name,
        }
        # JSON escaping prevents terminal controls in compiler logs being
        # interpreted by the CI viewer. Never print the process environment.
        if status != "PASSED" and output.is_file() and not output.is_symlink():
            with output.open("rb") as log:
                log.seek(0, os.SEEK_END)
                log.seek(max(0, log.tell() - FAILURE_LOG_TAIL_BYTES))
                record["failure_log_tail"] = log.read(FAILURE_LOG_TAIL_BYTES).decode("utf-8", "replace")
        with output.with_name(output.name + ".execution.json").open("x") as receipt:
            json.dump(record, receipt, indent=2, ensure_ascii=True)
            receipt.write("\n")
        print(json.dumps(record, ensure_ascii=True), flush=True)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--lock-dir", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--inputs", type=Path)
    args = parser.parse_args()
    if platform.system() != "Linux" or platform.machine() not in {"x86_64", "amd64"}:
        raise ValueError("Reviewed platform is Linux amd64")
    lock = read_lock(args.lock_dir)
    args.output.mkdir(parents=True, exist_ok=False)
    output = args.output.resolve()
    inputs = args.inputs
    if inputs is None:
        inputs = output / "inputs"
        inputs.mkdir()
        fetch(lock["source_url"], inputs / "source.tar.gz", lock["source_sha256"])
        fetch(lock["toolchain_url"], inputs / "go.tar.gz", lock["toolchain_sha256"])
    go_root = extract_verified(inputs / "go.tar.gz", lock["toolchain_sha256"], output / "toolchain")
    source = extract_verified(inputs / "source.tar.gz", lock["source_sha256"], output / "source")
    before = source_fingerprint(source)
    prepare_modules(source, args.lock_dir, lock)
    env = build_environment(go_root)
    go = str(go_root / "bin/go")
    if subprocess.check_output([go, "version"], env=env, text=True).strip() != "go version go1.26.8 linux/amd64":
        raise ValueError("Compiler identity differs")
    run([go, "mod", "download", "all"], source, env, output / "download.log")
    run([go, "mod", "verify"], source, env, output / "verify.log")
    run_cold_build_step([go, "test", "-p=2", "-count=1", "-timeout=120s", "-json", *TEST_PACKAGES],
                        source, env, output / "upstream-tests.jsonl")
    events = [json.loads(line) for line in (output / "upstream-tests.jsonl").read_text().splitlines() if line.startswith("{")]
    counts = {a: sum(e.get("Action") == a and bool(e.get("Test")) for e in events) for a in ("pass", "fail", "skip")}
    if not counts["pass"] or counts["fail"] or counts["skip"]:
        raise RuntimeError("Selected upstream acceptance incomplete")
    binary = output / "trivy"
    run_cold_build_step(build_command(go, binary, lock), source, env, output / "build.log")
    if source_fingerprint(source) != before or any(sha(source / n) != h for n, h in lock["files"].items()):
        raise RuntimeError("Source or pinned dependency files drifted")
    if sha(binary) != lock["expected_binary_sha256"]:
        raise RuntimeError("Reproducible executable hash differs")
    linked = subprocess.check_output([go, "version", "-m", str(binary)], env=env, text=True)
    for name, version in lock["modules"].items():
        if "\tdep\t" + name + "\t" + version + "\t" not in linked:
            raise RuntimeError("Required linked module missing")
    # docker/docker stays in go.mod only through upstream test helpers
    # (testdocker, testcontainers); its engine code must never be linked in.
    if any(len(f := line.split()) > 1 and f[0] == "dep" and f[1] == "github.com/docker/docker"
           for line in linked.splitlines()):
        raise RuntimeError("Docker engine module linked into executable")
    (output / "binary-modules.txt").write_text(linked)
    shutil.copyfile(source / "LICENSE", output / "TRIVY-LICENSE")
    proof = {"lock": lock, "source_files_unchanged": before, "selected_packages": TEST_PACKAGES,
             "selected_tests": counts, "all_upstream_tests_claimed": False,
             "cold_command_timeout_seconds": COLD_COMMAND_TIMEOUT_SECONDS,
             "go_package_test_timeout_seconds": 120,
             "binary_sha256": sha(binary), "docker_engine_module_linked": False,
             "local_rebuild_not_upstream_binary": True,
             "production_changed": False, "full_image_security_passed": False}
    (output / "trivy-build-provenance.json").write_text(json.dumps(proof, indent=2) + "\n")
    print(json.dumps({k: v for k, v in proof.items() if k not in {"lock", "source_files_unchanged"}}))


if __name__ == "__main__":
    main()
