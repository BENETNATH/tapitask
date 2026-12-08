# Spec 2026-12-08 — Purge périodique applicative (audit 2026-12-08-deep, constat F2)

**Statut** : validée (décision mainteneur 2026-12-08 — tâche détaillée en entrée).
**Périmètre** : serveur FastAPI uniquement (`server/app/purge.py`, config,
lifespan, `POST /admin/purge`). App Flutter non touchée.

**Contexte** : `change_log`, les tombstones (`lists`/`items` `deleted=true`) et
les `refresh_tokens` expirés/révoqués croissent sans borne (prod : 26/28 listes
tombstoned, 44 refresh). La purge des refresh existante (S5 prod4) ne tourne
qu'au startup. Décision : tâche périodique applicative en process.

## Micro-décisions

- **MD-1 — Home unique `server/app/purge.py`.** `run_purge()` agrège les trois
  purges ; `purge_expired_refresh_tokens()` (déplacé de `main.py`, où il
  vivait sous le nom `_purge_stale_refresh_tokens` — S5 prod4, comportement
  inchangé : expirés OU révoqués → DELETE), `purge_tombstones()`,
  `purge_change_log()`, `purge_loop()`. Pas de duplication : l'ancien nom
  disparaît de `main.py` (test S5 mis à jour vers la nouvelle home).
- **MD-2 — Job en process.** Tâche asyncio créée sur le lifespan uvicorn,
  intervalle 24 h + jitter ≤ 10 % (des workers redémarrés ensemble ne
  s'alignent pas), annulation propre à l'shutdown. Pas de conteneur ni de
  cron externe. Multi-workers : chaque worker purge — DELETE idempotents,
  sans risque (le hub WebSocket impose déjà un worker unique, avertissement
  startup existant).
- **MD-3 — Startup.** `PURGE_ON_STARTUP` (défaut vrai ; valeurs truthy
  `1`/`true`/`yes`, mêmes que `DISABLE_REGISTRATION`, dont le défaut est
  faux) : purge au boot = comportement S5 actuel élargi aux trois purges.
  `0` → job 24 h seul. Un échec de la purge au boot est journalisé et ne
  bloque pas le démarrage (le job 24 h réessaie).
- **Bornes.** `PURGE_CHANGE_LOG_DAYS` et `PURGE_TOMBSTONE_DAYS` valent au
  moins 1 : une valeur nulle ou négative purgerait tout au cycle suivant ;
  le serveur refuse alors de démarrer (RuntimeError au chargement de la
  config, comme `JWT_SECRET`).
- **MD-4 — change_log > `PURGE_CHANGE_LOG_DAYS` (90 j, défaut explicite).**
  Table d'audit technique, borne conservateur. `/admin/audit` lit la table
  sans jointure → les lignes purgées disparaissent simplement du journal.
  Les lignes change_log d'une liste purgée (pas de FK) restent jusqu'à leur
  purge 90 j — accepté.
- **MD-5 — Tombstones > `PURGE_TOMBSTONE_DAYS` (30 j, défaut explicite).**
  Listes/items `deleted=true` avec `updated_at` ≤ cutoff. Les dépendants des
  listes purgées (items y compris non-tombstonés, `list_members`, `webhooks`,
  `invites`) sont supprimés EXPLICITEMENT : SQLite n'applique pas les FK
  (`PRAGMA foreign_keys` OFF — pas de CASCADE), Postgres cascaderait — même
  résultat des deux côtés.
- **MD-6 — refresh_tokens.** Expirés (`expires_at` passé) ou révoqués →
  suppression (comportement boot S5 aligné, déplacé sans changement).
- **MD-7 — `POST /admin/purge` (admin).** Trigger manuel trivial (~6 lignes)
  retournant les comptages par table ; utile pour la base prod existante
  sans attendre le premier tick.
- **MD-8 — Compromis tombstones/sync (analyse du protocole réel).**
  - Le protocole n'a AUCUNE garantie de livraison des tombstones : le pull
    delta est un best-effort `updated_at > since` (pas d'ack/curseur serveur)
    et le sync initial (`since` absent) renvoie déjà uniquement les lignes
    vivantes (`deleted.is_(False)`) — un appareil neuf ne reçoit jamais de
    tombstones. Borner à 30 j ne casse donc aucun contrat.
  - Conséquence assumée : un client inactif PLUS DE 30 j (son `last_sync`
    précède le cutoff) peut ne plus recevoir certaines tombstones → les
    listes/items supprimés restent visibles en local sur cet appareil
    (« fantômes »). Pas de crash, pas d'outbox bloquée.
  - Résurrection : si cet appareil pousse ensuite une édition sur un id purgé,
    le serveur recrée la ligne (`list.create`/`item.upsert` sur id inconnu =
    création) — une donnée supprimée depuis > 30 j peut revenir. Si la liste
    est aussi purgée, l'événement est rejeté (404) et l'outbox client se
    nettoie déjà.
  - Retour à la normale : les fantômes disparaissent au changement de compte
    (`wipeLocalData` + reset `last_sync`, C2.8) ou à la réinstallation ; un
    sync « complet » sans `since` ne purge PAS les fantômes locaux (le client
    n'upsert jamais en supprimant). La réactivation d'une longue inactivité
    équivaut donc à une vue delta incomplète — compromis accepté par le
    mainteneur 2026-12-08.

## Tests (TDD rouge avant implé — `server/tests/test_purge.py`)

Sélectivité temporelle tombstones (listes + items, dépendants des listes
purgées supprimés, listes ACTIVES mêmes anciennes intactes, tombstones
récentes intactes) ; sélectivité change_log (91 j purge, 89 j/frais gardés) ;
refresh (expirés/révoqués purge, valides gardés, via `run_purge`) ;
idempotence (2e purge consécutive = 0 partout) ; effet zéro sur données
actives ; flag `PURGE_ON_STARTUP` (0 → `_startup` ne purge pas) ; boucle
(intervalle dans [24 h, 26,4 h], purge appelée) ; lifespan (tâche démarrée +
annulée) ; `POST /admin/purge` (admin 200 + comptages, non-admin 403).
Le test S5 existant (`test_audit_prod4.py`) est basculé vers la nouvelle home.

## Hors périmètre

App Flutter (aucun fichier `lib/` touché) ; cron/conteneur externe ; purge
par liste ou élagage change_log conditionnel ; advisory lock multi-workers
(idempotence suffisante) ; suppression des `api_keys` révoquées (non demandé —
constat F2 ne les cite pas).
