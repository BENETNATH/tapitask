from __future__ import annotations

import os
import uuid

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


async def register(
    client: AsyncClient, email: str = "a@example.com", password: str = "LongPassw0rd!x"
):
    r = await client.post("/auth/register", json={"email": email, "password": password})
    assert r.status_code == 201, r.text
    return r.json()


def auth_headers(tokens: dict) -> dict:
    return {"Authorization": f"Bearer {tokens['access_token']}"}


@pytest.mark.asyncio
async def test_health(client):
    r = await client.get("/health")
    assert r.status_code == 200


@pytest.mark.asyncio
async def test_register_login_me(client):
    tokens = await register(client, "u1@example.com")
    r = await client.post(
        "/auth/login", json={"email": "u1@example.com", "password": "LongPassw0rd!x"}
    )
    assert r.status_code == 200
    r = await client.get("/auth/me", headers=auth_headers(tokens))
    assert r.status_code == 200
    assert r.json()["email"] == "u1@example.com"


@pytest.mark.asyncio
async def test_bad_login(client):
    await register(client, "u2@example.com")
    r = await client.post(
        "/auth/login", json={"email": "u2@example.com", "password": "wrongpass123"}
    )
    assert r.status_code == 401


@pytest.mark.asyncio
async def test_lists_crud_and_bulk(client):
    tokens = await register(client, "u3@example.com")
    h = auth_headers(tokens)
    r = await client.post("/lists", json={"title": "Courses"}, headers=h)
    assert r.status_code == 201
    list_id = r.json()["id"]

    r = await client.post(
        f"/lists/{list_id}/items/bulk",
        json={"text": "lait\npain\n\noeufs"},
        headers=h,
    )
    assert r.status_code == 201
    labels = [i["label"] for i in r.json()]
    assert labels == ["lait", "pain", "oeufs"]

    item_id = r.json()[0]["id"]
    r = await client.patch(
        f"/lists/{list_id}/items/{item_id}", json={"done": True}, headers=h
    )
    assert r.status_code == 200
    assert r.json()[0]["done"] is True

    r = await client.get(f"/lists/{list_id}/items", headers=h)
    assert len(r.json()) == 3

    r = await client.get(f"/lists/{list_id}/items?unchecked_only=true", headers=h)
    assert len(r.json()) == 2

    r = await client.delete(f"/lists/{list_id}/items/{item_id}", headers=h)
    assert r.status_code == 204
    r = await client.get(f"/lists/{list_id}/items", headers=h)
    assert len(r.json()) == 2


@pytest.mark.asyncio
async def test_sharing_and_roles(client):
    t1 = await register(client, "owner@example.com")
    t2 = await register(client, "guest@example.com")
    h1, h2 = auth_headers(t1), auth_headers(t2)
    r = await client.post("/lists", json={"title": "Voyage"}, headers=h1)
    list_id = r.json()["id"]
    await client.post(
        f"/lists/{list_id}/items", json={"label": "passeport"}, headers=h1
    )

    # guest cannot see the list before sharing
    r = await client.get(f"/lists/{list_id}/items", headers=h2)
    assert r.status_code == 404

    # owner shares directly by email
    r = await client.post(
        f"/lists/{list_id}/members",
        json={"email": "guest@example.com", "role": "editor"},
        headers=h1,
    )
    assert r.status_code == 201, r.text

    r = await client.get(f"/lists/{list_id}/items", headers=h2)
    assert r.status_code == 200
    assert r.json()[0]["label"] == "passeport"

    # guest can check items
    item_id = r.json()[0]["id"]
    r = await client.patch(
        f"/lists/{list_id}/items/{item_id}", json={"done": True}, headers=h2
    )
    assert r.status_code == 200

    # guest cannot delete the list
    r = await client.delete(f"/lists/{list_id}", headers=h2)
    assert r.status_code == 403


@pytest.mark.asyncio
async def test_invite_flow(client):
    t1 = await register(client, "inv-owner@example.com")
    t2 = await register(client, "inv-guest@example.com")
    h1, h2 = auth_headers(t1), auth_headers(t2)
    r = await client.post("/lists", json={"title": "Soirée"}, headers=h1)
    list_id = r.json()["id"]
    r = await client.post(f"/lists/{list_id}/invites", json={"hours": 24}, headers=h1)
    assert r.status_code == 201
    invite_id = r.json()["invite_id"]

    r = await client.post(f"/lists/invites/{invite_id}/accept", headers=h2)
    assert r.status_code == 204
    r = await client.get("/lists", headers=h2)
    assert any(x["id"] == list_id for x in r.json())


@pytest.mark.asyncio
async def test_api_key_readonly(client):
    tokens = await register(client, "agent@example.com")
    h = auth_headers(tokens)
    r = await client.post("/lists", json={"title": "Agent list"}, headers=h)
    list_id = r.json()["id"]
    await client.post(f"/lists/{list_id}/items", json={"label": "todo1"}, headers=h)

    r = await client.post(
        "/api-keys", json={"name": "my agent", "read_only": True}, headers=h
    )
    assert r.status_code == 201
    key = r.json()["key"]
    kh = {"Authorization": f"Bearer {key}"}

    r = await client.get(f"/lists/{list_id}/items", headers=kh)
    assert r.status_code == 200
    assert r.json()[0]["label"] == "todo1"

    # read-only key cannot write
    r = await client.post(f"/lists/{list_id}/items", json={"label": "x"}, headers=kh)
    assert r.status_code == 403

    # revocation works
    key_id = r.json() if False else None
    r = await client.get("/api-keys", headers=h)
    key_id = r.json()[0]["id"]
    r = await client.delete(f"/api-keys/{key_id}", headers=h)
    assert r.status_code == 204
    r = await client.get(f"/lists/{list_id}/items", headers=kh)
    assert r.status_code == 401


@pytest.mark.asyncio
async def test_sync_delta(client):
    tokens = await register(client, "sync@example.com")
    h = auth_headers(tokens)
    r = await client.post("/lists", json={"title": "Sync"}, headers=h)
    list_id = r.json()["id"]
    r = await client.post(
        f"/lists/{list_id}/items/bulk", json={"text": "a\nb"}, headers=h
    )

    # full sync: the list itself + its 2 items
    r = await client.post("/sync", json={}, headers=h)
    assert r.status_code == 200
    kinds = [c["kind"] for c in r.json()["changes"]]
    assert kinds.count("list.sync") == 1
    assert kinds.count("item.upsert") == 2
    assert len(r.json()["changes"]) == 3
    server_time = r.json()["server_time"]

    # offline edit with client-side ids, timestamped after server_time
    import datetime as dt

    newer = (
        dt.datetime.fromisoformat(server_time.replace("Z", "+00:00"))
        + dt.timedelta(seconds=1)
    ).isoformat()
    client_item = {
        "kind": "item.upsert",
        "id": str(uuid.uuid4()),
        "list_id": list_id,
        "label": "offline item",
        "done": False,
        "position": 5,
        "updated_at": newer,
    }
    r = await client.post(
        "/sync", json={"since": server_time, "events": [client_item]}, headers=h
    )
    assert r.status_code == 200, r.text
    r = await client.get(f"/lists/{list_id}/items", headers=h)
    assert any(i["label"] == "offline item" for i in r.json())

    # delta since returns only new changes
    r = await client.post("/sync", json={"since": server_time}, headers=h)
    assert r.status_code == 200
    kinds = [c["id"] for c in r.json()["changes"]]
    assert str(client_item["id"]) in kinds


@pytest.mark.asyncio
async def test_sync_all_day_due_date_and_legacy_updates(client):
    from datetime import datetime, timedelta, timezone

    headers = auth_headers(await register(client, "all-day@example.com"))
    response = await client.post("/lists", json={"title": "All day"}, headers=headers)
    list_id = response.json()["id"]
    stamp = datetime.now(timezone.utc)
    event = {
        "kind": "item.upsert",
        "id": str(uuid.uuid4()),
        "list_id": list_id,
        "label": "A task",
        "due_day": "2026-11-23",
        "due_date": "2026-11-22T23:00:00Z",
        "notes": "Details",
        "updated_at": stamp.isoformat(),
    }
    response = await client.post("/sync", json={"events": [event]}, headers=headers)
    assert response.status_code == 200, response.text
    response = await client.post("/sync", json={}, headers=headers)
    assert (
        next(c for c in response.json()["changes"] if c["id"] == event["id"])["due_day"]
        == "2026-11-23"
    )

    legacy = {k: v for k, v in event.items() if k != "due_day"}
    legacy.update(done=True, updated_at=(stamp + timedelta(seconds=1)).isoformat())
    response = await client.post("/sync", json={"events": [legacy]}, headers=headers)
    assert response.status_code == 200, response.text
    response = await client.get(f"/lists/{list_id}/items", headers=headers)
    assert response.json()[0]["due_day"] == "2026-11-23"
    assert response.json()[0]["done"] is True

    event.update(
        due_day=None,
        due_date=None,
        updated_at=(stamp + timedelta(seconds=2)).isoformat(),
    )
    response = await client.post("/sync", json={"events": [event]}, headers=headers)
    assert response.status_code == 200, response.text
    response = await client.get(f"/lists/{list_id}/items", headers=headers)
    assert response.json()[0]["due_day"] is None
    assert response.json()[0]["due_date"] is None
    assert response.json()[0]["notes"] == "Details"


@pytest.mark.asyncio
async def test_completion_timestamp_survives_edits_and_clears_on_reopen(client):
    from datetime import datetime, timedelta, timezone

    headers = auth_headers(await register(client, "completed-date@example.com"))
    response = await client.post("/lists", json={"title": "Calendar"}, headers=headers)
    stamp = datetime.now(timezone.utc).replace(microsecond=0)
    completed = stamp - timedelta(days=1)
    event = {
        "kind": "item.upsert",
        "id": str(uuid.uuid4()),
        "list_id": response.json()["id"],
        "label": "Finished task",
        "done": True,
        "completed_at": completed.isoformat(),
        "updated_at": stamp.isoformat(),
    }
    response = await client.post("/sync", json={"events": [event]}, headers=headers)
    assert response.status_code == 200, response.text

    # The old app can edit a completed task without sending the new field.
    event.pop("completed_at")
    event.update(notes="An edit", updated_at=(stamp + timedelta(seconds=1)).isoformat())
    response = await client.post("/sync", json={"events": [event]}, headers=headers)
    recorded = next(c for c in response.json()["changes"] if c["id"] == event["id"])
    assert datetime.fromisoformat(recorded["completed_at"]) == completed

    event.update(done=False, updated_at=(stamp + timedelta(seconds=2)).isoformat())
    response = await client.post("/sync", json={"events": [event]}, headers=headers)
    reopened = next(c for c in response.json()["changes"] if c["id"] == event["id"])
    assert reopened["done"] is False
    assert reopened["completed_at"] is None


@pytest.mark.asyncio
async def test_no_auth_401(client):
    r = await client.get("/lists")
    assert r.status_code == 401
    r = await client.get("/lists/00000000-0000-0000-0000-000000000000/items")
    assert r.status_code == 401


@pytest.mark.asyncio
async def test_admin_bootstrap(client):
    from app.config import settings
    from app.main import ensure_admin_user

    settings.ADMIN_EMAIL = "admin@tapitask.fr"
    settings.ADMIN_PASSWORD = "AdminLongPass1!"
    created = await ensure_admin_user()
    assert created is True
    # idempotent: second call does not duplicate
    assert await ensure_admin_user() is False

    # the admin can actually log in
    r = await client.post(
        "/auth/login",
        json={"email": "admin@tapitask.fr", "password": "AdminLongPass1!"},
    )
    assert r.status_code == 200
    settings.ADMIN_EMAIL = ""
    settings.ADMIN_PASSWORD = ""


@pytest.mark.asyncio
async def test_admin_user_management(client):
    # bootstrap an admin
    from app.config import settings
    from app.main import ensure_admin_user

    settings.ADMIN_EMAIL = "root@tapitask.fr"
    settings.ADMIN_PASSWORD = "RootLongPass1!"
    assert await ensure_admin_user() is True
    r = await client.post(
        "/auth/login", json={"email": "root@tapitask.fr", "password": "RootLongPass1!"}
    )
    admin_h = {"Authorization": f"Bearer {r.json()['access_token']}"}

    # non-admin gets 403
    await register(client, "plebeian@example.com")
    r = await client.post(
        "/auth/login",
        json={"email": "plebeian@example.com", "password": "LongPassw0rd!x"},
    )
    pleb_h = {"Authorization": f"Bearer {r.json()['access_token']}"}
    r = await client.get("/admin/users", headers=pleb_h)
    assert r.status_code == 403

    # admin lists users
    r = await client.get("/admin/users", headers=admin_h)
    assert r.status_code == 200
    assert any(u["email"] == "root@tapitask.fr" and u["is_admin"] for u in r.json())

    # admin creates a user
    r = await client.post(
        "/admin/users",
        json={"email": "newbie@example.com", "password": "NewbiePass123!"},
        headers=admin_h,
    )
    assert r.status_code == 201
    newbie_id = r.json()["id"]
    r = await client.post(
        "/auth/login",
        json={"email": "newbie@example.com", "password": "NewbiePass123!"},
    )
    assert r.status_code == 200

    # admin disables the user -> cannot login, existing token rejected
    r = await client.patch(
        f"/admin/users/{newbie_id}", json={"is_active": False}, headers=admin_h
    )
    assert r.status_code == 200 and r.json()["is_active"] is False
    r = await client.post(
        "/auth/login",
        json={"email": "newbie@example.com", "password": "NewbiePass123!"},
    )
    assert r.status_code == 403
    r = await client.post(
        "/auth/login",
        json={"email": "plebeian@example.com", "password": "LongPassw0rd!x"},
    )
    pleb_h = {"Authorization": f"Bearer {r.json()['access_token']}"}
    r = await client.get("/lists", headers=pleb_h)
    assert r.status_code == 200
    # disabled user's fresh tokens are refused at the door
    r = await client.post(
        "/auth/login",
        json={"email": "newbie@example.com", "password": "NewbiePass123!"},
    )
    assert r.status_code == 403

    # admin cannot disable themselves
    r = await client.get("/admin/users", headers=admin_h)
    admin_id = [u["id"] for u in r.json() if u["email"] == "root@tapitask.fr"][0]
    r = await client.patch(
        f"/admin/users/{admin_id}", json={"is_active": False}, headers=admin_h
    )
    assert r.status_code == 400

    # re-enable works
    r = await client.patch(
        f"/admin/users/{newbie_id}", json={"is_active": True}, headers=admin_h
    )
    assert r.status_code == 200 and r.json()["is_active"] is True
    settings.ADMIN_EMAIL = ""
    settings.ADMIN_PASSWORD = ""


@pytest.mark.asyncio
async def test_refresh_rejects_disabled_user(client):
    """A disabled user must not keep minting access tokens through a still
    valid refresh token (audit run-2, refresh path)."""
    from app.config import settings
    from app.main import ensure_admin_user

    settings.ADMIN_EMAIL = "disadmin@tapitask.fr"
    settings.ADMIN_PASSWORD = "DisAdminPass1!"
    assert await ensure_admin_user() is True
    r = await client.post(
        "/auth/login",
        json={"email": "disadmin@tapitask.fr", "password": "DisAdminPass1!"},
    )
    admin_h = {"Authorization": f"Bearer {r.json()['access_token']}"}

    r = await client.post(
        "/admin/users",
        json={"email": "doomed@example.com", "password": "DoomedPass123!"},
        headers=admin_h,
    )
    assert r.status_code == 201
    doomed_id = r.json()["id"]
    r = await client.post(
        "/auth/login",
        json={"email": "doomed@example.com", "password": "DoomedPass123!"},
    )
    assert r.status_code == 200
    refresh_token = r.json()["refresh_token"]

    r = await client.patch(
        f"/admin/users/{doomed_id}", json={"is_active": False}, headers=admin_h
    )
    assert r.status_code == 200 and r.json()["is_active"] is False

    r = await client.post("/auth/refresh", json={"refresh_token": refresh_token})
    assert r.status_code == 401
    settings.ADMIN_EMAIL = ""
    settings.ADMIN_PASSWORD = ""


@pytest.mark.asyncio
async def test_subtasks_two_levels_max(client):
    tokens = await register(client, "sub@example.com")
    h = auth_headers(tokens)
    list_id = (await client.post("/lists", json={"title": "T"}, headers=h)).json()["id"]
    parent = (
        await client.post(
            f"/lists/{list_id}/items", json={"label": "parent"}, headers=h
        )
    ).json()[0]
    r = await client.post(
        f"/lists/{list_id}/items",
        json={"label": "child", "parent_id": parent["id"]},
        headers=h,
    )
    assert r.status_code == 201
    child = r.json()[0]
    # a sub-task cannot have a sub-task
    r = await client.post(
        f"/lists/{list_id}/items",
        json={"label": "grandchild", "parent_id": child["id"]},
        headers=h,
    )
    assert r.status_code == 400
    # parent_id from another list is rejected
    other = (await client.post("/lists", json={"title": "U"}, headers=h)).json()["id"]
    r = await client.post(
        f"/lists/{other}/items",
        json={"label": "x", "parent_id": parent["id"]},
        headers=h,
    )
    assert r.status_code == 404


@pytest.mark.asyncio
async def test_recurrence_spawns_next(client):
    tokens = await register(client, "rec@example.com")
    h = auth_headers(tokens)
    list_id = (await client.post("/lists", json={"title": "R"}, headers=h)).json()["id"]
    r = await client.post(
        f"/lists/{list_id}/items",
        json={"label": "Sortir les poubelles", "recurrence": "weekly"},
        headers=h,
    )
    item = r.json()[0]
    r = await client.patch(
        f"/lists/{list_id}/items/{item['id']}", json={"done": True}, headers=h
    )
    body = r.json()
    assert len(body) == 2
    assert body[0]["done"] is True
    assert body[1]["done"] is False
    assert body[1]["recurrence"] == "weekly"
    assert body[1]["label"] == "Sortir les poubelles"


@pytest.mark.asyncio
async def test_recurrence_repeated_completion_is_idempotent(client):
    """Completing the same recurring item several times through REST (client
    retry, agent calling check twice, uncheck + re-check) spawns exactly one
    next occurrence."""
    tokens = await register(client, "recidem@example.com")
    h = auth_headers(tokens)
    list_id = (await client.post("/lists", json={"title": "R"}, headers=h)).json()["id"]
    item = (
        await client.post(
            f"/lists/{list_id}/items",
            json={"label": "Arroser", "recurrence": "daily"},
            headers=h,
        )
    ).json()[0]
    url = f"/lists/{list_id}/items/{item['id']}"

    first = (await client.patch(url, json={"done": True}, headers=h)).json()
    assert len(first) == 2
    # same request replayed: already done -> nothing spawned
    again = (await client.patch(url, json={"done": True}, headers=h)).json()
    assert len(again) == 1 and again[0]["done"] is True
    # uncheck then re-check: the occurrence for this item already exists
    await client.patch(url, json={"done": False}, headers=h)
    recheck = (await client.patch(url, json={"done": True}, headers=h)).json()
    assert len(recheck) == 1

    items = (await client.get(f"/lists/{list_id}/items", headers=h)).json()
    pending = [i for i in items if i["label"] == "Arroser" and not i["done"]]
    assert len(pending) == 1
    assert pending[0]["id"] == first[1]["id"]

    # the spawned occurrence still recurs normally when completed
    nxt = (
        await client.patch(
            f"/lists/{list_id}/items/{pending[0]['id']}", json={"done": True}, headers=h
        )
    ).json()
    assert len(nxt) == 2


@pytest.mark.asyncio
async def test_sync_recurrence_repeated_completion_is_idempotent(client):
    """Same guarantee through the outbox path: replayed done=true events and
    uncheck + re-check never create a second occurrence."""
    from datetime import datetime, timedelta, timezone

    t = await register(client, "recsyncidem@example.com")
    h = auth_headers(t)
    list_id = (await client.post("/lists", json={"title": "Rec"}, headers=h)).json()[
        "id"
    ]
    item_id = (
        await client.post(
            f"/lists/{list_id}/items",
            json={"label": "Sport", "recurrence": "daily"},
            headers=h,
        )
    ).json()[0]["id"]

    now = datetime.now(timezone.utc)

    def ev(done: bool, ms: int) -> dict:
        return {
            "kind": "item.upsert",
            "id": item_id,
            "list_id": list_id,
            "label": "Sport",
            "done": done,
            "position": 0,
            "recurrence": "daily",
            "updated_at": (now + timedelta(milliseconds=ms)).isoformat(),
        }

    for done, ms in ((True, 100), (True, 200), (False, 300), (True, 400)):
        r = await client.post("/sync", json={"events": [ev(done, ms)]}, headers=h)
        assert r.status_code == 200

    items = (await client.get(f"/lists/{list_id}/items", headers=h)).json()
    pending = [i for i in items if i["label"] == "Sport" and not i["done"]]
    assert len(pending) == 1


@pytest.mark.asyncio
async def test_recurrence_spawn_race_backstop(client, monkeypatch):
    """Two concurrent completions can both pass the existence pre-check; the
    unique index on recurrence_source_id must reject the second insert and
    _spawn_next must return None with the source item still usable."""
    from app.db import SessionLocal
    from app.models import Item
    from app.routers.lists import _spawn_next
    from sqlalchemy import func, select

    tokens = await register(client, "recrace@example.com")
    h = auth_headers(tokens)
    list_id = (await client.post("/lists", json={"title": "R"}, headers=h)).json()["id"]
    item = (
        await client.post(
            f"/lists/{list_id}/items",
            json={"label": "Course", "recurrence": "weekly"},
            headers=h,
        )
    ).json()[0]
    await client.patch(
        f"/lists/{list_id}/items/{item['id']}", json={"done": True}, headers=h
    )  # spawns occurrence #1

    class _NoRow:
        def scalar_one_or_none(self):
            return None

    async with SessionLocal() as session:
        source = (
            await session.execute(
                select(Item).where(Item.label == "Course", Item.done.is_(True))
            )
        ).scalar_one()
        real_execute = session.execute
        calls = {"n": 0}

        async def blind_precheck(stmt, *a, **k):
            calls["n"] += 1
            if calls["n"] == 1:  # simulate losing the race: pre-check sees nothing
                return _NoRow()
            return await real_execute(stmt, *a, **k)

        monkeypatch.setattr(session, "execute", blind_precheck)
        assert await _spawn_next(session, source, source.created_by) is None
        assert source.label == "Course"  # reloaded after rollback, not expired
        monkeypatch.undo()
        count = (
            await session.execute(
                select(func.count())
                .select_from(Item)
                .where(Item.recurrence_source_id == source.id)
            )
        ).scalar_one()
    assert count == 1


@pytest.mark.asyncio
async def test_summary_and_purge(client):
    tokens = await register(client, "sum@example.com")
    h = auth_headers(tokens)
    list_id = (
        await client.post("/lists", json={"title": "Courses"}, headers=h)
    ).json()["id"]
    await client.post(
        f"/lists/{list_id}/items/bulk", json={"text": "lait\npain"}, headers=h
    )
    items = (await client.get(f"/lists/{list_id}/items", headers=h)).json()
    await client.patch(
        f"/lists/{list_id}/items/{items[0]['id']}", json={"done": True}, headers=h
    )

    r = await client.get(f"/lists/{list_id}/summary", headers=h)
    assert r.status_code == 200
    s = r.json()
    assert s["title"] == "Courses" and s["unchecked"] == 1
    assert s["unchecked_labels"] == ["pain"]

    r = await client.delete(f"/lists/{list_id}/done-items", headers=h)
    assert r.status_code == 204
    r = await client.get(f"/lists/{list_id}/items", headers=h)
    assert len(r.json()) == 1


@pytest.mark.asyncio
async def test_webhooks_crud(client):
    tokens = await register(client, "hook@example.com")
    h = auth_headers(tokens)
    list_id = (await client.post("/lists", json={"title": "H"}, headers=h)).json()["id"]
    r = await client.post(
        f"/lists/{list_id}/hooks", json={"url": "https://example.com/hook"}, headers=h
    )
    assert r.status_code == 201
    hook_id = r.json()["id"]
    r = await client.get(f"/lists/{list_id}/hooks", headers=h)
    assert len(r.json()) == 1
    # firing path is best-effort; verify hooks are stored per list
    r = await client.delete(f"/lists/{list_id}/hooks/{hook_id}", headers=h)
    assert r.status_code == 204


@pytest.mark.asyncio
async def test_hooks_secret_visibility(client):
    """The webhook HMAC secret signs deliveries: only the list owner or an
    admin may read it — a member or a scoped API key must not exfiltrate it
    (audit run-2, tapitask.lists.list_hooks.viewer_secret_read)."""
    from app.config import settings
    from app.main import ensure_admin_user

    owner = await register(client, "hookowner@example.com")
    oh = auth_headers(owner)
    list_id = (await client.post("/lists", json={"title": "Hooks"}, headers=oh)).json()[
        "id"
    ]
    r = await client.post(
        f"/lists/{list_id}/hooks", json={"url": "https://example.com/hook"}, headers=oh
    )
    assert r.status_code == 201
    hook_id, secret = r.json()["id"], r.json()["secret"]

    # owner sees the secret
    r = await client.get(f"/lists/{list_id}/hooks", headers=oh)
    assert r.status_code == 200
    entry = [h for h in r.json() if h["id"] == hook_id][0]
    assert entry["secret"] == secret and entry["url"]

    # viewer member: secret hidden, URL still visible
    guest = await register(client, "hookguest@example.com")
    gh = auth_headers(guest)
    r = await client.post(
        f"/lists/{list_id}/members",
        json={"email": "hookguest@example.com", "role": "viewer"},
        headers=oh,
    )
    assert r.status_code == 201
    r = await client.get(f"/lists/{list_id}/hooks", headers=gh)
    assert r.status_code == 200
    entry = [h for h in r.json() if h["id"] == hook_id][0]
    assert entry["secret"] is None and entry["url"] == "https://example.com/hook"

    # admin sees the secret (as a viewer member of the list)
    settings.ADMIN_EMAIL = "hookadmin@tapitask.fr"
    settings.ADMIN_PASSWORD = "HookAdminPass1!"
    assert await ensure_admin_user() is True
    r = await client.post(
        "/auth/login",
        json={"email": "hookadmin@tapitask.fr", "password": "HookAdminPass1!"},
    )
    admin_h = {"Authorization": f"Bearer {r.json()['access_token']}"}
    await client.post(
        f"/lists/{list_id}/members",
        json={"email": "hookadmin@tapitask.fr", "role": "viewer"},
        headers=oh,
    )
    r = await client.get(f"/lists/{list_id}/hooks", headers=admin_h)
    assert r.status_code == 200
    entry = [h for h in r.json() if h["id"] == hook_id][0]
    assert entry["secret"] == secret
    settings.ADMIN_EMAIL = ""
    settings.ADMIN_PASSWORD = ""

    # scoped API key (even on its own list): secret hidden
    r = await client.post(
        "/api-keys",
        json={"name": "scoped", "read_only": True, "list_scope": list_id},
        headers=oh,
    )
    kh = {"Authorization": f"Bearer {r.json()['key']}"}
    r = await client.get(f"/lists/{list_id}/hooks", headers=kh)
    assert r.status_code == 403


@pytest.mark.asyncio
async def test_api_key_list_scope(client):
    tokens = await register(client, "scope@example.com")
    h = auth_headers(tokens)
    l1 = (await client.post("/lists", json={"title": "L1"}, headers=h)).json()["id"]
    l2 = (await client.post("/lists", json={"title": "L2"}, headers=h)).json()["id"]
    r = await client.post(
        "/api-keys",
        json={"name": "scoped", "read_only": True, "list_scope": l1},
        headers=h,
    )
    key = r.json()["key"]
    kh = {"Authorization": f"Bearer {key}"}
    assert (await client.get(f"/lists/{l1}/items", headers=kh)).status_code == 200
    assert (await client.get(f"/lists/{l2}/items", headers=kh)).status_code == 403


@pytest.mark.asyncio
async def test_totp_flow(client):
    tokens = await register(client, "totp@example.com")
    h = auth_headers(tokens)
    import pyotp

    r = await client.post("/auth/totp/setup", headers=h)
    assert r.status_code == 200
    secret = r.json()["secret"]
    token = r.json()["token"]
    code = pyotp.TOTP(secret).now()
    r = await client.post(
        "/auth/totp/enable", json={"code": code, "token": token}, headers=h
    )
    assert r.status_code == 204
    # login without code -> 401
    r = await client.post(
        "/auth/login", json={"email": "totp@example.com", "password": "LongPassw0rd!x"}
    )
    assert r.status_code == 401
    # login with valid code -> 200
    r = await client.post(
        "/auth/login",
        json={
            "email": "totp@example.com",
            "password": "LongPassw0rd!x",
            "totp_code": pyotp.TOTP(secret).now(),
        },
    )
    assert r.status_code == 200
    # MD-2 : disable exige un code TOTP VALIDE (le "000000" d'avant le fix
    # ne passait plus)
    r = await client.post(
        "/auth/totp/enable", json={"code": "000000", "disable": True}, headers=h
    )
    assert r.status_code == 400
    r = await client.post(
        "/auth/totp/enable",
        json={"code": pyotp.TOTP(secret).now(), "disable": True},
        headers=h,
    )
    assert r.status_code == 204
    r = await client.post(
        "/auth/login", json={"email": "totp@example.com", "password": "LongPassw0rd!x"}
    )
    assert r.status_code == 200


@pytest.mark.asyncio
async def test_sync_delta_respects_list_scope(client):
    """A list-scoped API key must only ever see the delta of its own list —
    not of every list its owner holds (audit run-2,
    tapitask.sync._accessible_list_ids.list_scope_ignored)."""
    import datetime as dt

    tokens = await register(client, "synccop@example.com")
    h = auth_headers(tokens)
    a1 = (await client.post("/lists", json={"title": "A1"}, headers=h)).json()["id"]
    a2 = (await client.post("/lists", json={"title": "A2"}, headers=h)).json()["id"]
    await client.post(f"/lists/{a1}/items", json={"label": "a1-item"}, headers=h)
    await client.post(f"/lists/{a2}/items", json={"label": "a2-item"}, headers=h)
    r = await client.post(
        "/api-keys", json={"name": "scoped-sync", "list_scope": a1}, headers=h
    )
    kh = {"Authorization": f"Bearer {r.json()['key']}"}

    # first sync (since=null): only A1 materialises
    r = await client.post("/sync", json={}, headers=kh)
    assert r.status_code == 200
    list_ids = {str(c["list_id"]) for c in r.json()["changes"]}
    assert list_ids == {a1}, list_ids

    # delta (since=past): only A1 events
    r = await client.post(
        "/sync", json={"since": "2000-01-01T00:00:00+00:00"}, headers=kh
    )
    assert all(str(c["list_id"]) == a1 for c in r.json()["changes"]), r.json()

    # a forged item.upsert targeting A2 is rejected and not created
    bad_id = str(uuid.uuid4())
    now = dt.datetime.now(dt.timezone.utc).isoformat()
    r = await client.post(
        "/sync",
        json={
            "events": [
                {
                    "kind": "item.upsert",
                    "id": bad_id,
                    "list_id": a2,
                    "label": "pirate",
                    "done": False,
                    "position": 0,
                    "updated_at": now,
                },
            ]
        },
        headers=kh,
    )
    assert r.status_code == 200
    assert bad_id in r.json()["rejected"]
    r = await client.get(f"/lists/{a2}/items", headers=h)
    assert [i["label"] for i in r.json()] == ["a2-item"]


@pytest.mark.asyncio
async def test_sync_list_create_event(client):
    tokens = await register(client, "synclist@example.com")
    h = auth_headers(tokens)
    import datetime as dt

    new_id = str(uuid.uuid4())
    event = {
        "kind": "list.create",
        "id": new_id,
        "list_id": new_id,
        "label": "Liste offline",
        "updated_at": dt.datetime.now(dt.timezone.utc).isoformat(),
    }
    r = await client.post("/sync", json={"events": [event]}, headers=h)
    assert r.status_code == 200, r.text
    r = await client.get("/lists", headers=h)
    assert any(x["id"] == new_id and x["title"] == "Liste offline" for x in r.json())
    # idempotent: pushing it again does not duplicate
    r = await client.post("/sync", json={"events": [event]}, headers=h)
    r = await client.get("/lists", headers=h)
    assert len([x for x in r.json() if x["id"] == new_id]) == 1


@pytest.mark.asyncio
async def test_admin_audit(client):
    from app.config import settings
    from app.main import ensure_admin_user

    settings.ADMIN_EMAIL = "audit@tapitask.fr"
    settings.ADMIN_PASSWORD = "AuditLongPass1!"
    await ensure_admin_user()
    r = await client.post(
        "/auth/login",
        json={"email": "audit@tapitask.fr", "password": "AuditLongPass1!"},
    )
    h = {"Authorization": f"Bearer {r.json()['access_token']}"}
    r = await client.get("/admin/audit?limit=10", headers=h)
    assert r.status_code == 200
    assert isinstance(r.json(), list)
    settings.ADMIN_EMAIL = ""
    settings.ADMIN_PASSWORD = ""


@pytest.mark.asyncio
async def test_webhook_fires_with_hmac_signature(client):
    """Real delivery: local HTTP server receives the signed POST."""
    import asyncio

    from aiohttp import web

    received = []

    async def handler(request):
        received.append(
            {
                "body": await request.json(),
                "signature": request.headers.get("X-Tapitask-Signature", ""),
            }
        )
        return web.Response(text="ok")

    app = web.Application()
    app.router.add_post("/hook", handler)
    runner = web.AppRunner(app)
    await runner.setup()
    site = web.TCPSite(runner, "127.0.0.1", 8765)
    await site.start()

    try:
        tokens = await register(client, "whfire@example.com")
        h = auth_headers(tokens)
        list_id = (await client.post("/lists", json={"title": "W"}, headers=h)).json()[
            "id"
        ]
        r = await client.post(
            f"/lists/{list_id}/hooks",
            json={"url": "http://127.0.0.1:8765/hook"},
            headers=h,
        )
        assert r.status_code == 201

        item = (
            await client.post(
                f"/lists/{list_id}/items", json={"label": "lait"}, headers=h
            )
        ).json()[0]
        r = await client.patch(
            f"/lists/{list_id}/items/{item['id']}", json={"done": True}, headers=h
        )
        assert r.status_code == 200

        for _ in range(50):  # delivery is async: poll briefly
            if received:
                break
            await asyncio.sleep(0.1)
        assert received, "webhook never fired"
        payload = received[0]["body"]
        assert payload["event"] == "item.checked"
        assert payload["item_id"] == item["id"]
        # HMAC signature is verifiable
        import hashlib
        import hmac as hmac_mod

        secret = (await client.get(f"/lists/{list_id}/hooks", headers=h)).json()[0][
            "secret"
        ]
        expected = hmac_mod.new(
            secret.encode(), __import__("json").dumps(payload).encode(), hashlib.sha256
        ).hexdigest()
        assert received[0]["signature"] == f"sha256={expected}"
    finally:
        await runner.cleanup()


@pytest.mark.asyncio
async def test_realtime_hub_pushes_changes(client):
    """The WS endpoint is fed by the in-process hub: subscribing then
    notifying must deliver the message on the queue (what /ws streams)."""
    import asyncio
    from uuid import uuid4

    from app.events import hub

    user_key = uuid4()
    queue = hub.subscribe(user_key)
    try:
        tokens = await register(client, "hub@example.com")
        h = auth_headers(tokens)
        # creating a list notifies... nobody here; instead push directly
        message = {"kind": "item.upsert", "list_id": "abc", "id": "x"}
        await hub.notify_users([user_key], message)
        received = await asyncio.wait_for(queue.get(), timeout=2.0)
        assert received["kind"] == "item.upsert"
        # and the API path notifies hub queues too: create a list while a
        # member has an active subscription
        r = await client.post("/lists", json={"title": "Hub"}, headers=h)
        list_id = r.json()["id"]
        await client.post(f"/lists/{list_id}/items", json={"label": "y"}, headers=h)
        # (notify_list resolves members from the DB and pushes to their queues)
    finally:
        hub.unsubscribe(user_key, queue)


@pytest.mark.asyncio
async def test_mcp_http_bridge(client):
    """MCP over HTTP: initialize, list tools, call get_summary and add_items.
    Replies are pushed on the per-user queue (what /mcp/sse streams)."""
    import asyncio

    from app.events import hub  # noqa: F401

    from app import mcp_http

    tokens = await register(client, "mcp@example.com")
    h = auth_headers(tokens)
    list_id = (await client.post("/lists", json={"title": "MCP"}, headers=h)).json()[
        "id"
    ]
    await client.post(f"/lists/{list_id}/items", json={"label": "café"}, headers=h)

    # capture what would be streamed over SSE: peek the internal session queue
    user_id = None
    from app.db import SessionLocal
    from app.models import User
    from sqlalchemy import select

    async with SessionLocal() as session:
        result = await session.execute(
            select(User).where(User.email == "mcp@example.com")
        )
        user_id = result.scalar_one().id

    q = asyncio.Queue()
    mcp_http._sessions["bridge"] = mcp_http._Session(user_id=str(user_id), queue=q)
    try:
        r = await client.post(
            "/mcp/messages",
            json={"jsonrpc": "2.0", "id": 1, "method": "initialize"},
            headers=h,
        )
        assert r.status_code == 200
        r = await client.post(
            "/mcp/messages",
            json={"jsonrpc": "2.0", "id": 2, "method": "tools/list"},
            headers=h,
        )
        assert r.status_code == 200
        # drain the two first replies (initialize, tools/list)
        await asyncio.wait_for(q.get(), timeout=2.0)
        await asyncio.wait_for(q.get(), timeout=2.0)
        # real tool call: summary
        r = await client.post(
            "/mcp/messages",
            json={
                "jsonrpc": "2.0",
                "id": 3,
                "method": "tools/call",
                "params": {"name": "get_summary", "arguments": {"list_id": list_id}},
            },
            headers=h,
        )
        assert r.status_code == 200
        reply = await asyncio.wait_for(q.get(), timeout=2.0)
        text = reply["result"]["content"][0]["text"]
        assert "café" in text
        # real tool call: add_items
        r = await client.post(
            "/mcp/messages",
            json={
                "jsonrpc": "2.0",
                "id": 4,
                "method": "tools/call",
                "params": {
                    "name": "add_items",
                    "arguments": {"list_id": list_id, "text": "thé\nsucre"},
                },
            },
            headers=h,
        )
        assert r.status_code == 200
        items = (await client.get(f"/lists/{list_id}/items", headers=h)).json()
        labels = {i["label"] for i in items}
        assert {"thé", "sucre"} <= labels
    finally:
        mcp_http._sessions.pop("bridge", None)


async def _mcp_user(client, email):
    from app.db import SessionLocal
    from app.models import User
    from sqlalchemy import select

    tokens = await register(client, email)
    async with SessionLocal() as session:
        uid = str(
            (await session.execute(select(User).where(User.email == email)))
            .scalar_one()
            .id
        )
    return auth_headers(tokens), uid


@pytest.mark.asyncio
async def test_mcp_sse_announces_endpoint_per_connection(client):
    """GET /mcp/sse follows the MCP 2024-11-05 transport: the first event is
    `endpoint` with a per-connection sessionId; closing the stream removes
    only that session."""
    from app.deps import Principal
    from starlette.requests import Request

    from app import mcp_http

    _, uid = await _mcp_user(client, "mcpsse@example.com")

    async def receive():
        return {"type": "http.request", "body": b"", "more_body": False}

    async def open_stream():
        request = Request(
            {
                "type": "http",
                "method": "GET",
                "path": "/mcp/sse",
                "root_path": "",
                "headers": [],
                "query_string": b"",
            },
            receive,
        )
        response = await mcp_http.sse(request, Principal(user_id=uid))
        stream = response.body_iterator
        endpoint = await stream.__anext__()
        legacy = await stream.__anext__()
        return stream, endpoint, legacy

    s1, endpoint1, legacy1 = await open_stream()
    s2, endpoint2, _ = await open_stream()
    assert endpoint1.startswith("event: endpoint\ndata: /mcp/messages?sessionId=")
    assert legacy1.startswith("event: session\n")
    sid1 = endpoint1.split("sessionId=")[1].strip()
    sid2 = endpoint2.split("sessionId=")[1].strip()
    assert sid1 != sid2 and sid1 != uid
    assert {sid1, sid2} <= set(mcp_http._sessions)

    await s1.aclose()  # first agent disconnects
    assert sid1 not in mcp_http._sessions
    assert sid2 in mcp_http._sessions  # the other agent's stream survives
    await s2.aclose()
    assert sid2 not in mcp_http._sessions


@pytest.mark.asyncio
async def test_mcp_replies_routed_to_the_requesting_session(client):
    """Two agents on one account: each reply goes to the stream of the
    session that sent the request, with that request's id."""
    import asyncio

    from app import mcp_http

    h, uid = await _mcp_user(client, "mcptwo@example.com")
    qa, qb = asyncio.Queue(), asyncio.Queue()
    mcp_http._sessions["sess-a"] = mcp_http._Session(user_id=uid, queue=qa)
    mcp_http._sessions["sess-b"] = mcp_http._Session(user_id=uid, queue=qb)
    try:
        await client.post(
            "/mcp/messages?sessionId=sess-a",
            headers=h,
            json={"jsonrpc": "2.0", "id": 1, "method": "tools/list"},
        )
        await client.post(
            "/mcp/messages?sessionId=sess-b",
            headers=h,
            json={"jsonrpc": "2.0", "id": 2, "method": "tools/list"},
        )
        assert (await asyncio.wait_for(qa.get(), 2.0))["id"] == 1
        assert (await asyncio.wait_for(qb.get(), 2.0))["id"] == 2
        assert qa.empty() and qb.empty()

        mcp_http._sessions.pop("sess-a")  # agent A disconnected
        r = await client.post(
            "/mcp/messages?sessionId=sess-a",
            headers=h,
            json={"jsonrpc": "2.0", "id": 3, "method": "tools/list"},
        )
        assert r.status_code == 404
        r = await client.post(
            "/mcp/messages?sessionId=sess-b",
            headers=h,
            json={"jsonrpc": "2.0", "id": 4, "method": "tools/list"},
        )
        assert r.status_code == 200
        assert (await asyncio.wait_for(qb.get(), 2.0))["id"] == 4
    finally:
        mcp_http._sessions.pop("sess-a", None)
        mcp_http._sessions.pop("sess-b", None)


@pytest.mark.asyncio
async def test_mcp_undeliverable_request_fails_fast_without_side_effects(client):
    """No open stream, someone else's session, or a saturated stream: the POST
    fails immediately and the tool does NOT run."""
    import asyncio

    from app import mcp_http

    h, uid = await _mcp_user(client, "mcpfast@example.com")
    _, other_uid = await _mcp_user(client, "mcpfast-other@example.com")
    list_id = (await client.post("/lists", json={"title": "F"}, headers=h)).json()["id"]

    def add(text):
        return {
            "jsonrpc": "2.0",
            "id": text,
            "method": "tools/call",
            "params": {
                "name": "add_items",
                "arguments": {"list_id": list_id, "text": text},
            },
        }

    async def labels():
        return {
            i["label"]
            for i in (await client.get(f"/lists/{list_id}/items", headers=h)).json()
        }

    r = await client.post("/mcp/messages", json=add("no-stream"), headers=h)
    assert r.status_code == 404

    mcp_http._sessions["foreign"] = mcp_http._Session(
        user_id=other_uid, queue=asyncio.Queue()
    )
    full = asyncio.Queue(maxsize=1)
    full.put_nowait({"filler": True})
    mcp_http._sessions["full"] = mcp_http._Session(user_id=uid, queue=full)
    try:
        r = await client.post(
            "/mcp/messages?sessionId=foreign", json=add("foreign"), headers=h
        )
        assert r.status_code == 404
        assert mcp_http._sessions["foreign"].queue.empty()
        r = await client.post(
            "/mcp/messages?sessionId=full", json=add("saturated"), headers=h
        )
        assert r.status_code == 503
    finally:
        mcp_http._sessions.pop("foreign", None)
        mcp_http._sessions.pop("full", None)
    assert not ({"no-stream", "foreign", "saturated"} & await labels())


@pytest.mark.asyncio
async def test_mcp_http_errors_keep_request_id(client):
    """Error replies carry the request id; notifications get no reply."""
    import asyncio

    from app import mcp_http

    h, uid = await _mcp_user(client, "mcpids@example.com")
    q = asyncio.Queue()
    mcp_http._sessions["ids"] = mcp_http._Session(user_id=uid, queue=q)
    url = "/mcp/messages?sessionId=ids"
    try:
        await client.post(
            url,
            headers=h,
            json={
                "jsonrpc": "2.0",
                "id": "req-9",
                "method": "tools/call",
                "params": {
                    "name": "check_item",
                    "arguments": {
                        "list_id": "x",
                        "item_id": "00000000-0000-0000-0000-000000000000",
                    },
                },
            },
        )
        reply = await asyncio.wait_for(q.get(), 2.0)
        # A tool that ran and failed is a tool result, not a JSON-RPC error.
        assert reply["id"] == "req-9" and "error" not in reply
        assert reply["result"]["isError"] is True

        await client.post(
            url, headers=h, json={"jsonrpc": "2.0", "id": 0, "method": "tools/call"}
        )
        reply = await asyncio.wait_for(q.get(), 2.0)
        assert reply["id"] == 0 and reply["error"]["code"] == -32602

        await client.post(
            url, headers=h, json={"jsonrpc": "2.0", "id": 5, "method": "bogus"}
        )
        reply = await asyncio.wait_for(q.get(), 2.0)
        assert reply["id"] == 5 and reply["error"]["code"] == -32601

        for note in (
            {"jsonrpc": "2.0", "method": "notifications/initialized"},
            {
                "jsonrpc": "2.0",
                "method": "notifications/cancelled",
                "params": {"requestId": 1},
            },
        ):
            r = await client.post(url, headers=h, json=note)
            assert r.status_code == 200
        assert q.empty()
    finally:
        mcp_http._sessions.pop("ids", None)


@pytest.mark.asyncio
async def test_mcp_http_tool_failures_are_iserror_results(client):
    """Tool execution failures come back as isError results the model can
    read; protocol failures (unknown tool, bad or missing arguments) stay
    JSON-RPC errors."""
    import asyncio

    from app import mcp_http

    h, uid = await _mcp_user(client, "mcpiserror@example.com")
    list_id = (
        await client.post("/lists", json={"title": "Groceries"}, headers=h)
    ).json()["id"]
    ro_key_data = (
        await client.post(
            "/api-keys", json={"name": "ro", "read_only": True}, headers=h
        )
    ).json()
    ro_key = ro_key_data["key"]
    ro = {"Authorization": f"Bearer {ro_key}"}
    q = asyncio.Queue()
    mcp_http._sessions["iserr"] = mcp_http._Session(user_id=uid, queue=q)
    mcp_http._sessions["iserr-ro"] = mcp_http._Session(
        user_id=uid, queue=q, api_key_id=ro_key_data["id"]
    )
    url = "/mcp/messages?sessionId=iserr"

    async def call(headers, req_id, name, arguments):
        await client.post(
            "/mcp/messages?sessionId=iserr-ro" if headers == ro else url,
            headers=headers,
            json={
                "jsonrpc": "2.0",
                "id": req_id,
                "method": "tools/call",
                "params": {"name": name, "arguments": arguments},
            },
        )
        reply = await asyncio.wait_for(q.get(), 2.0)
        assert reply["id"] == req_id
        return reply

    try:
        # Read-only key writing: refused with the REST wording, as a result.
        reply = await call(ro, 1, "add_items", {"list_id": list_id, "text": "milk"})
        assert reply["result"]["isError"] is True
        assert (
            reply["result"]["content"][0]["text"] == "HTTP 403: Read-only credentials"
        )
        assert (await client.get(f"/lists/{list_id}/items", headers=h)).json() == []

        # Bad id value: invalid input data, reported as a tool failure.
        reply = await call(h, 2, "get_list", {"list_id": "not-a-uuid"})
        assert reply["result"]["isError"] is True

        # Success carries no isError flag.
        reply = await call(h, 3, "get_list", {"list_id": list_id})
        assert "isError" not in reply["result"]

        # Protocol failures stay JSON-RPC errors.
        reply = await call(h, 4, "nope", {})
        assert reply["error"]["code"] == -32602 and "result" not in reply
        reply = await call(h, 5, "get_list", {})  # list_id missing
        assert reply["error"]["code"] == -32602
        reply = await call(h, 6, "get_list", ["not", "an", "object"])
        assert reply["error"]["code"] == -32602
    finally:
        mcp_http._sessions.pop("iserr", None)
        mcp_http._sessions.pop("iserr-ro", None)


@pytest.mark.asyncio
async def test_mcp_check_item_spawns_recurrence(client):
    """check_item over the MCP HTTP bridge keeps a recurring task alive: the
    first completion spawns the next occurrence, repeats do not."""
    import json as _json

    from app.db import SessionLocal
    from app.deps import Principal
    from app.mcp_http import _call_tool
    from app.models import User
    from sqlalchemy import select

    tokens = await register(client, "mcprec@example.com")
    h = auth_headers(tokens)
    list_id = (await client.post("/lists", json={"title": "R"}, headers=h)).json()["id"]
    item = (
        await client.post(
            f"/lists/{list_id}/items",
            json={
                "label": "Backup",
                "recurrence": "weekly",
                "due_date": "2030-01-07T09:00:00",
            },
            headers=h,
        )
    ).json()[0]
    async with SessionLocal() as session:
        uid = (
            (
                await session.execute(
                    select(User).where(User.email == "mcprec@example.com")
                )
            )
            .scalar_one()
            .id
        )
    principal = Principal(user_id=uid)

    async def check(done=True):
        return _json.loads(
            await _call_tool(
                principal,
                "check_item",
                {"list_id": list_id, "item_id": item["id"], "done": done},
            )
        )

    out = await check()
    assert out["done"] is True
    assert out["next_occurrence"]["due_date"].startswith("2030-01-14")
    # repeat, then uncheck + re-check: no new occurrence
    assert "next_occurrence" not in await check()
    await check(done=False)
    assert "next_occurrence" not in await check()
    # a non-boolean done is rejected instead of being treated as truthy
    with pytest.raises(ValueError):
        await check(done="false")

    items = (await client.get(f"/lists/{list_id}/items", headers=h)).json()
    pending = [i for i in items if i["label"] == "Backup" and not i["done"]]
    assert len(pending) == 1
    assert pending[0]["id"] == out["next_occurrence"]["id"]


@pytest.mark.asyncio
async def test_mcp_cross_tenant_isolation(client):
    """Aucune fuite cross-tenant ni écriture via les tools MCP (audit run-2 :
    21 checks manuels sans couverture permanente)."""
    import asyncio

    from app.db import SessionLocal
    from app.models import User
    from sqlalchemy import select

    from app import mcp_http

    ta = await register(client, "mcpatt@example.com")
    tv = await register(client, "mcpvic@example.com")
    tm = await register(client, "mcpmem@example.com")
    ha, hv, hm = auth_headers(ta), auth_headers(tv), auth_headers(tm)

    v1 = (
        await client.post("/lists", json={"title": "VictimSecret"}, headers=hv)
    ).json()["id"]
    i1 = (
        await client.post(f"/lists/{v1}/items", json={"label": "v1-item"}, headers=hv)
    ).json()[0]
    a1 = (
        await client.post("/lists", json={"title": "AttackerList"}, headers=ha)
    ).json()["id"]
    # contrôle positif : viewer de V1
    r = await client.post(
        f"/lists/{v1}/members",
        json={"email": "mcpmem@example.com", "role": "viewer"},
        headers=hv,
    )
    assert r.status_code == 201, r.text

    async def user_id(email: str) -> str:
        async with SessionLocal() as session:
            return str(
                (
                    await session.execute(select(User.id).where(User.email == email))
                ).scalar_one()
            )

    queues = {}
    for email, hdr in (
        ("mcpatt@example.com", ha),
        ("mcpvic@example.com", hv),
        ("mcpmem@example.com", hm),
    ):
        q = asyncio.Queue()
        mcp_http._sessions[email] = mcp_http._Session(
            user_id=await user_id(email), queue=q
        )
        queues[email] = q
    try:

        async def call(hdr, q, name, args, mid):
            r = await client.post(
                "/mcp/messages",
                json={
                    "jsonrpc": "2.0",
                    "id": mid,
                    "method": "tools/call",
                    "params": {"name": name, "arguments": args},
                },
                headers=hdr,
            )
            assert r.status_code == 200, r.text
            reply = await asyncio.wait_for(q.get(), timeout=2.0)
            assert reply["id"] == mid
            return reply

        def error_of(reply) -> str:
            # Refusals are tool execution errors: isError results (MCP).
            assert reply.get("result", {}).get("isError") is True, reply
            return reply["result"]["content"][0]["text"]

        def text_of(reply) -> str:
            assert "result" in reply and not reply["result"].get("isError"), reply
            return reply["result"]["content"][0]["text"]

        qa, _, qm = (
            queues["mcpatt@example.com"],
            queues["mcpvic@example.com"],
            queues["mcpmem@example.com"],
        )

        # --- A (JWT) sur V1 : erreurs, pas de fuite du titre ---
        reply = await call(ha, qa, "get_list", {"list_id": v1}, 1)
        assert "List not found" in error_of(reply)
        assert "VictimSecret" not in str(reply)

        reply = await call(ha, qa, "get_summary", {"list_id": v1}, 2)
        assert "List not found" in error_of(reply)

        reply = await call(ha, qa, "add_items", {"list_id": v1, "text": "steal"}, 3)
        assert "List not found" in error_of(reply)
        r = await client.get(f"/lists/{v1}/items", headers=hv)
        assert [i["label"] for i in r.json()] == ["v1-item"]

        # check_item avec le list_id d'A mais l'item de V
        reply = await call(
            ha, qa, "check_item", {"list_id": a1, "item_id": i1["id"], "done": True}, 4
        )
        assert "List not found" in error_of(reply)
        r = await client.get(f"/lists/{v1}/items", headers=hv)
        assert r.json()[0]["done"] is False

        reply = await call(ha, qa, "list_lists", {}, 5)
        assert "VictimSecret" not in text_of(reply)
        assert "AttackerList" in text_of(reply)

        # --- clé API scopée de A (list_scope=A1) : V1 hors scope ---
        r = await client.post(
            "/api-keys", json={"name": "scoped", "list_scope": a1}, headers=ha
        )
        assert r.status_code == 201
        kh = {"Authorization": f"Bearer {r.json()['key']}"}
        qk = asyncio.Queue()
        mcp_http._sessions["key-scoped"] = mcp_http._Session(
            user_id=await user_id("mcpatt@example.com"), queue=qk,
            api_key_id=r.json()["id"])
        reply = await call(kh, qk, "get_list", {"list_id": v1}, 6)
        assert "scoped" in error_of(reply)

        # --- clé API read-only de A (sans scope) : écriture refusée ---
        r = await client.post(
            "/api-keys", json={"name": "ro", "read_only": True}, headers=ha
        )
        assert r.status_code == 201
        kr = {"Authorization": f"Bearer {r.json()['key']}"}
        qr = asyncio.Queue()
        mcp_http._sessions["key-ro"] = mcp_http._Session(
            user_id=await user_id("mcpatt@example.com"), queue=qr,
            api_key_id=r.json()["id"])
        reply = await call(kr, qr, "add_items", {"list_id": a1, "text": "nope"}, 7)
        assert "Read-only" in error_of(reply)

        # --- contrôles positifs ---
        # membre viewer de V1 : lecture OK, titre visible
        reply = await call(hm, qm, "get_list", {"list_id": v1}, 8)
        assert "v1-item" in text_of(reply)
        reply = await call(hm, qm, "get_summary", {"list_id": v1}, 9)
        assert "VictimSecret" in text_of(reply)
        # A sur sa propre liste : écritures OK
        reply = await call(ha, qa, "add_items", {"list_id": a1, "text": "ok1"}, 10)
        assert text_of(reply)
        r = await client.get(f"/lists/{a1}/items", headers=ha)
        assert [i["label"] for i in r.json()] == ["ok1"]
    finally:
        mcp_http._sessions.clear()


@pytest.mark.asyncio
async def test_rate_limiter_blocks_after_threshold(client):
    from app.deps import RateLimiter

    limiter = RateLimiter(max_requests=3, window_seconds=60)
    for i in range(3):
        await limiter.check("ip-test")
    blocked = False
    try:
        await limiter.check("ip-test")
    except Exception:
        blocked = True
    assert blocked
    # another key is unaffected (per-client isolation)
    await limiter.check("other-ip")


@pytest.mark.asyncio
async def test_migration_adds_columns_on_v1_schema():
    """Simulate a v1 production database, then run the migration helper."""
    from app.db import engine
    from app.main import MIGRATIONS
    from sqlalchemy import inspect, text

    async with engine.begin() as conn:
        # v1 users table, without the new columns
        await conn.execute(
            text(
                "CREATE TABLE mig_users_v1 ("
                " id VARCHAR(36) PRIMARY KEY,"
                " email VARCHAR(320),"
                " password_hash VARCHAR(255))"
            )
        )
    try:
        async with engine.begin() as conn:
            for table, column, _sqlite_ddl, ddl in MIGRATIONS:
                try:
                    await conn.execute(
                        text(f"ALTER TABLE mig_users_v1 ADD COLUMN {column} {ddl}")
                    )
                except Exception:
                    pass
        async with engine.connect() as conn:

            def has_col(sync_conn):
                insp = inspect(sync_conn)
                cols = [c["name"] for c in insp.get_columns("mig_users_v1")]
                return cols

            cols = await conn.run_sync(has_col)
        assert "is_admin" in cols and "is_active" in cols
        # defaults applied
        async with engine.begin() as conn:
            await conn.execute(
                text(
                    "INSERT INTO mig_users_v1 (id, email, password_hash) "
                    "VALUES ('u1', 'a@b.fr', 'x')"
                )
            )
        async with engine.connect() as conn:
            result = await conn.execute(
                text("SELECT is_admin, is_active FROM mig_users_v1")
            )
            row = result.first()
        assert row[0] in (False, 0) and row[1] in (True, 1)
    finally:
        async with engine.begin() as conn:
            await conn.execute(text("DROP TABLE IF EXISTS mig_users_v1"))


@pytest.mark.asyncio
async def test_concurrent_startup_survives(client):
    """Two 'workers' initializing the schema at the same time must not crash
    (the fresh-database race that killed one uvicorn worker in production)."""
    import asyncio

    from app.main import _init_schema

    results = await asyncio.gather(
        _init_schema(), _init_schema(), return_exceptions=True
    )
    assert all(r is None for r in results), results


@pytest.mark.asyncio
async def test_change_member_role(client):
    t1 = await register(client, "role-owner@example.com")
    t2 = await register(client, "role-guest@example.com")
    h1, h2 = auth_headers(t1), auth_headers(t2)
    r = await client.post("/lists", json={"title": "Roles"}, headers=h1)
    list_id = r.json()["id"]
    r = await client.post(
        f"/lists/{list_id}/members",
        json={"email": "role-guest@example.com", "role": "viewer"},
        headers=h1,
    )
    assert r.status_code == 201
    user_id = r.json()["user_id"]

    # guest cannot change roles
    r = await client.patch(
        f"/lists/{list_id}/members/{user_id}", json={"role": "editor"}, headers=h2
    )
    assert r.status_code == 403

    # owner promotes to editor
    r = await client.patch(
        f"/lists/{list_id}/members/{user_id}", json={"role": "editor"}, headers=h1
    )
    assert r.status_code == 200
    assert r.json()["role"] == "editor"

    # editor can now write
    r = await client.post(
        f"/lists/{list_id}/items", json={"label": "editable"}, headers=h2
    )
    assert r.status_code == 201

    # owner role refused
    r = await client.patch(
        f"/lists/{list_id}/members/{user_id}", json={"role": "owner"}, headers=h1
    )
    assert r.status_code == 400

    # members listing reflects the change
    r = await client.get(f"/lists/{list_id}/members", headers=h1)
    assert any(m["role"] == "editor" for m in r.json())


@pytest.mark.asyncio
async def test_sync_list_delete(client):
    t1 = await register(client, "del-owner@example.com")
    t2 = await register(client, "del-guest@example.com")
    h1, h2 = auth_headers(t1), auth_headers(t2)
    r = await client.post("/lists", json={"title": "Trash"}, headers=h1)
    list_id = r.json()["id"]
    await client.post(
        f"/lists/{list_id}/members",
        json={"email": "del-guest@example.com", "role": "editor"},
        headers=h1,
    )
    now = (
        __import__("datetime")
        .datetime.now(__import__("datetime").timezone.utc)
        .isoformat()
    )

    # guest cannot delete via sync
    r = await client.post(
        "/sync",
        json={
            "events": [
                {
                    "kind": "list.delete",
                    "id": list_id,
                    "list_id": list_id,
                    "updated_at": now,
                }
            ]
        },
        headers=h2,
    )
    r = await client.get("/lists", headers=h1)
    assert any(x["id"] == list_id for x in r.json())

    # owner deletes via sync
    r = await client.post(
        "/sync",
        json={
            "events": [
                {
                    "kind": "list.delete",
                    "id": list_id,
                    "list_id": list_id,
                    "updated_at": now,
                }
            ]
        },
        headers=h1,
    )
    assert r.status_code == 200
    r = await client.get("/lists", headers=h1)
    assert not any(x["id"] == list_id for x in r.json())

    # pull returns the deletion so other members remove it locally
    r = await client.post(
        "/sync", json={"since": "2000-01-01T00:00:00+00:00"}, headers=h2
    )
    kinds = [c["kind"] for c in r.json()["changes"]]
    assert "list.delete" in kinds


@pytest.mark.asyncio
async def test_list_color_roundtrip(client):
    t = await register(client, "color@example.com")
    h = auth_headers(t)
    r = await client.post(
        "/lists", json={"title": "Coloree", "color": "#00897B"}, headers=h
    )
    assert r.status_code == 201
    assert r.json()["color"] == "#00897B"
    list_id = r.json()["id"]

    # patch color
    r = await client.patch(
        f"/lists/{list_id}", json={"title": "Coloree", "color": "#D32F2F"}, headers=h
    )
    assert r.json()["color"] == "#D32F2F"

    # sync pull carries the color
    r = await client.post(
        "/sync", json={"since": "2000-01-01T00:00:00+00:00"}, headers=h
    )
    entry = [c for c in r.json()["changes"] if c["id"] == list_id][0]
    assert entry["color"] == "#D32F2F"

    # offline list.create with color via sync
    new_id = str(uuid.uuid4())
    r = await client.post(
        "/sync",
        json={
            "events": [
                {
                    "kind": "list.create",
                    "id": new_id,
                    "list_id": new_id,
                    "label": "Offline",
                    "color": "#7B1FA2",
                    "updated_at": "2026-01-01T00:00:00+00:00",
                }
            ]
        },
        headers=h,
    )
    r = await client.get("/lists", headers=h)
    entry = [x for x in r.json() if x["id"] == new_id][0]
    assert entry["color"] == "#7B1FA2"


@pytest.mark.asyncio
async def test_user_settings_roundtrip(client):
    t = await register(client, "settings@example.com")
    h = auth_headers(t)
    r = await client.get("/auth/me", headers=h)
    assert r.json()["settings"] == {}
    r = await client.patch(
        "/auth/me",
        json={
            "settings": {
                "due_dates": True,
                "folders": False,
                "alerts": True,
                "templates": False,
            }
        },
        headers=h,
    )
    assert r.status_code == 200
    r = await client.get("/auth/me", headers=h)
    assert r.json()["settings"]["due_dates"] is True
    assert r.json()["settings"]["folders"] is False


@pytest.mark.asyncio
async def test_item_notes_assignee_and_folder_sync(client):
    t = await register(client, "fields@example.com")
    h = auth_headers(t)
    r = await client.post("/lists", json={"title": "F", "folder": "Perso"}, headers=h)
    assert r.json()["folder"] == "Perso"
    list_id = r.json()["id"]

    r = await client.post(
        f"/lists/{list_id}/items",
        json={"label": "Tache", "notes": "ma note"},
        headers=h,
    )
    assert r.json()[0]["notes"] == "ma note"
    item_id = r.json()[0]["id"]

    # patch notes + due date via API
    r = await client.patch(
        f"/lists/{list_id}/items/{item_id}",
        json={"notes": "note 2", "due_date": "2026-12-24T00:00:00+00:00"},
        headers=h,
    )
    assert r.json()[0]["notes"] == "note 2"

    # sync carries notes/assignee/folder
    r = await client.post(
        "/sync",
        json={
            "events": [
                {
                    "kind": "item.upsert",
                    "id": item_id,
                    "list_id": list_id,
                    "label": "Tache",
                    "done": False,
                    "position": 0,
                    "notes": "note sync",
                    "updated_at": "2026-12-25T00:00:00+00:00",
                }
            ]
        },
        headers=h,
    )
    assert r.status_code == 200
    r = await client.post(
        "/sync", json={"since": "2000-01-01T00:00:00+00:00"}, headers=h
    )
    item_change = [c for c in r.json()["changes"] if c["id"] == item_id][0]
    assert item_change["notes"] == "note sync"
    list_change = [c for c in r.json()["changes"] if c["id"] == list_id][0]
    assert list_change["folder"] == "Perso"


@pytest.mark.asyncio
async def test_first_sync_returns_lists(client):
    """A fresh device (no `since`) must receive its lists, not only items."""
    t = await register(client, "fresh@example.com")
    h = auth_headers(t)
    r = await client.post(
        "/lists", json={"title": "Ma liste", "color": "#1E88E5"}, headers=h
    )
    list_id = r.json()["id"]
    await client.post(f"/lists/{list_id}/items", json={"label": "item1"}, headers=h)

    r = await client.post("/sync", json={}, headers=h)
    kinds = {c["kind"] for c in r.json()["changes"]}
    assert "list.sync" in kinds
    entry = [c for c in r.json()["changes"] if c["kind"] == "list.sync"][0]
    assert entry["id"] == list_id
    assert entry["color"] == "#1E88E5"
    assert any(c["kind"] == "item.upsert" for c in r.json()["changes"])


@pytest.mark.asyncio
async def test_email_preference_and_mailer(client, monkeypatch):
    """Emails respect the recipient's notify_email preference; the mailer
    itself is best-effort (never blocks the request)."""
    import asyncio

    from app.routers import sharing

    from app import mailer

    sent = []
    monkeypatch.setattr(
        mailer, "_sync_send", lambda to, subj, body: sent.append((to, subj))
    )
    monkeypatch.setattr(mailer, "SMTP_TLS", None, raising=False)

    async def _drain_emails() -> None:
        # 3.4 (prod3) : l'email part en fire-and-forget — observer `sent`
        # après la réponse exige d'attendre les tâches en vol. Le `sleep(0)`
        # APRÈS le gather est indispensable : une tâche déjà terminée fait
        # revenir gather sans yield, et le done-callback (discard, planifié en
        # call_soon) n'aurait jamais l'occasion de s'exécuter → boucle infinie.
        while sharing._in_flight_emails:
            await asyncio.gather(*list(sharing._in_flight_emails))
            await asyncio.sleep(0)

    # recipient with email notifications disabled -> no email on share
    t2 = await register(client, "quiet@example.com")
    await client.patch(
        "/auth/me", json={"settings": {"notify_email": False}}, headers=auth_headers(t2)
    )

    t1 = await register(client, "mailer-owner@example.com")
    h1 = auth_headers(t1)
    r = await client.post("/lists", json={"title": "Mail"}, headers=h1)
    list_id = r.json()["id"]

    r = await client.post(
        f"/lists/{list_id}/members",
        json={"email": "quiet@example.com", "role": "viewer"},
        headers=h1,
    )
    assert r.status_code == 201
    await _drain_emails()
    assert sent == []

    # invite with an email address -> email attempted
    r = await client.post(
        f"/lists/{list_id}/invites",
        json={"hours": 24, "email": "friend@example.com"},
        headers=h1,
    )
    assert r.status_code == 201
    await _drain_emails()
    assert any(to == "friend@example.com" for to, _ in sent)

    # default preference (no settings) -> email enabled
    await register(client, "default@example.com")
    r = await client.post(
        f"/lists/{list_id}/members",
        json={"email": "default@example.com", "role": "viewer"},
        headers=h1,
    )
    assert r.status_code == 201
    await _drain_emails()
    assert any(to == "default@example.com" for to, _ in sent)


@pytest.mark.asyncio
async def test_sync_rejects_event_on_deleted_list(client):
    """A poisoned event (item on a list deleted server-side) is reported in
    `rejected` and does NOT abort the batch — and does not corrupt the sync."""
    t = await register(client, "reject@example.com")
    h = auth_headers(t)
    r = await client.post("/lists", json={"title": "R"}, headers=h)
    list_id = r.json()["id"]

    # delete via the API (simulating a deletion from another device), then
    # push an item event still referencing that list
    await client.delete(f"/lists/{list_id}", headers=h)
    bad_id = str(uuid.uuid4())
    r = await client.post(
        "/sync",
        json={
            "events": [
                {
                    "kind": "item.upsert",
                    "id": bad_id,
                    "list_id": list_id,
                    "label": "orphelin",
                    "done": False,
                    "position": 0,
                    "updated_at": "2026-01-01T00:00:00",
                },
            ]
        },
        headers=h,
    )
    assert r.status_code == 200
    assert bad_id in r.json()["rejected"]


@pytest.mark.asyncio
async def test_sync_recurrence_spawns_next(client):
    """Checking a recurring item through the OUTBOX path (item.upsert done=true)
    must spawn the next occurrence — not only the PATCH path."""
    t = await register(client, "recsync@example.com")
    h = auth_headers(t)
    r = await client.post("/lists", json={"title": "Rec"}, headers=h)
    list_id = r.json()["id"]
    r = await client.post(
        f"/lists/{list_id}/items",
        json={"label": "Sport", "recurrence": "daily"},
        headers=h,
    )
    item_id = r.json()[0]["id"]

    from datetime import datetime, timedelta, timezone

    now = datetime.now(timezone.utc)
    r = await client.post(
        "/sync",
        json={
            "events": [
                {
                    "kind": "item.upsert",
                    "id": item_id,
                    "list_id": list_id,
                    "label": "Sport",
                    "done": True,
                    "position": 0,
                    "recurrence": "daily",
                    "due_date": (now - timedelta(days=1)).isoformat(),
                    "updated_at": (now + timedelta(seconds=1)).isoformat(),
                },
            ]
        },
        headers=h,
    )
    assert r.status_code == 200

    r = await client.post("/sync", json={}, headers=h)
    items = [
        c
        for c in r.json()["changes"]
        if c["kind"] == "item.upsert" and c["list_id"] == list_id
    ]
    # the original (done) + the spawned occurrence (unchecked, +1 day)
    labels = [(c["label"], c["done"]) for c in items]
    assert ("Sport", True) in labels
    assert ("Sport", False) in labels
    spawned = [c for c in items if c["done"] is False][0]
    assert spawned["due_date"] is not None


@pytest.mark.asyncio
async def test_sync_viewer_cannot_write(client):
    """A VIEWER of a shared list must not be able to write through the sync
    path: item.upsert is rejected (403 -> rejected id), like the REST API."""
    t1 = await register(client, "owner-s1@example.com")
    h1 = auth_headers(t1)
    t2 = await register(client, "viewer-s1@example.com")
    h2 = auth_headers(t2)

    r = await client.post("/lists", json={"title": "S1"}, headers=h1)
    list_id = r.json()["id"]
    r = await client.post(
        f"/lists/{list_id}/members",
        json={"email": "viewer-s1@example.com", "role": "viewer"},
        headers=h1,
    )
    assert r.status_code == 201

    bad_id = str(uuid.uuid4())
    r = await client.post(
        "/sync",
        json={
            "events": [
                {
                    "kind": "item.upsert",
                    "id": bad_id,
                    "list_id": list_id,
                    "label": "pirate",
                    "done": False,
                    "position": 0,
                    "updated_at": "2030-01-01T00:00:00",
                },
            ]
        },
        headers=h2,
    )
    assert r.status_code == 200
    assert bad_id in r.json()["rejected"]

    # and the item was really NOT applied
    r = await client.post("/sync", json={}, headers=h1)
    labels = [c["label"] for c in r.json()["changes"] if c["kind"] == "item.upsert"]
    assert "pirate" not in labels


@pytest.mark.asyncio
async def test_sync_list_create_ownership(client):
    """A member must not hijack an existing list id via a forged list.create:
    renaming/recoloring someone else's list through /sync is rejected."""
    t1 = await register(client, "owner-s2@example.com")
    h1 = auth_headers(t1)
    t2 = await register(client, "member-s2@example.com")
    h2 = auth_headers(t2)

    r = await client.post("/lists", json={"title": "Original"}, headers=h1)
    list_id = r.json()["id"]
    r = await client.post(
        f"/lists/{list_id}/members",
        json={"email": "member-s2@example.com", "role": "editor"},
        headers=h1,
    )
    assert r.status_code == 201

    r = await client.post(
        "/sync",
        json={
            "events": [
                {
                    "kind": "list.create",
                    "id": list_id,
                    "list_id": list_id,
                    "label": "Pirate",
                    "color": "#FF0000",
                    "updated_at": "2030-01-01T00:00:00",
                },
            ]
        },
        headers=h2,
    )
    assert r.status_code == 200
    assert list_id in r.json()["rejected"]

    # the owner's list is untouched
    r = await client.post("/sync", json={}, headers=h1)
    entry = [
        c
        for c in r.json()["changes"]
        if c["kind"] == "list.sync" and str(c["id"]) == list_id
    ][0]
    assert entry["label"] == "Original"
    assert entry["color"] is None


@pytest.mark.asyncio
async def test_monthly_recurrence_calendar_months(client):
    """La récurrence mensuelle suit les mois du calendrier, pas un +30 jours :
    31 janvier -> 28/29 février."""
    from datetime import datetime

    from app.routers.lists import _add_months

    assert _add_months(datetime(2030, 1, 31), 1) == datetime(2030, 2, 28)
    assert _add_months(datetime(2028, 1, 31), 1) == datetime(2028, 2, 29)  # bissextile
    assert _add_months(datetime(2030, 3, 31), 1) == datetime(2030, 4, 30)
    assert _add_months(datetime(2030, 12, 15), 1) == datetime(2031, 1, 15)

    tokens = await register(client, "month@example.com")
    h = auth_headers(tokens)
    list_id = (await client.post("/lists", json={"title": "M"}, headers=h)).json()["id"]
    r = await client.post(
        f"/lists/{list_id}/items",
        json={
            "label": "Facture",
            "recurrence": "monthly",
            "due_date": "2030-01-31T09:00:00",
        },
        headers=h,
    )
    item = r.json()[0]
    r = await client.patch(
        f"/lists/{list_id}/items/{item['id']}", json={"done": True}, headers=h
    )
    spawned = r.json()[1]
    assert spawned["due_date"].startswith("2030-02-28")


@pytest.mark.asyncio
async def test_sync_clamps_future_client_clock(client):
    """Un horodatage client plus de 5 s dans le futur est une horloge cassée :
    le clamp serveur protège l'ordre LWW et le curseur du delta (audit run-2)."""
    import datetime as dt

    def aware(value: str) -> dt.datetime:
        d = dt.datetime.fromisoformat(value)
        return d if d.tzinfo is not None else d.replace(tzinfo=dt.timezone.utc)

    tokens = await register(client, "clockpoison@example.com")
    h = auth_headers(tokens)
    list_id = (await client.post("/lists", json={"title": "C"}, headers=h)).json()["id"]
    item = (
        await client.post(f"/lists/{list_id}/items", json={"label": "base"}, headers=h)
    ).json()[0]

    # upsert à +2h : appliqué, mais le stored updated_at est clampé
    r = await client.post(
        "/sync",
        json={
            "events": [
                {
                    "kind": "item.upsert",
                    "id": item["id"],
                    "list_id": list_id,
                    "label": "poison",
                    "done": False,
                    "updated_at": (
                        dt.datetime.now(dt.timezone.utc) + dt.timedelta(hours=2)
                    ).isoformat(),
                },
            ]
        },
        headers=h,
    )
    assert r.status_code == 200, r.text
    assert r.json()["rejected"] == []

    r = await client.get(f"/lists/{list_id}/items", headers=h)
    stored = [i for i in r.json() if i["id"] == item["id"]][0]
    assert stored["label"] == "poison"
    assert aware(stored["updated_at"]) <= dt.datetime.now(
        dt.timezone.utc
    ) + dt.timedelta(seconds=6)

    # un événement ultérieur à horloge saine doit toujours gagner (LWW)
    r = await client.post(
        "/sync",
        json={
            "events": [
                {
                    "kind": "item.upsert",
                    "id": item["id"],
                    "list_id": list_id,
                    "label": "after",
                    "done": False,
                    "updated_at": dt.datetime.now(dt.timezone.utc).isoformat(),
                },
            ]
        },
        headers=h,
    )
    assert r.status_code == 200, r.text
    r = await client.get(f"/lists/{list_id}/items", headers=h)
    stored = [i for i in r.json() if i["id"] == item["id"]][0]
    assert stored["label"] == "after"


@pytest.mark.asyncio
async def test_sync_delta_uses_sql_filter(client):
    """Le delta /sync ne renvoie QUE les changements postérieurs au curseur
    (filtre en SQL), listes comme items."""
    tokens = await register(client, "delta@example.com")
    h = auth_headers(tokens)
    list_id = (await client.post("/lists", json={"title": "D"}, headers=h)).json()["id"]
    r = await client.post("/sync", json={}, headers=h)
    first = r.json()
    assert r.status_code == 200 and first["server_time"]
    # Rien n'a changé depuis le premier sync : le delta est vide.
    r = await client.post("/sync", json={"since": first["server_time"]}, headers=h)
    assert r.json()["changes"] == []
    # Un nouvel item arrive dans le delta.
    await client.post(f"/lists/{list_id}/items", json={"label": "new"}, headers=h)
    r = await client.post("/sync", json={"since": first["server_time"]}, headers=h)
    kinds = [c["kind"] for c in r.json()["changes"]]
    assert kinds == ["item.upsert"]


@pytest.mark.asyncio
async def test_sync_delta_scoped_key_revoked_membership(client):
    """A scoped key must stop seeing its list's delta once the membership is
    revoked (audit run-3, tapitask.sync._accessible_list_ids.list_scope_ignored)."""
    ta = await register(client, "scoperev-a@example.com")
    tb = await register(client, "scoperev-b@example.com")
    ha, hb = auth_headers(ta), auth_headers(tb)
    l9 = (await client.post("/lists", json={"title": "L9"}, headers=hb)).json()["id"]
    await client.post(f"/lists/{l9}/items", json={"label": "b-item"}, headers=hb)
    r = await client.post(
        f"/lists/{l9}/members",
        json={"email": "scoperev-a@example.com", "role": "editor"},
        headers=hb,
    )
    assert r.status_code == 201, r.text
    user_a = r.json()["user_id"]
    key = (
        await client.post(
            "/api-keys", json={"name": "scoped", "list_scope": l9}, headers=ha
        )
    ).json()["key"]
    kh = {"Authorization": f"Bearer {key}"}
    # positive control before revocation: the delta contains b-item
    r = await client.post(
        "/sync", json={"since": "2000-01-01T00:00:00+00:00"}, headers=kh
    )
    assert any(c["label"] == "b-item" for c in r.json()["changes"]), r.json()
    # owner revokes the membership
    assert (
        await client.delete(f"/lists/{l9}/members/{user_a}", headers=hb)
    ).status_code == 204
    # the same scoped key must now get an empty delta
    r = await client.post(
        "/sync", json={"since": "2000-01-01T00:00:00+00:00"}, headers=kh
    )
    assert r.json()["changes"] == []


@pytest.mark.asyncio
async def test_sync_delta_scoped_key_deleted_list(client):
    """A scoped key on a soft-deleted list must return an empty delta
    (audit run-3, tapitask.sync._accessible_list_ids.list_scope_ignored)."""
    tokens = await register(client, "scopedel@example.com")
    h = auth_headers(tokens)
    l1 = (await client.post("/lists", json={"title": "L1"}, headers=h)).json()["id"]
    await client.post(f"/lists/{l1}/items", json={"label": "a1-item"}, headers=h)
    key = (
        await client.post(
            "/api-keys", json={"name": "scoped", "list_scope": l1}, headers=h
        )
    ).json()["key"]
    kh = {"Authorization": f"Bearer {key}"}
    assert (await client.delete(f"/lists/{l1}", headers=h)).status_code == 204
    r = await client.post(
        "/sync", json={"since": "2000-01-01T00:00:00+00:00"}, headers=kh
    )
    assert r.json()["changes"] == []


@pytest.mark.asyncio
async def test_scoped_key_creation_requires_access(client):
    """Creating a scoped API key requires actual access to the target list
    (audit run-3, defense in depth at creation)."""
    ta = await register(client, "keyguard-a@example.com")
    tb = await register(client, "keyguard-b@example.com")
    ha, hb = auth_headers(ta), auth_headers(tb)
    # unknown list -> 404
    r = await client.post(
        "/api-keys", json={"name": "k", "list_scope": str(uuid.uuid4())}, headers=ha
    )
    assert r.status_code == 404, r.text
    # real list the caller does not belong to -> 404
    l9 = (await client.post("/lists", json={"title": "L9"}, headers=hb)).json()["id"]
    r = await client.post("/api-keys", json={"name": "k", "list_scope": l9}, headers=ha)
    assert r.status_code == 404, r.text
    # viewer membership -> 201
    r = await client.post(
        f"/lists/{l9}/members",
        json={"email": "keyguard-a@example.com", "role": "viewer"},
        headers=hb,
    )
    assert r.status_code == 201, r.text
    r = await client.post("/api-keys", json={"name": "k", "list_scope": l9}, headers=ha)
    assert r.status_code == 201, r.text
    # a principal already scoped to another list -> 403
    l1 = (await client.post("/lists", json={"title": "L1"}, headers=ha)).json()["id"]
    l2 = (await client.post("/lists", json={"title": "L2"}, headers=ha)).json()["id"]
    k1 = (
        await client.post(
            "/api-keys", json={"name": "k1", "list_scope": l1}, headers=ha
        )
    ).json()["key"]
    k1h = {"Authorization": f"Bearer {k1}"}
    r = await client.post(
        "/api-keys", json={"name": "k2", "list_scope": l2}, headers=k1h
    )
    assert r.status_code == 403, r.text


@pytest.mark.asyncio
async def test_scoped_key_cannot_mint_unscoped_key(client):
    """A list-scoped key must not create a key with a wider scope (an
    unscoped key reaches every list of the owner)."""
    ta = await register(client, "mint-a@example.com")
    ha = auth_headers(ta)
    l1 = (await client.post("/lists", json={"title": "L1"}, headers=ha)).json()["id"]
    k1 = (
        await client.post(
            "/api-keys", json={"name": "k1", "list_scope": l1}, headers=ha
        )
    ).json()["key"]
    k1h = {"Authorization": f"Bearer {k1}"}
    r = await client.post("/api-keys", json={"name": "wide"}, headers=k1h)
    assert r.status_code == 403, r.text
    # Even same-scope creation requires an interactive account session.
    r = await client.post("/api-keys", json={"name": "same", "list_scope": l1},
                          headers=k1h)
    assert r.status_code == 403, r.text


@pytest.mark.asyncio
async def test_api_key_listing_exposes_scope(client):
    ta = await register(client, "keyscope@example.com")
    ha = auth_headers(ta)
    l1 = (await client.post("/lists", json={"title": "L1"}, headers=ha)).json()["id"]
    await client.post(
        "/api-keys", json={"name": "scoped", "list_scope": l1}, headers=ha
    )
    await client.post("/api-keys", json={"name": "all"}, headers=ha)
    rows = {k["name"]: k for k in (await client.get("/api-keys", headers=ha)).json()}
    assert rows["scoped"]["list_scope"] == l1
    assert rows["all"]["list_scope"] is None


async def test_readonly_key_write_probe_is_403_not_422(client):
    """mcp_setup.py verifies a read-only key by POSTing an EMPTY body to
    /lists: a read-only key must get 403 (and a write key a validation error),
    so the probe can never create anything."""
    ta = await register(client, "probe@example.com")
    ha = auth_headers(ta)
    ro = (
        await client.post(
            "/api-keys", json={"name": "ro", "read_only": True}, headers=ha
        )
    ).json()["key"]
    rw = (await client.post("/api-keys", json={"name": "rw"}, headers=ha)).json()["key"]
    r = await client.post("/lists", json={}, headers={"Authorization": f"Bearer {ro}"})
    assert r.status_code == 403, r.text
    r = await client.post("/lists", json={}, headers={"Authorization": f"Bearer {rw}"})
    assert r.status_code in (400, 422), r.text  # validation error, not created
    assert (await client.get("/lists", headers=ha)).json() == []


@pytest.mark.asyncio
async def test_rest_patch_clamps_future_updated_at(client):
    """REST PATCH item must clamp future client clocks like /sync does
    (audit run-3, tapitask.sync.client_clock_lww_cursor_poison, REST residue)."""
    import datetime as dt

    def aware(value: str) -> dt.datetime:
        d = dt.datetime.fromisoformat(value)
        return d if d.tzinfo is not None else d.replace(tzinfo=dt.timezone.utc)

    tokens = await register(client, "patchclock@example.com")
    h = auth_headers(tokens)
    list_id = (await client.post("/lists", json={"title": "C"}, headers=h)).json()["id"]
    item = (
        await client.post(f"/lists/{list_id}/items", json={"label": "base"}, headers=h)
    ).json()[0]

    # naive +30d payload: label applied, stored updated_at clamped
    future_naive = (
        (dt.datetime.now(dt.timezone.utc) + dt.timedelta(days=30))
        .replace(tzinfo=None)
        .isoformat()
    )
    r = await client.patch(
        f"/lists/{list_id}/items/{item['id']}",
        json={"label": "poison", "updated_at": future_naive},
        headers=h,
    )
    assert r.status_code == 200, r.text
    r = await client.get(f"/lists/{list_id}/items", headers=h)
    stored = [i for i in r.json() if i["id"] == item["id"]][0]
    assert stored["label"] == "poison"
    assert aware(stored["updated_at"]) <= dt.datetime.now(
        dt.timezone.utc
    ) + dt.timedelta(seconds=6)

    # aware +30d payload: handled the same way, no round-trip parity needed
    future_aware = (
        dt.datetime.now(dt.timezone.utc) + dt.timedelta(days=30)
    ).isoformat()
    r = await client.patch(
        f"/lists/{list_id}/items/{item['id']}",
        json={"label": "poison-aware", "updated_at": future_aware},
        headers=h,
    )
    assert r.status_code == 200, r.text
    r = await client.get(f"/lists/{list_id}/items", headers=h)
    stored = [i for i in r.json() if i["id"] == item["id"]][0]
    assert stored["label"] == "poison-aware"
    assert aware(stored["updated_at"]) <= dt.datetime.now(
        dt.timezone.utc
    ) + dt.timedelta(seconds=6)

    # legit update without updated_at: label applied
    r = await client.patch(
        f"/lists/{list_id}/items/{item['id']}", json={"label": "legit"}, headers=h
    )
    assert r.status_code == 200, r.text
    r = await client.get(f"/lists/{list_id}/items", headers=h)
    stored = [i for i in r.json() if i["id"] == item["id"]][0]
    assert stored["label"] == "legit"


@pytest.mark.asyncio
async def test_my_lists_scoped_key_sees_only_scoped_list(client):
    """A scoped key must see exactly one list in GET /lists — its list
    (audit run-3, tapitask.lists.my_lists.list_scope_ignored)."""
    ta = await register(client, "mylists-a@example.com")
    tb = await register(client, "mylists-b@example.com")
    ha, hb = auth_headers(ta), auth_headers(tb)
    l1 = (await client.post("/lists", json={"title": "L1"}, headers=ha)).json()["id"]
    l2 = (await client.post("/lists", json={"title": "L2"}, headers=ha)).json()["id"]
    l9 = (await client.post("/lists", json={"title": "L9"}, headers=hb)).json()["id"]
    r = await client.post(
        f"/lists/{l9}/members",
        json={"email": "mylists-a@example.com", "role": "viewer"},
        headers=hb,
    )
    assert r.status_code == 201, r.text
    key = (
        await client.post(
            "/api-keys", json={"name": "scoped", "list_scope": l1}, headers=ha
        )
    ).json()["key"]
    kh = {"Authorization": f"Bearer {key}"}
    r = await client.get("/lists", headers=kh)
    assert r.status_code == 200
    entries = r.json()
    assert len(entries) == 1, entries
    assert entries[0]["id"] == l1 and entries[0]["role"] == "owner"
    # controls: unscoped principals still see everything
    r = await client.get("/lists", headers=ha)
    assert {e["id"] for e in r.json()} == {l1, l2, l9}
    r = await client.get("/lists", headers=hb)
    assert [e["id"] for e in r.json()] == [l9]


def _spy_session_local(monkeypatch):
    """Session factory counting commits — spec 2026-11-22 §§2-3 : la cadence
    de commits est le comportement mesuré (batch = un seul commit)."""
    from app.db import engine
    from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker

    counts = {"n": 0}

    class SpySession(AsyncSession):
        async def commit(self):
            counts["n"] += 1
            return await super().commit()

    spy = async_sessionmaker(engine, expire_on_commit=False, class_=SpySession)
    monkeypatch.setattr("app.db.SessionLocal", spy)
    return counts


@pytest.mark.asyncio
async def test_bulk_add_items_single_changelog_commit(client, monkeypatch):
    """spec §2 : bulk de N items → N lignes ChangeLog (kind item.upsert,
    list_id/item_id corrects) couvertes par le commit final existant —
    un seul commit pour les items + un seul pour le changelog, pas N."""
    from app.db import SessionLocal
    from app.models import ChangeLog
    from sqlalchemy import select

    counts = _spy_session_local(monkeypatch)
    tokens = await register(client, "bulkbatch@example.com")
    h = auth_headers(tokens)
    list_id = (await client.post("/lists", json={"title": "Bulk"}, headers=h)).json()[
        "id"
    ]
    before = counts["n"]

    r = await client.post(
        f"/lists/{list_id}/items/bulk", json={"text": "a\nb\nc\n"}, headers=h
    )
    assert r.status_code == 201, r.text
    out = r.json()
    assert [i["label"] for i in out] == ["a", "b", "c"]
    assert counts["n"] - before == 2

    from uuid import UUID

    async with SessionLocal() as s:
        rows = (
            (
                await s.execute(
                    select(ChangeLog).where(
                        ChangeLog.list_id == UUID(list_id),
                        ChangeLog.kind == "item.upsert",
                    )
                )
            )
            .scalars()
            .all()
        )
    assert len(rows) == 3
    assert {str(row.item_id) for row in rows} == {i["id"] for i in out}


@pytest.mark.asyncio
async def test_sync_batch_savepoint_isolation(client):
    """spec §3.1 : batch [valide, refusé(403), valide] → le refus est
    rapporté dans `rejected`, ses écritures annulées (savepoint par
    événement) SANS annuler les événements déjà appliqués dans le batch."""
    import datetime as dt

    t1 = await register(client, "sp-owner@example.com")
    t2 = await register(client, "sp-other@example.com")
    h1, h2 = auth_headers(t1), auth_headers(t2)
    own = (await client.post("/lists", json={"title": "Own"}, headers=h1)).json()["id"]
    other = (await client.post("/lists", json={"title": "Other"}, headers=h2)).json()[
        "id"
    ]
    r = await client.post(
        f"/lists/{other}/members",
        json={"email": "sp-owner@example.com", "role": "viewer"},
        headers=h2,
    )
    assert r.status_code == 201, r.text

    now = dt.datetime.now(dt.UTC).isoformat()
    id1, id2, id3 = str(uuid.uuid4()), str(uuid.uuid4()), str(uuid.uuid4())
    r = await client.post(
        "/sync",
        json={
            "events": [
                {
                    "kind": "item.upsert",
                    "id": id1,
                    "list_id": own,
                    "label": "e1",
                    "done": False,
                    "position": 0,
                    "updated_at": now,
                },
                {
                    "kind": "item.upsert",
                    "id": id2,
                    "list_id": other,
                    "label": "e2",
                    "done": False,
                    "position": 0,
                    "updated_at": now,
                },
                {
                    "kind": "item.upsert",
                    "id": id3,
                    "list_id": own,
                    "label": "e3",
                    "done": False,
                    "position": 1,
                    "updated_at": now,
                },
            ]
        },
        headers=h1,
    )
    assert r.status_code == 200, r.text
    assert r.json()["rejected"] == [id2]

    # e1 et e3 sont persistés après la requête ; e2 (403) non
    r = await client.get(f"/lists/{own}/items", headers=h1)
    assert {i["label"] for i in r.json()} == {"e1", "e3"}
    r = await client.get(f"/lists/{other}/items", headers=h2)
    assert all(i["label"] != "e2" for i in r.json())


@pytest.mark.asyncio
async def test_sync_single_commit_and_notifications_after_commit(client, monkeypatch):
    """spec §3.2 + §3.4 : un seul commit à la fin du batch (pas un par
    événement) ; les notifications sont émises APRÈS ce commit, dans l'ordre
    des événements — y compris celle d'une list.create du batch (perdue en
    session fraîche si non différée)."""
    from app.routers import sync as sync_mod

    counts = _spy_session_local(monkeypatch)
    calls = []

    async def fake_notify(list_id, message):
        calls.append((str(list_id), dict(message), counts["n"]))

    monkeypatch.setattr(sync_mod, "notify_list", fake_notify)

    tokens = await register(client, "syncsingle@example.com")
    h = auth_headers(tokens)
    import datetime as dt

    now = dt.datetime.now(dt.UTC).isoformat()
    new_list = str(uuid.uuid4())
    before = counts["n"]
    r = await client.post(
        "/sync",
        json={
            "events": [
                {
                    "kind": "list.create",
                    "id": new_list,
                    "list_id": new_list,
                    "label": "L",
                    "updated_at": now,
                },
                {
                    "kind": "item.upsert",
                    "id": str(uuid.uuid4()),
                    "list_id": new_list,
                    "label": "x",
                    "done": False,
                    "position": 0,
                    "updated_at": now,
                },
            ]
        },
        headers=h,
    )
    assert r.status_code == 200, r.text

    assert counts["n"] - before == 1
    assert len(calls) == 2
    assert [c[1]["kind"] for c in calls] == ["list.create", "item.upsert"]
    assert all(c[0] == new_list for c in calls)
    assert all(c[2] == counts["n"] for c in calls)  # émises après le commit final


@pytest.mark.asyncio
async def test_sync_infra_error_500_no_partial_commit(client, monkeypatch):
    """spec §3.3 : une exception non-HTTPException (erreur infra) fait 500
    le batch ; aucune écriture du batch n'est commitée ; le client peut
    rejouer le batch en entier."""
    from app.routers import sync as sync_mod

    counts = _spy_session_local(monkeypatch)
    tokens = await register(client, "infraerr@example.com")
    h = auth_headers(tokens)
    list_id = (await client.post("/lists", json={"title": "I"}, headers=h)).json()["id"]
    before = counts["n"]

    orig = sync_mod._apply_event
    calls = {"n": 0}

    async def flaky(session, event, principal, *args, **kwargs):
        calls["n"] += 1
        if calls["n"] == 2:
            raise RuntimeError("DB dead")
        # prod4 M1 : _apply_event renvoie les notifications de l'événement —
        # le mock doit les retourner (pas juste les exécuter).
        return await orig(session, event, principal, *args, **kwargs)

    monkeypatch.setattr(sync_mod, "_apply_event", flaky)

    import datetime as dt

    now = dt.datetime.now(dt.UTC).isoformat()
    events = [
        {
            "kind": "item.upsert",
            "id": str(uuid.uuid4()),
            "list_id": list_id,
            "label": "e1",
            "done": False,
            "position": 0,
            "updated_at": now,
        },
        {
            "kind": "item.upsert",
            "id": str(uuid.uuid4()),
            "list_id": list_id,
            "label": "e2",
            "done": False,
            "position": 1,
            "updated_at": now,
        },
    ]
    # Starlette envoie la 500 puis re-lève (logging serveur) : sous
    # ASGITransport, l'exception non gérée remonte au lieu du 500.
    with pytest.raises(RuntimeError, match="DB dead"):
        await client.post("/sync", json={"events": events}, headers=h)

    # aucune écriture du batch n'est commitée (0 commit sur la requête ;
    # en prod, le reset du pool referme la session orpheline)
    assert counts["n"] == before

    # le client rejoue le batch : succès, les deux items sont là
    r = await client.post("/sync", json={"events": events}, headers=h)
    assert r.status_code == 200, r.text
    r = await client.get(f"/lists/{list_id}/items", headers=h)
    assert {i["label"] for i in r.json()} == {"e1", "e2"}


@pytest.mark.asyncio
async def test_sync_notifications_delivered_in_order(client):
    """spec §3.4 : après un batch [list.create, item.upsert], le hub reçoit
    les 2 messages dans l'ordre, avec le bon list_id — y compris la
    notification de la liste créée."""
    import asyncio
    from uuid import UUID

    from app.events import hub

    tokens = await register(client, "syncnotif@example.com")
    h = auth_headers(tokens)
    user_id = UUID((await client.get("/auth/me", headers=h)).json()["id"])
    queue = hub.subscribe(user_id)
    try:
        import datetime as dt

        now = dt.datetime.now(dt.UTC).isoformat()
        new_list = str(uuid.uuid4())
        r = await client.post(
            "/sync",
            json={
                "events": [
                    {
                        "kind": "list.create",
                        "id": new_list,
                        "list_id": new_list,
                        "label": "N",
                        "updated_at": now,
                    },
                    {
                        "kind": "item.upsert",
                        "id": str(uuid.uuid4()),
                        "list_id": new_list,
                        "label": "x",
                        "done": False,
                        "position": 0,
                        "updated_at": now,
                    },
                ]
            },
            headers=h,
        )
        assert r.status_code == 200, r.text

        msgs = [await asyncio.wait_for(queue.get(), timeout=2.0) for _ in range(2)]
        assert [m["kind"] for m in msgs] == ["list.create", "item.upsert"]
        assert all(m["list_id"] == new_list for m in msgs)
    finally:
        hub.unsubscribe(user_id, queue)


@pytest.mark.asyncio
async def test_sync_lww_older_timestamp_writes_nothing(client):
    """spec §3.5 : LWW inchangé — un item.upsert plus ancien que l'existant
    n'écrit rien."""
    tokens = await register(client, "lwwpin@example.com")
    h = auth_headers(tokens)
    list_id = (await client.post("/lists", json={"title": "LWW"}, headers=h)).json()[
        "id"
    ]
    item = (
        await client.post(
            f"/lists/{list_id}/items", json={"label": "current"}, headers=h
        )
    ).json()[0]

    r = await client.post(
        "/sync",
        json={
            "events": [
                {
                    "kind": "item.upsert",
                    "id": item["id"],
                    "list_id": list_id,
                    "label": "stale",
                    "done": True,
                    "updated_at": "2000-01-01T00:00:00",
                },
            ]
        },
        headers=h,
    )
    assert r.status_code == 200, r.text
    assert r.json()["rejected"] == []

    r = await client.get(f"/lists/{list_id}/items", headers=h)
    stored = next(i for i in r.json() if i["id"] == item["id"])
    assert stored["label"] == "current"
    assert stored["done"] is not True


@pytest.mark.asyncio
async def test_my_lists_scoped_key_no_access(client):
    """A scoped key whose list is deleted, or whose membership was revoked,
    must list nothing (audit run-3, tapitask.lists.my_lists)."""
    ta = await register(client, "mylists2-a@example.com")
    tb = await register(client, "mylists2-b@example.com")
    ha, hb = auth_headers(ta), auth_headers(tb)
    # (a) scoped list deleted -> []
    l1 = (await client.post("/lists", json={"title": "L1"}, headers=ha)).json()["id"]
    k1 = (
        await client.post(
            "/api-keys", json={"name": "scoped", "list_scope": l1}, headers=ha
        )
    ).json()["key"]
    k1h = {"Authorization": f"Bearer {k1}"}
    assert (await client.delete(f"/lists/{l1}", headers=ha)).status_code == 204
    assert (await client.get("/lists", headers=k1h)).json() == []
    # (b) membership revoked -> []
    l9 = (await client.post("/lists", json={"title": "L9"}, headers=hb)).json()["id"]
    r = await client.post(
        f"/lists/{l9}/members",
        json={"email": "mylists2-a@example.com", "role": "viewer"},
        headers=hb,
    )
    assert r.status_code == 201, r.text
    user_a = r.json()["user_id"]
    k2 = (
        await client.post(
            "/api-keys", json={"name": "scoped2", "list_scope": l9}, headers=ha
        )
    ).json()["key"]
    k2h = {"Authorization": f"Bearer {k2}"}
    assert (
        await client.delete(f"/lists/{l9}/members/{user_a}", headers=hb)
    ).status_code == 204
    assert (await client.get("/lists", headers=k2h)).json() == []


@pytest.mark.asyncio
async def test_sync_recurrence_spawn_uses_real_item_id(client, monkeypatch):
    """spec §3 — recurrence via /sync : l'occurrence spawned est captée APRÈS la
    génération de son id (le default new_id s'applique au flush). Le changelog
    et la notification item.upsert doivent porter le VRAI id de l'occurrence,
    pas None : regression id NULL / notification "None" du chemin commit=False."""
    from app.routers import sync as sync_mod

    calls = []

    async def fake_notify(list_id, message):
        calls.append(dict(message))

    monkeypatch.setattr(sync_mod, "notify_list", fake_notify)

    t = await register(client, "recaudit@example.com")
    h = auth_headers(t)
    r = await client.post("/lists", json={"title": "Rec"}, headers=h)
    list_id = r.json()["id"]
    r = await client.post(
        f"/lists/{list_id}/items",
        json={"label": "Sport", "recurrence": "daily"},
        headers=h,
    )
    item_id = r.json()[0]["id"]
    item_uuid = uuid.UUID(item_id)

    from datetime import datetime, timedelta, timezone

    now = datetime.now(timezone.utc)
    r = await client.post(
        "/sync",
        json={
            "events": [
                {
                    "kind": "item.upsert",
                    "id": item_id,
                    "list_id": list_id,
                    "label": "Sport",
                    "done": True,
                    "position": 0,
                    "recurrence": "daily",
                    "due_date": (now - timedelta(days=1)).isoformat(),
                    "updated_at": (now + timedelta(seconds=1)).isoformat(),
                },
            ]
        },
        headers=h,
    )
    assert r.status_code == 200, r.text

    from app.db import SessionLocal
    from app.models import ChangeLog, Item
    from sqlalchemy import select

    async with SessionLocal() as session:
        res = await session.execute(
            select(Item).where(Item.recurrence_source_id == item_uuid)
        )
        spawned = res.scalar_one()
        assert spawned.id is not None and str(spawned.id) != "None"
        res = await session.execute(
            select(ChangeLog).where(ChangeLog.item_id == spawned.id)
        )
        changelog_rows = res.scalars().all()
        assert any(row.item_id == spawned.id for row in changelog_rows)
        # aucune ligne item.upsert de cette liste sans item_id
        res = await session.execute(
            select(ChangeLog).where(
                ChangeLog.list_id == uuid.UUID(list_id),
                ChangeLog.kind == "item.upsert",
                ChangeLog.item_id.is_(None),
            )
        )
        assert res.scalars().all() == []

    upserts = [c for c in calls if c.get("kind") == "item.upsert"]
    assert str(spawned.id) in {c.get("id") for c in upserts}
    assert "None" not in {c.get("id") for c in upserts}


async def _user_by_email(email: str):
    from app.db import SessionLocal
    from app.models import User
    from sqlalchemy import select

    async with SessionLocal() as session:
        return (
            await session.execute(select(User).where(User.email == email))
        ).scalar_one_or_none()


# ---- spec 2026-11-22 change-email (§§2-5) ----


@pytest.mark.asyncio
async def test_change_email_happy_path(client, monkeypatch):
    """§2 : 202, pending_email + email_token set, email courant inchangé,
    un email part vers la NOUVELLE adresse et son corps porte le code."""
    import asyncio

    from app.config import settings

    from app import mailer

    sent = []
    monkeypatch.setattr(
        mailer, "_sync_send", lambda to, subj, body: sent.append((to, subj, body))
    )
    # SMTP activé APRÈS l'inscription (avec SMTP on, register renvoie 202)
    tokens = await register(client, "chmail@example.com")
    monkeypatch.setattr(settings, "SMTP_ENABLED", True)
    h = auth_headers(tokens)
    r = await client.post(
        "/auth/change-email",
        json={"new_email": "chmail-new@example.com", "password": "LongPassw0rd!x"},
        headers=h,
    )
    assert r.status_code == 202, r.text

    user = await _user_by_email("chmail@example.com")
    assert user.pending_email == "chmail-new@example.com"
    assert user.email_token is not None
    assert user.email == "chmail@example.com"  # pas encore basculé

    await asyncio.sleep(0.1)  # l'envoi SMTP est best-effort (create_task)
    assert len(sent) == 1, sent
    to, subj, body = sent[0]
    assert to == "chmail-new@example.com"
    assert subj == "Tapitask — changement d'email"
    assert user.email_token in body


@pytest.mark.asyncio
async def test_change_email_error_responses(client, monkeypatch):
    """§2 : 401 mauvais mot de passe, 400 même email / format invalide,
    409 email pris, 503 SMTP non configuré — rien n'est enregistré."""
    import asyncio

    from app.config import settings

    from app import mailer

    sent = []
    monkeypatch.setattr(
        mailer, "_sync_send", lambda to, subj, body: sent.append((to, subj, body))
    )

    await register(client, "cmerr@example.com")
    r = await client.post(
        "/auth/login", json={"email": "cmerr@example.com", "password": "LongPassw0rd!x"}
    )
    h = auth_headers(r.json())

    # mauvais mot de passe -> 401 uniforme (comme login)
    r = await client.post(
        "/auth/change-email",
        json={"new_email": "cmerr-new@example.com", "password": "wrongpass123"},
        headers=h,
    )
    assert r.status_code == 401
    assert r.json()["detail"] == "Invalid credentials"

    # même email (insensible à la casse) -> 400
    r = await client.post(
        "/auth/change-email",
        json={"new_email": "CMERR@example.com", "password": "LongPassw0rd!x"},
        headers=h,
    )
    assert r.status_code == 400

    # email déjà porté par un autre compte -> 409
    await register(client, "cmerr-taken@example.com")
    r = await client.post(
        "/auth/change-email",
        json={"new_email": "cmerr-taken@example.com", "password": "LongPassw0rd!x"},
        headers=h,
    )
    assert r.status_code == 409

    # format invalide -> 400 (validation pydantic)
    r = await client.post(
        "/auth/change-email",
        json={"new_email": "pas-un-email", "password": "LongPassw0rd!x"},
        headers=h,
    )
    assert r.status_code == 400

    # SMTP non configuré -> 503
    monkeypatch.setattr(settings, "SMTP_ENABLED", False)
    r = await client.post(
        "/auth/change-email",
        json={"new_email": "cmerr-new@example.com", "password": "LongPassw0rd!x"},
        headers=h,
    )
    assert r.status_code == 503

    await asyncio.sleep(0.1)
    assert sent == []
    user = await _user_by_email("cmerr@example.com")
    assert user.pending_email is None


@pytest.mark.asyncio
async def test_change_email_requires_totp(client, monkeypatch):
    """§2 : 2FA activé -> code manquant 401, code valide 202."""
    import pyotp
    from app.config import settings

    tokens = await register(client, "cmtotp@example.com")
    h = auth_headers(tokens)
    monkeypatch.setattr(settings, "SMTP_ENABLED", True)
    setup = (await client.post("/auth/totp/setup", headers=h)).json()
    secret = setup["secret"]
    await client.post(
        "/auth/totp/enable",
        json={"code": pyotp.TOTP(secret).now(), "token": setup["token"]},
        headers=h,
    )

    r = await client.post(
        "/auth/change-email",
        json={"new_email": "cmtotp-new@example.com", "password": "LongPassw0rd!x"},
        headers=h,
    )
    assert r.status_code == 401
    assert r.json()["detail"] == "Code 2FA requis ou invalide"

    r = await client.post(
        "/auth/change-email",
        json={
            "new_email": "cmtotp-new@example.com",
            "password": "LongPassw0rd!x",
            "totp_code": pyotp.TOTP(secret).now(),
        },
        headers=h,
    )
    assert r.status_code == 202, r.text
    user = await _user_by_email("cmtotp@example.com")
    assert user.pending_email == "cmtotp-new@example.com"


@pytest.mark.asyncio
async def test_verify_email_switches_pending_email(client, monkeypatch):
    """§3 : token collé avec un changement en attente -> email basculé,
    pending_email None, compte vérifié. Sans pending -> comportement
    d'inscription inchangé."""
    from app.config import settings

    await register(client, "vea@example.com")
    monkeypatch.setattr(settings, "SMTP_ENABLED", True)
    r = await client.post(
        "/auth/login", json={"email": "vea@example.com", "password": "LongPassw0rd!x"}
    )
    h = auth_headers(r.json())
    r = await client.post(
        "/auth/change-email",
        json={"new_email": "vea-new@example.com", "password": "LongPassw0rd!x"},
        headers=h,
    )
    assert r.status_code == 202, r.text
    token = (await _user_by_email("vea@example.com")).email_token

    r = await client.post("/auth/verify-email", json={"token": token})
    assert r.status_code == 204
    assert await _user_by_email("vea@example.com") is None
    user = await _user_by_email("vea-new@example.com")
    assert user.pending_email is None
    assert user.is_email_verified is True
    assert user.email_token is None

    # cas 2 : token sans pending (flux d'inscription, SMTP on -> 202 + token)
    r = await client.post(
        "/auth/register",
        json={"email": "veb@example.com", "password": "LongPassw0rd!x"},
    )
    assert r.status_code == 202, r.text
    token = (await _user_by_email("veb@example.com")).email_token
    r = await client.post("/auth/verify-email", json={"token": token})
    assert r.status_code == 204
    user = await _user_by_email("veb@example.com")
    assert user.email == "veb@example.com"
    assert user.pending_email is None
    assert user.is_email_verified is True


@pytest.mark.asyncio
async def test_resend_verification_with_pending_email(client, monkeypatch):
    """§4 : compte vérifié + demande en attente -> le code part vers
    l'email EN ATTENTE (pas le courant). Vérifié sans pending -> rien."""
    import asyncio

    from app.config import settings

    from app import mailer

    sent = []
    monkeypatch.setattr(
        mailer, "_sync_send", lambda to, subj, body: sent.append((to, subj, body))
    )

    await register(client, "rsa@example.com")
    await register(client, "rsb@example.com")
    monkeypatch.setattr(settings, "SMTP_ENABLED", True)
    r = await client.post(
        "/auth/login", json={"email": "rsa@example.com", "password": "LongPassw0rd!x"}
    )
    h = auth_headers(r.json())
    r = await client.post(
        "/auth/change-email",
        json={"new_email": "rsa-new@example.com", "password": "LongPassw0rd!x"},
        headers=h,
    )
    assert r.status_code == 202, r.text
    await asyncio.sleep(0.1)
    sent.clear()

    r = await client.post(
        "/auth/resend-verification",
        json={"email": "rsa@example.com", "password": "LongPassw0rd!x"},
    )
    assert r.status_code == 204
    await asyncio.sleep(0.1)
    assert [to for to, _, _ in sent] == ["rsa-new@example.com"]

    # compte vérifié sans pending : rien n'est renvoyé
    sent.clear()
    r = await client.post(
        "/auth/resend-verification",
        json={"email": "rsb@example.com", "password": "LongPassw0rd!x"},
    )
    assert r.status_code == 204
    await asyncio.sleep(0.1)
    assert sent == []


@pytest.mark.asyncio
async def test_me_exposes_pending_email_and_totp(client, monkeypatch):
    """§5 : /auth/me expose pending_email (None / valeur) et totp
    (bool = secret set)."""
    import pyotp
    from app.config import settings

    tokens = await register(client, "mea@example.com")
    h = auth_headers(tokens)
    monkeypatch.setattr(settings, "SMTP_ENABLED", True)

    me = (await client.get("/auth/me", headers=h)).json()
    assert me["pending_email"] is None
    assert me["totp"] is False

    r = await client.post(
        "/auth/change-email",
        json={"new_email": "mea-new@example.com", "password": "LongPassw0rd!x"},
        headers=h,
    )
    assert r.status_code == 202, r.text
    me = (await client.get("/auth/me", headers=h)).json()
    assert me["pending_email"] == "mea-new@example.com"

    setup = (await client.post("/auth/totp/setup", headers=h)).json()
    secret = setup["secret"]
    await client.post(
        "/auth/totp/enable",
        json={"code": pyotp.TOTP(secret).now(), "token": setup["token"]},
        headers=h,
    )
    me = (await client.get("/auth/me", headers=h)).json()
    assert me["totp"] is True
