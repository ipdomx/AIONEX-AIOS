"""Isolated checks for model-written web project files (builder plan C1).

Model-written source is untrusted. It is never imported or executed by the API,
the project worker or any other AIOS service. The project worker only *submits*
a job (plain files) to a shared jobs volume; a separate ``project-sandbox``
container with no network, no secrets, a read-only root filesystem and tight
CPU/memory/process limits picks the job up, checks the files and writes back a
JSON result. The only thing that crosses back is that result.

Scope of C1: static web projects (HTML, CSS, JavaScript, JSON, SVG, manifest).

Checks:
* file allow-list (paths, extensions, sizes, count);
* every HTML page parses, declares a language, references only files that
  exist, uses no inline scripts/handlers (the preview CSP blocks them) and no
  remote scripts/styles (the preview has no network);
* every JavaScript file passes ``node --check`` and avoids eval-style sinks;
* JSON files parse;
* in the sandbox worker, Chromium loads each page from a loopback server and
  any uncaught exception or SEVERE console message is reported.

Usage inside the sandbox container::

    python -m app.services.project_sandbox --worker
    python -m app.services.project_sandbox --healthcheck
"""

from __future__ import annotations

import argparse
import contextlib
import http.server
import json
import os
import re
import resource
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time
import uuid
from dataclasses import dataclass
from html.parser import HTMLParser
from pathlib import Path
from typing import Any, Iterable, Mapping
from urllib.parse import urlsplit

SANDBOX_PROTOCOL = "aionex.project-sandbox.v1"
DEFAULT_JOBS_ROOT = Path(os.environ.get("PROJECT_SANDBOX_JOBS_ROOT", "/var/lib/aionex/project-sandbox-jobs"))

MAX_FILES = 40
MAX_FILE_BYTES = 256 * 1024
MAX_TOTAL_BYTES = 2 * 1024 * 1024
MAX_PAGES_IN_BROWSER = 6
ALLOWED_SUFFIXES = {".html", ".css", ".js", ".json", ".svg", ".webmanifest", ".txt", ".md"}
_PATH_PART = r"[a-z0-9][a-z0-9._-]{0,60}"
PATH_PATTERN = re.compile(rf"^{_PATH_PART}(?:/{_PATH_PART}){{0,2}}$")
DANGEROUS_JS = (
    (re.compile(r"\beval\s*\("), "eval() is not allowed"),
    (re.compile(r"\bnew\s+Function\s*\("), "new Function() is not allowed"),
    (re.compile(r"\bdocument\.write\s*\("), "document.write() is not allowed"),
    (re.compile(r"\bset(?:Timeout|Interval)\s*\(\s*['\"`]"), "string timers are not allowed"),
    # Same browser rules as the Security Lab semgrep set (aionex.javascript.*).
    (re.compile(r"\.(?:innerHTML|outerHTML)\s*=(?!=)(?!\s*(?:'[^'\n]*'|\"[^\"\n]*\")\s*(?:;|$))", re.MULTILINE),
     "innerHTML/outerHTML with non-constant HTML allows DOM XSS; build elements and set textContent"),
    (re.compile(r"\.insertAdjacentHTML\s*\("), "insertAdjacentHTML allows DOM XSS; build elements and set textContent"),
    (re.compile(r"\.postMessage\s*\([^;]*,\s*['\"]\*['\"]"), "postMessage to \"*\" leaks data; name the exact origin"),
    (re.compile(r"\b(?:fetch|open)\s*\([^)]*['\"]http://"), "plain http:// requests are not allowed; use https or a relative path"),
)
JSON_SCRIPT_TYPES = {"application/json", "application/ld+json", "importmap"}


@dataclass(frozen=True)
class Finding:
    file: str
    kind: str
    message: str

    def as_dict(self) -> dict[str, str]:
        return {"file": self.file, "kind": self.kind, "message": self.message[:400]}


# --------------------------------------------------------------------------- files


def validate_files(files: Mapping[str, str]) -> list[Finding]:
    """Reject anything outside the C1 allow-list before it is ever written."""
    findings: list[Finding] = []
    if not isinstance(files, Mapping) or not files:
        return [Finding("-", "files", "no files were produced")]
    if len(files) > MAX_FILES:
        findings.append(Finding("-", "files", f"too many files ({len(files)} > {MAX_FILES})"))
    total = 0
    for path, content in files.items():
        if not isinstance(path, str) or not PATH_PATTERN.fullmatch(path) or ".." in path:
            findings.append(Finding(str(path)[:80], "path", "file path is not allowed"))
            continue
        if Path(path).suffix.lower() not in ALLOWED_SUFFIXES:
            findings.append(Finding(path, "path", "file type is not allowed"))
            continue
        if not isinstance(content, str):
            findings.append(Finding(path, "content", "file content must be text"))
            continue
        size = len(content.encode("utf-8"))
        total += size
        if size > MAX_FILE_BYTES:
            findings.append(Finding(path, "size", f"file is larger than {MAX_FILE_BYTES} bytes"))
        if "\x00" in content:
            findings.append(Finding(path, "content", "file contains NUL bytes"))
    if total > MAX_TOTAL_BYTES:
        findings.append(Finding("-", "size", f"project is larger than {MAX_TOTAL_BYTES} bytes"))
    if "index.html" not in files:
        findings.append(Finding("index.html", "structure", "index.html is required"))
    return findings


def write_files(root: Path, files: Mapping[str, str]) -> None:
    for path, content in files.items():
        target = root / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(content, encoding="utf-8")


# ---------------------------------------------------------------------------- HTML


class _PageParser(HTMLParser):
    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self.lang = ""
        self.has_title = False
        self.refs: list[tuple[str, str]] = []  # (tag/attr, url)
        self.inline_scripts = 0
        self.inline_handlers: set[str] = set()
        self.inline_styles = 0
        self._in_script_inline = False

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        values = {name.lower(): (value or "") for name, value in attrs}
        if tag == "html":
            self.lang = values.get("lang", "").strip()
        if tag == "title":
            self.has_title = True
        for name in values:
            if name.startswith("on"):
                self.inline_handlers.add(name)
        if tag == "style" or "style" in values:
            self.inline_styles += 1
        if tag == "script":
            if values.get("src"):
                self.refs.append(("script", values["src"]))
            elif values.get("type", "").strip().lower() not in JSON_SCRIPT_TYPES:
                self.inline_scripts += 1
        elif tag == "link" and values.get("href"):
            rel = values.get("rel", "").lower()
            if any(item in rel for item in ("stylesheet", "icon", "manifest", "preload", "modulepreload")):
                self.refs.append(("link", values["href"]))
        elif tag in {"img", "source", "audio", "video", "iframe", "embed"} and values.get("src"):
            self.refs.append((tag, values["src"]))
        elif tag == "a" and values.get("href"):
            self.refs.append(("a", values["href"]))


def _local_target(page: str, url: str) -> str | None:
    """Return the project-relative file a local reference points to, else None."""
    url = url.strip()
    if not url or url.startswith(("#", "mailto:", "tel:", "data:", "javascript:")):
        return None
    parts = urlsplit(url)
    if parts.scheme or parts.netloc:
        return None
    path = parts.path
    if not path:
        return None
    # Pure string normalisation: never touch the real filesystem here.
    joined = path if path.startswith("/") else "/" + str(Path(page).parent / path)
    rel = os.path.normpath(joined).lstrip("/")
    if path.endswith("/") or rel in {"", "."}:
        rel = os.path.normpath("/" + rel + "/index.html").lstrip("/")
    return rel


def check_html(root: Path, page: str, text: str, existing: set[str]) -> list[Finding]:
    findings: list[Finding] = []
    parser = _PageParser()
    try:
        parser.feed(text)
        parser.close()
    except Exception as exc:  # HTMLParser is lenient; this is defensive
        return [Finding(page, "html", f"page could not be parsed: {exc}")]
    if not parser.lang:
        findings.append(Finding(page, "html", "<html> must declare a lang attribute"))
    if not parser.has_title:
        findings.append(Finding(page, "html", "page has no <title>"))
    if parser.inline_scripts:
        findings.append(Finding(page, "csp", "inline <script> is blocked by the preview policy; move code to a .js file"))
    if parser.inline_handlers:
        names = ", ".join(sorted(parser.inline_handlers)[:5])
        findings.append(Finding(page, "csp", f"inline event handlers ({names}) are blocked; use addEventListener in a .js file"))
    if parser.inline_styles:
        findings.append(Finding(page, "csp", "inline <style> blocks and style attributes are blocked by the preview policy; move styles to a .css file"))
    for tag, url in parser.refs:
        parts = urlsplit(url.strip())
        if parts.scheme in {"http", "https"} or url.strip().startswith("//"):
            if tag in {"script", "link", "img", "source", "audio", "video", "iframe", "embed"}:
                findings.append(Finding(page, "network", f"remote {tag} resource is not allowed: {url[:120]}"))
            continue
        target = _local_target(page, url)
        if target and target not in existing:
            findings.append(Finding(page, "missing", f"{tag} points to a missing file: {url[:120]}"))
    return findings


# ------------------------------------------------------------------------- scripts


def _limited(seconds: int):
    # Memory is capped by the sandbox container itself: V8 reserves a large
    # virtual address space up front, so RLIMIT_AS would crash node.
    def apply() -> None:  # runs in the child before exec
        resource.setrlimit(resource.RLIMIT_CPU, (seconds, seconds))
        resource.setrlimit(resource.RLIMIT_FSIZE, (8 * 1024 * 1024,) * 2)
        os.setsid()
    return apply


def check_javascript(root: Path, path: str, text: str, *, node: str | None) -> list[Finding]:
    findings = [Finding(path, "unsafe", message) for pattern, message in DANGEROUS_JS if pattern.search(text)]
    if node:
        try:
            result = subprocess.run(
                [node, "--check", str(root / path)],
                capture_output=True, text=True, timeout=20, cwd=root,
                preexec_fn=_limited(15),
                env={"PATH": "/usr/bin:/bin", "HOME": str(root)},
            )
            if result.returncode != 0:
                detail = (result.stderr or result.stdout).strip().splitlines()
                message = next((line for line in detail if "Error" in line), detail[0] if detail else "syntax error")
                findings.append(Finding(path, "syntax", message.replace(str(root) + "/", "")))
        except subprocess.TimeoutExpired:
            findings.append(Finding(path, "syntax", "syntax check timed out"))
    return findings


def check_static_project(root: Path, *, browser: bool) -> dict[str, Any]:
    files = sorted(str(p.relative_to(root)) for p in root.rglob("*") if p.is_file())
    existing = set(files)
    findings: list[Finding] = []
    node = shutil.which("node")
    if not node:
        findings.append(Finding("-", "environment", "node is unavailable for the syntax check"))
    pages: list[str] = []
    for path in files:
        text = (root / path).read_text(encoding="utf-8", errors="replace")
        suffix = Path(path).suffix.lower()
        if suffix == ".html":
            pages.append(path)
            findings.extend(check_html(root, path, text, existing))
        elif suffix == ".js":
            findings.extend(check_javascript(root, path, text, node=node))
        elif suffix in {".json", ".webmanifest"}:
            try:
                json.loads(text)
            except json.JSONDecodeError as exc:
                findings.append(Finding(path, "json", f"invalid JSON: {exc.msg} (line {exc.lineno})"))
    browser_checked = False
    if browser:
        browser_findings, browser_checked = check_in_browser(root, pages[:MAX_PAGES_IN_BROWSER])
        findings.extend(browser_findings)
    blocking = [f for f in findings if f.kind != "environment"]
    return {
        "protocol": SANDBOX_PROTOCOL,
        "passed": not blocking and (browser_checked or not browser),
        "files": len(files),
        "pages": len(pages),
        "browser_checked": browser_checked,
        "findings": [f.as_dict() for f in findings[:80]],
    }


# ------------------------------------------------------------------------- browser


class _Quiet(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *_args: object) -> None:  # pragma: no cover - silence
        return


def _free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as sock:
        sock.bind(("127.0.0.1", 0))
        return int(sock.getsockname()[1])


def check_in_browser(root: Path, pages: Iterable[str]) -> tuple[list[Finding], bool]:
    """Load each page in headless Chromium over loopback and report runtime errors."""
    try:
        from selenium import webdriver  # type: ignore[import-not-found]
        from selenium.webdriver.chrome.options import Options  # type: ignore[import-not-found]
        from selenium.webdriver.chrome.service import Service  # type: ignore[import-not-found]
    except ImportError:
        return [Finding("-", "environment", "browser runtime is unavailable")], False
    chromium = shutil.which("chromium-browser") or shutil.which("chromium")
    chromedriver = shutil.which("chromedriver")
    if not chromium or not chromedriver:
        return [Finding("-", "environment", "Chromium/ChromeDriver is unavailable")], False

    port = _free_port()
    handler = lambda *a, **k: _Quiet(*a, directory=str(root), **k)  # noqa: E731
    server = http.server.ThreadingHTTPServer(("127.0.0.1", port), handler)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    findings: list[Finding] = []
    profile = tempfile.mkdtemp(prefix="aionex-chromium-")
    os.environ["HOME"] = profile  # the sandbox root filesystem is read-only
    options = Options()
    options.binary_location = chromium
    options.add_argument(f"--user-data-dir={profile}")
    options.add_argument(f"--crash-dumps-dir={profile}")
    for flag in ("--headless=new", "--no-sandbox", "--disable-dev-shm-usage", "--disable-gpu",
                 "--disable-background-networking", "--disable-extensions", "--disable-sync",
                 "--no-first-run", "--no-default-browser-check", "--window-size=390,844"):
        options.add_argument(flag)
    options.set_capability("goog:loggingPrefs", {"browser": "ALL"})
    driver = None
    try:
        driver = webdriver.Chrome(service=Service(chromedriver), options=options)
        driver.set_page_load_timeout(20)
        for page in pages:
            driver.get(f"http://127.0.0.1:{port}/{page}")
            time.sleep(1.5)
            for entry in driver.get_log("browser"):
                level = str(entry.get("level", ""))
                message = str(entry.get("message", ""))
                if level == "SEVERE" and "favicon.ico" not in message:
                    findings.append(Finding(page, "runtime", message.replace(f"http://127.0.0.1:{port}/", "")))
        return findings, True
    except Exception as exc:  # pragma: no cover - production image only
        return [Finding("-", "environment", f"browser check failed to run: {type(exc).__name__}")], False
    finally:
        if driver is not None:
            driver.quit()
        server.shutdown()
        server.server_close()
        shutil.rmtree(profile, ignore_errors=True)


# ---------------------------------------------------------------------- job queue


def submit_job(files: Mapping[str, str], *, jobs_root: Path = DEFAULT_JOBS_ROOT,
               timeout: float = 120.0, poll: float = 0.5) -> dict[str, Any]:
    """Project-worker side: hand files to the sandbox and wait for its verdict."""
    rejected = validate_files(files)
    if rejected:
        return {"protocol": SANDBOX_PROTOCOL, "passed": False, "rejected_before_sandbox": True,
                "findings": [f.as_dict() for f in rejected]}
    job = uuid.uuid4().hex
    staging = jobs_root / f".{job}.staging"
    staging.mkdir(parents=True, mode=0o770)
    (staging / "request.json").write_text(
        json.dumps({"protocol": SANDBOX_PROTOCOL, "files": dict(files)}), encoding="utf-8"
    )
    ready = jobs_root / f"{job}.ready"
    staging.rename(ready)  # atomic publish
    done = jobs_root / f"{job}.done" / "result.json"
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if done.is_file():
            payload = json.loads(done.read_text(encoding="utf-8"))
            shutil.rmtree(done.parent, ignore_errors=True)
            return payload
        time.sleep(poll)
    return {"protocol": SANDBOX_PROTOCOL, "passed": False, "timed_out": True,
            "findings": [{"file": "-", "kind": "sandbox", "message": "sandbox did not answer in time"}]}


def process_job(job_dir: Path, *, browser: bool = True) -> dict[str, Any]:
    request = json.loads((job_dir / "request.json").read_text(encoding="utf-8"))
    if request.get("protocol") != SANDBOX_PROTOCOL:
        return {"protocol": SANDBOX_PROTOCOL, "passed": False,
                "findings": [{"file": "-", "kind": "sandbox", "message": "unknown protocol"}]}
    files = request.get("files") or {}
    rejected = validate_files(files)
    if rejected:
        return {"protocol": SANDBOX_PROTOCOL, "passed": False, "rejected_before_sandbox": True,
                "findings": [f.as_dict() for f in rejected]}
    with tempfile.TemporaryDirectory(prefix="aionex-sandbox-") as temporary:
        root = Path(temporary) / "site"
        root.mkdir()
        write_files(root, files)
        return check_static_project(root, browser=browser)


def run_worker(jobs_root: Path = DEFAULT_JOBS_ROOT, *, once: bool = False, browser: bool = True) -> None:
    jobs_root.mkdir(parents=True, exist_ok=True)
    while True:
        for ready in sorted(jobs_root.glob("*.ready")):
            claimed = ready.with_suffix(".running")
            try:
                ready.rename(claimed)
            except OSError:
                continue  # another sandbox replica took it
            try:
                result = process_job(claimed, browser=browser)
            except Exception as exc:  # never let one job kill the worker
                result = {"protocol": SANDBOX_PROTOCOL, "passed": False,
                          "findings": [{"file": "-", "kind": "sandbox", "message": type(exc).__name__}]}
            (claimed / "result.json.tmp").write_text(json.dumps(result), encoding="utf-8")
            (claimed / "result.json.tmp").rename(claimed / "result.json")
            (claimed / "request.json").unlink(missing_ok=True)
            claimed.rename(claimed.with_suffix(".done"))
        # Results nobody collected (the submitter timed out) are removed after 10 minutes.
        for stale in jobs_root.glob("*.done"):
            with contextlib.suppress(OSError):  # the submitter may remove it concurrently
                if time.time() - stale.stat().st_mtime > 600:
                    shutil.rmtree(stale, ignore_errors=True)
        if once:
            return
        time.sleep(0.5)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--worker", action="store_true")
    parser.add_argument("--healthcheck", action="store_true")
    args = parser.parse_args(argv)
    if args.healthcheck:
        ok = DEFAULT_JOBS_ROOT.is_dir() and os.access(DEFAULT_JOBS_ROOT, os.W_OK) and shutil.which("node")
        return 0 if ok else 1
    if args.worker:
        run_worker()
    return 0


if __name__ == "__main__":
    sys.exit(main())
