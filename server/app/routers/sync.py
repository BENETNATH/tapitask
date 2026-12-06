from __future__ import annotations

from datetime import datetime, timedelta, timezone
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy import or_, select
from sqlalchemy.exc import DataError, IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession

from ..db import get_session
from ..deps import Principal, accessible_list, rate_limit_principal, require_write
from ..events import notify_list, record_change
from ..models import Checklist, Item, ListMember, Role, utcnow
from ..schemas import SyncChange, SyncIn, SyncOut, validate_sync_event
from .lists import _spawn_next, _validate_parent

router = APIRouter(prefix="/sync", tags=["sync"])


def _utc(dt: datetime) -> datetime:
    """D-3 (prod4) : normalisation UTC AWARE — un datetimes entrant AWARE est
    converti en UTC ; un NAÏF est supposé UTC (contrat MD-1) et rendu aware.
    Les binds SQL reçoivent TOUJOURS un aware-UTC : sur Postgres un naïf
    serait interprété au fuseau de session (drift) ; sur SQLite le texte
    reste naïf-UTC (l'offset est ignoré au stockage). Postgres TIMESTAMPTZ
    accepte l'aware."""
    return (
        dt.astimezone(timezone.utc)
        if dt.tzinfo is not None
        else dt.replace(tzinfo=timezone.utc)
    )


def _utc_naive(dt: datetime) -> datetime:
    """Domaine de comparaison Python (contrat MD-1) : UTC puis tz retirée.
    SQLite relit des datetimes NAÏFS (le format de stockage ne garde pas
    l'offset) et Postgres des AWARE — seuls des naïfs-UTC des deux côtés
    sont comparables (sinon TypeError). Usage : uniquement des
    comparaisons en mémoire ; les écritures/binds SQL passent par _utc."""
    dt = _utc(dt)
    return dt.replace(tzinfo=None)


# Un horodatage client plus de 5 s dans le futur est une horloge cassée,
# pas un événement futur : le clamp serveur protège l'ordre LWW et le
# curseur du delta (audit run-2).
SYNC_CLOCK_TOLERANCE = timedelta(seconds=5)


def _clamp_client_dt(dt: datetime) -> datetime:
    # D-3 (prod4) : le clamp ±5 s s'applique en espace naïf-UTC (comparaisons
    # mémoire, contrat MD-1) puis le résultat est rendu AWARE-UTC pour le
    # bind SQL (Postgres ne doit plus recevoir de naïf).
    dt = _utc_naive(dt)
    now = _utc_naive(utcnow())
    # Symétrique (audit lot T) : un horodatage très antérieur au serveur est
    # aussi une horloge cassée — sans clamp, un item scellé dans le passé
    # resterait invisible au delta des autres clients.
    clamped = (
        now
        if dt > now + SYNC_CLOCK_TOLERANCE or dt < now - SYNC_CLOCK_TOLERANCE
        else dt
    )
    return clamped.replace(tzinfo=timezone.utc)


@router.post("", response_model=SyncOut)
async def sync(
    data: SyncIn,
    principal: Principal = Depends(require_write),
    _rate_limited: Principal = Depends(rate_limit_principal),
    session: AsyncSession = Depends(get_session),
):
    """Delta sync: apply client events (last-write-wins), return server changes since `since`.

    Events are applied ONE BY ONE: a single invalid event (list already
    deleted server-side, lost access…) is reported in `rejected` and skipped,
    never aborting the whole batch — otherwise one poisoned event would
    block the client's outbox forever."""
    rejected: list = []
    pending_notifies: list[tuple[UUID, dict]] = []
    for event in data.events:
        try:
            # Un savepoint par événement : un événement refusé ne rollback
            # que lui-même, jamais les écritures des événements précédents.
            # M1 (prod4) : les notifications de l'événement sont agrégées
            # UNIQUEMENT après la sortie du savepoint — un flush en échec
            # (IntegrityError) ne doit pas envoyer de notification.
            async with session.begin_nested():
                validate_sync_event(event)
                event_notifies = await _apply_event(session, event, principal)
            pending_notifies.extend(event_notifies)
        except HTTPException:
            # Business rejection ONLY (403/404 from accessible_list: unknown
            # or deleted list, lost access). The event is reported so the
            # client drops it from its outbox.
            rejected.append(event.id)
        except (ValueError, DataError, IntegrityError):
            # Event malformé (C1.1b) ou conflit unique en base : un tel
            # event ne réussira JAMAIS → rejeté, pas de retry (un 500
            # laisserait l'outbox du client bloqué en boucle).
            rejected.append(event.id)
        # Infrastructure errors (DB connection lost, timeout, deadlock…) are
        # NOT caught: the request fails with 500 and the client retries the
        # whole batch — never silently purging data.
    # Un seul commit de fin de batch (cadence : plus d'un commit par
    # événement) ; les notifications partent après, lues en session fraîche.
    await session.commit()
    for list_id, payload in pending_notifies:
        await notify_list(list_id, payload)
    accessible = await _accessible_list_ids(principal, session)
    changes: list[SyncChange] = []
    if data.since is not None:
        # Delta filter pushed into SQL (indexed updated_at comparison) —
        # no more loading every accessible list to filter in Python.
        since = _utc(data.since)
        result = await session.execute(
            select(Checklist)
            .where(Checklist.id.in_(accessible), Checklist.updated_at > since)
            .order_by(Checklist.updated_at)
        )
        for checklist in result.scalars():
            changes.append(
                SyncChange(
                    kind="list.delete" if checklist.deleted else "list.sync",
                    id=checklist.id,
                    list_id=checklist.id,
                    label=checklist.title,
                    color=checklist.color,
                    folder=checklist.folder,
                    updated_at=checklist.updated_at,
                )
            )
        result = await session.execute(
            select(Item)
            .where(Item.list_id.in_(accessible), Item.updated_at > since)
            .order_by(Item.updated_at)
        )
        for item in result.scalars():
            changes.append(
                SyncChange(
                    kind="item.delete" if item.deleted else "item.upsert",
                    id=item.id,
                    list_id=item.list_id,
                    label=item.label,
                    done=item.done,
                    completed_at=item.completed_at,
                    position=item.position,
                    parent_id=item.parent_id,
                    recurrence=item.recurrence,
                    due_date=item.due_date,
                    due_day=item.due_day,
                    notes=item.notes,
                    assignee_id=item.assignee_id,
                    updated_at=item.updated_at,
                    deleted=item.deleted,
                )
            )
    else:
        # First sync (no `since`): return the lists themselves so a fresh
        # device materialises its lists before their items.
        result = await session.execute(
            select(Checklist)
            .where(Checklist.id.in_(accessible), Checklist.deleted.is_(False))
            .order_by(Checklist.updated_at)
        )
        for checklist in result.scalars():
            changes.append(
                SyncChange(
                    kind="list.sync",
                    id=checklist.id,
                    list_id=checklist.id,
                    label=checklist.title,
                    color=checklist.color,
                    folder=checklist.folder,
                    updated_at=checklist.updated_at,
                )
            )
        result = await session.execute(
            select(Item).where(Item.list_id.in_(accessible), Item.deleted.is_(False))
        )
        for item in result.scalars():
            changes.append(
                SyncChange(
                    kind="item.upsert",
                    id=item.id,
                    list_id=item.list_id,
                    label=item.label,
                    done=item.done,
                    completed_at=item.completed_at,
                    position=item.position,
                    parent_id=item.parent_id,
                    recurrence=item.recurrence,
                    due_date=item.due_date,
                    due_day=item.due_day,
                    notes=item.notes,
                    assignee_id=item.assignee_id,
                    updated_at=item.updated_at,
                )
            )
    now = utcnow()
    return SyncOut(server_time=now, changes=changes, rejected=rejected)


async def _apply_event(session: AsyncSession, event, principal) -> list:
    """M1 (prod4) : renvoie la liste des notifications de l'événement,
    agrégée par l'appelant APRÈS la sortie du savepoint (un flush en échec
    ne doit pas déclencher de notification). Plus de paramètre partagé :
    les écritures et les notifies d'un événement échoué restent ensemble."""
    if event.kind == "list.create":
        return await _apply_list_create(session, event, principal)
    if event.kind == "list.delete":
        # Delete requires OWNER (checked below); viewer access is enough to
        # reach the check itself.
        checklist, _ = await accessible_list(event.list_id, principal, session)
        if checklist.owner_id != principal.user_id:
            return []
        checklist.deleted = True
        checklist.updated_at = _clamp_client_dt(event.updated_at)
        await record_change(
            session,
            list_id=event.list_id,
            checklist_id=checklist.id,
            kind="list.delete",
            commit=False,
        )
        return [(event.list_id, {"kind": "list.delete", "list_id": str(event.list_id)})]
    # ALL other write kinds require the EDITOR role — same authorization as
    # the equivalent REST endpoints. A viewer pushing item.upsert, item.delete
    # or list.rename through the sync path is rejected (403 -> rejected id).
    checklist, _ = await accessible_list(
        event.list_id, principal, session, min_role=Role.editor
    )
    if event.kind == "item.upsert":
        return await _apply_item_upsert(session, event, principal)
    if event.kind == "item.delete":
        return await _apply_item_delete(session, event, principal)
    if event.kind == "list.rename":
        # M2 (prod4) : triade LWW + audit + notify (comme list.create).
        stamp = _clamp_client_dt(event.updated_at)
        if checklist.updated_at is not None and _utc_naive(
            checklist.updated_at
        ) >= _utc_naive(stamp):
            return []
        checklist.title = event.label or checklist.title
        checklist.updated_at = stamp
        await record_change(
            session,
            list_id=event.list_id,
            checklist_id=checklist.id,
            kind="list.rename",
            commit=False,
        )
        return [(event.list_id, {"kind": "list.rename", "id": str(event.list_id)})]
    return []


async def _accessible_list_ids(
    principal: Principal, session: AsyncSession
) -> list[UUID]:
    # A scoped key sees only its list - and only if the principal still has
    # canonical access to it (same rule as accessible_list, deps.py).
    if principal.list_scope is not None:
        row = (
            await session.execute(
                select(Checklist.id).where(
                    Checklist.id == principal.list_scope,
                    Checklist.deleted.is_(False),
                    or_(
                        Checklist.owner_id == principal.user_id,
                        Checklist.id.in_(
                            select(ListMember.list_id).where(
                                ListMember.user_id == principal.user_id
                            )
                        ),
                    ),
                )
            )
        ).first()
        return [row[0]] if row is not None else []
    owned = await session.execute(
        select(Checklist.id).where(Checklist.owner_id == principal.user_id)
    )
    ids = [lid for (lid,) in owned.all()]
    shared = await session.execute(
        select(ListMember.list_id).where(ListMember.user_id == principal.user_id)
    )
    ids += [lid for (lid,) in shared.all()]
    return ids


async def _apply_list_create(session: AsyncSession, event, principal) -> list:
    """A list created offline arrives here; create it if the server doesn't
    know it yet. M1/M2 (prod4) : renvoie les notifications (agrégées par
    l'appelant après le savepoint) et applique la triade LWW + audit +
    notify à la branche « liste déjà connue »."""
    result = await session.execute(select(Checklist).where(Checklist.id == event.id))
    existing = result.scalar_one_or_none()
    if principal.list_scope is not None and (
        existing is None or existing.id != principal.list_scope
    ):
        # MD-2 (lot1, revue) : une clé limitée à une liste ne crée AUCUNE
        # liste — même règle et même message que POST /lists. La garde est
        # APRÈS la lecture : si la liste existe déjà et C'EST la liste
        # scopée, c'est une mise à jour de ses métadonnées (autorisée,
        # comme list.rename) ; un identifiant inconnu (création) ou une
        # autre liste du compte (hors portée) est refusé.
        raise HTTPException(status.HTTP_403_FORBIDDEN, "API key scoped to another list")
    if existing is not None:
        # Ownership: a list id is known to every member (it travels through
        # /sync). A member — viewer or even editor — must NEVER be able to
        # rename/recolor someone else's list via a forged list.create event.
        if existing.owner_id != principal.user_id:
            raise HTTPException(status.HTTP_403_FORBIDDEN, "Not the list owner")
        # M2 (prod4) : LWW — un état serveur plus récent que le stamp client
        # gagne : l'événement est ignoré (pas d'écriture, pas d'audit, pas
        # de notify).
        stamp = _clamp_client_dt(event.updated_at)
        if existing.updated_at is not None and _utc_naive(
            existing.updated_at
        ) >= _utc_naive(stamp):
            return []
        changed = False
        # Title : jamais vidé (NOT NULL) — label absent garde l'ancien.
        if event.label and event.label != existing.title:
            existing.title = event.label
            changed = True
        # null = vider : le client envoie l'état complet de la liste (C1.2).
        if event.color != existing.color:
            existing.color = event.color
            changed = True
        if event.folder != existing.folder:
            existing.folder = event.folder
            changed = True
        if changed:
            existing.updated_at = stamp
            await record_change(
                session,
                list_id=event.list_id,
                checklist_id=existing.id,
                kind="list.rename",
                commit=False,
            )
            return [(event.list_id, {"kind": "list.rename", "id": str(event.list_id)})]
        return []
    stamp = _clamp_client_dt(event.updated_at)
    checklist = Checklist(
        id=event.id,
        owner_id=principal.user_id,
        title=event.label or "Liste",
        color=event.color,
        folder=event.folder,
        created_at=stamp,
        updated_at=stamp,
    )
    session.add(checklist)
    await record_change(
        session,
        list_id=checklist.id,
        checklist_id=checklist.id,
        kind="list.create",
        actor_id=principal.user_id,
        commit=False,
    )
    return [(checklist.id, {"kind": "list.create", "id": str(checklist.id)})]


async def _apply_item_upsert(session: AsyncSession, event, principal) -> list:
    stamp = _clamp_client_dt(event.updated_at)
    result = await session.execute(select(Item).where(Item.id == event.id))
    item = result.scalar_one_or_none()
    newly_done = False
    event_notifies: list = []
    if item is None:
        # A1 : label vide (None ou espaces) sur un item NOUVEAU → rejet
        # (400 → rejected → outbox purgé) au lieu d'un IntegrityError 500
        # (colonne NOT NULL) qui bloquerait l'outbox en boucle.
        if event.label is None or not event.label.strip():
            raise HTTPException(status.HTTP_400_BAD_REQUEST, "empty label")
        item = Item(id=event.id, list_id=event.list_id, created_at=stamp)
        session.add(item)
    else:
        # Re-parenting guard: the actor must have editor access to the list
        # the item CURRENTLY belongs to, not just to the target list that
        # _apply_event already checked. Without this, any editor could move an
        # arbitrary item (fetched by its global id) into a list they control —
        # a cross-tenant read + corruption primitive.
        if item.list_id != event.list_id:
            await accessible_list(
                item.list_id, principal, session, min_role=Role.editor
            )
        if item.updated_at is not None and (
            _utc_naive(item.updated_at) >= _utc_naive(stamp)
            # Horloge client trop en arrière : événement périmé — le clamp
            # symétrique (lot T) ne doit pas le faire gagner sur l'état
            # existant (LWW, spec §3.5).
            or _utc_naive(event.updated_at)
            < _utc_naive(utcnow()) - SYNC_CLOCK_TOLERANCE
        ):
            return event_notifies
    newly_done = bool(event.done) and not bool(item.done)
    # 2.3 (prod3) : le parent est validé comme dans les routes REST
    # (absent / autre liste / supprimé / soi-même / sous-tâche → 400 →
    # l'événement passe dans `rejected`).
    await _validate_parent(
        session,
        event.list_id,
        event.parent_id,
        exclude_item_id=event.id,
        missing_status=400,
    )
    item.list_id = event.list_id
    # Label : jamais vidé (NOT NULL) — un label absent/vide garde l'ancien.
    if event.label is not None and event.label.strip():
        item.label = event.label
    item.done = event.done if event.done is not None else item.done
    if event.done is False:
        item.completed_at = None
    elif event.done is True and event.completed_at is not None:
        # Pas de clamp : c'est une valeur (moment de complétion), pas un
        # tampon LWW — un horodatage ancien légitime doit survivre au sync.
        completed = event.completed_at
        if completed.tzinfo is not None:
            completed = completed.astimezone(timezone.utc)
        else:
            completed = completed.replace(tzinfo=timezone.utc)
        item.completed_at = completed
    elif newly_done and "completed_at" not in event.model_fields_set:
        item.completed_at = stamp.replace(tzinfo=timezone.utc)
    item.position = event.position if event.position is not None else item.position
    # null = retirer : le client envoie l'état complet de l'item
    # (C1.2) — assignment explicite, plus de `event.X or item.X`.
    item.parent_id = event.parent_id
    item.recurrence = event.recurrence if event.recurrence is not None else "none"
    # due_day : les apps installées avant ce champ ne l'envoient jamais —
    # un upsert legacy (pas de due_day dans model_fields_set) ne doit pas
    # écraser l'état all-day ; un due_date modifié sans due_day est un
    # time-due qui annule l'all-day.
    if "due_day" in event.model_fields_set:
        item.due_day = event.due_day
        item.due_date = event.due_date
    elif event.due_date is not None:
        if item.due_date is None or _utc_naive(item.due_date) != _utc_naive(
            event.due_date
        ):
            item.due_day = None
        item.due_date = event.due_date
    else:
        item.due_date = None
    item.notes = event.notes
    item.assignee_id = event.assignee_id
    item.updated_at = stamp
    # Recurrence: checking a recurring item from the app goes through the
    # outbox (item.upsert done=true), so the next occurrence must be spawned
    # here too — not only in PATCH /items/{id}.
    if newly_done and item.recurrence and item.recurrence != "none":
        await _spawn_next(
            session, item, principal.user_id, commit=False, pending=event_notifies
        )
    await record_change(
        session,
        list_id=event.list_id,
        item_id=item.id,
        kind="item.upsert",
        commit=False,
    )
    event_notifies.append((event.list_id, {"kind": "item.upsert", "id": str(event.id)}))
    return event_notifies


async def _apply_item_delete(session: AsyncSession, event, principal) -> list:
    stamp = _clamp_client_dt(event.updated_at)
    result = await session.execute(select(Item).where(Item.id == event.id))
    item = result.scalar_one_or_none()
    if (
        item is None
        or _utc_naive(item.updated_at) >= _utc_naive(stamp)
        or _utc_naive(event.updated_at) < _utc_naive(utcnow()) - SYNC_CLOCK_TOLERANCE
    ):
        return []
    # The actor must have editor access to the list the item actually lives in
    # (not just the event's target list), otherwise a forged item.delete with a
    # global item id could soft-delete items in lists the actor cannot access.
    if item.list_id != event.list_id:
        await accessible_list(item.list_id, principal, session, min_role=Role.editor)
    item.deleted = True
    item.updated_at = stamp
    await record_change(
        session,
        list_id=event.list_id,
        item_id=item.id,
        kind="item.delete",
        commit=False,
    )
    return [(event.list_id, {"kind": "item.delete", "id": str(event.id)})]
