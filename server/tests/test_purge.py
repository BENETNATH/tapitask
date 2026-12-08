"""Purge périodique applicative (specs/2026-12-08-purge-periodique.md) —
sélectivité temporelle, idempotence, effet zéro sur les données actives,
câblage startup/boucle/lifespan/admin."""

from __future__ import annotations

import asyncio
import os
from datetime import timedelta
from uuid import uuid4

os.environ.setdefault("TEST_ENV", "1")
os.environ.setdefault("JWT_SECRET", "test-0123456789abcdef0123456789abcdef")
os.environ.setdefault("DATABASE_URL", "sqlite+aiosqlite:///:memory:")

import pytest
from app.config import settings
from app.db import SessionLocal
from app.models import (
    ChangeLog,
    Checklist,
    Invite,
    Item,
    ListMember,
    RefreshToken,
    Role,
    User,
    Webhook,
    utcnow,
)
from httpx import ASGITransport, AsyncClient
from sqlalchemy import select

from app import main, purge


@pytest.fixture
async def client():
    transport = ASGITransport(app=main.app)
    async with AsyncClient(transport=transport, base_url="http://test") as c:
        yield c


async def register(client: AsyncClient, email: str, password: str = "LongPassw0rd!x"):
    r = await client.post("/auth/register", json={"email": email, "password": password})
    assert r.status_code == 201, r.text
    return r.json()


def auth_headers(tokens: dict) -> dict:
    return {"Authorization": f"Bearer {tokens['access_token']}"}


async def _make_user(email: str) -> User:
    async with SessionLocal() as s:
        user = User(id=uuid4(), email=email, password_hash="h")
        s.add(user)
        await s.commit()
        return user


async def _ids(model, **where) -> set:
    async with SessionLocal() as s:
        stmt = select(model)
        for col, val in where.items():
            stmt = stmt.where(getattr(model, col) == val)
        return {row.id for row in (await s.execute(stmt)).scalars().all()}


async def _noop():
    return None


# ---- Sélectivité temporelle : tombstones ----------------------------------


@pytest.mark.asyncio
async def test_tombstone_lists_selectivity_and_dependents():
    """Listes tombstoned > 30 j supprimées AVEC leurs dépendants (SQLite
    n'applique pas les FK — suppression explicite, MD-5) ; tombstone récent
    et liste ACTIVE même ancienne (updated_at > 30 j, deleted=false)
    intactes."""
    user = await _make_user("tomb-listes@example.com")
    old = utcnow() - timedelta(days=31)
    fresh = utcnow() - timedelta(days=1)
    lid_old, lid_fresh, lid_active = uuid4(), uuid4(), uuid4()
    item_in_old = uuid4()
    async with SessionLocal() as s:
        s.add(
            Checklist(
                id=lid_old,
                owner_id=user.id,
                title="vieux",
                deleted=True,
                updated_at=old,
            )
        )
        s.add(
            Checklist(
                id=lid_fresh,
                owner_id=user.id,
                title="recent",
                deleted=True,
                updated_at=fresh,
            )
        )
        s.add(
            Checklist(
                id=lid_active,
                owner_id=user.id,
                title="active",
                deleted=False,
                updated_at=utcnow() - timedelta(days=60),
            )
        )
        # Dépendants de la liste purgée : item NON tombstoned, membre,
        # webhook, invite — tout doit partir (CASCADE logique).
        s.add(
            Item(
                id=item_in_old,
                list_id=lid_old,
                label="x",
                deleted=False,
                updated_at=old,
            )
        )
        s.add(ListMember(list_id=lid_old, user_id=user.id))
        s.add(
            Webhook(
                list_id=lid_old,
                user_id=user.id,
                url="https://example.com/hook",
                secret="s",
            )
        )
        s.add(
            Invite(
                list_id=lid_old,
                role=Role.viewer,
                expires_at=utcnow() + timedelta(days=1),
            )
        )
        await s.commit()

    counts = await purge.run_purge()

    lists = await _ids(Checklist)
    assert lid_old not in lists
    assert {lid_fresh, lid_active} <= lists
    assert item_in_old not in await _ids(Item)
    async with SessionLocal() as s:
        assert (
            await s.execute(select(ListMember).where(ListMember.list_id == lid_old))
        ).first() is None
        assert (
            await s.execute(select(Webhook).where(Webhook.list_id == lid_old))
        ).first() is None
        assert (
            await s.execute(select(Invite).where(Invite.list_id == lid_old))
        ).first() is None
    assert counts["tombstones"] >= 1


@pytest.mark.asyncio
async def test_tombstone_items_selectivity():
    """Items tombstoned > 30 d'une liste ACTIVE purgés ; item tombstoned
    récent et item ACTIF ancien (deleted=false) intacts."""
    user = await _make_user("tomb-items@example.com")
    lid = uuid4()
    old = utcnow() - timedelta(days=31)
    async with SessionLocal() as s:
        s.add(
            Checklist(
                id=lid, owner_id=user.id, title="ok", deleted=False, updated_at=utcnow()
            )
        )
        s.add(
            Item(
                id=uuid4(),
                list_id=lid,
                label="vieux mort",
                deleted=True,
                updated_at=old,
            )
        )
        s.add(
            Item(
                id=uuid4(),
                list_id=lid,
                label="mort recent",
                deleted=True,
                updated_at=utcnow() - timedelta(days=1),
            )
        )
        s.add(
            Item(
                id=uuid4(),
                list_id=lid,
                label="vif ancien",
                deleted=False,
                updated_at=old,
            )
        )
        await s.commit()

    await purge.run_purge()

    async with SessionLocal() as s:
        rows = (
            (await s.execute(select(Item).where(Item.list_id == lid))).scalars().all()
        )
    labels = {r.label for r in rows}
    assert labels == {"mort recent", "vif ancien"}


# ---- Sélectivité temporelle : change_log -----------------------------------


@pytest.mark.asyncio
async def test_change_log_selectivity():
    """change_log > 90 j purgé ; 89 j et fraisgardés."""
    lid = uuid4()
    async with SessionLocal() as s:
        s.add(
            ChangeLog(
                list_id=lid,
                kind="item.upsert",
                server_time=utcnow() - timedelta(days=91),
            )
        )
        s.add(
            ChangeLog(
                list_id=lid,
                kind="item.upsert",
                server_time=utcnow() - timedelta(days=89),
            )
        )
        s.add(ChangeLog(list_id=lid, kind="item.upsert", server_time=utcnow()))
        await s.commit()

    counts = await purge.run_purge()

    async with SessionLocal() as s:
        times = [
            r.server_time for r in (await s.execute(select(ChangeLog))).scalars().all()
        ]
    assert len(times) == 2
    assert counts["change_log"] == 1


# ---- refresh_tokens + idempotence + effet zéro ------------------------------


@pytest.mark.asyncio
async def test_refresh_selectivity_via_run_purge():
    """Expirés et révoqués (même non expirés) supprimés ; valide gardé."""
    user = await _make_user("refresh@example.com")
    async with SessionLocal() as s:
        s.add(
            RefreshToken(
                user_id=user.id,
                token_hash="expired",
                expires_at=utcnow() - timedelta(hours=1),
            )
        )
        s.add(
            RefreshToken(
                user_id=user.id,
                token_hash="revoked",
                expires_at=utcnow() + timedelta(days=1),
                revoked=True,
            )
        )
        s.add(
            RefreshToken(
                user_id=user.id,
                token_hash="valid",
                expires_at=utcnow() + timedelta(days=1),
            )
        )
        await s.commit()

    counts = await purge.run_purge()

    async with SessionLocal() as s:
        hashes = {
            r.token_hash
            for r in (await s.execute(select(RefreshToken))).scalars().all()
        }
    assert hashes == {"valid"}
    assert counts["refresh_tokens"] == 2


@pytest.mark.asyncio
async def test_purge_idempotent():
    """Deux purges d'affilée : la 2e ne supprime plus rien (comptages à 0)."""
    user = await _make_user("idem@example.com")
    old = utcnow() - timedelta(days=31)
    lid = uuid4()
    async with SessionLocal() as s:
        s.add(
            Checklist(
                id=lid, owner_id=user.id, title="mort", deleted=True, updated_at=old
            )
        )
        s.add(
            ChangeLog(
                list_id=lid,
                kind="item.upsert",
                server_time=utcnow() - timedelta(days=91),
            )
        )
        s.add(
            RefreshToken(
                user_id=user.id,
                token_hash="x",
                expires_at=utcnow() - timedelta(hours=1),
            )
        )
        await s.commit()

    first = await purge.run_purge()
    second = await purge.run_purge()
    assert sum(first.values()) >= 3
    assert second == {"refresh_tokens": 0, "tombstones": 0, "change_log": 0}


@pytest.mark.asyncio
async def test_purge_zero_effect_on_active_data():
    """Aucune donnée « vivante » touchée : listes/items actifs (même
    anciens), change_log frais, refresh valide — comptages tous à 0."""
    user = await _make_user("actif@example.com")
    lid = uuid4()
    item_id = uuid4()
    stale = utcnow() - timedelta(days=60)
    async with SessionLocal() as s:
        s.add(
            Checklist(
                id=lid,
                owner_id=user.id,
                title="active",
                deleted=False,
                updated_at=stale,
            )
        )
        s.add(
            Item(
                id=item_id,
                list_id=lid,
                label="vivant",
                deleted=False,
                updated_at=stale,
            )
        )
        s.add(ListMember(list_id=lid, user_id=user.id))
        s.add(ChangeLog(list_id=lid, kind="item.upsert", server_time=utcnow()))
        s.add(
            RefreshToken(
                user_id=user.id,
                token_hash="ok",
                expires_at=utcnow() + timedelta(days=1),
            )
        )
        await s.commit()

    counts = await purge.run_purge()

    assert counts == {"refresh_tokens": 0, "tombstones": 0, "change_log": 0}
    assert lid in await _ids(Checklist)
    assert item_id in await _ids(Item)
    async with SessionLocal() as s:
        assert (
            await s.execute(select(ListMember).where(ListMember.list_id == lid))
        ).first() is not None


# ---- Câblage : flag startup, boucle, lifespan, endpoint admin ---------------


@pytest.mark.asyncio
async def test_startup_purge_respects_flag(monkeypatch):
    """PURGE_ON_STARTUP=0 → _startup ne purge pas (comportement boot
    optionnel) ; =1 → il purge (comportement S5 élargi)."""
    user = await _make_user("boot@example.com")
    async with SessionLocal() as s:
        s.add(
            RefreshToken(
                user_id=user.id,
                token_hash="boot",
                expires_at=utcnow() - timedelta(hours=1),
            )
        )
        await s.commit()
    monkeypatch.setattr(main, "_init_schema", _noop)

    async def _hashes() -> set:
        async with SessionLocal() as s:
            return {
                r.token_hash
                for r in (await s.execute(select(RefreshToken))).scalars().all()
            }

    monkeypatch.setattr(settings, "PURGE_ON_STARTUP", False)
    await main._startup()
    assert "boot" in await _hashes(), "flag 0 : la purge au startup ne tourne pas"
    monkeypatch.setattr(settings, "PURGE_ON_STARTUP", True)
    await main._startup()
    assert "boot" not in await _hashes(), "flag 1 : purge au startup"


@pytest.mark.asyncio
async def test_purge_loop_waits_then_purges_with_jitter(monkeypatch, caplog):
    """La boucle dort ~24 h (+ jitter ≤ 10 %) puis purge ; un échec est
    loggué et ne la tue pas : le cycle suivant purge encore (le 3e sleep
    simule l'annulation)."""
    ran: list = []

    async def fake_run_purge():
        ran.append(1)
        if len(ran) == 1:
            raise RuntimeError("database is locked")
        return {}

    sleeps: list = []

    async def fake_sleep(delay):
        sleeps.append(delay)
        if len(sleeps) >= 3:
            raise asyncio.CancelledError()

    monkeypatch.setattr(purge, "run_purge", fake_run_purge)
    monkeypatch.setattr(purge.asyncio, "sleep", fake_sleep)

    with pytest.raises(asyncio.CancelledError):
        await purge.purge_loop()

    assert ran == [1, 1], "le cycle qui suit un échec purge encore"
    assert "purge applicative en échec" in caplog.text
    lo = purge.PURGE_INTERVAL_SECONDS
    hi = lo * (1 + purge.PURGE_JITTER_RATIO)
    assert lo <= sleeps[0] <= hi, sleeps


@pytest.mark.asyncio
async def test_startup_survives_purge_failure(monkeypatch, caplog):
    """Une purge en échec au boot (verrou SQLite, base indisponible…) est
    logguée mais n'empêche pas le serveur de démarrer : le job 24 h
    réessaiera."""

    async def failing_purge():
        raise RuntimeError("database is locked")

    monkeypatch.setattr(main, "_init_schema", _noop)
    monkeypatch.setattr(main, "run_purge", failing_purge)
    monkeypatch.setattr(settings, "PURGE_ON_STARTUP", True)
    await main._startup()
    assert "purge au démarrage en échec" in caplog.text


@pytest.mark.asyncio
async def test_lifespan_starts_and_cancels_purge_task(monkeypatch):
    """Le lifespan démarre la tâche de purge et l'annule proprement à
    l'shutdown."""
    started = asyncio.Event()
    stopped = asyncio.Event()

    async def fake_loop():
        started.set()
        try:
            await asyncio.sleep(3600)
        finally:
            stopped.set()

    monkeypatch.setattr(main, "purge_loop", fake_loop)
    monkeypatch.setattr(main, "_init_schema", _noop)

    async with main._lifespan(main.app):
        # create_task ne lance la coroutine qu'à la prochaine cession de main.
        await asyncio.sleep(0)
        assert started.is_set()
    assert stopped.is_set()


@pytest.mark.asyncio
async def test_admin_purge_endpoint(client):
    """POST /admin/purge : admin → 200 + comptages ; non-admin → 403."""
    settings.ADMIN_EMAIL = "purgeadmin@example.com"
    settings.ADMIN_PASSWORD = "PurgeAdminPass1!"
    assert await main.ensure_admin_user() is True
    r = await client.post(
        "/auth/login",
        json={"email": "purgeadmin@example.com", "password": "PurgeAdminPass1!"},
    )
    assert r.status_code == 200
    admin_h = {"Authorization": f"Bearer {r.json()['access_token']}"}
    settings.ADMIN_EMAIL = ""
    settings.ADMIN_PASSWORD = ""

    user = await _make_user("purge-target@example.com")
    async with SessionLocal() as s:
        s.add(
            Checklist(
                id=uuid4(),
                owner_id=user.id,
                title="mort",
                deleted=True,
                updated_at=utcnow() - timedelta(days=31),
            )
        )
        await s.commit()

    r = await client.post("/admin/purge", headers=admin_h)
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["tombstones"] >= 1

    tokens = await register(client, "plain@example.com")
    r = await client.post("/admin/purge", headers=auth_headers(tokens))
    assert r.status_code == 403
