"""P-03c: passkeys made by the native Android app carry an android:apk-key-hash origin."""

from __future__ import annotations

import base64

import pytest
from app.core.config import Settings, settings
from app.services import passkeys

RELEASE_SHA256 = "E5:F9:0E:46:83:83:11:25:AC:D2:75:9B:14:77:84:0E:47:82:2D:0B:3C:99:8A:23:57:32:B4:69:43:5E:DA:74"


def _origin(fingerprint: str) -> str:
    raw = bytes.fromhex(fingerprint.replace(":", ""))
    return "android:apk-key-hash:" + base64.urlsafe_b64encode(raw).rstrip(b"=").decode()


def test_the_release_key_origin_is_accepted_next_to_the_web_origins(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(settings, "PASSKEY_ALLOWED_ORIGINS", ["https://vip-e.net"])
    monkeypatch.setattr(settings, "PASSKEY_ANDROID_CERT_SHA256", [RELEASE_SHA256.replace(":", "")])
    assert passkeys.expected_origins() == ["https://vip-e.net", _origin(RELEASE_SHA256)]
    origin = passkeys.expected_origins()[1]
    # base64url of the 32 raw bytes, without padding, as Android writes it.
    assert origin.startswith("android:apk-key-hash:") and len(origin) == len("android:apk-key-hash:") + 43
    assert "=" not in origin


def test_the_default_is_the_release_key_and_bad_fingerprints_are_refused() -> None:
    assert Settings().PASSKEY_ANDROID_CERT_SHA256 == [RELEASE_SHA256.replace(":", "")]
    with pytest.raises(ValueError):
        Settings(PASSKEY_ANDROID_CERT_SHA256=["not-a-fingerprint"])


@pytest.mark.asyncio
async def test_registration_and_login_check_the_android_origin(monkeypatch: pytest.MonkeyPatch) -> None:
    seen: list[object] = []

    def fake_verify(**kwargs):
        seen.append(kwargs["expected_origin"])
        raise ValueError("stop after the origin check")

    async def fake_consume(*args, **kwargs):
        return b"challenge"

    monkeypatch.setattr(passkeys, "verify_registration_response", fake_verify)
    monkeypatch.setattr(passkeys, "verify_authentication_response", fake_verify)
    monkeypatch.setattr(passkeys, "_consume_ceremony", fake_consume)
    monkeypatch.setattr(settings, "PASSKEY_ENABLED", True)

    class User:
        id = "u1"

    class Session:
        async def scalar(self, *args, **kwargs):
            class Row:
                credential_id = "Y3JlZA"
                public_key = "AA"
                sign_count = 0
                user_id = "u1"
            return Row()

    with pytest.raises(Exception):
        await passkeys.verify_registration(Session(), User(), ceremony_id="c", credential={}, nickname="n")
    with pytest.raises(Exception):
        await passkeys.verify_authentication(Session(), ceremony_id="c", credential={"id": "Y3JlZA", "rawId": "Y3JlZA"})
    assert len(seen) == 2 and all(_origin(RELEASE_SHA256) in origins for origins in seen)
