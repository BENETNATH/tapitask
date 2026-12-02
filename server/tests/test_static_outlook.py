"""Montage statique /outlook (spec 2026-12-02 §1) : GET /outlook/ → 200 HTML,
fichier connu → 200, absent → 404.

Le dossier statique est résolu par l'env OUTLOOK_STATIC_DIR (défaut image :
/outlook), sinon repli sur addins/outlook du repo, sinon pas de montage.
conftest pinné l'env vers le repo avant l'import de app.main.
"""

from __future__ import annotations

import pytest  # noqa: E402
from app.main import app
from httpx import ASGITransport, AsyncClient  # noqa: E402


@pytest.fixture
async def client():
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as c:
        yield c


@pytest.mark.asyncio
async def test_outlook_index_served(client):
    r = await client.get("/outlook/")
    assert r.status_code == 200
    assert "text/html" in r.headers["content-type"]
    assert "Tapitask" in r.text


@pytest.mark.asyncio
async def test_outlook_known_file_served(client):
    r = await client.get("/outlook/manifest.json")
    assert r.status_code == 200
    assert "application/json" in r.headers["content-type"]
    assert "TaskPane" in r.text


@pytest.mark.asyncio
async def test_outlook_missing_file_404(client):
    r = await client.get("/outlook/does-not-exist.html")
    assert r.status_code == 404
