"""A generated project carries the user's own name, colours, language and logo.

Reproduces the owner's "We control" project (2026-11-29): the local model chose
"AIONEX Connect", a cyan palette and an English interface, although the user
asked for black, red, white and blue, a logo of its own, and wrote in Arabic.
"""
from __future__ import annotations

import hashlib
import json
from pathlib import Path

from aios.project_ai_governed_compiler import ProjectAIGovernedCompiler
from aios.project_identity import (
    apply_identity,
    palette,
    requested_colours,
    requested_language,
    requirements_coverage,
)

WE_CONTROL = (
    "تطبيق اتصالات مجانيه بين الأعضاء المسجلين صوت وصوره بجوده عاليه ويكون بتصميم احترافى "
    "ولا يكون قالب مجانى واجعل له لوجو خاص واريد ألوان التطبيق تكون بين الأسود والأحمر والأبيض والأزرق"
)


def _brief() -> dict:
    # What the small local model answered: its own name, nothing about colours.
    return {
        "kind": "aionex.compact-project.v1",
        "title": "AIONEX Connect",
        "tagline": "Secure calling between registered members",
        "summary": "A members-only calling application with audio and video between registered people.",
        "roles": ["member"],
        "features": ["Register and sign in", "See available members", "Start an audio and video call"],
        "records": [{"name": "member", "fields": [{"name": "username", "type": "string"}]}],
    }


def _routes(raw: str) -> tuple[dict, ...]:
    return tuple(
        {
            "role": role,
            "provider": "ollama",
            "model": "aionex-ai",
            "evidence_ref": "aionex:validated:local-only",
            "result_sha256": hashlib.sha256((raw if role == "coder" else f"model-{role}").encode()).hexdigest(),
            "fallback_used": False,
        }
        for role in ("planner", "researcher", "coder", "reviewer")
    )


def test_colours_are_read_from_arabic_and_english_in_the_order_named() -> None:
    assert [name for name, _ in requested_colours(WE_CONTROL)] == ["black", "red", "white", "blue"]
    assert [name for name, _ in requested_colours("Use blue and gold, accent #12AB34")] == ["blue", "gold", "#12AB34"]
    assert requested_colours("مشروع بني على قاعدة بيانات") == []
    assert requested_language(WE_CONTROL) == "ar"
    assert requested_language("A booking app for a clinic") == "en"
    assert palette(requested_colours(WE_CONTROL)) == {
        "primary": "#DC2626",
        "secondary": "#2563EB",
        "accent": "#FFFFFF",
        "surface": "#0A0A0A",
    }
    assert palette([]) is None


def test_the_project_name_and_palette_win_over_the_model() -> None:
    spec = {"title": "AIONEX Connect", "brand": {"primary": "#0891B2", "secondary": "#2563EB", "accent": "#F8FAFC", "surface": "#0F172A", "logo_concept": "x"}}
    applied = apply_identity("We control", WE_CONTROL, spec)
    assert applied["title"] == "We control"
    assert applied["brand"]["primary"] == "#DC2626" and applied["brand"]["surface"] == "#0A0A0A"
    assert spec["title"] == "AIONEX Connect"  # the input is not changed in place
    untouched = apply_identity("Clinic", "A booking app for a clinic", spec)
    assert untouched["brand"]["primary"] == "#0891B2"


def test_we_control_is_rebuilt_with_the_requested_identity_and_says_what_is_missing(tmp_path: Path) -> None:
    raw = json.dumps(_brief())
    result = ProjectAIGovernedCompiler(tmp_path / "output").compile(
        job_id="we-control", project_name="We control", objective=WE_CONTROL,
        tenant_id="synthetic-tenant", requested_by_id="synthetic-user",
        coder_text=raw, route_results=_routes(raw), total_cost_usd=0.0,
        external_processing_authorized=False,
    )
    build = json.loads((result.implementation_directory / "manifest.json").read_text())
    assert build["application_type"] == "realtime_communications"
    assert build["tests"]["passed"] is True
    source = result.output_directory / "delivery-package" / "source"
    index = (source / "index.html").read_text(encoding="utf-8")
    assert '<html lang="ar" dir="rtl">' in index
    assert "<title>We control</title>" in index and "AIONEX Connect" not in index
    assert "تسجيل الدخول" in index and "Create member account" not in index
    app = (source / "app.js").read_text(encoding="utf-8")
    assert "تم الدخول باسم" in app and "RTCPeerConnection" in app
    css = (source / "styles.css").read_text(encoding="utf-8")
    assert "--primary:#DC2626" in css and "--surface:#0A0A0A" in css and "[dir=rtl]" in css
    logo = (source / "logo.svg").read_text(encoding="utf-8")
    assert "#DC2626" in logo and "#2563EB" in logo and ">W" in logo and "#0891B2" not in logo
    readme = (source / "README.md").read_text(encoding="utf-8")
    assert "## What you asked for" in readme and "Not delivered: native store app" in readme
    coverage = result.requirements_coverage
    assert {row["code"] for row in coverage["applied_codes"]} == {"name", "colours", "language", "logo"}
    assert coverage["not_delivered_codes"] == ["native_app", "custom_design", "internet_calls"]
    assert build["requirements_coverage"]["language"] == "ar"
    assert build["specification"]["title"] == "We control"


def test_an_english_request_without_colours_keeps_the_english_interface(tmp_path: Path) -> None:
    objective = "Build a governed offline first task manager with persistent SQLite tasks and a reviewed local API."
    brief = {
        "kind": "aionex.compact-project.v1",
        "title": "Task Manager Workspace",
        "tagline": "A safe and accessible task management workspace",
        "summary": "A local task management application with persistent records, member reviews, and project deliverables.",
        "roles": ["member", "reviewer"],
        "features": ["Create and save tasks", "Review completed tasks", "Search your task workspace"],
        "records": [{"name": "task", "fields": [{"name": "title", "type": "string"}]}],
    }
    raw = json.dumps(brief)
    result = ProjectAIGovernedCompiler(tmp_path / "output").compile(
        job_id="tasks", project_name="Team Tasks", objective=objective,
        tenant_id="synthetic-tenant", requested_by_id="synthetic-user",
        coder_text=raw, route_results=_routes(raw), total_cost_usd=0.0,
    )
    source = result.output_directory / "delivery-package" / "source"
    index = (source / "index.html").read_text(encoding="utf-8")
    assert '<html lang="en">' in index and "Team Tasks" in index
    assert 'class="brand-logo"' in index and "data:image/svg+xml;base64," in index
    assert requirements_coverage("Team Tasks", objective, {"title": "Team Tasks"})["not_delivered_codes"] == []
