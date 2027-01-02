"""2026-12-25 (L-01 live check): a forged App Store notification answered 500.

POST /api/v1/billing/mobile-store/notifications/app-store with a well-formed but forged
signedPayload: the Apple verifier correctly raised VerificationException, but nothing
caught it, so the API answered 500 INTERNAL_ERROR. A rejected signature is the
caller's fault: answer 400 with a fixed message, never 500 and never library details.
"""
from __future__ import annotations

import asyncio
import base64

import pytest
from appstoreserverlibrary.signed_data_verifier import VerificationException, VerificationStatus
from fastapi import HTTPException

from app.api.v1.endpoints import mobile_store_billing as endpoint
from app.services import mobile_store_billing as service



def _b64(raw: bytes) -> str:
    return base64.urlsafe_b64encode(raw).decode().rstrip("=")


# Built at runtime (no token-shaped literal in the repository): header.payload.signature, all fake.
FORGED = ".".join((_b64(b'{"alg":"ES256"}'), _b64(b'{"fake":true}'), _b64(b"not-a-signature")))


class _RejectingVerifier:
    def verify_and_decode_notification(self, signed_payload):
        raise VerificationException(VerificationStatus.VERIFICATION_FAILURE)


def test_forged_app_store_notification_is_rejected_with_400(monkeypatch):
    monkeypatch.setattr(service, "_apple_verifier", lambda: _RejectingVerifier())
    request = endpoint.AppStoreNotificationRequest(signedPayload=FORGED)
    with pytest.raises(HTTPException) as caught:
        asyncio.run(endpoint.app_store_notification(request, session=object()))
    assert caught.value.status_code == 400
    assert "VERIFICATION" not in str(caught.value.detail)


def test_unconfigured_store_still_answers_503(monkeypatch):
    def unavailable():
        raise service.StoreVerificationUnavailable("Apple root certificates are not configured")

    monkeypatch.setattr(service, "_apple_verifier", unavailable)
    request = endpoint.AppStoreNotificationRequest(signedPayload=FORGED)
    with pytest.raises(HTTPException) as caught:
        asyncio.run(endpoint.app_store_notification(request, session=object()))
    assert caught.value.status_code == 503
