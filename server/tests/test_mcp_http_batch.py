"""Audit C2.11 — mcp_http add_items : un seul commit de fin + un seul
notify_list par tool call (et non par ligne), validation C1.1b
(null byte, label ≤ 2000) → erreur paramètre JSON-RPC -32602.

spec 2026-12-02 §1 (MD-3) : les 8 nouveaux outils MCP (create_list,
patch_list, delete_list, add_item, update_item, delete_item, clear_done,
search_items) — happy paths, refus viewer/read_only, list_scope, parité
spawn récurrence, « item not found » en résultat isError.
"""

from __future__ import annotations

import asyncio
import json

import pytest
from app.main import app
from httpx import ASGITransport, AsyncClient


@pytest.fixture
async def client():
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as c:
        yield c


async def register(client: AsyncClient, email: str):
    r = await client.post(
        "/auth/register", json={"email": email, "password": "LongPassw0rd!x"}
    )
    assert r.status_code == 201, r.text
    return r.json()


def auth_headers(tokens: dict) -> dict:
    return {"Authorization": f"Bearer {tokens['access_token']}"}


async def _bridge(email: str, queue):
    from app.db import SessionLocal
    from app.models import User
    from sqlalchemy import select

    from app import mcp_http

    async with SessionLocal() as s:
        user_id = (
            (await s.execute(select(User).where(User.email == email))).scalar_one().id
        )
    mcp_http._sessions["batch"] = mcp_http._Session(user_id=str(user_id), queue=queue)


async def _call(client, h, q, name, arguments, req_id=1):
    r = await client.post(
        "/mcp/messages",
        params={"sessionId": "batch"},
        json={
            "jsonrpc": "2.0",
            "id": req_id,
            "method": "tools/call",
            "params": {"name": name, "arguments": arguments},
        },
        headers=h,
    )
    assert r.status_code == 200, r.text
    return await asyncio.wait_for(q.get(), timeout=2.0)


@pytest.mark.asyncio
async def test_add_items_one_commit_one_notify(client, monkeypatch):
    """N lignes → 1 commit + 1 notify_list (et non N commits + N notify)."""
    from sqlalchemy.ext.asyncio import AsyncSession

    commits = []
    original = AsyncSession.commit

    async def spy_commit(self, *a, **k):
        commits.append(1)
        return await original(self, *a, **k)

    monkeypatch.setattr(AsyncSession, "commit", spy_commit)

    import app.events as ev

    notifies = []

    async def spy_notify(*a, **k):
        notifies.append((a, k))

    monkeypatch.setattr(ev, "notify_list", spy_notify)

    tokens = await register(client, "mcpbatch@example.com")
    h = auth_headers(tokens)
    lid = (await client.post("/lists", json={"title": "B"}, headers=h)).json()["id"]
    q = asyncio.Queue()
    await _bridge("mcpbatch@example.com", q)
    try:
        commits.clear()
        notifies.clear()
        reply = await _call(
            client, h, q, "add_items", {"list_id": lid, "text": "thé\nsucre\nlait"}
        )
        assert "error" not in reply, reply
        created = json.loads(reply["result"]["content"][0]["text"])["created"]
        assert len(created) == 3

        items = (await client.get(f"/lists/{lid}/items", headers=h)).json()
        assert {i["label"] for i in items} == {"thé", "sucre", "lait"}
        assert len(commits) == 1, f"{len(commits)} commits (attendu : 1)"
        assert len(notifies) == 1, f"{len(notifies)} notify (attendu : 1)"
    finally:
        from app import mcp_http

        mcp_http._sessions.pop("batch", None)


@pytest.mark.asyncio
async def test_internal_error_does_not_leak_raw_exception(client):
    """SEC-F3 : une exception inattendue côté serveur (ni ValueError, ni
    HTTPException, ni KeyError) répond -32603 « Internal error » — le
    texte brut de l'exception Python ne fuite PAS au client."""
    tokens = await register(client, "mcperr@example.com")
    h = auth_headers(tokens)
    q = asyncio.Queue()
    await _bridge("mcperr@example.com", q)
    try:
        # list_id = objet JSON (pas une chaîne) → AttributeError dans _uuid()
        reply = await _call(
            client,
            h,
            q,
            "get_list",
            {"list_id": {"x": 1}},
        )
        assert reply.get("error", {}).get("code") == -32603, reply
        message = reply["error"]["message"]
        assert message == "Internal error", reply
        assert "no attribute" not in message, "fuite du message d'exception"
    finally:
        from app import mcp_http

        mcp_http._sessions.pop("batch", None)


@pytest.mark.asyncio
async def test_check_item_sets_completed_at(client):
    """QUAL-SRV-1 : check_item pose completed_at sur la transition
    not-done -> done et le remets à None sur done -> not-done — même
    sémantique que REST patch_item."""
    tokens = await register(client, "mcpdone@example.com")
    h = auth_headers(tokens)
    lid = (await client.post("/lists", json={"title": "D"}, headers=h)).json()["id"]
    item = (
        await client.post(f"/lists/{lid}/items", json={"label": "tâche"}, headers=h)
    ).json()[0]
    q = asyncio.Queue()
    await _bridge("mcpdone@example.com", q)
    try:
        reply = await _call(
            client,
            h,
            q,
            "check_item",
            {"list_id": lid, "item_id": item["id"], "done": True},
        )
        assert "error" not in reply, reply
        items = (await client.get(f"/lists/{lid}/items", headers=h)).json()
        assert items[0]["completed_at"] is not None, (
            "completed_at posé sur la transition not-done -> done"
        )

        reply = await _call(
            client,
            h,
            q,
            "check_item",
            {"list_id": lid, "item_id": item["id"], "done": False},
        )
        assert "error" not in reply, reply
        items = (await client.get(f"/lists/{lid}/items", headers=h)).json()
        assert items[0]["completed_at"] is None, (
            "completed_at remis à None sur done -> not-done"
        )
    finally:
        from app import mcp_http

        mcp_http._sessions.pop("batch", None)


# --- spec 2026-12-02 §1 (MD-3) : les 8 nouveaux outils ----------------------


def _text(reply) -> str:
    """Résultat d'outil réussi (pas une erreur JSON-RPC, pas un isError)."""
    assert "result" in reply and not reply["result"].get("isError"), reply
    return reply["result"]["content"][0]["text"]


def _error(reply) -> str:
    """Résultat d'outil isError (refus accès / introuvable) — pas d'error."""
    assert reply.get("result", {}).get("isError") is True, reply
    return reply["result"]["content"][0]["text"]


async def _api_key(client, h, **kwargs) -> dict:
    r = await client.post("/api-keys", json={"name": "k", **kwargs}, headers=h)
    assert r.status_code == 201, r.text
    return {"Authorization": f"Bearer {r.json()['key']}"}


def _pop_session():
    from app import mcp_http

    mcp_http._sessions.pop("batch", None)


@pytest.mark.asyncio
async def test_tools_list_returns_full_toolset(client):
    """Wire inchangé : les 5 outils existants + les 8 nouveaux (MD-3)."""
    tokens = await register(client, "mcpfull@example.com")
    h = auth_headers(tokens)
    q = asyncio.Queue()
    await _bridge("mcpfull@example.com", q)
    try:
        r = await client.post(
            "/mcp/messages",
            params={"sessionId": "batch"},
            json={"jsonrpc": "2.0", "id": 7, "method": "tools/list"},
            headers=h,
        )
        assert r.status_code == 200, r.text
        reply = await asyncio.wait_for(q.get(), timeout=2.0)
        names = {t["name"] for t in reply["result"]["tools"]}
        assert names == {
            "list_lists",
            "get_list",
            "get_summary",
            "add_items",
            "check_item",
            "create_list",
            "patch_list",
            "delete_list",
            "add_item",
            "update_item",
            "delete_item",
            "clear_done",
            "search_items",
        }
    finally:
        _pop_session()


@pytest.mark.asyncio
async def test_create_list_mcp(client, monkeypatch):
    """create_list : mêmes validations que POST /lists (ChecklistIn),
    record_change + notify_list (1 fois) ; couleur invalide → -32602."""
    # Le handler REST lie notify_list dans son propre namespace au import :
    # on espionne l'attribète du module lists, pas celui d'events.
    import app.routers.lists as lists_mod

    notifies = []

    async def spy_notify(*a, **k):
        notifies.append((a, k))

    monkeypatch.setattr(lists_mod, "notify_list", spy_notify)

    tokens = await register(client, "mcpcr@example.com")
    h = auth_headers(tokens)
    q = asyncio.Queue()
    await _bridge("mcpcr@example.com", q)
    try:
        reply = await _call(
            client,
            h,
            q,
            "create_list",
            {"title": "Courses", "color": "#ff0000", "folder": "achats"},
        )
        out = json.loads(_text(reply))
        assert out["title"] == "Courses"
        assert out["color"] == "#ff0000" and out["folder"] == "achats"
        assert len(notifies) == 1
        assert notifies[0][0][1]["kind"] == "list.create"
        # visible par le REST équivalent
        lists = (await client.get("/lists", headers=h)).json()
        assert [e["id"] for e in lists] == [out["id"]]
        # couleur hors format → erreur paramètre JSON-RPC, pas de liste créée
        reply = await _call(
            client, h, q, "create_list", {"title": "x", "color": "nope"}
        )
        assert reply.get("error", {}).get("code") == -32602, reply
        lists = (await client.get("/lists", headers=h)).json()
        assert [e["id"] for e in lists] == [out["id"]]
    finally:
        _pop_session()


@pytest.mark.asyncio
async def test_patch_list_mcp_partial(client):
    """patch_list : un champ présent n'efface pas les autres (mêmes
    sémantiques de PATCH /lists/{id} — model_fields_set)."""
    tokens = await register(client, "mcppatch@example.com")
    h = auth_headers(tokens)
    lid = (await client.post("/lists", json={"title": "Ancien"}, headers=h)).json()[
        "id"
    ]
    q = asyncio.Queue()
    await _bridge("mcppatch@example.com", q)
    try:
        reply = await _call(
            client,
            h,
            q,
            "patch_list",
            {"list_id": lid, "title": "Nouveau", "color": "#112233"},
        )
        out = json.loads(_text(reply))
        assert out["title"] == "Nouveau" and out["color"] == "#112233"
        assert out["folder"] is None
        # patch partiel sans title : titre et couleur conservés
        reply = await _call(client, h, q, "patch_list", {"list_id": lid, "folder": "f"})
        out = json.loads(_text(reply))
        assert out["title"] == "Nouveau" and out["color"] == "#112233"
        assert out["folder"] == "f"
    finally:
        _pop_session()


@pytest.mark.asyncio
async def test_delete_list_mcp(client):
    tokens = await register(client, "mcpdel@example.com")
    h = auth_headers(tokens)
    lid = (await client.post("/lists", json={"title": "D"}, headers=h)).json()["id"]
    q = asyncio.Queue()
    await _bridge("mcpdel@example.com", q)
    try:
        reply = await _call(client, h, q, "delete_list", {"list_id": lid})
        assert "error" not in reply, reply
        assert (await client.get("/lists", headers=h)).json() == []
        # liste inexistante → résultat isError (pas une erreur JSON-RPC)
        reply = await _call(
            client,
            h,
            q,
            "delete_list",
            {"list_id": "00000000-0000-0000-0000-000000000000"},
        )
        assert "not found" in _error(reply).lower()
    finally:
        _pop_session()


@pytest.mark.asyncio
async def test_add_item_mcp_full_fields(client):
    """add_item : ItemIn complet (notes, due_date, recurrence, parent)."""
    tokens = await register(client, "mcpaddi@example.com")
    h = auth_headers(tokens)
    lid = (await client.post("/lists", json={"title": "A"}, headers=h)).json()["id"]
    parent = (
        await client.post(f"/lists/{lid}/items", json={"label": "parent"}, headers=h)
    ).json()[0]
    q = asyncio.Queue()
    await _bridge("mcpaddi@example.com", q)
    try:
        reply = await _call(
            client,
            h,
            q,
            "add_item",
            {
                "list_id": lid,
                "label": "sous-tâche",
                "notes": "n",
                "due_date": "2026-12-03T09:00:00Z",
                "recurrence": "weekly",
                "parent_id": parent["id"],
            },
        )
        out = json.loads(_text(reply))
        assert out["label"] == "sous-tâche" and out["notes"] == "n"
        assert out["recurrence"] == "weekly" and out["parent_id"] == parent["id"]
        assert out["due_date"][:10] == "2026-12-03"
        # visible par le REST
        items = (await client.get(f"/lists/{lid}/items", headers=h)).json()
        assert {i["label"] for i in items} == {"parent", "sous-tâche"}
    finally:
        _pop_session()


@pytest.mark.asyncio
async def test_update_item_mcp_no_done_and_missing(client):
    """update_item : champs ItemPatch SANS done ; item inexistant →
    résultat isError « item not found » (pas une erreur JSON-RPC)."""
    tokens = await register(client, "mcpupd@example.com")
    h = auth_headers(tokens)
    lid = (await client.post("/lists", json={"title": "U"}, headers=h)).json()["id"]
    item = (
        await client.post(f"/lists/{lid}/items", json={"label": "v1"}, headers=h)
    ).json()[0]
    q = asyncio.Queue()
    await _bridge("mcpupd@example.com", q)
    try:
        reply = await _call(
            client,
            h,
            q,
            "update_item",
            {"item_id": item["id"], "label": "v2", "notes": "n", "position": 5},
        )
        out = json.loads(_text(reply))
        assert out[0]["label"] == "v2" and out[0]["notes"] == "n"
        assert out[0]["position"] == 5
        assert out[0]["done"] is False, "done ne passe pas par update_item"
        reply = await _call(
            client,
            h,
            q,
            "update_item",
            {"item_id": "11111111-1111-1111-1111-111111111111"},
        )
        assert "item not found" in _error(reply).lower()
    finally:
        _pop_session()


@pytest.mark.asyncio
async def test_delete_item_mcp(client, monkeypatch):
    """delete_item : soft-delete + notify « item.delete » ; inexistant →
    résultat isError « item not found »."""
    import app.routers.lists as lists_mod

    notifies = []

    async def spy_notify(*a, **k):
        notifies.append((a, k))

    monkeypatch.setattr(lists_mod, "notify_list", spy_notify)

    tokens = await register(client, "mcpdeli@example.com")
    h = auth_headers(tokens)
    lid = (await client.post("/lists", json={"title": "DI"}, headers=h)).json()["id"]
    item = (
        await client.post(f"/lists/{lid}/items", json={"label": "a"}, headers=h)
    ).json()[0]
    q = asyncio.Queue()
    await _bridge("mcpdeli@example.com", q)
    try:
        reply = await _call(client, h, q, "delete_item", {"item_id": item["id"]})
        assert "error" not in reply, reply
        assert notifies and notifies[-1][0][1]["kind"] == "item.delete"
        assert (await client.get(f"/lists/{lid}/items", headers=h)).json() == []
        reply = await _call(
            client,
            h,
            q,
            "delete_item",
            {"item_id": "22222222-2222-2222-2222-222222222222"},
        )
        assert "item not found" in _error(reply).lower()
    finally:
        _pop_session()


@pytest.mark.asyncio
async def test_clear_done_mcp_only_done_items(client, monkeypatch):
    """clear_done : ne supprime que les items faits de la liste, 1 notify."""
    import app.routers.lists as lists_mod

    notifies = []

    async def spy_notify(*a, **k):
        notifies.append((a, k))

    monkeypatch.setattr(lists_mod, "notify_list", spy_notify)

    tokens = await register(client, "mcpclear@example.com")
    h = auth_headers(tokens)
    lid = (await client.post("/lists", json={"title": "C"}, headers=h)).json()["id"]
    ids = [
        (
            await client.post(f"/lists/{lid}/items", json={"label": label}, headers=h)
        ).json()[0]["id"]
        for label in ("a", "b", "c")
    ]
    q = asyncio.Queue()
    await _bridge("mcpclear@example.com", q)
    try:
        for i in (ids[0], ids[2]):
            reply = await _call(
                client, h, q, "check_item", {"list_id": lid, "item_id": i}
            )
            assert "error" not in reply, reply
        notifies.clear()
        reply = await _call(client, h, q, "clear_done", {"list_id": lid})
        assert "error" not in reply, reply
        assert len(notifies) == 1
        assert notifies[0][0][1]["kind"] == "items.purged"
        labels = [
            i["label"]
            for i in (await client.get(f"/lists/{lid}/items", headers=h)).json()
        ]
        assert labels == ["b"], "seul l'item non fait reste"
    finally:
        _pop_session()


@pytest.mark.asyncio
async def test_search_items_mcp_case_scope_limit(client):
    """search_items : insensible à la casse (ILIKE label + notes), limité
    aux listes accessibles, limit défaut 20 / borné à 100."""
    tokens = await register(client, "mcpsearch@example.com")
    h = auth_headers(tokens)
    l1 = (await client.post("/lists", json={"title": "S1"}, headers=h)).json()["id"]
    l2 = (await client.post("/lists", json={"title": "S2"}, headers=h)).json()["id"]
    l3 = (await client.post("/lists", json={"title": "S3"}, headers=h)).json()["id"]
    await client.post(
        f"/lists/{l1}/items", json={"label": "Acheter THÉ", "notes": "x"}, headers=h
    )
    await client.post(
        f"/lists/{l1}/items", json={"label": "Café", "notes": "note THÉ"}, headers=h
    )
    await client.post(f"/lists/{l2}/items", json={"label": "Secret THÉ"}, headers=h)
    bulk = (
        await client.post(
            f"/lists/{l3}/items/bulk",
            json={"text": "\n".join(f"m{i}" for i in range(150))},
            headers=h,
        )
    ).json()
    assert len(bulk) == 150
    ks = await _api_key(client, h, list_scope=l1)
    q = asyncio.Queue()
    await _bridge("mcpsearch@example.com", q)
    try:
        # insensible à la casse, label ET notes
        hits = json.loads(
            _text(await _call(client, h, q, "search_items", {"query": "thé"}))
        )
        assert {x["list_id"] for x in hits} == {l1, l2}  # l3 sans match
        assert {x["label"] for x in hits} == {"Acheter THÉ", "Café", "Secret THÉ"}
        assert all(
            set(x) == {"list_id", "list_title", "item_id", "label", "done", "due_date"}
            for x in hits
        )
        # clé scopée : QUE sa liste (pas S2)
        scoped = json.loads(
            _text(await _call(client, ks, q, "search_items", {"query": "thé"}))
        )
        assert {x["list_id"] for x in scoped} == {l1}
        assert {x["label"] for x in scoped} == {"Acheter THÉ", "Café"}
        # limit : défaut 20, explicit borné, > 100 clampé à 100
        assert (
            len(
                json.loads(
                    _text(await _call(client, h, q, "search_items", {"query": "m"}))
                )
            )
            == 20
        )
        assert (
            len(
                json.loads(
                    _text(
                        await _call(
                            client, h, q, "search_items", {"query": "m", "limit": 5}
                        )
                    )
                )
            )
            == 5
        )
        assert (
            len(
                json.loads(
                    _text(
                        await _call(
                            client, h, q, "search_items", {"query": "m", "limit": 1000}
                        )
                    )
                )
            )
            == 100
        )
    finally:
        _pop_session()


@pytest.mark.asyncio
async def test_write_tools_refuse_viewer_role(client):
    """Membre viewer : tout outil d'écriture → isError HTTP 403,
    aucun effet de bord."""
    to = await register(client, "mcpvwowner@example.com")
    th = auth_headers(to)
    lid = (await client.post("/lists", json={"title": "V"}, headers=th)).json()["id"]
    item = (
        await client.post(f"/lists/{lid}/items", json={"label": "keep"}, headers=th)
    ).json()[0]
    tv = await register(client, "mcpviewer@example.com")
    r = await client.post(
        f"/lists/{lid}/members",
        json={"email": "mcpviewer@example.com", "role": "viewer"},
        headers=th,
    )
    assert r.status_code == 201, r.text
    hv = auth_headers(tv)
    q = asyncio.Queue()
    await _bridge("mcpviewer@example.com", q)
    try:
        cases = [
            ("patch_list", {"list_id": lid, "title": "x"}),
            ("delete_list", {"list_id": lid}),
            ("add_item", {"list_id": lid, "label": "intruder"}),
            ("update_item", {"item_id": item["id"], "label": "x"}),
            ("delete_item", {"item_id": item["id"]}),
            ("clear_done", {"list_id": lid}),
        ]
        for i, (name, args) in enumerate(cases, start=1):
            reply = await _call(client, hv, q, name, args, req_id=i)
            assert "HTTP 403" in _error(reply), (name, reply)
        # aucun effet de bord
        items = (await client.get(f"/lists/{lid}/items", headers=th)).json()
        assert [i["label"] for i in items] == ["keep"]
        lists = (await client.get("/lists", headers=th)).json()
        assert len(lists) == 1 and lists[0]["title"] == "V"
    finally:
        _pop_session()


@pytest.mark.asyncio
async def test_write_tools_refuse_read_only_key(client):
    """Clé API read_only : refusé sur TOUS les outils d'écriture
    (403 → isError, pas d'effet)."""
    to = await register(client, "mcpro2@example.com")
    th = auth_headers(to)
    lid = (await client.post("/lists", json={"title": "RO"}, headers=th)).json()["id"]
    item = (
        await client.post(f"/lists/{lid}/items", json={"label": "keep"}, headers=th)
    ).json()[0]
    kr = await _api_key(client, th, read_only=True)
    q = asyncio.Queue()
    await _bridge("mcpro2@example.com", q)
    try:
        cases = [
            ("create_list", {"title": "nope"}),
            ("patch_list", {"list_id": lid, "title": "x"}),
            ("delete_list", {"list_id": lid}),
            ("add_item", {"list_id": lid, "label": "nope"}),
            ("update_item", {"item_id": item["id"], "label": "x"}),
            ("delete_item", {"item_id": item["id"]}),
            ("clear_done", {"list_id": lid}),
        ]
        for i, (name, args) in enumerate(cases, start=1):
            reply = await _call(client, kr, q, name, args, req_id=i)
            assert "Read-only" in _error(reply), (name, reply)
        # aucun effet
        assert [e["id"] for e in (await client.get("/lists", headers=th)).json()] == [
            lid
        ]
        assert [
            i["label"]
            for i in (await client.get(f"/lists/{lid}/items", headers=th)).json()
        ] == ["keep"]
    finally:
        _pop_session()


@pytest.mark.asyncio
async def test_scoped_write_key_sees_and_writes_only_its_list(client):
    """list_scope : une clé (write) scopée ne voit/écrit QUE sa liste."""
    to = await register(client, "mcpscope@example.com")
    th = auth_headers(to)
    l1 = (await client.post("/lists", json={"title": "S1"}, headers=th)).json()["id"]
    l2 = (await client.post("/lists", json={"title": "S2"}, headers=th)).json()["id"]
    item2 = (
        await client.post(f"/lists/{l2}/items", json={"label": "out"}, headers=th)
    ).json()[0]
    ks = await _api_key(client, th, list_scope=l1)
    q = asyncio.Queue()
    await _bridge("mcpscope@example.com", q)
    try:
        # ne voit QUE sa liste
        rows = json.loads(_text(await _call(client, ks, q, "list_lists", {})))
        assert [r["id"] for r in rows] == [l1]
        # écriture hors scope → refus
        for i, (name, args) in enumerate(
            [
                ("create_list", {"title": "outside"}),
                ("add_item", {"list_id": l2, "label": "x"}),
                ("patch_list", {"list_id": l2, "title": "x"}),
                ("delete_item", {"item_id": item2["id"]}),
                ("clear_done", {"list_id": l2}),
            ],
            start=1,
        ):
            reply = await _call(client, ks, q, name, args, req_id=i)
            assert "scoped" in _error(reply).lower(), (name, reply)
        # ne cherche QUE dans sa liste
        hits = json.loads(
            _text(await _call(client, ks, q, "search_items", {"query": "out"}))
        )
        assert hits == []
        # écriture dans sa liste : OK
        reply = await _call(
            client, ks, q, "add_item", {"list_id": l1, "label": "in"}, req_id=9
        )
        assert "error" not in reply, reply
        labels = [
            i["label"]
            for i in (await client.get(f"/lists/{l1}/items", headers=th)).json()
        ]
        assert labels == ["in"]
        got = (await client.get(f"/lists/{l2}/items", headers=th)).json()
        assert [i["id"] for i in got] == [item2["id"]] and got[0]["label"] == "out"
        lists = (await client.get("/lists", headers=th)).json()
        assert {e["title"] for e in lists} == {"S1", "S2"}
    finally:
        _pop_session()


@pytest.mark.asyncio
async def test_recurrence_spawn_parity_mcp_check_item_vs_rest_patch(client):
    """Parité spawn récurrence : check_item (MCP) et PATCH done=true (REST)
    produisent les MÊMES effets — 1 occurrence, même label, due +1 jour,
    idempotent (aucun re-spawn au re-coch)."""
    tokens = await register(client, "mcprecur@example.com")
    h = auth_headers(tokens)
    lid = (await client.post("/lists", json={"title": "R"}, headers=h)).json()["id"]

    async def rest_item(label):
        return (
            await client.post(
                f"/lists/{lid}/items",
                json={
                    "label": label,
                    "recurrence": "daily",
                    "due_date": "2026-12-05T10:00:00Z",
                },
                headers=h,
            )
        ).json()[0]

    r1, r2 = await rest_item("r1"), await rest_item("r2")
    q = asyncio.Queue()
    await _bridge("mcprecur@example.com", q)
    try:
        # transition done via check_item (MCP) → spawn
        reply = await _call(
            client,
            h,
            q,
            "check_item",
            {"list_id": lid, "item_id": r1["id"], "done": True},
        )
        out = json.loads(_text(reply))
        assert out["done"] is True and "next_occurrence" in out
        # transition done via PATCH (REST) → spawn
        r = await client.patch(
            f"/lists/{lid}/items/{r2['id']}", json={"done": True}, headers=h
        )
        assert r.status_code == 200, r.text
        assert len(r.json()) == 2, "item + occurrence spawnée"
        # mêmes effets : 1 occurrence par source, done=False, due +1 jour
        items = (await client.get(f"/lists/{lid}/items", headers=h)).json()
        occ = [i for i in items if not i["done"] and i["label"] in ("r1", "r2")]
        assert sorted(i["label"] for i in occ) == ["r1", "r2"]
        assert all(i["due_date"][:10] == "2026-12-06" for i in occ)
        # idempotent : re-cocher un item déjà fait ne respawn rien
        r = await client.patch(
            f"/lists/{lid}/items/{r1['id']}", json={"done": True}, headers=h
        )
        assert r.status_code == 200 and len(r.json()) == 1
        items = (await client.get(f"/lists/{lid}/items", headers=h)).json()
        assert (
            sum(1 for i in items if not i["done"] and i["label"] in ("r1", "r2")) == 2
        )
    finally:
        _pop_session()


@pytest.mark.asyncio
async def test_add_items_null_byte_line_is_invalid_param(client, monkeypatch):
    """Ligne avec \x00 (et label > 2000) : rejetée en -32602, rien n'est écrit."""
    import app.events as ev

    async def boom_notify(*a, **k):
        raise AssertionError("aucun notify pour un add_items rejeté")

    monkeypatch.setattr(ev, "notify_list", boom_notify)

    tokens = await register(client, "mcpnull@example.com")
    h = auth_headers(tokens)
    lid = (await client.post("/lists", json={"title": "N"}, headers=h)).json()["id"]
    q = asyncio.Queue()
    await _bridge("mcpnull@example.com", q)
    try:
        reply = await _call(
            client, h, q, "add_items", {"list_id": lid, "text": "ok\nbad\x00line"}
        )
        assert reply.get("error", {}).get("code") == -32602, reply
        items = (await client.get(f"/lists/{lid}/items", headers=h)).json()
        assert items == [], "aucune ligne ne doit être créée si une est invalide"

        reply = await _call(
            client, h, q, "add_items", {"list_id": lid, "text": "x" * 2001}
        )
        assert reply.get("error", {}).get("code") == -32602, reply
    finally:
        from app import mcp_http

        mcp_http._sessions.pop("batch", None)
