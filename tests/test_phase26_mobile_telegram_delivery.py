from __future__ import annotations

import json
from pathlib import Path

from aios.ios import IOSRelease, IOSReleaseManager, IOSReleaseStage
from aios.ios_app import IOSDevice, IOSDeviceRegistry
from aios.mobile.android import AndroidRelease, AndroidReleaseManager, ReleaseChannel
from aios.telegram_bot import TelegramIdentityService, TelegramWebhookService

ROOT = Path(__file__).resolve().parents[1]


def test_mobile_and_telegram_packages_live_under_the_installed_src_tree() -> None:
    expected = (
        ROOT / "src/aios/ios",
        ROOT / "src/aios/ios_app",
        ROOT / "src/aios/mobile/android",
        ROOT / "src/aios/telegram_bot",
    )
    assert all(path.is_dir() for path in expected)
    assert not (ROOT / "aios/ios").exists()
    assert not (ROOT / "aios/ios_app").exists()
    assert not (ROOT / "aios/mobile/android").exists()
    assert not (ROOT / "aios/telegram_bot").exists()


def test_existing_mobile_release_and_security_contracts_remain_importable() -> None:
    android = AndroidReleaseManager()
    internal = android.publish(
        AndroidRelease("1.0.0", 1, "a" * 64, ReleaseChannel.INTERNAL)
    )
    beta = android.promote(internal.version_code, ReleaseChannel.BETA)
    assert beta.channel is ReleaseChannel.BETA

    ios = IOSReleaseManager()
    ios.create(IOSRelease("ios-1", "1.0.0", 1))
    assert ios.promote("ios-1", IOSReleaseStage.TESTFLIGHT).stage is IOSReleaseStage.TESTFLIGHT

    registry = IOSDeviceRegistry()
    registry.register(IOSDevice("device-1", "owner-1", "apns", "1.0.0", "18"))
    assert len(registry.active_for_owner("owner-1")) == 1

    identities = TelegramIdentityService()
    link = identities.issue_link_token("owner-1")
    assert identities.link(token=link.token, telegram_user_id="100").active is True
    webhook = TelegramWebhookService(secret_token="0123456789abcdef")
    assert webhook.verify("0123456789abcdef") is True


def test_native_android_release_is_https_only_and_keeps_keys_out_of_git() -> None:
    # The Flutter app (app/) replaced the old WebView wrapper in mobile/.
    manifest = (ROOT / "app/android/app/src/main/AndroidManifest.xml").read_text(
        encoding="utf-8"
    )
    gradle = (ROOT / "app/android/app/build.gradle.kts").read_text(encoding="utf-8")
    ignore = (ROOT / "app/.gitignore").read_text(encoding="utf-8")

    assert 'android:usesCleartextTraffic="false"' in manifest
    assert 'android:allowBackup="false"' in manifest
    assert "android:networkSecurityConfig" in manifest
    assert 'applicationId = "net.vipe.aionex"' in gradle
    assert "minSdk = 27" in gradle
    assert "*.jks" in ignore and "*.keystore" in ignore and "key.properties" in ignore
    assert not list((ROOT / "app/android").rglob("*.jks"))
    assert not list((ROOT / "app/android").rglob("*.keystore"))
    assert not (ROOT / "mobile").exists()


def test_native_ios_source_has_app_links_without_committed_signing_material() -> None:
    project = (ROOT / "app/ios/Runner.xcodeproj/project.pbxproj").read_text(
        encoding="utf-8"
    )
    entitlements = (ROOT / "app/ios/Runner/Runner.entitlements").read_text(
        encoding="utf-8"
    )
    assert "PRODUCT_BUNDLE_IDENTIFIER = net.vipe.aionex;" in project
    assert "applinks:ai.vip-e.net" in entitlements
    assert "webcredentials:vip-e.net" in entitlements
    assert not list((ROOT / "app/ios").rglob("*.p12"))
    assert not list((ROOT / "app/ios").rglob("*.mobileprovision"))


def test_pwa_manifest_service_worker_and_icons_are_delivery_ready() -> None:
    manifest = json.loads(
        (ROOT / "vip-frontend/public/manifest.webmanifest").read_text(encoding="utf-8")
    )
    service_worker = (ROOT / "vip-frontend/public/sw.js").read_text(encoding="utf-8")
    layout = (ROOT / "vip-frontend/src/app/[locale]/layout.tsx").read_text(
        encoding="utf-8"
    )
    assert manifest["display"] == "standalone"
    assert manifest["start_url"] == "/ar/"
    assert {item["sizes"] for item in manifest["icons"]} >= {"192x192", "512x512"}
    assert (ROOT / "vip-frontend/public/icons/aionex-180.png").is_file()
    assert (ROOT / "vip-frontend/public/icons/aionex-192.png").is_file()
    assert (ROOT / "vip-frontend/public/icons/aionex-512.png").is_file()
    assert 'url.pathname.startsWith("/api/")' in service_worker
    assert "PwaRegister" in layout


def test_telegram_delivery_is_optional_allowlisted_and_secret_file_based() -> None:
    worker = (
        ROOT / "web-dashboard/backend/app/services/telegram_worker.py"
    ).read_text(encoding="utf-8")
    compose = (ROOT / "web-dashboard/docker-compose.production.yml").read_text(
        encoding="utf-8"
    )
    assert "AIOS_TELEGRAM_ALLOWED_USERS" in worker
    assert "AIOS_TELEGRAM_BOT_TOKEN_FILE" in worker
    assert "not-allowlisted" in worker
    assert 'profiles: ["telegram"]' in compose
    assert "/run/operator-secrets/telegram-bot-token:ro" in compose
    assert "TELEGRAM_BOT_TOKEN=" not in compose
