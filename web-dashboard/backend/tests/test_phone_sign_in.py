"""Signing in with the mobile number an account registered with (Firebase SMS)."""

from __future__ import annotations

from datetime import UTC, datetime
from uuid import uuid4

import pytest
from fastapi import FastAPI
from httpx import ASGITransport, AsyncClient
from sqlalchemy import select

from app.api.v1.endpoints import identity as identity_endpoints
from app.api.v1.router import api_router
from app.core.auth import auth_service
from app.db.base import SessionLocal
from app.db.models import AuditEvent, OwnerControlRecord, RefreshSession, User, uuid_str
from app.db.seed import seed
from app.services.account_bans import identity_hmac
from app.services.free_tier import FREE_FIREBASE_UID_IDENTITY_DOMAIN, FREE_PHONE_IDENTITY_DOMAIN


async def _client() -> AsyncClient:
    app = FastAPI()
    app.include_router(api_router, prefix="/api/v1")
    return AsyncClient(
        transport=ASGITransport(app=app),
        base_url="http://test",
        headers={"X-AIOS-Auth-Channel": "public"},
    )


def _phone(suffix: str) -> str:
    return "+2010" + str(int(suffix[:12], 16))[-8:].rjust(8, "0")


async def _account_with_phone(suffix: str, phone: str, *, uid: str | None, by_uid: bool) -> str:
    async with SessionLocal() as session:
        user = await auth_service.register(
            session,
            email=f"phone-{suffix}@example.com",
            password=f"Strong!{suffix}",
            name="Phone User",
            organization_name=f"Phone {suffix}",
        )
        now = datetime.now(UTC)
        rows = [(FREE_PHONE_IDENTITY_DOMAIN, identity_hmac(phone))]
        if by_uid and uid:
            rows.append((FREE_FIREBASE_UID_IDENTITY_DOMAIN, identity_hmac(uid)))
        for domain, resource_id in rows:
            session.add(
                OwnerControlRecord(
                    id=uuid_str(),
                    domain=domain,
                    resource_id=resource_id,
                    status="reserved",
                    enabled=True,
                    payload={"user_id": user.id},
                    version=1,
                    created_at=now,
                    updated_at=now,
                )
            )
        await session.commit()
        return user.id


def _fake_verify(phone: str, uid: str):
    async def verify(_token: str, expected: str) -> dict:
        assert expected == phone
        return {"phone_number": phone, "firebase_uid": uid, "country_code": "EG"}

    return verify


@pytest.mark.asyncio
async def test_a_registered_number_signs_in_and_is_audited(monkeypatch: pytest.MonkeyPatch) -> None:
    await seed()
    suffix = uuid4().hex
    phone = _phone(suffix)
    uid = f"uid-{suffix}"
    user_id = await _account_with_phone(suffix, phone, uid=uid, by_uid=True)
    monkeypatch.setattr(identity_endpoints, "verify_firebase_phone_id_token", _fake_verify(phone, uid))

    async with await _client() as client:
        response = await client.post(
            "/api/v1/auth/firebase/phone/session",
            json={"id_token": "x" * 120, "phone_number": phone},
        )
    assert response.status_code == 200, response.text
    body = response.json()
    assert body["access_token"] and body["refresh_token"]
    assert body["user"]["id"] == user_id
    async with SessionLocal() as session:
        audit = await session.scalar(
            select(AuditEvent).where(AuditEvent.user_id == user_id, AuditEvent.action == "auth.phone_login")
        )
        assert audit is not None
        # The number is never written in clear text.
        assert phone not in str(audit.details)


@pytest.mark.asyncio
async def test_an_account_found_by_number_alone_still_signs_in(monkeypatch: pytest.MonkeyPatch) -> None:
    await seed()
    suffix = uuid4().hex
    phone = _phone(suffix)
    user_id = await _account_with_phone(suffix, phone, uid=None, by_uid=False)
    monkeypatch.setattr(identity_endpoints, "verify_firebase_phone_id_token", _fake_verify(phone, f"new-uid-{suffix}"))
    async with await _client() as client:
        response = await client.post(
            "/api/v1/auth/firebase/phone/session",
            json={"id_token": "x" * 120, "phone_number": phone},
        )
    assert response.status_code == 200, response.text
    assert response.json()["user"]["id"] == user_id


@pytest.mark.asyncio
async def test_an_unknown_number_is_sent_to_registration(monkeypatch: pytest.MonkeyPatch) -> None:
    await seed()
    suffix = uuid4().hex
    phone = _phone(suffix)
    monkeypatch.setattr(identity_endpoints, "verify_firebase_phone_id_token", _fake_verify(phone, f"uid-{suffix}"))
    async with await _client() as client:
        response = await client.post(
            "/api/v1/auth/firebase/phone/session",
            json={"id_token": "x" * 120, "phone_number": phone},
        )
    assert response.status_code == 409
    assert response.json()["detail"]["code"] == "ACCOUNT_REGISTRATION_REQUIRED"


@pytest.mark.asyncio
async def test_a_suspended_account_gets_no_session(monkeypatch: pytest.MonkeyPatch) -> None:
    await seed()
    suffix = uuid4().hex
    phone = _phone(suffix)
    uid = f"uid-{suffix}"
    user_id = await _account_with_phone(suffix, phone, uid=uid, by_uid=True)
    async with SessionLocal() as session:
        user = await session.get(User, user_id)
        assert user is not None
        user.status = "suspended"
        await session.commit()
    monkeypatch.setattr(identity_endpoints, "verify_firebase_phone_id_token", _fake_verify(phone, uid))
    async with await _client() as client:
        response = await client.post(
            "/api/v1/auth/firebase/phone/session",
            json={"id_token": "x" * 120, "phone_number": phone},
        )
    assert response.status_code == 403
    async with SessionLocal() as session:
        sessions = (await session.scalars(select(RefreshSession).where(RefreshSession.user_id == user_id))).all()
        assert sessions == []


def test_the_gateway_rate_limits_phone_sign_in_like_password_sign_in() -> None:
    from pathlib import Path

    conf = (Path(__file__).resolve().parents[1].parent / "docker" / "nginx.conf").read_text()
    assert "firebase/social/session|firebase/phone/session|passkeys/authentication/" in conf
