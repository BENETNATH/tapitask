from __future__ import annotations

import os

os.environ.setdefault("TEST_ENV", "1")
os.environ.setdefault("JWT_SECRET", "test-0123456789abcdef0123456789abcdef")
os.environ.setdefault("DATABASE_URL", "sqlite+aiosqlite:///:memory:")

import pytest
from app.main import app
from httpx import ASGITransport, AsyncClient


@pytest.fixture
async def client():
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as c:
        yield c


@pytest.mark.asyncio
async def test_security_headers_on_health(client):
    """MD-4 : l'API JSON pose nosniff + CORP sur toutes les réponses
    (findings ZAP API) — ni CSP ni frame headers."""
    r = await client.get("/health")
    assert r.status_code == 200
    assert r.headers["x-content-type-options"] == "nosniff"
    assert r.headers["cross-origin-resource-policy"] == "same-origin"
