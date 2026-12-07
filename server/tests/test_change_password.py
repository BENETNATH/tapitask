"""Changement de mot de passe self-service (POST /auth/change-password) —
spec 2026-12-07-change-password.md.

Règles : même règle que register (10–128 caractères + blacklist
`COMMON_PASSWORDS`), 401 générique si le mot de passe actuel est faux,
400 si le nouveau est rejeté (court / blacklisté / identique). Révocation :
TOUS les refresh tokens du compte (y compris la session courante) + de
nouveaux tokens émis pour la session courante (MD-2)."""

from __future__ import annotations

import pytest
from app.main import app
from httpx import ASGITransport, AsyncClient

OLD = "LongPassw0rd!x"
NEW = "NouveauPassw0rd!x"


@pytest.fixture
async def client():
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as c:
        yield c


async def register(client: AsyncClient, email: str, password: str = OLD):
    r = await client.post("/auth/register", json={"email": email, "password": password})
    assert r.status_code == 201, r.text
    return r.json()


def auth_headers(tokens: dict) -> dict:
    return {"Authorization": f"Bearer {tokens['access_token']}"}


async def _change(client, tokens, current: str, new: str):
    return await client.post(
        "/auth/change-password",
        json={"current_password": current, "new_password": new},
        headers=auth_headers(tokens),
    )


@pytest.mark.asyncio
async def test_change_password_success_rotates_sessions(client):
    """MD-2 : 200 + nouveaux tokens pour la session courante ; TOUS les
    anciens refresh (session courante comprise + « autre appareil ») sont
    révoqués ; le nouveau mot de passe marche, l'ancien est refusé."""
    tokens = await register(client, "cp1@example.com")
    # Un second login = une second refresh token (« autre appareil »).
    other = await client.post(
        "/auth/login", json={"email": "cp1@example.com", "password": OLD}
    )
    assert other.status_code == 200
    other_refresh = other.json()["refresh_token"]

    r = await _change(client, tokens, OLD, NEW)
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["access_token"] and body["refresh_token"]
    assert body["token_type"] == "bearer"
    assert body["refresh_token"] != other_refresh, "nouveaux tokens émis"

    # Les DEUX anciens refresh sont révoqués (y compris celui d'origine).
    for stale in (tokens["refresh_token"], other_refresh):
        r = await client.post("/auth/refresh", json={"refresh_token": stale})
        assert r.status_code == 401, "refresh révoqué après changement de mdp"
    # Le nouveau refresh de la session courante fonctionne.
    r = await client.post(
        "/auth/refresh", json={"refresh_token": body["refresh_token"]}
    )
    assert r.status_code == 200

    # Hash écrit : nouveau mdp OK, ancien refusé.
    r = await client.post(
        "/auth/login", json={"email": "cp1@example.com", "password": OLD}
    )
    assert r.status_code == 401
    r = await client.post(
        "/auth/login", json={"email": "cp1@example.com", "password": NEW}
    )
    assert r.status_code == 200


@pytest.mark.asyncio
async def test_change_password_wrong_current_401(client):
    """MD-4 : current faux → 401 générique (même détail que le login —
    pas d'oracle) ; rien ne change (hash + session intacts)."""
    tokens = await register(client, "cp2@example.com")
    r = await _change(client, tokens, "MauvaisMdp!xxxx", NEW)
    assert r.status_code == 401
    login_fail = await client.post(
        "/auth/login", json={"email": "cp2@example.com", "password": "MauvaisMdp!xxxx"}
    )
    assert login_fail.status_code == 401
    assert r.json()["detail"] == login_fail.json()["detail"], "401 générique uniforme"

    # Hash inchangé, refresh toujours valide.
    r = await client.post(
        "/auth/login", json={"email": "cp2@example.com", "password": OLD}
    )
    assert r.status_code == 200
    r = await client.post(
        "/auth/refresh", json={"refresh_token": tokens["refresh_token"]}
    )
    assert r.status_code == 200


@pytest.mark.asyncio
async def test_change_password_weak_new_400(client):
    """MD-3/MD-4 : nouveau rejeté → 400 (même règle que register : trop
    court, blacklisté, trop long, identique à l'actuel) ; rien n'est écrit."""
    tokens = await register(client, "cp3@example.com")
    rejected = [
        ("court123", "trop court (<10)"),
        ("password123", "blacklisté"),
        ("motdepasse123", "blacklisté"),
        ("x" * 200, "trop long (>128)"),
        (OLD, "identique à l'actuel"),
    ]
    for new, why in rejected:
        r = await _change(client, tokens, OLD, new)
        assert r.status_code == 400, (why, r.status_code, r.text)

    # Aucun effet de bord : l'ancien mdp marche toujours.
    r = await client.post(
        "/auth/login", json={"email": "cp3@example.com", "password": OLD}
    )
    assert r.status_code == 200


@pytest.mark.asyncio
async def test_change_password_requires_auth(client):
    """Guard bearer : sans credentials → 401, rien n'est modifié."""
    await register(client, "cp4@example.com")
    r = await client.post(
        "/auth/change-password",
        json={"current_password": OLD, "new_password": NEW},
    )
    assert r.status_code == 401
    r = await client.post(
        "/auth/login", json={"email": "cp4@example.com", "password": OLD}
    )
    assert r.status_code == 200
