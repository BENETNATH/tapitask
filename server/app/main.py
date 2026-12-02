from __future__ import annotations

import os
from contextlib import asynccontextmanager
from pathlib import Path

from fastapi import FastAPI, Request
from fastapi.encoders import jsonable_encoder
from fastapi.exceptions import RequestValidationError
from fastapi.middleware.cors import CORSMiddleware
from fastapi.middleware.gzip import GZipMiddleware
from fastapi.responses import JSONResponse
from fastapi.staticfiles import StaticFiles
from sqlalchemy import delete, or_, select
from sqlalchemy.exc import IntegrityError

from .config import settings
from .db import Base, SessionLocal, engine
from .mcp_http import router as mcp_router
from .models import RefreshToken, User, utcnow
from .routers import admin, apikeys, auth, import_export, lists, sharing, sync
from .security import hash_password
from .ws import router as ws_router


def read_server_version(path: Path | None = None) -> str:
    """Lecture de server/VERSION — "unknown" si absent/corrompu/vide
    (l'endpoint /version ne doit jamais répondre 500)."""
    p = path if path is not None else Path(__file__).resolve().parent.parent / "VERSION"
    try:
        v = p.read_text(encoding="utf-8").strip()
    except (OSError, UnicodeDecodeError):
        return "unknown"
    return v or "unknown"


# Une seule lecture à l'import : /version renvoie cette valeur, pas un
# re-lecture du fichier à chaque request.
SERVER_VERSION = read_server_version()


@asynccontextmanager
async def _lifespan(app: FastAPI):
    await _startup()
    yield


app = FastAPI(
    title="Tapitask API",
    version="0.1.0",
    description="Offline-first checklist sync server. OpenAPI spec: /openapi.json",
    lifespan=_lifespan,
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=settings.CORS_ORIGINS,
    allow_credentials=False,
    allow_methods=["GET", "POST", "PATCH", "DELETE", "OPTIONS"],
    allow_headers=["Authorization", "Content-Type"],
)
app.add_middleware(GZipMiddleware, minimum_size=1024)


def _outlook_static_dir() -> Path | None:
    """Dossier statique de l'add-in Outlook (spec 2026-12-02 §1) :
    OUTLOOK_STATIC_DIR, défaut /outlook (chemin de l'image), sinon repli sur
    addins/outlook du repo (démo/tests), sinon None (pas de montage)."""
    p = Path(os.environ.get("OUTLOOK_STATIC_DIR") or "/outlook")
    if p.is_dir():
        return p
    p = Path(__file__).resolve().parents[2] / "addins" / "outlook"
    return p if p.is_dir() else None


# /outlook : page du task pane, MÊME origine que l'API (zéro CORS, spec MD-2).
_outlook = _outlook_static_dir()
if _outlook is not None:
    app.mount("/outlook", StaticFiles(directory=_outlook, html=True))


@app.exception_handler(RequestValidationError)
async def _validation_error(_: Request, exc: RequestValidationError) -> JSONResponse:
    # 400 (not 422): clean rejection of malformed bodies — e.g. a U+0000 in
    # a user text field must never surface as a bare 500 (Strix hardening).
    return JSONResponse(
        status_code=400, content={"detail": jsonable_encoder(exc.errors())}
    )


app.include_router(auth.router)
app.include_router(admin.router)
app.include_router(admin.audit_router)
app.include_router(lists.router)
app.include_router(import_export.router)
app.include_router(sharing.router)
app.include_router(sync.router)
app.include_router(apikeys.router)
app.include_router(ws_router)
app.include_router(mcp_router)


@app.get("/health", include_in_schema=False)
async def health():
    return {"status": "ok"}


@app.get("/version", include_in_schema=False)
async def version():
    # Public (sans auth) : les clients en font l'appel au démarrage, avant
    # même d'avoir un token, pour décider si le serveur doit être mis à jour.
    return {"version": SERVER_VERSION}


async def ensure_admin_user() -> bool:
    """Create the default admin account from ADMIN_EMAIL/ADMIN_PASSWORD if set
    and not already present. Returns True if the account was created."""
    if not settings.ADMIN_EMAIL or not settings.ADMIN_PASSWORD:
        return False
    async with SessionLocal() as session:
        result = await session.execute(
            select(User).where(User.email == settings.ADMIN_EMAIL.lower())
        )
        if result.scalar_one_or_none() is not None:
            return False
        session.add(
            User(
                email=settings.ADMIN_EMAIL.lower(),
                password_hash=hash_password(settings.ADMIN_PASSWORD),
                is_admin=True,
            )
        )
        try:
            await session.commit()
            return True
        except IntegrityError:
            await session.rollback()
            return False


MIGRATIONS = [
    # (table, column, sqlite DDL, postgres DDL)
    (
        "users",
        "is_admin",
        "BOOLEAN NOT NULL DEFAULT 0",
        "BOOLEAN NOT NULL DEFAULT FALSE",
    ),
    (
        "users",
        "is_active",
        "BOOLEAN NOT NULL DEFAULT 1",
        "BOOLEAN NOT NULL DEFAULT TRUE",
    ),
    (
        "users",
        "is_email_verified",
        "BOOLEAN NOT NULL DEFAULT 1",
        "BOOLEAN NOT NULL DEFAULT TRUE",
    ),
    ("users", "email_token", "VARCHAR(64)", "VARCHAR(64)"),
    ("users", "pending_email", "VARCHAR(320)", "VARCHAR(320)"),
    ("users", "totp_secret", "VARCHAR(64)", "VARCHAR(64)"),
    ("api_keys", "list_scope", "VARCHAR(36)", "UUID"),
    ("items", "parent_id", "VARCHAR(36)", "UUID"),
    (
        "items",
        "recurrence",
        "VARCHAR(10) NOT NULL DEFAULT 'none'",
        "VARCHAR(10) NOT NULL DEFAULT 'none'",
    ),
    ("items", "due_date", "TIMESTAMP", "TIMESTAMPTZ"),
    ("items", "due_day", "DATE", "DATE"),
    ("items", "completed_at", "TIMESTAMP", "TIMESTAMPTZ"),
    ("lists", "color", "VARCHAR(16)", "VARCHAR(16)"),
    ("lists", "folder", "VARCHAR(100)", "VARCHAR(100)"),
    ("users", "settings", "TEXT", "TEXT"),
    ("items", "notes", "TEXT", "TEXT"),
    ("items", "assignee_id", "VARCHAR(36)", "UUID"),
    ("items", "recurrence_source_id", "VARCHAR(36)", "UUID"),
    # MD-3 (prod3) : émission du code de vérification email (expiration 24 h).
    ("users", "email_token_created_at", "TIMESTAMP", "TIMESTAMPTZ"),
]


def _is_postgres() -> bool:
    return engine.dialect.name == "postgresql"


def _due_date_timestamptz_sql(data_type: str | None) -> str | None:
    """C2.10 (A4) : les bases réellement migrées depuis v1 ont
    items.due_date en `timestamp without time zone` (le DDL v1 était
    TIMESTAMP). Décision pure : type courant (information_schema) → ALTER
    one-shot, ou None (déjà correct / colonne absente)."""
    if data_type == "timestamp without time zone":
        return (
            "ALTER TABLE items ALTER COLUMN due_date TYPE TIMESTAMPTZ "
            "USING due_date AT TIME ZONE 'UTC'"
        )
    return None


async def _ensure_columns() -> None:
    """Lightweight migration: add missing columns to existing tables.
    Each statement runs in its own transaction. Postgres: idempotent by
    nature (ADD COLUMN IF NOT EXISTS) — any failure is a real one and
    propagates. SQLite: no IF NOT EXISTS, so only the expected « duplicate
    column » (column already added) is swallowed; every other DDL failure
    (invalid statement, permissions, connection loss) must propagate."""
    from sqlalchemy import text

    for table, column, sqlite_ddl, pg_ddl in MIGRATIONS:
        if _is_postgres():
            async with engine.begin() as conn:
                await conn.execute(
                    text(
                        f"ALTER TABLE {table} ADD COLUMN IF NOT EXISTS {column} {pg_ddl}"
                    )
                )
        else:
            try:
                async with engine.begin() as conn:
                    await conn.execute(
                        text(f"ALTER TABLE {table} ADD COLUMN {column} {sqlite_ddl}")
                    )
            except Exception as e:
                if "duplicate column" not in str(e).lower():
                    raise

    if _is_postgres():
        # One-shot C2.10 (A4) : ADD COLUMN IF NOT EXISTS ne change pas le
        # type d'une colonne existante — les bases migrées v1 gardent un
        # TIMESTAMP sans TZ. Idempotent par nature : l'ALTER change le type
        # lu ci-dessous, donc un 2e run est un no-op (pas de registre).
        async with engine.begin() as conn:
            row = (
                await conn.execute(
                    text(
                        "SELECT data_type FROM information_schema.columns "
                        "WHERE table_name = 'items' AND column_name = 'due_date'"
                    )
                )
            ).first()
            alter = _due_date_timestamptz_sql(row[0] if row else None)
            if alter is not None:
                await conn.execute(text(alter))


async def _create_schema() -> None:
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)
    await _ensure_columns()
    await _ensure_indexes()


async def _init_schema() -> None:
    """create_all + migrations, serialized across workers.

    With multiple uvicorn workers, every worker runs the startup hook
    concurrently on a fresh database — two create_all racing on the same
    ENUM type crash one worker. A Postgres advisory lock makes exactly one
    worker initialize the schema; the others wait and then find everything
    in place (create_all is checkfirst). The lock is session-scoped and
    released on commit: it is therefore HELD on its own connection for the
    whole init — no commit between lock and unlock — so the serialization
    actually covers create_all + migrations. On SQLite (tests), no lock is
    needed."""
    from sqlalchemy import text

    if _is_postgres():
        async with engine.connect() as conn:
            await conn.execute(text("SELECT pg_advisory_lock(918273645)"))
            try:
                await _create_schema()
            finally:
                await conn.execute(text("SELECT pg_advisory_unlock(918273645)"))
                await conn.commit()
    else:
        await _create_schema()


async def _ensure_indexes() -> None:
    """Indexes backing the delta-sync filter (updated_at) — best-effort,
    idempotent (CREATE INDEX IF NOT EXISTS works on both dialects)."""
    from sqlalchemy import text

    for ddl in (
        "CREATE INDEX IF NOT EXISTS ix_items_updated_at ON items (updated_at)",
        "CREATE INDEX IF NOT EXISTS ix_lists_updated_at ON lists (updated_at)",
        # unique (list_id, user_id) on pre-constraint databases: repeated
        # joins must never create a duplicate membership row (Strix
        # hardening item); backstops the INSERT ... ON CONFLICT upserts.
        "CREATE UNIQUE INDEX IF NOT EXISTS uq_list_members_list_user "
        "ON list_members (list_id, user_id)",
        # Recurrence idempotency: at most one occurrence spawned per source.
        "CREATE UNIQUE INDEX IF NOT EXISTS ux_items_recurrence_source "
        "ON items (recurrence_source_id)",
        # /admin/audit : ORDER BY server_time DESC sans filtre list_id —
        # l'index composite (list_id en tête) ne sert pas ce tri (bases
        # déjà déployées : __table_args__ ne joue qu'à create_all).
        "CREATE INDEX IF NOT EXISTS ix_changelog_server_time "
        "ON change_log (server_time)",
    ):
        try:
            async with engine.begin() as conn:
                await conn.execute(text(ddl))
        except Exception:
            pass


async def _purge_stale_refresh_tokens() -> None:
    """S5 (prod4) : purge au startup des lignes refresh_tokens expirées ou
    révoquées — hygiène qui borne la table (les refresh déjà invalidés
    n'ont plus leur place en base). Un seul DELETE : le fonctionnement
    (prise de possession conditionnelle) est déjà garanti par /refresh, la
    purge n'est qu'un nettoiement."""
    async with SessionLocal() as session:
        await session.execute(
            delete(RefreshToken).where(
                or_(RefreshToken.expires_at <= utcnow(), RefreshToken.revoked.is_(True))
            )
        )
        await session.commit()


async def _startup() -> None:
    # The WebSocket hub is in-process: more than one uvicorn worker breaks
    # realtime silently (clients connect to a worker that never publishes
    # their events). Fail loudly rather than degrading quietly.
    workers = os.environ.get("WEB_CONCURRENCY") or os.environ.get("UVICORN_WORKERS")
    if workers and workers not in ("1", ""):
        import logging

        logging.getLogger("tapitask").error(
            "WEB_CONCURRENCY=%s : le hub WebSocket est in-process — "
            "le temps réel ne fonctionnera PAS avec plusieurs workers. "
            "Retirez --workers ou ajoutez Redis pub/sub dans app/events.py.",
            workers,
        )
    if os.environ.get("AUTO_CREATE_TABLES", "1") == "1":
        await _init_schema()
    await ensure_admin_user()
    await _purge_stale_refresh_tokens()
