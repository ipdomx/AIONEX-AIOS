"""P-11: the static pages that replace the website for Apple, Google and Meta."""

from __future__ import annotations

import importlib.util
import json
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("static_site", ROOT / "deploy/mobile/static-site/build_static_site.py")
site = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(site)  # type: ignore[union-attr]

RELEASE_SHA256 = "E5:F9:0E:46:83:83:11:25:AC:D2:75:9B:14:77:84:0E:47:82:2D:0B:3C:99:8A:23:57:32:B4:69:43:5E:DA:74"


def test_every_language_gets_privacy_terms_and_deletion_at_the_website_urls(tmp_path: Path) -> None:
    written = set(site.build(tmp_path))
    for locale in site.LOCALES:
        for page in ("index.html", "legal/privacy/index.html", "legal/terms/index.html", "legal/data-deletion/index.html"):
            assert f"{locale}/{page}" in written
    assert {"index.html", "static-site.css", "data-deletion.js", ".well-known/assetlinks.json"} <= written
    assert "legal/triposr-mit-license.txt" in written
    arabic = (tmp_path / "ar/legal/privacy/index.html").read_text(encoding="utf-8")
    assert 'dir="rtl"' in arabic and 'lang="ar"' in arabic


def test_privacy_always_carries_the_meta_sections_and_text_is_escaped(tmp_path: Path) -> None:
    site.build(tmp_path)
    messages = json.loads((site.MESSAGES / "en.json").read_text(encoding="utf-8"))
    privacy = (tmp_path / "en/legal/privacy/index.html").read_text(encoding="utf-8")
    assert site.esc(messages["legal"]["privacy5Title"]) in privacy
    assert site.esc(messages["legal"]["privacy6Title"]) in privacy
    assert "/en/legal/data-deletion/" in privacy
    # Static pages: no inline script except the JSON strings block.
    for path in tmp_path.rglob("*.html"):
        text = path.read_text(encoding="utf-8")
        assert "<script>" not in text and "onclick" not in text.lower(), path


def test_the_status_lookup_only_calls_the_public_route_and_never_injects_html(tmp_path: Path) -> None:
    site.build(tmp_path)
    script = (tmp_path / "data-deletion.js").read_text(encoding="utf-8")
    assert '"https://api.vip-e.net/api/v1"' in script
    assert "/social/meta/data-deletion/status?code=" in script
    assert "innerHTML" not in script and "insertAdjacentHTML" not in script
    assert "{8,32}" in script


def test_android_links_use_the_release_key_and_apple_needs_a_real_team_id(tmp_path: Path) -> None:
    site.build(tmp_path)
    links = json.loads((tmp_path / ".well-known/assetlinks.json").read_text(encoding="utf-8"))
    assert links[0]["target"]["package_name"] == "net.vipe.aionex"
    assert "delegate_permission/common.get_login_creds" in links[0]["relation"]
    assert links[0]["target"]["sha256_cert_fingerprints"] == [RELEASE_SHA256]
    apple = json.loads((tmp_path / ".well-known/apple-app-site-association").read_text(encoding="utf-8"))
    app_id = "5H3WDGA573.net.vipe.aionex"
    assert apple["applinks"]["details"][0]["appIDs"] == [app_id]
    assert apple["webcredentials"]["apps"] == [app_id]
    with pytest.raises(SystemExit):
        site.build(tmp_path, apple_association=ROOT / "deploy/mobile/well-known/apple-app-site-association.example")


def test_the_retirement_nginx_block_is_strict_and_not_active() -> None:
    block = (ROOT / "deploy/mobile/static-site/nginx-portal-static.conf").read_text(encoding="utf-8")
    assert "connect-src https://api.vip-e.net" in block and "script-src 'self'" in block
    assert "location = /.well-known/apple-app-site-association" in block
    live = (ROOT / "web-dashboard/docker/nginx.conf").read_text(encoding="utf-8")
    assert "/srv/aionex-static" not in live


def test_files_are_readable_by_the_nginx_worker_even_with_a_strict_umask(tmp_path: Path) -> None:
    import os

    previous = os.umask(0o077)
    try:
        site.build(tmp_path / "out")
    finally:
        os.umask(previous)
    for path in [tmp_path / "out", *(tmp_path / "out").rglob("*")]:
        mode = path.stat().st_mode & 0o777
        assert mode == (0o755 if path.is_dir() else 0o644), (path, oct(mode))


def test_redirects_stay_relative_behind_the_tunnel() -> None:
    conf = (Path(site.__file__).with_name("nginx-portal-static.conf")).read_text(encoding="utf-8")
    assert "absolute_redirect off;" in conf


def test_the_live_gateway_serves_the_same_app_link_files() -> None:
    import re

    live = (ROOT / "web-dashboard/docker/nginx.conf").read_text(encoding="utf-8")
    for name in ("assetlinks.json", "apple-app-site-association"):
        match = re.search(r"location = /\.well-known/" + re.escape(name) + r" \{\s*default_type application/json;\s*return 200 '([^']+)';", live)
        assert match, name
        expected = json.loads((ROOT / "deploy/mobile/well-known" / name).read_text(encoding="utf-8"))
        assert json.loads(match.group(1)) == expected
