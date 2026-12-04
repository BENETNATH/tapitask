# Nettoyage ty — 68 diagnostics → 0 (2026-12-04)

## Contexte

Le harnais a intégré `ty` (type-checker Python, phase RAPPORT : le hook pre-push
affiche le compte sans bloquer). tapitask porte 68 diagnostics réels (117
`import-not-found` environnementaux ont été résolus par le venv `~/tapitask/.venv`
créé avec `server/requirements.txt`).

- **ty s'exécute depuis `server/`** (la racine du repo donne de faux positifs sur
  `mcp_server`).
- Aucun diagnostic ne doit masquer un bug réel : là où le type révèle un pattern
  fragile (None non géré), la décision MD ci-dessous arbitre — zéro changement de
  comportement sauf où documenté.

## Baseline (avants, mesurés 2026-12-04)

- pytest : **270 passed, 3 skipped** (`cd server && ../.venv/bin/python -m pytest tests -q`)
- ty : **68 diagnostics** (dump de référence : `/tmp/ty-tapitask2.txt`)

## Gates de fin (toutes obligatoires, depuis `server/`)

1. `ty check .` → **0 diagnostic**
2. `ruff check .` → vert
3. `ruff format --check .` → vert
4. Suite complète `../.venv/bin/python -m pytest tests -q` → **vert, ≥ baseline**
   (relancée 2× — le run doit la lancer, l'assistant relauche indépendamment)

## Décisions (MD)

- **MD-1 `app/deps.py` — `_redis` (2 diagnostics, l.61/63)** : le ClassVar
  `RateLimiter._redis` est typé via une annotation avec import `TYPE_CHECKING`
  (`redis.asyncio.Redis | None | bool`). Dans `check()` : la branche Redis devient
  `if self.redis and not isinstance(self.redis, bool):` — un `bool` (False = échec
  d'init, True = artefact de test) tombe dans le chemin mémoire. Comportement :
  `True` crashait sur `.incr` puis retombait en mémoire via le `except Exception` ;
  maintenant il va directement en mémoire — résultat identique sans exception.
- **MD-2 `app/routers/auth.py:253` — `claimed.rowcount`** : `ty: ignore[missing-attribute]`
  + commentaire justifiant — `session.execute(update(...))` retourne un
  `CursorResult` à l'exécution (qui possède `rowcount`) ; les stubs SQLAlchemy
  élargissent le type de retour en `Result`. Pattern documenté SQLAlchemy 2.0,
  le code est en production et testé (prise de possession atomique, audit lot T).
- **MD-3 `app/routers/auth.py` — `email_token` set-then-send (4 diagnostics, l.159/183/378/420)** :
  le token est assigné puis lu sur l'entité (`existing.email_token` / `user.email_token`)
  ; ty ne suit pas la ré-lecture. Fix : variable locale — `token = new_email_token()`,
  assignée à l'entité ET passée au `_send_*_email(...)`. Zéro changement de valeur.
- **MD-4 `app/routers/import_export.py:125/134/137` — `_item_payload`** : les
  ternaires `_utc(item.X).isoformat() if item.X is not None else None` lisent
  `item.X` deux fois et ty ne relie pas les deux lectures. Fix : variables locales
  en tête de fonction — `due = _utc(item.due_date)`, `created = _utc(item.created_at)`,
  `updated = _utc(item.updated_at)` — ternaires sur les locales. Zéro changement.
- **MD-5 `app/routers/import_export.py:268` — `_due_suffix`** : le guard
  `if due is None: return ""` n'est pas suivi par `_utc(due)` (2ᵉ fonction). Fix :
  `u = _utc(due); return "" if u is None else f" (échéance {u.date().isoformat()})"`.
  Équivalent (le `None` de `_utc` ⇔ le `None` de `due`).
- **MD-6 `app/routers/lists.py:317/543` — `max_pos.scalar() + 1`** : la requête est
  `SELECT COALESCE(MAX(position), -1)` — NON-NULL garanti par COALESCE (commentaire
  déjà présent l.316) ; ty ne suit pas la sémantique SQL. Fix :
  `position = cast("int", max_pos.scalar()) + 1` (`from typing import cast`) —
  **pas** de `or -1` (changerait le comportement si max(position) == 0, `0` est falsy).
- **MD-7 `app/routers/lists.py:509` — `member.role.value`** : `member: ListMember | None`
  est non-None dans la branche `else` (principal ≠ owner) car
  `accessible_list(...)` a déjà vérifié l'appartenance avec un rôle. Fix :
  `assert member is not None` juste avant la ligne.
- **MD-8 `tests/fake_api.py` (8 diagnostics)** :
  - `log_message(self, *a)` → `def log_message(self, format: str, *args: Any) -> None:`
    (signature de BaseHTTPRequestHandler).
  - `_body()` → annotation de retour `-> dict[str, Any]`.
  - `body` est `dict | None` (None hors POST/PATCH) : ajouter
    `assert body is not None` en tête des branches POST qui l'utilisent
    (branche `/auth/login` ~l.122, branche `/api-keys` ~l.194). Tous les usages
    (login_bodies, totp_code, email, password, list_scope, name, read_only) sont
    dans ces deux branches.
- **MD-9 `tests/test_mcp_stdio.py` (32 diagnostics)** :
  - `_http_error` : le 4ᵉ argument de `urllib.error.HTTPError` est `Message | None`,
    pas un dict → `http.client.HTTPMessage()` (import `http.client`).
  - `reply = mcp_server.handle_line(...)` retourne `dict | None` :
    `assert reply is not None` **après chaque appel** (un assert par call site —
    les tests appellent parfois 2×).
- **MD-10 asserts dans les autres tests (10 diagnostics)** :
  - `tests/test_api.py:654` : `assert source.created_by is not None` avant
    `_spawn_next(session, source, source.created_by)`.
  - `tests/test_api.py:1696` : `row = (…).fetchone()` → `assert row is not None`
    avant `row[0]` (2 occurrences de l'erreur → 1 assert sur le fetchone).
  - `tests/test_audit_prod3.py:534-536` : `pytest.raises(Exception)` →
    `pytest.raises(HTTPException)` (import déjà présent ; sinon l'ajouter) —
    `e.value.status_code` devient typé.
  - `tests/test_audit_prod4.py:160-171` (×4 sites) : `def _audit_count() -> int:`
    retourne le coroutine `_q()` → `async def _audit_count() -> int: return await _q()`
    (les call sites font déjà `await _audit_count()`).
  - `tests/test_mcp_setup.py:460` : `w = mcp_server._key_file_warning()` ;
    `assert w is not None` ; `assert "chmod 600" in w`.
  - `tests/test_migration_timestamptz.py:36` : dans la branche `else`,
    `assert sql is not None` avant les assertions sur `sql` ;
    `tests/test_migration_timestamptz.py:64` : `row = (…).first()` →
    `assert row is not None` avant `row[0]`.
  - `tests/test_sync_hardening.py:262` : `assert source.created_by is not None`.

## Hors périmètre

- Aucun changement de l'app au-delà des MD (pas de refacto, pas de nouveau feature).
- Les ignores `ty: ignore[...]` sont réservés aux 2 sites MD-2 (et aucun autre —
  si un autre site exige un ignore, le signaler comme déviation dans le rapport).
- Les specs antérieures du dossier restent hors périmètre.
- Aucune tâche réseau sortante.

## Abandon par point

Si un point casse un test existant d'une façon qui ne se résout pas proprement,
revenir au code d'origine POUR CE POINT, documenter pourquoi dans le rapport, et
continuer avec les autres.
