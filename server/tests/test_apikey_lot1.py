"""Spec 2026-12-06-api-keys-lot1 : portée de clé respectée par /sync (§1),
routes d'administration fermées aux clés d'API (§2, MD-1), révocation des
clés à la réinitialisation de mot de passe (§3, MD-3)."""

from __future__ import annotations

import datetime as dt
import uuid

import pytest
from app.main import app
from httpx import ASGITransport, AsyncClient


@pytest.fixture
async def client():
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as c:
        yield c


async def register(client: AsyncClient, email: str, password: str = "LongPassw0rd!x"):
    r = await client.post("/auth/register", json={"email": email, "password": password})
    assert r.status_code == 201, r.text
    return r.json()


def auth_headers(tokens: dict) -> dict:
    return {"Authorization": f"Bearer {tokens['access_token']}"}


async def make_key(client: AsyncClient, headers: dict, **fields) -> dict:
    r = await client.post("/api-keys", json={"name": "k", **fields}, headers=headers)
    assert r.status_code == 201, r.text
    return {"Authorization": f"Bearer {r.json()['key']}"}


async def bootstrap_admin(client: AsyncClient, email: str) -> dict:
    from app.config import settings
    from app.main import ensure_admin_user

    settings.ADMIN_EMAIL = email
    settings.ADMIN_PASSWORD = "Lot1AdminPass1!"
    assert await ensure_admin_user() is True
    r = await client.post(
        "/auth/login", json={"email": email, "password": "Lot1AdminPass1!"}
    )
    assert r.status_code == 200
    settings.ADMIN_EMAIL = ""
    settings.ADMIN_PASSWORD = ""
    return {"Authorization": f"Bearer {r.json()['access_token']}"}


@pytest.mark.asyncio
async def test_sync_list_create_refused_for_scoped_key(client):
    """§1 / MD-2 : une clé limitée à une liste ne crée aucune liste via
    POST /sync — le list.create part dans `rejected` (même règle 403 que
    POST /lists) et rien n'est créé ; les item.upsert sur la liste autorisée
    passent toujours."""
    tokens = await register(client, "lot1scope@example.com")
    h = auth_headers(tokens)
    r = await client.post("/lists", json={"title": "A"}, headers=h)
    assert r.status_code == 201, r.text
    list_a = r.json()["id"]
    kh = await make_key(client, h, list_scope=list_a)

    now = dt.datetime.now(dt.timezone.utc).isoformat()
    new_list_id = str(uuid.uuid4())
    item_id = str(uuid.uuid4())
    r = await client.post(
        "/sync",
        json={
            "events": [
                {
                    "kind": "list.create",
                    "id": new_list_id,
                    "list_id": new_list_id,
                    "label": "Sneaky",
                    "updated_at": now,
                },
                {
                    "kind": "item.upsert",
                    "id": item_id,
                    "list_id": list_a,
                    "label": "in-scope",
                    "done": False,
                    "position": 0,
                    "updated_at": now,
                },
            ]
        },
        headers=kh,
    )
    assert r.status_code == 200, r.text
    body = r.json()
    # seul le list.create est refusé ; l'item.upsert de la liste A passe
    assert body["rejected"] == [new_list_id]
    # aucune liste créée (vu avec la session complète du compte)
    r = await client.get("/lists", headers=h)
    assert [x["id"] for x in r.json()] == [list_a]
    # l'item de la liste autorisée a bien été appliqué
    r = await client.get(f"/lists/{list_a}/items", headers=kh)
    assert r.status_code == 200
    assert [i["label"] for i in r.json()] == ["in-scope"]


@pytest.mark.asyncio
async def test_sync_list_create_scoped_key_update_allowed_creation_refused(client):
    """§1 (revue) : la portée d'une clé limitée ne refuse que la CRÉATION —
    un list.create sur la liste autorisée (mise à jour de titre, couleur,
    dossier) est accepté ; sur un identifiant inconnu ou sur une autre liste
    du compte → refusé, aucune liste créée."""
    tokens = await register(client, "lot1scopesync@example.com")
    h = auth_headers(tokens)
    list_a = (await client.post("/lists", json={"title": "A"}, headers=h)).json()["id"]
    list_b = (await client.post("/lists", json={"title": "B"}, headers=h)).json()["id"]
    kh = await make_key(client, h, list_scope=list_a)

    # stamp construit APRÈS la création des listes : il gagne la triade LWW
    now = dt.datetime.now(dt.timezone.utc).isoformat()
    unknown_id = str(uuid.uuid4())
    r = await client.post(
        "/sync",
        json={
            "events": [
                {
                    "kind": "list.create",
                    "id": list_a,
                    "list_id": list_a,
                    "label": "A modifiée",
                    "updated_at": now,
                },
                {
                    "kind": "list.create",
                    "id": list_b,
                    "list_id": list_b,
                    "label": "Pirated",
                    "updated_at": now,
                },
                {
                    "kind": "list.create",
                    "id": unknown_id,
                    "list_id": unknown_id,
                    "label": "Sneaky",
                    "updated_at": now,
                },
            ]
        },
        headers=kh,
    )
    assert r.status_code == 200, r.text
    # seule la liste étrangère et la création sur identifiant inconnu sont refusées
    assert r.json()["rejected"] == [list_b, unknown_id]
    lists = {x["id"]: x for x in (await client.get("/lists", headers=h)).json()}
    assert lists[list_a]["title"] == "A modifiée"
    assert lists[list_b]["title"] == "B"
    assert set(lists) == {list_a, list_b}


@pytest.mark.asyncio
async def test_admin_routes_refuse_api_keys(client):
    """§2 / MD-1 : une clé d'API — même celle d'un compte administrateur —
    est refusée (403) sur les quatre routes d'administration ; le jeton de
    session d'un administrateur passe toujours, celui d'un non-admin continue
    d'être refusé."""
    admin_h = await bootstrap_admin(client, "lot1admin@tapitask.fr")
    pleb = await register(client, "lot1pleb@example.com")
    pleb_h = auth_headers(pleb)
    admin_key = await make_key(client, admin_h)
    admin_ro_key = await make_key(client, admin_h, read_only=True)

    # clé d'API du compte admin : 403 sur les quatre routes
    assert (await client.get("/admin/users", headers=admin_key)).status_code == 403
    r = await client.post(
        "/admin/users",
        json={"email": "lot1target@example.com", "password": "TargetPass123!"},
        headers=admin_key,
    )
    assert r.status_code == 403
    r = await client.patch(
        f"/admin/users/{uuid.uuid4()}", json={"is_active": False}, headers=admin_key
    )
    assert r.status_code == 403
    r = await client.delete(f"/admin/users/{uuid.uuid4()}", headers=admin_key)
    assert r.status_code == 403

    # GET /admin/audit : 5e route d'administration réelle, même dépendance
    # require_admin — fermée par la même correction
    assert (await client.get("/admin/audit", headers=admin_key)).status_code == 403
    # clé d'administrateur EN LECTURE SEULE : le GET passe le garde-fou
    # read-only global (dépendances), mais require_admin refuse toute clé
    # d'API → 403 aussi
    assert (await client.get("/admin/users", headers=admin_ro_key)).status_code == 403

    # jeton de session non-admin : toujours 403 sur les quatre routes
    assert (await client.get("/admin/users", headers=pleb_h)).status_code == 403
    r = await client.post(
        "/admin/users",
        json={"email": "lot1nope@example.com", "password": "NopePass123!"},
        headers=pleb_h,
    )
    assert r.status_code == 403

    # jeton de session admin : les routes d'administration marchent
    assert (await client.get("/admin/users", headers=admin_h)).status_code == 200
    assert (await client.get("/admin/audit", headers=admin_h)).status_code == 200
    r = await client.post(
        "/admin/users",
        json={"email": "lot1target@example.com", "password": "TargetPass123!"},
        headers=admin_h,
    )
    assert r.status_code == 201, r.text
    target_id = r.json()["id"]
    r = await client.patch(
        f"/admin/users/{target_id}", json={"is_active": False}, headers=admin_h
    )
    assert r.status_code == 200
    r = await client.patch(
        f"/admin/users/{target_id}", json={"is_active": True}, headers=pleb_h
    )
    assert r.status_code == 403
    r = await client.delete(f"/admin/users/{target_id}", headers=pleb_h)
    assert r.status_code == 403
    r = await client.delete(f"/admin/users/{target_id}", headers=admin_h)
    assert r.status_code == 204


@pytest.mark.asyncio
async def test_password_reset_revokes_api_keys(client):
    """§3 / MD-3 : la réinitialisation de mot de passe par un administrateur
    révoque les clés d'API du compte (comme les RefreshToken) ; une
    désactivation puis réactivation ne révoque rien."""
    tokens = await register(client, "lot1revoke@example.com")
    h = auth_headers(tokens)
    user_id = (await client.get("/auth/me", headers=h)).json()["id"]
    kh = await make_key(client, h)

    # la clé fonctionne
    assert (await client.get("/lists", headers=kh)).status_code == 200

    admin_h = await bootstrap_admin(client, "lot1reset@tapitask.fr")
    r = await client.patch(
        f"/admin/users/{user_id}",
        json={"password": "RotatedPass123!"},
        headers=admin_h,
    )
    assert r.status_code == 200, r.text

    # clé révoquée : refusée comme une clé déjà révoquée (401)
    assert (await client.get("/lists", headers=kh)).status_code == 401

    # nouvelle clé après reconnexion avec le nouveau mot de passe
    r = await client.post(
        "/auth/login",
        json={"email": "lot1revoke@example.com", "password": "RotatedPass123!"},
    )
    assert r.status_code == 200
    kh2 = await make_key(client, auth_headers(r.json()))

    # désactivation puis réactivation : la clé n'est PAS révoquée
    r = await client.patch(
        f"/admin/users/{user_id}", json={"is_active": False}, headers=admin_h
    )
    assert r.status_code == 200
    r = await client.patch(
        f"/admin/users/{user_id}", json={"is_active": True}, headers=admin_h
    )
    assert r.status_code == 200
    assert (await client.get("/lists", headers=kh2)).status_code == 200


@pytest.mark.asyncio
async def test_password_reset_revokes_all_account_keys_in_db(client):
    """§3 (revue) : le reset par un admin marque EN BASE toutes les clés du
    compte révoquées — clé normale, clé limitée à une liste, clé en lecture
    seule — sans toucher à celles d'un autre compte ; un PATCH avec
    password à null ne révoque rien."""
    from app.db import SessionLocal
    from app.models import ApiKey
    from sqlalchemy import select

    tokens = await register(client, "lot1revdb@example.com")
    h = auth_headers(tokens)
    user_id = uuid.UUID((await client.get("/auth/me", headers=h)).json()["id"])
    list_a = (await client.post("/lists", json={"title": "A"}, headers=h)).json()["id"]
    kh = await make_key(client, h)
    kh_scoped = await make_key(client, h, list_scope=list_a)
    kh_ro = await make_key(client, h, read_only=True)

    other_h = auth_headers(await register(client, "lot1revdb-other@example.com"))
    other_id = uuid.UUID((await client.get("/auth/me", headers=other_h)).json()["id"])
    kh_other = await make_key(client, other_h)

    # les trois clés du compte fonctionnent avant le reset
    for k in (kh, kh_scoped, kh_ro):
        assert (await client.get("/lists", headers=k)).status_code == 200

    admin_h = await bootstrap_admin(client, "lot1revdb-admin@tapitask.fr")
    r = await client.patch(
        f"/admin/users/{user_id}",
        json={"password": "RotatedPass123!"},
        headers=admin_h,
    )
    assert r.status_code == 200, r.text

    async def revoked_map(uid) -> dict:
        async with SessionLocal() as session:
            rows = (
                await session.execute(
                    select(ApiKey.id, ApiKey.revoked).where(ApiKey.user_id == uid)
                )
            ).all()
        return {str(kid): rev for kid, rev in rows}

    mine = await revoked_map(user_id)
    theirs = await revoked_map(other_id)
    # toutes les clés du compte révoquées en base ; celles de l'autre non
    assert len(mine) == 3 and all(mine.values())
    assert len(theirs) == 1 and not any(theirs.values())
    # fonctionnel : 401 comme toute clé révoquée ; l'autre compte intacte
    for k in (kh, kh_scoped, kh_ro):
        assert (await client.get("/lists", headers=k)).status_code == 401
    assert (await client.get("/lists", headers=kh_other)).status_code == 200

    # PATCH avec password à null : rien n'est révoqué
    r = await client.post(
        "/auth/login",
        json={"email": "lot1revdb@example.com", "password": "RotatedPass123!"},
    )
    assert r.status_code == 200
    kh_fresh = await make_key(client, auth_headers(r.json()))
    assert (await client.get("/lists", headers=kh_fresh)).status_code == 200
    before = await revoked_map(user_id)
    # 4 clés en base : les 3 révoquées par le reset + la fraîche valide
    assert len(before) == 4 and sum(before.values()) == 3
    r = await client.patch(
        f"/admin/users/{user_id}", json={"password": None}, headers=admin_h
    )
    assert r.status_code == 200, r.text
    assert await revoked_map(user_id) == before
    assert (await client.get("/lists", headers=kh_fresh)).status_code == 200
