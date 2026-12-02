from __future__ import annotations

import asyncio
import json
from datetime import datetime, timezone
from uuid import uuid4

import pytest
from httpx import ASGITransport, AsyncClient

from app import mcp_http
from app.main import app


@pytest.fixture
async def client():
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as c:
        yield c


async def register(client, email):
    r = await client.post("/auth/register", json={"email": email, "password": "LongPassw0rd!x"})
    assert r.status_code == 201, r.text
    return {"Authorization": f"Bearer {r.json()['access_token']}"}


async def make_key(client, headers, **fields):
    r = await client.post("/api-keys", json={"name": "k", **fields}, headers=headers)
    assert r.status_code == 201, r.text
    key = r.json()
    return {"Authorization": f"Bearer {key['key']}"}, key["id"]


async def make_list(client, headers, title):
    r = await client.post("/lists", json={"title": title}, headers=headers)
    assert r.status_code == 201, r.text
    return r.json()["id"]


@pytest.mark.asyncio
@pytest.mark.parametrize("read_only", [True, False])
async def test_api_key_cannot_manage_account_or_credentials(client, read_only):
    h = await register(client, f"account-boundary-{read_only}@example.com")
    kh, kid = await make_key(client, h, read_only=read_only)
    for method, path, body in [
        ("GET", "/auth/me", None),
        ("PATCH", "/auth/me", {"settings": {"a": 1}}),
        ("POST", "/auth/totp/setup", None),
        ("POST", "/auth/totp/enable", {"code": "000000", "disable": True}),
        ("GET", "/api-keys", None),
        ("POST", "/api-keys", {"name": "replacement"}),
        ("DELETE", f"/api-keys/{kid}", None),
    ]:
        r = await client.request(method, path, headers=kh, json=body)
        assert r.status_code == 403, (method, path, r.status_code, r.text)
    assert (await client.get("/lists", headers=kh)).status_code == 200
    assert (await client.get("/auth/me", headers=h)).status_code == 200
    assert (await client.patch("/auth/me", headers=h,
                              json={"settings": {"a": 1}})).status_code == 200
    assert (await client.get("/api-keys", headers=h)).status_code == 200
    assert (await client.delete(f"/api-keys/{kid}", headers=h)).status_code == 204
    assert (await client.get("/lists", headers=kh)).status_code == 401


@pytest.mark.asyncio
async def test_admin_api_key_never_inherits_admin(client):
    from app.config import settings
    from app.main import ensure_admin_user

    old = settings.ADMIN_EMAIL, settings.ADMIN_PASSWORD
    try:
        settings.ADMIN_EMAIL = "admin-key-boundary@example.com"
        settings.ADMIN_PASSWORD = "AdminLongPass1!"
        assert await ensure_admin_user()
        r = await client.post("/auth/login", json={"email": settings.ADMIN_EMAIL,
                                                   "password": settings.ADMIN_PASSWORD})
        assert r.status_code == 200, r.text
        h = {"Authorization": f"Bearer {r.json()['access_token']}"}
        assert (await client.get("/admin/users", headers=h)).status_code == 200
        assert (await client.get("/admin/audit", headers=h)).status_code == 200
        for read_only in (True, False):
            kh, _ = await make_key(client, h, read_only=read_only)
            assert (await client.get("/admin/users", headers=kh)).status_code == 403
            assert (await client.get("/admin/audit", headers=kh)).status_code == 403
            assert (await client.post("/admin/users", headers=kh, json={
                "email": "never-created@example.com", "password": "NeverCreated123!"
            })).status_code == 403
    finally:
        settings.ADMIN_EMAIL, settings.ADMIN_PASSWORD = old


@pytest.mark.asyncio
async def test_scoped_key_rest_and_sync_boundaries(client):
    h = await register(client, "scope-boundary@example.com")
    l1 = await make_list(client, h, "Allowed")
    l2 = await make_list(client, h, "Other")
    kh, _ = await make_key(client, h, list_scope=l1, read_only=False)
    assert [row["id"] for row in (await client.get("/lists", headers=kh)).json()] == [l1]
    for method, path, body in [
        ("POST", "/lists", {"title": "Forbidden"}),
        ("PATCH", f"/lists/{l1}", {"title": "Forbidden"}),
        ("DELETE", f"/lists/{l1}", None),
        ("GET", f"/lists/{l1}/members", None),
        ("POST", f"/lists/{l1}/members", {"email": "someone@example.com", "role": "editor"}),
        ("POST", f"/lists/{l1}/invites", {"hours": 24}),
        ("POST", f"/lists/invites/{uuid4()}/accept", None),
        ("GET", f"/lists/{l1}/hooks", None),
        ("POST", f"/lists/{l1}/hooks", {"url": "https://example.com/hook"}),
        ("DELETE", f"/lists/{l1}/hooks/{uuid4()}", None),
        ("GET", f"/lists/{l2}/items", None),
    ]:
        r = await client.request(method, path, headers=kh, json=body)
        assert r.status_code == 403, (method, path, r.status_code, r.text)
    # The sync route must not bypass the REST list-management restrictions.
    events = [
        {"kind": "list.create", "id": str(uuid4()), "list_id": l1, "label": "Forbidden"},
        {"kind": "list.rename", "id": l1, "list_id": l1, "label": "Forbidden"},
        {"kind": "list.delete", "id": l1, "list_id": l1},
    ]
    stamp = datetime.now(timezone.utc).isoformat()
    for event in events:
        event["updated_at"] = stamp
    r = await client.post("/sync", headers=kh, json={"events": events})
    assert r.status_code == 200, r.text
    assert set(r.json()["rejected"]) == {e["id"] for e in events}
    assert [row["title"] for row in (await client.get("/lists", headers=kh)).json()] == ["Allowed"]

    r = await client.post(f"/lists/{l1}/items", headers=kh, json={"label": "Task"})
    assert r.status_code == 201, r.text
    item_id = r.json()[0]["id"]
    r = await client.patch(f"/lists/{l1}/items/{item_id}", headers=kh, json={"done": True})
    assert r.status_code == 200 and r.json()[0]["done"]
    ro, _ = await make_key(client, h, list_scope=l1, read_only=True)
    assert (await client.get(f"/lists/{l1}/items", headers=ro)).status_code == 200
    assert (await client.post(f"/lists/{l1}/items", headers=ro, json={"label": "No"})).status_code == 403


@pytest.mark.asyncio
async def test_mcp_scope_and_session_credential_isolation(client):
    h = await register(client, "mcp-boundary@example.com")
    l1 = await make_list(client, h, "Allowed")
    await make_list(client, h, "Other")
    user_id = (await client.get("/auth/me", headers=h)).json()["id"]
    k1, kid1 = await make_key(client, h, list_scope=l1)
    k2, kid2 = await make_key(client, h, list_scope=l1)
    q1, q2, qjwt = asyncio.Queue(), asyncio.Queue(), asyncio.Queue()
    mcp_http._sessions.update({
        "boundary-1": mcp_http._Session(user_id=user_id, queue=q1, api_key_id=kid1),
        "boundary-2": mcp_http._Session(user_id=user_id, queue=q2, api_key_id=kid2),
        "boundary-jwt": mcp_http._Session(user_id=user_id, queue=qjwt),
    })
    payload = {"jsonrpc": "2.0", "id": 1, "method": "tools/call",
               "params": {"name": "list_lists", "arguments": {}}}
    try:
        for headers, sid in ((k1, "boundary-2"), (k1, "boundary-jwt"),
                             (h, "boundary-1"), (k2, "boundary-1")):
            r = await client.post(f"/mcp/messages?sessionId={sid}", headers=headers, json=payload)
            assert r.status_code == 404, r.text
        # Legacy fallback is credential-bound, too.
        r = await client.post("/mcp/messages", headers=k1, json=payload)
        assert r.status_code == 200, r.text
        reply = await asyncio.wait_for(q1.get(), timeout=2)
        assert q2.empty() and qjwt.empty()
        rows = json.loads(reply["result"]["content"][0]["text"])
        assert [row["id"] for row in rows] == [l1]
        assert (await client.delete(f"/api-keys/{kid1}", headers=h)).status_code == 204
        r = await client.post("/mcp/messages?sessionId=boundary-1", headers=k1, json=payload)
        assert r.status_code == 401
    finally:
        for sid in ("boundary-1", "boundary-2", "boundary-jwt"):
            mcp_http._sessions.pop(sid, None)
