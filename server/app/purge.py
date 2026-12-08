from __future__ import annotations

import asyncio
import logging
import random
from datetime import timedelta

from sqlalchemy import delete, or_, select

from .config import settings
from .db import SessionLocal
from .models import (
    ChangeLog,
    Checklist,
    Invite,
    Item,
    ListMember,
    RefreshToken,
    Webhook,
    utcnow,
)

log = logging.getLogger("tapitask.purge")

# Job périodique en process : 24 h + jitter ≤ 10 % — des workers
# redémarrés ensemble ne s'alignent pas sur la même seconde.
PURGE_INTERVAL_SECONDS = 24 * 3600
PURGE_JITTER_RATIO = 0.1


async def purge_expired_refresh_tokens() -> int:
    """S5 (prod4) : purge des refresh_tokens expirés ou révoqués — hygiène
    qui borne la table (les refresh déjà invalidés n'ont plus leur place en
    base). Un seul DELETE : le fonctionnement (prise de possession
    conditionnelle) est déjà garanti par /refresh, la purge n'est qu'un
    nettoiement. Déplacée de main.py (spec 2026-12-08) sans changement de
    comportement."""
    async with SessionLocal() as session:
        result = await session.execute(
            delete(RefreshToken).where(
                or_(RefreshToken.expires_at <= utcnow(), RefreshToken.revoked.is_(True))
            )
        )
        await session.commit()
        return result.rowcount


async def purge_tombstones() -> int:
    """Listes/items tombstoned depuis plus de PURGE_TOMBSTONE_DAYS jours
    (deleted=true, updated_at ≤ cutoff). Les dépendants des listes purgées
    (items y compris non-tombstonés, membres, webhooks, invites) sont
    supprimés EXPLICITEMENT : SQLite n'applique pas les FK (pas de
    CASCADE), Postgres cascaderait — même résultat des deux côtés.
    Compromis sync assumé : un client inactif plus longtemps que la borne
    ne reçoit plus la tombstone (fantôme local) — spec 2026-12-08 MD-8."""
    cutoff = utcnow() - timedelta(days=settings.PURGE_TOMBSTONE_DAYS)
    async with SessionLocal() as session:
        tombstoned = select(Checklist.id).where(
            Checklist.deleted.is_(True), Checklist.updated_at <= cutoff
        )
        removed = 0
        for model in (Webhook, Invite, ListMember, Item):
            result = await session.execute(
                delete(model).where(model.list_id.in_(tombstoned))
            )
            removed += result.rowcount
        result = await session.execute(
            delete(Checklist).where(Checklist.id.in_(tombstoned))
        )
        removed += result.rowcount
        # Items tombstoned des listes encore actives.
        result = await session.execute(
            delete(Item).where(Item.deleted.is_(True), Item.updated_at <= cutoff)
        )
        removed += result.rowcount
        await session.commit()
        return removed


async def purge_change_log() -> int:
    """change_log plus vieux que PURGE_CHANGE_LOG_DAYS jours — table d'audit
    technique, borne conservateur (audit 2026-12-08-deep F2). /admin/audit
    lit la table sans jointure : les lignes purgées disparaissent
    simplement du journal."""
    cutoff = utcnow() - timedelta(days=settings.PURGE_CHANGE_LOG_DAYS)
    async with SessionLocal() as session:
        result = await session.execute(
            delete(ChangeLog).where(ChangeLog.server_time <= cutoff)
        )
        await session.commit()
        return result.rowcount


async def run_purge() -> dict[str, int]:
    """Les trois purges en un appel — startup (PURGE_ON_STARTUP), job
    périodique 24 h et POST /admin/purge partagent cette home."""
    counts = {
        "refresh_tokens": await purge_expired_refresh_tokens(),
        "tombstones": await purge_tombstones(),
        "change_log": await purge_change_log(),
    }
    if any(counts.values()):
        log.info("purge applicative : %s", counts)
    return counts


async def purge_loop() -> None:
    """Job périodique en process (lifespan uvicorn) : ~24 h (+ jitter),
    ne meurt jamais — un échec est loggué et le cycle suivant réessaie."""
    while True:
        delay = PURGE_INTERVAL_SECONDS * (1 + random.uniform(0, PURGE_JITTER_RATIO))
        await asyncio.sleep(delay)
        try:
            await run_purge()
        except Exception:
            log.exception("purge applicative en échec")
