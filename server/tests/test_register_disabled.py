"""Spec 2026-12-07 §3 — flag serveur DISABLE_REGISTRATION.

Quand le flag est vrai, POST /auth/register répond 403 avec un message clair
(corps JSON {"detail": ...}) au lieu de créer un compte. Flag absent/faux →
comportement inchangé (non-régression couverte par la suite auth existante).
"""

from __future__ import annotations

import logging

import pytest
from app.config import settings
from app.db import SessionLocal
from app.main import app
from app.models import User
from httpx import ASGITransport, AsyncClient
from sqlalchemy import select


@pytest.fixture
async def client():
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as c:
        yield c


async def _user_count(email: str) -> int:
    async with SessionLocal() as session:
        result = await session.execute(select(User).where(User.email == email))
        return len(result.scalars().all())


@pytest.mark.asyncio
async def test_register_refused_403_when_flag_true(client, monkeypatch, caplog):
    """Flag vrai → 403 + message FR clair, aucun compte créé."""
    monkeypatch.setattr(settings, "DISABLE_REGISTRATION", True)
    email = "desactive@example.com"
    with caplog.at_level(logging.INFO, logger="tapitask"):
        r = await client.post(
            "/auth/register", json={"email": email, "password": "Passw0rd!x"}
        )
    assert r.status_code == 403, r.text
    assert r.json() == {"detail": "L'inscription est désactivée sur cette instance."}
    assert await _user_count(email) == 0, "aucun compte ne doit être créé"
    # Log INFO avec la clé client, sans email ni header versé.
    logs = [rec.getMessage() for rec in caplog.records if rec.levelno == logging.INFO]
    assert any("register refused (DISABLE_REGISTRATION)" in m for m in logs), logs
    assert not any(email in m for m in logs), "l'email ne doit pas fuir dans le log"


@pytest.mark.asyncio
async def test_register_ok_when_flag_false(client, monkeypatch):
    """Flag explicitement faux → register inchangé (201 + tokens)."""
    monkeypatch.setattr(settings, "DISABLE_REGISTRATION", False)
    email = "active@example.com"
    r = await client.post(
        "/auth/register", json={"email": email, "password": "Passw0rd!x"}
    )
    assert r.status_code == 201, r.text
    body = r.json()
    assert body.get("access_token"), "un compte frais doit obtenir des tokens"
    assert await _user_count(email) == 1


@pytest.mark.asyncio
async def test_register_ok_when_flag_absent(client):
    """Flag absent de l'env (défaut false) → register inchangé."""
    email = "absent@example.com"
    r = await client.post(
        "/auth/register", json={"email": email, "password": "Passw0rd!x"}
    )
    assert r.status_code == 201, r.text
    assert await _user_count(email) == 1
