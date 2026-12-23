"""Builder C1 part 2: model-written web files, checked only in the sandbox."""
from __future__ import annotations

import asyncio
import json
import os
import stat
import tempfile
from pathlib import Path
from uuid import uuid4

import pytest

from app.services import project_codegen as codegen
from app.services.project_preview import preview_source_root
from app.services.project_sandbox import check_static_project, validate_files, write_files

GOOD_FILES = {
    "index.html": (
        '<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8">'
        '<title>متجر الورد</title><link rel="stylesheet" href="styles.css"></head>'
        '<body><img src="logo.svg" alt="الشعار"><h1>متجر الورد</h1>'
        '<button id="go">اطلب</button><script src="app.js"></script></body></html>'
    ),
    "styles.css": "body{background:#050816;color:#F8FAFC}h1{color:#E11D48}",
    "app.js": "document.getElementById('go').addEventListener('click', () => { document.title = 'تم'; });",
    "logo.svg": '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><circle cx="5" cy="5" r="4"/></svg>',
}
BAD_FILES = {
    "index.html": (
        '<!doctype html><html><head><style>h1{color:red}</style></head>'
        '<body><h1 onclick="x()">x</h1><script>eval("1")</script>'
        '<script src="https://cdn.example.com/lib.js"></script></body></html>'
    ),
}


def _answer(files: dict[str, str]) -> str:
    return json.dumps({"files": [{"path": k, "content": v} for k, v in files.items()]}, ensure_ascii=False)


def local_sandbox(files):
    """The same checks the isolated service runs (without the browser step)."""
    rejected = validate_files(files)
    if rejected:
        return {"passed": False, "findings": [f.as_dict() for f in rejected]}
    with tempfile.TemporaryDirectory() as temporary:
        root = Path(temporary) / "site"
        root.mkdir()
        write_files(root, files)
        return check_static_project(root, browser=False)


# ----------------------------------------------------------------- parsing


def test_parse_accepts_json_and_fenced_json() -> None:
    assert codegen.parse_files(_answer(GOOD_FILES)) == GOOD_FILES
    assert codegen.parse_files("```json\n" + _answer(GOOD_FILES) + "\n```") == GOOD_FILES


@pytest.mark.parametrize(
    "files, message",
    [
        ({"index.html": "x", "js/app.js": "1"}, "not allowed"),
        ({"index.html": "x", "App.js": "1"}, "not allowed"),
        ({"index.html": "x", "server.py": "1"}, "not allowed"),
        ({"index.html": "x", "../x.js": "1"}, "not allowed"),
        ({"about.html": "x"}, "index.html is required"),
        ({"index.html": "   "}, "empty"),
    ],
)
def test_parse_rejects_unsafe_or_incomplete_answers(files, message) -> None:
    with pytest.raises(codegen.CodegenFormatError, match=message):
        codegen.parse_files(_answer(files))


def test_parse_rejects_non_json_repeats_and_too_many_files() -> None:
    with pytest.raises(codegen.CodegenFormatError, match="valid JSON"):
        codegen.parse_files("<html>not json</html>")
    repeated = json.dumps({"files": [{"path": "index.html", "content": "a"}] * 2})
    with pytest.raises(codegen.CodegenFormatError, match="repeated"):
        codegen.parse_files(repeated)
    many = {"index.html": "x", **{f"p{i}.css": "a{}" for i in range(12)}}
    with pytest.raises(codegen.CodegenFormatError, match="1 to 12"):
        codegen.parse_files(_answer(many))


def test_schema_and_flag_parsing(monkeypatch: pytest.MonkeyPatch) -> None:
    schema = codegen.codegen_schema()
    assert schema["additionalProperties"] is False and schema["required"] == ["files"]
    monkeypatch.delenv("PROJECT_CODEGEN_ENABLED", raising=False)
    assert codegen.codegen_enabled() is False
    monkeypatch.setenv("PROJECT_CODEGEN_ENABLED", "true")
    assert codegen.codegen_enabled() is True
    for raw, expected in (("9", 5), ("0", 1), ("x", 3), ("4", 4)):
        monkeypatch.setenv("PROJECT_CODEGEN_MAX_ROUNDS", raw)
        assert codegen.codegen_max_rounds() == expected


def test_repair_prompt_carries_blocking_findings_and_previous_files() -> None:
    first = codegen.build_prompt(project_name="متجر", objective="متجر ورد", specification="{}")
    assert first.startswith(codegen.CODEGEN_PREFIX) and "Previous files" not in first
    repair = codegen.build_prompt(
        project_name="متجر", objective="متجر ورد", specification="{}",
        previous={"index.html": "<html>"},
        findings=[
            {"file": "index.html", "kind": "csp", "message": "inline script"},
            {"file": "-", "kind": "environment", "message": "browser missing"},
        ],
    )
    assert "inline script" in repair and "browser missing" not in repair
    assert "<html>" in repair and "only the files you change" in repair


# ------------------------------------------------------------------- loop


def _run(coro):
    return asyncio.run(coro)


def _loop(answers, *, rounds=3, check=None):
    prompts: list[str] = []

    async def generate(prompt: str, number: int) -> str:
        prompts.append(prompt)
        answer = answers[number - 1]
        if isinstance(answer, Exception):
            raise answer
        return answer

    async def checker(files):
        return (check or local_sandbox)(files)

    outcome = _run(codegen.run_codegen_loop(
        generate=generate, check=checker, project_name="متجر الورد",
        objective="متجر ورد عربي", specification="{}", max_rounds=rounds,
    ))
    return outcome, prompts


def test_bad_round_is_fixed_on_the_next_round_with_real_sandbox_findings() -> None:
    outcome, prompts = _loop([_answer(BAD_FILES), _answer(GOOD_FILES)])
    assert outcome.passed is True and outcome.files == GOOD_FILES
    assert [r["result"] for r in outcome.rounds] == ["failed", "passed"]
    repair = prompts[1]
    for expected in ("lang", "inline <script>", "event handlers", "<style>", "remote script"):
        assert expected in repair


def test_format_error_is_fed_back_and_rounds_are_bounded() -> None:
    outcome, prompts = _loop(["not json", "still not json", "nope"], rounds=3)
    assert outcome.passed is False and outcome.stopped_reason == "rounds_exhausted"
    assert [r["result"] for r in outcome.rounds] == ["format_error"] * 3
    assert "valid JSON" in prompts[1]


def test_provider_failure_and_sandbox_outage_stop_without_more_rounds() -> None:
    outcome, _ = _loop([RuntimeError("no route")])
    assert outcome.stopped_reason == "provider_failed" and len(outcome.rounds) == 1
    outcome, _ = _loop(
        [_answer(GOOD_FILES)] * 3,
        check=lambda _f: {"passed": False, "timed_out": True, "findings": []},
    )
    assert outcome.stopped_reason == "sandbox_unavailable" and len(outcome.rounds) == 1


# ------------------------------------------------------------- delivery


def test_write_ai_web_and_preview_prefers_it(tmp_path: Path) -> None:
    evidence = tmp_path / "cycle"
    source = evidence / "delivery-package" / "source"
    source.mkdir(parents=True)
    (source / "index.html").write_text("governed")
    assert preview_source_root(str(evidence)) == source.resolve()
    written = codegen.write_ai_web(evidence, GOOD_FILES)
    assert written["path"] == "delivery-package/ai-web"
    assert len(written["aggregate_sha256"]) == 64 and set(written["files"]) == set(GOOD_FILES)
    target = evidence / "delivery-package" / "ai-web"
    assert stat.S_IMODE((target / "index.html").stat().st_mode) == 0o600
    assert preview_source_root(str(evidence)) == target.resolve()
    with pytest.raises(codegen.CodegenFormatError, match="already exists"):
        codegen.write_ai_web(evidence, GOOD_FILES)


def test_write_ai_web_requires_the_governed_package(tmp_path: Path) -> None:
    with pytest.raises(codegen.CodegenFormatError, match="missing"):
        codegen.write_ai_web(tmp_path, GOOD_FILES)


# -------------------------------------------------- durable runner (Postgres)


@pytest.mark.asyncio
@pytest.mark.parametrize("fixable", [True, False])
async def test_runner_codegen_rounds_use_durable_routes_and_keep_governed_delivery(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, fixable: bool,
) -> None:
    if not os.environ.get("REDIS_URL"):
        pytest.skip("synthetic Redis/PostgreSQL are required")
    from aios.project_ai_governed_compiler import ProjectAIGovernedCompiler
    from app.db.base import SessionLocal
    from app.services.project_execution_ai_integration import (
        DeterministicProjectAIIntegrationRunner,
        ProjectAIInvocationResult,
        default_project_ai_tasks,
    )
    from app.services.project_execution_routing import ProjectAIProviderPolicy
    from tests.test_phase36c_governed_full_builder import BoundedSpecInvoker
    from tests.test_phase36c_project_integration_foundation import _cleanup_org, _seed_execution

    monkeypatch.setenv("PROJECT_CODEGEN_ENABLED", "1")
    monkeypatch.setenv("PROJECT_CODEGEN_MAX_ROUNDS", "3")
    suffix = uuid4().hex[:8]
    scope, org, user_id = await _seed_execution(
        suffix, providers=(("ollama", f"qwen-codegen-{suffix}", True),),
    )

    class CodegenInvoker(BoundedSpecInvoker):
        def __init__(self) -> None:
            super().__init__()
            self.codegen_calls = 0

        async def __call__(self, invocation):
            if invocation.prompt.startswith(codegen.CODEGEN_PREFIX):
                assert invocation.max_tokens == codegen.CODEGEN_MAX_TOKENS
                self.codegen_calls += 1
                files = GOOD_FILES if fixable and self.codegen_calls == 2 else BAD_FILES
                return ProjectAIInvocationResult(
                    text=_answer(files), cost_usd=0.0001, latency_ms=3,
                    input_tokens=50, output_tokens=60,
                )
            return await super().__call__(invocation)

    invoker = CodegenInvoker()
    checked: list[int] = []

    def sandbox(files):
        checked.append(len(files))
        return local_sandbox(files)

    runner = DeterministicProjectAIIntegrationRunner(
        session_factory=SessionLocal,
        redis_url=os.environ["REDIS_URL"],
        policy_resolver=lambda _scope: ProjectAIProviderPolicy(allowed_providers=frozenset({"ollama"})),
        invokers={("ollama", f"qwen-codegen-{suffix}"): invoker},
        task_factory=default_project_ai_tasks,
        governed_compiler=ProjectAIGovernedCompiler(tmp_path / "executions"),
        redis_key_prefix=f"aionex:test:codegen:{uuid4().hex}",
        sandbox_checker=sandbox,
    )
    try:
        result = await runner._run_async(
            job_id=scope.execution_id, project_name="متجر الورد",
            objective="متجر ورد عربي بسيط بواجهة جميلة وزر طلب.",
            tenant_id=org, requested_by_id=user_id, execution_mode="full",
            project_id=scope.project_id, stage_callback=None,
        )
        out = Path(result["output_directory"])
        # The governed, template-based delivery is always kept.
        assert result["delivery_package"]["contains_executable_product"] is True
        assert (out / "delivery-package/source/index.html").is_file()
        ai_web = result["ai_web"]
        assert ai_web["enabled"] is True
        assert not any(key.startswith("_") for key in ai_web)
        if fixable:
            assert invoker.codegen_calls == 2 and checked == [1, 4]
            assert ai_web["passed"] is True and ai_web["stopped_reason"] == "passed"
            assert result["delivery_package"]["ai_web"] == "delivery-package/ai-web"
            assert (out / "delivery-package/ai-web/app.js").is_file()
            assert preview_source_root(str(out)) == (out / "delivery-package/ai-web").resolve()
            assert result["requests_count"] == 6
        else:
            assert invoker.codegen_calls == 3
            assert ai_web["passed"] is False and ai_web["stopped_reason"] == "rounds_exhausted"
            assert "ai_web" not in result["delivery_package"]
            assert not (out / "delivery-package/ai-web").exists()
            assert result["requests_count"] == 7
        assert result["release_review"]["ai_web"]["passed"] is fixable
    finally:
        await _cleanup_org(org)


# ------------------------------------------- project identity (We control E2E)
# Found in the first production run (2026-12-23): the model titled "We control"
# as "AIONEX Connect" and used near-but-wrong colours. The loop must check the
# reviewed identity and feed it back like any sandbox finding.

WE_CONTROL = {"name": "We control", "colours": ["#0A0A0A", "#DC2626", "#FFFFFF", "#2563EB"], "language": "ar"}
WRONG_BRAND = {
    "index.html": GOOD_FILES["index.html"].replace("متجر الورد", "AIONEX Connect"),
    "styles.css": "body{background:#000000;color:#ffffff}h1{color:#E63946}",
    "app.js": GOOD_FILES["app.js"],
    "logo.svg": GOOD_FILES["logo.svg"],
}
RIGHT_BRAND = {
    "index.html": GOOD_FILES["index.html"].replace("متجر الورد", "We control"),
    "styles.css": ":root{--a:#0a0a0a;--b:#DC2626;--c:#FFFFFF;--d:#2563eb}body{background:var(--a)}",
    "app.js": GOOD_FILES["app.js"],
    "logo.svg": GOOD_FILES["logo.svg"],
}


def test_identity_check_flags_wrong_brand_colours_and_language() -> None:
    findings = codegen.identity_findings(WRONG_BRAND, WE_CONTROL)
    kinds = {f["kind"] for f in findings}
    text = " ".join(f["message"] for f in findings)
    assert kinds == {"identity"}
    assert "We control" in text and "#DC2626" in text and "#2563EB" in text
    assert codegen.identity_findings(RIGHT_BRAND, WE_CONTROL) == []
    english = dict(RIGHT_BRAND, **{"index.html": RIGHT_BRAND["index.html"].replace('lang="ar"', 'lang="en"')})
    assert any("language" in f["message"] for f in codegen.identity_findings(english, WE_CONTROL))
    assert codegen.identity_findings(WRONG_BRAND, None) == []


def test_prompt_states_the_exact_identity() -> None:
    prompt = codegen.build_prompt(project_name="We control", objective="x" * 20, specification="{}", identity=WE_CONTROL)
    assert "We control" in prompt and "#DC2626" in prompt and "#2563EB" in prompt and "rtl" in prompt


def test_loop_feeds_identity_findings_back_until_the_brand_is_right() -> None:
    answers = [_answer(WRONG_BRAND), _answer(RIGHT_BRAND)]
    prompts: list[str] = []

    async def generate(prompt: str, number: int) -> str:
        prompts.append(prompt)
        return answers[number - 1]

    async def checker(files):
        return local_sandbox(files)

    outcome = _run(codegen.run_codegen_loop(
        generate=generate, check=checker, project_name="We control", objective="x" * 20,
        specification="{}", max_rounds=3, identity=WE_CONTROL,
    ))
    assert outcome.passed is True and outcome.files == RIGHT_BRAND
    assert [r["result"] for r in outcome.rounds] == ["failed", "passed"]
    assert "AIONEX Connect" not in prompts[1].split("Problems:")[0]
    assert "identity" in prompts[1] and "#DC2626" in prompts[1]


# ------------------------------------------- truncated answers (benchmark 2026-12-23)
# 5 of 10 benchmark briefs failed all 3 rounds with "answer is not valid JSON":
# the site did not fit the token budget and the JSON was cut off. The model must
# be told it was cut off (and to write less), and the budget must use the window.


def test_cut_off_answer_is_reported_as_too_long() -> None:
    whole = _answer(GOOD_FILES)
    with pytest.raises(codegen.CodegenFormatError, match="cut off"):
        codegen.parse_files(whole[: len(whole) // 2])
    with pytest.raises(codegen.CodegenFormatError, match="valid JSON"):
        codegen.parse_files("<html>not json at all</html>")


def test_prompt_sets_a_size_budget_and_the_budget_uses_the_window() -> None:
    prompt = codegen.build_prompt(project_name="x", objective="y" * 20, specification="{}")
    assert "compact" in prompt.lower() and "4 files" in prompt
    assert codegen.CODEGEN_MAX_TOKENS == 8192


def test_cut_off_round_is_retried_with_a_shorter_request() -> None:
    whole = _answer(GOOD_FILES)
    prompts: list[str] = []

    async def generate(prompt: str, number: int) -> str:
        prompts.append(prompt)
        return whole[:300] if number == 1 else whole

    async def checker(files):
        return local_sandbox(files)

    outcome = _run(codegen.run_codegen_loop(
        generate=generate, check=checker, project_name="x", objective="y" * 20,
        specification="{}", max_rounds=3,
    ))
    assert outcome.passed is True
    assert [r["result"] for r in outcome.rounds] == ["format_error", "passed"]
    assert "cut off" in prompts[1] and "shorter" in prompts[1]


# ------------------------------------------- repair rounds (benchmark rerun 2026-12-23)
# "مكتبة القراءة" failed: round 1 had 6 sandbox findings, rounds 2-3 were cut off
# because the model rewrote every file, and after the first cut-off it only saw
# "cut off" and lost the sandbox findings. Repair rounds now keep the earlier
# findings and may return only the files they change.

NO_LANG = dict(GOOD_FILES, **{"index.html": GOOD_FILES["index.html"].replace(' lang="ar" dir="rtl"', "")})


def test_cut_off_repair_round_keeps_the_earlier_sandbox_findings() -> None:
    whole = _answer(GOOD_FILES)
    prompts: list[str] = []
    answers = [_answer(NO_LANG), whole[:200], whole]

    async def generate(prompt: str, number: int) -> str:
        prompts.append(prompt)
        return answers[number - 1]

    async def checker(files):
        return local_sandbox(files)

    outcome = _run(codegen.run_codegen_loop(
        generate=generate, check=checker, project_name="x", objective="y" * 20,
        specification="{}", max_rounds=3,
    ))
    assert [r["result"] for r in outcome.rounds] == ["failed", "format_error", "passed"]
    third = prompts[2].split("Problems:")[1]
    assert "cut off" in third and "lang" in third


def test_repair_round_may_return_only_the_changed_files() -> None:
    fixed_index = {"index.html": GOOD_FILES["index.html"]}
    prompts: list[str] = []
    answers = [_answer(NO_LANG), _answer(fixed_index)]

    async def generate(prompt: str, number: int) -> str:
        prompts.append(prompt)
        return answers[number - 1]

    async def checker(files):
        return local_sandbox(files)

    outcome = _run(codegen.run_codegen_loop(
        generate=generate, check=checker, project_name="x", objective="y" * 20,
        specification="{}", max_rounds=3,
    ))
    assert outcome.passed is True and outcome.files == GOOD_FILES
    assert "only the files you change" in prompts[1]


def test_first_round_still_requires_index_html() -> None:
    with pytest.raises(codegen.CodegenFormatError, match="index.html is required"):
        codegen.parse_files(_answer({"styles.css": "a{}"}))
    assert codegen.parse_files(_answer({"styles.css": "a{}"}), require_index=False) == {"styles.css": "a{}"}
