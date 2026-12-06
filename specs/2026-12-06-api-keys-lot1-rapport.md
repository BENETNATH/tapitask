# Rapport — Clés d'API, lot 1 (spec 2026-12-06-api-keys-lot1.md)

Date : 2026-12-06 — Run opencode TDD. Diff : 3 fichiers source (+15/−3), 1 fichier de
tests créé. Aucun commit (bloqué par le harness, comme prévu).

## Tests ajoutés

Un seul fichier : `server/tests/test_apikey_lot1.py` (3 tests, un par section de la spec).
Écrits AVANT l'implémentation ; chacun observé ROUGE pour le défaut exact décrit, puis vert
après le correctif minimal.

- §1 — `test_sync_list_create_refused_for_scoped_key` : clé limitée à la liste A ;
  `POST /sync` avec un `list.create` (liste inconnue) + un `item.upsert` sur A → réponse 200,
  `rejected == [id du list.create]`, aucune liste créée (vérifié avec la session complète),
  l'item de A bien appliqué.
- §2 — `test_admin_routes_refuse_api_keys` : clé d'API d'un compte administrateur → 403 sur
  les quatre routes (`GET /admin/users`, `POST /admin/users`, `PATCH /admin/users/{id}`,
  `DELETE /admin/users/{id}`) ; jeton de session du même compte → 200/201/200/204 ; jeton d'un
  non-admin → 403 sur les quatre routes.
- §3 — `test_password_reset_revokes_api_keys` : clé créée → fonctionne ; réinitialisation de
  mot de passe par un admin → la clé est refusée 401 (comme toute clé révoquée) ; nouvelle clé
  après reconnexion ; désactivation puis réactivation du compte → la clé reste valable (200).

## Implémentation (correctifs minimaux)

- §1 `server/app/routers/sync.py` : garde `principal.list_scope is not None` en tête de
  `_apply_list_create` → lève `HTTPException(403, "API key scoped to another list")`, même code
  et même message que `POST /lists` (lists.py). L'exception est déjà catchée par la boucle de
  sync → l'événement part dans `rejected`, le reste du batch continue.
- §2 `server/app/deps.py` : `require_admin` refuse `principal.via != "jwt"` (en plus de
  `is_admin`). Correction centralisée dans la dépendance commune aux routes admin.
- §3 `server/app/routers/admin.py` : dans `patch_user`, branche `data.password` — après la
  suppression des `RefreshToken` existante, `update(ApiKey).where(user_id).values(revoked=True)`.
  Imports ajoutés : `update` (sqlalchemy), `ApiKey` (models). Les autres champs du PATCH
  (`is_active`, `is_admin`) ne révoquent rien.

## Écarts / décisions d'interprétation avec la spec

1. §2 — la correction centralisée dans `require_admin` couvre aussi `GET /admin/audit`
   (5e route admin, même dépendance). La spec ne liste que quatre routes, mais MD-1 énonce
   « une clé d'API ne peut jamais accéder aux routes d'administration » — couvrir audit est
   cohérent avec MD-1, pas un élargissement de périmètre choisi.
2. §1 — premier run : le refus s'appliquait à TOUT événement `list.create` d'une clé scopée,
   y compris ceux visant une liste déjà existante. **Remplacé par l'ajustement 1 ci-dessous**
   (seule la création est refusée ; la mise à jour de la liste autorisée est acceptée). La spec
   a été mise à jour en conséquence.
3. Environnement — `../.venv/bin/ruff` n'existe pas sur cette machine ; ruff utilisé depuis le
   PATH (`~/.local/bin/ruff`). `ruff format` a reformatté (espaces seuls) le nouveau fichier de
   tests, revérifié vert ensuite ; suite complète relancée une seconde fois sur l'arbre final.

## Tests existants modifiés

Aucun. `git status` : seuls `app/deps.py`, `app/routers/admin.py`, `app/routers/sync.py` sont
modifiés, plus le nouveau `tests/test_apikey_lot1.py`.

## Sections non traitées

Aucune — les trois sections (§1, §2, §3) sont implémentées et testées. Les points « hors
périmètre (noté, non tranché) » de la spec (durée de vie du jeton après déconnexion,
abandon des modifications hors-ligne > 5 s, certificats du relais SMTP) ne sont pas touchés.

## Gates de fin

1. Suite complète (environnement propre, `env -u PYTHONPATH -u VIRTUAL_ENV -u REDIS_URL`,
   premier plan) : **273 passed, 3 skipped, 0 failed** — baseline 270 + 3 nouveaux tests.
2. Style : `ruff check .` → No issues found ; `ruff format --check .` → 53 files formatted.
3. Aucune tâche réseau sortante ; aucun secret en clair dans le code (mots de passe de test
   uniquement, dans les fixtures de test existantes recopiées selon le style du dépôt).

---

## Ajustements de la revue indépendante (2026-12-06, même lot)

La revue a ACCEPTÉ le lot avec un ajustement (§1) et des tests à compléter (§1, §2, §3).
Rien d'autre n'a été modifié : `server/app/routers/sync.py` (garde déplacée) et
`server/tests/test_apikey_lot1.py` (tests ajoutés/étendus). `deps.py` et `admin.py` sont
inchangés depuis le premier run. Aucun commit.

### Ajustement 1 — la portée refuse la CRÉATION, pas la mise à jour de sa propre liste

`_apply_list_create` (sync.py) : la garde `principal.list_scope is not None` était en tête de
fonction, avant la lecture en base — elle refusait tout `list.create` d'une clé scopée, y
comis une mise à jour de la liste autorisée elle-même (alors que `list.rename` et
`PATCH /lists/{id}` passent pour la même clé). La garde est maintenant APRÈS la lecture de
la liste : refus si la liste n'existe pas (création) **ou** si elle existe mais n'est pas la
liste scopée (hors portée), même code 403 et même message que `POST /lists`
(`"API key scoped to another list"`) ; si la liste existe et c'est la liste scopée, la règle
existante s'applique (mise à jour de titre/couleur/dossier autorisée, triade LWW intacte).

**Signalée à la revue (contradiction interne, tranchée vers les propriétés attendues)** : la
phrase « Si la liste existe déjà et appartient au compte, appliquer la règle existante (mise
à jour autorisée) » lue isolément laisserait passer une mise à jour de n'importe quelle liste
du compte via `list.create` — ce contredit la propriété attendue « `list.create` sur une
autre liste du compte refusé » (répétée en AJUSTEMENT 2a). Les propriétés attendues ont fait
foi : la garde refuse aussi les listes existantes autres que la liste scopée.

### Tests ajoutés / étendus (test_apikey_lot1.py)

- §1 — `test_sync_list_create_scoped_key_update_allowed_creation_refused` (nouveau test) :
  clé limitée à A ; batch sync `[list.create sur A (titre), list.create sur B (autre liste du
  compte), list.create sur identifiant inconnu]` → `rejected == [B, inconnu]`, titre de A bien
  mis à jour (« A modifiée »), B intact, aucune liste créée (vu avec la session complète).
  Écrit AVANT le correctif et observé ROUGE pour exactement le défaut décrit (A aussi refusé) ;
  vert après.
- §2 — `test_admin_routes_refuse_api_keys` (extensions, assertions existantes conservées) :
  `GET /admin/audit` ajouté aux routes testées — clé d'API du compte admin → 403, jeton de
  session admin → 200 ; clé d'administrateur EN LECTURE SEULE sur `GET /admin/users` → 403
  (le GET passe le garde-fou read-only global, `require_admin` refuse la clé).
- §3 — `test_password_reset_revokes_all_account_keys_in_db` (nouveau test) : trois clés du
  compte (normale, limitée à une liste, lecture seule) + une clé d'un autre compte ; reset de
  mot de passe par un admin → vérification EN BASE (`SessionLocal` + `select(ApiKey)`) que les
  3 clés du compte sont `revoked=True` et que celle de l'autre compte reste `revoked=False` ;
  fonctionnel : 401 sur les trois, 200 sur celle de l'autre compte. Puis PATCH avec
  `password: null` → map des révocations identique avant/après (rien n'est révoqué) et la clé
  fraîche continue de fonctionner.

Aucun test existant ne vérifiait l'ancien refus de la mise à jour : aucune assertion
existante n'a été réécrite (seules des additions conformes à la revue).

### Gates de fin (run ajustement)

1. Suite complète (environnement propre, premier plan, un seul pytest) : **275 passed,
   3 skipped, 0 failed** — 273 du run précédent + 2 nouveaux tests.
2. Style : `ruff check .` → No issues found ; `ruff format --check .` → 53 files already
   formatted.
3. Aucune tâche réseau sortante ; aucun commit, aucun push.