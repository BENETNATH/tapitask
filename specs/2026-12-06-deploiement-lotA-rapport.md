# Rapport de run — Lot A : déploiement par images (spec 2026-12-06, §1–§3)

Date : 2026-12-06. Périmètre : §1 (image serveur), §2 (image web), §3 (compose de
déploiement) + §3.6 (inspection Caddyfile). Lots B/C/D (§4–§10) : non touchés.

## Fichiers créés

1. `.github/workflows/server-image.yml` — workflow « image serveur » (§1).
   - Déclenchement : `release: types: [published]` + `workflow_dispatch` (§1.2).
   - Build depuis `server/Dockerfile` (inchangé), publication
     `ghcr.io/benetnath/tapitask-server` (§1.1).
   - Étiquettes `X.Y.Z` (version du tag `vX.Y.Z`, mécanique
     `${GITHUB_REF_NAME#v}` identique à release-artifacts.yml) + `latest`,
     poussées **uniquement** sur événement release (§1.3). Sur
     `workflow_dispatch` : la version lue dans `server/VERSION`, construction
     et smoke test sans aucune poussée d'étiquette.
   - Smoke test avant publication (§1.4) : `docker run` de l'image construite
     avec `DATABASE_URL=sqlite+aiosqlite:////data/smoke.db` (pas de service
     Postgres requis — le mode SQLite existe déjà en prod via
     docker-compose.sqlite.yml) et un `JWT_SECRET` jetable généré par
     `openssl rand -hex 32` (config.py exige ≥ 32 octets ; aucun secret en
     clair dans le fichier), puis attente de `GET /version` et comparaison au
     numéro attendu (tag de release ou `server/VERSION`).
   - Secret référencé par nom uniquement : `${{ secrets.GITHUB_TOKEN }}`
     (permissions `packages: write`), comme release-artifacts.yml.
2. `.github/workflows/web-image.yml` — workflow « image web » (§2).
   - Flutter `3.50.0` via `env.FLUTTER_VERSION` + `subosito/flutter-action@v2`,
     même mécanique que release-artifacts.yml (§2.5) ; `flutter pub get` +
     `dart run build_runner build --delete-conflicting-outputs` également
     repris (database.g.dart gitignoré).
   - `flutter build web --release --dart-define=APP_VERSION=<version>` —
     injection de version conforme aux Conventions de la spec (l'app la lit
     dans `app/lib/data/app_version.dart`).
   - Image nginx : Dockerfile généré dans le step (contexte = seule la sortie
     du build web, rien d'éphémère dans le repo), avec
     `RUN printf 'types {\n\tapplication/wasm wasm;\n}\n' > /etc/nginx/conf.d/wasm.conf`
     (§2.3 — le bloc `types` de conf.d fusionne avec le mime.types par défaut).
   - Publication `ghcr.io/benetnath/tapitask-web`, mêmes étiquettes et mêmes
     règles de déclenchement que le serveur (§2.2).
   - Smoke test avant publication (§2.4) : conteneur lancé, page d'accueil
     attendue 200, puis `sqlite3.wasm` vérifié avec `Content-Type:
     application/wasm` (en-tête extrait via awk, comparaison stricte).
3. `docker-compose.prod.yml` — compose de déploiement sans compilation (§3).
   - Aucune directive `build:` (§3.1) ; images `ghcr.io/benetnath/tapitask-server`
     et `-web` étiquetées `${TAPITASK_VERSION:?…}`.
   - Structure reprise de docker-compose.yml (§3.2) : db sous profil `pg`,
     api, web sous profil `web`, caddy sous profil `caddy`, mêmes volumes
     (`pgdata`, `caddy_data`, `caddy_config`), même réseau `internal`, même
     healthcheck pg.
   - `TAPITASK_VERSION` obligatoire (§3.3) : l'interpolation
     `${TAPITASK_VERSION:?set TAPITASK_VERSION in .env (…)}` fait que
     `docker compose` refuse de démarrer avec un message nommant la variable
     (préfixe compose : « required variable TAPITASK_VERSION is missing a
     value » + notre message).
   - Exposition inchangée (§3.4) : api `"${API_BIND:-127.0.0.1}:${API_PORT:-8000}:8000"`,
     web `"${WEB_BIND:-127.0.0.1}:${WEB_PORT:-8080}:80"` ; le bloc
     `environment` de api est une copie exacte de celui du compose actuel
     (nom + valeurs par défaut identiques — vérifié par test d'égalité avec
     docker-compose.yml).
   - Différence volontaire avec le compose actuel : le service web ne monte
     pas `./app/build/web` — les fichiers sont dans l'image publiée.
4. `server/tests/test_compose_prod.py` — 8 tests (§3, voir ci-dessous).
5. `specs/2026-12-06-deploiement-lotA-rapport.md` — ce rapport.

## Fichiers modifiés

1. `.env.example` — ajout d'une section « Déploiement par images » avec
   `TAPITASK_VERSION=0.6.1` (valeur = `server/VERSION` actuel) et la note
   qu'elle est obligatoire pour docker-compose.prod.yml.

## Fichiers inspectés, volontairement NON modifiés

- `server/Dockerfile` (§1.5) : **conforme** — image de base Python officielle
  (`python:3.15-slim`), utilisateur non root (`useradd -m api` + `USER api`),
  un seul processus serveur (`CMD ["uvicorn", …]` sans `--workers`, commenté
  « IMPORTANT : rester sur UN seul worker »). Aucune nécessité de le modifier.
- `Caddyfile` (§3.6) : le site entier est en `reverse_proxy api:8000` — tout
  ce que le serveur publie (y compris les futures routes `/releases` du lot C)
  est déjà servi par le proxy TLS. **Rien à ajouter**, conformément à
  l'instruction « s'il reverse déjà tout vers l'api, rien à ajouter ».
- `docker-compose.yml`, `docker-compose.sqlite.yml` (§3.5) : inchangés.
- `specs/2026-12-06-api-keys-lot1.md` et fichiers untracked listés au
  périmètre : non touchés.

## Tests ajoutés (TDD)

`server/tests/test_compose_prod.py`, 8 tests, écrits AVANT l'implémentation :

| Test | Propriété vérifiée |
|---|---|
| `test_no_build_directive` | §3.1 — aucun service ne porte `build:` |
| `test_images_are_published_images_with_version_variable` | §3.1/§3.3 — images ghcr.io étiquetées `${TAPITASK_VERSION…}` |
| `test_missing_tapitask_version_is_refused_with_a_clear_message` | §3.3 — `docker compose config` échoue et le message nomme la variable |
| `test_config_renders_the_published_image_tags` | §3.3 — la variable donne l'étiquette réelle des deux images |
| `test_api_and_web_still_bind_loopback_by_default` | §3.4 — `127.0.0.1:8000` (api) et `127.0.0.1:8080` (web) par défaut |
| `test_profiles_match_the_current_compose` | §3.2 — db→pg, web→web, caddy→caddy, api sans profil |
| `test_api_environment_keeps_current_names_and_defaults` | §3.4 — environment de api égal à celui de docker-compose.yml |
| `test_env_example_documents_tapitask_version` | §3.3 — `.env.example` mentionne la variable |

**Preuve du rouge avant implémentation** (sortie observée avant la création de
`docker-compose.prod.yml`) : `8 failed in 0.82s` —
`FileNotFoundError: … '/home/petitdadm/tapitask/docker-compose.prod.yml'` pour
les 7 premiers, et `AssertionError: assert 'TAPITASK_VERSION' in …` pour le
huitième. Après implémentation : `8 passed`.

Conventions suivies de `test_compose.py` : env-file temporaire hermetic
(jamais le `.env` du repo), `--profile pg` pour que `config` résolve
`depends_on: db`, skip si docker absent, `yaml.safe_load` pour les assertions
structurelles.

## Workflows : validation locale

- `yaml.safe_load` OK sur les deux workflows (clés attendues présentes ; le
  `EOF` du heredoc Dockerfile est bien en colonne 0 après suppression de
  l'indentation YAML — vérifié par extraction du step).
- `actionlint` / `yamllint` : non installés sur cette machine — non utilisés.
- **Mécanismes validés en local hors GitHub Actions** (scripts exacts extraits
  des YAML, ports décalés pour ne rien toucher aux stacks en cours, puis
  cleanup conteneurs+images) :
  - image web : build OK depuis un contexte factice ; accueil 200 ;
    `sqlite3.wasm` servi avec `Content-Type: application/wasm`. Remarque :
    le mime.types par défaut de nginx:alpine contient déjà `application/wasm`
    (ligne 55) — le bloc explicite du Dockerfile garantit quand même §2.3 et
    protège d'un changement amont de l'image de base.
  - image serveur : build depuis `./server` OK ; conteneur démarré avec
    `DATABASE_URL=sqlite+aiosqlite:////data/smoke.db` + JWT jetable ;
    `GET /version` a répondu `0.6.1` (= `server/VERSION`), smoke test exit 0.
- **Vérification réelle prévue par la spec** (§ Tests) : lancement à la main
  (`workflow_dispatch`) des deux workflows sur une branche, puis examen des
  images construites (étiquettes, utilisateur non root pour le serveur via
  `docker inspect`, type MIME `.wasm` pour l'app web). À faire par l'utilisateur
  — hors de portée de cette session (pas de push, pas de réseau sortant).

## Écarts, ambiguïtés, arbitrages

1. **Version en `workflow_dispatch`** : la spec ne dit pas quelle version
   fitter sur un lancement manuel. Arbitrage : `server/VERSION` (source de
   vérité côté serveur, lisible par le smoke test) — la construction reste
   non publiée, donc sans risque.
2. **`APP_VERSION` injecté dans le build web** : §2 ne le demande pas
   explicitement, mais les Conventions de la spec (« version de l'application
   injectée à la construction ») et release-artifacts.yml (windows/apk) le
   font. Arbitrage : injection identique `${GITHUB_REF_NAME#v}` en release,
   `server/VERSION` en dispatch. Sans cela l'app web afficherait « dev ».
3. **Dockerfile de l'image web généré dans le workflow** plutôt que versionné
   dans le repo : la spec ne liste aucun fichier Dockerfile web dans les
   livrables ; le contexte du build est ainsi limité à la sortie Flutter.
   Alternative (fichier `web/Dockerfile` versionné) possible si l'utilisateur
   préfère la relecture repo.
4. **`.env.example` : `TAPITASK_VERSION=0.6.1` décommenté** (et non commenté) :
   la variable est obligatoire pour le compose prod, comme DB_PASSWORD/JWT_SECRET
   qui sont décommentés avec des placeholders. La valeur doit être mise à jour
   à chaque release (rôle du script §4, lot B).
5. **Smoke serveur en SQLite** : §1.4 exige « l'image construite démarre et
   GET /version répond » sans imposer Postgres dans le runner. Le SQLite file
   (déjà un mode de prod supporté) évite un service db dans le workflow. Le
   schéma est créé au démarrage (`_init_schema`), ce qui valide aussi le
   démarrage effectif de l'app.

## Gates de fin de run

1. `cd server && env -u PYTHONPATH -u VIRTUAL_ENV -u REDIS_URL ../.venv/bin/python -m pytest -q`
   → **283 passed, 3 skipped** (baseline 275 + 8 nouveaux ; rejoué après le
   reformat ruff final). Vert.
2. `ruff check . && ruff format --check .` (ruff du PATH, `~/.local/bin/ruff`)
   → **Ruff: No issues found** / **64 files already formatted**. Vert.
   (Un seul fichier — le nouveau test — avait été reformatté par
   `ruff format` avant le gate final.)
3. `git status --short` → voir verdict collé ci-dessous.

## Reste à valider manuellement

- Lancer `server-image.yml` et `web-image.yml` en `workflow_dispatch` sur une
  branche : construction + smoke test sans poussée ; vérifier dans GHCR qu'
  aucune étiquette n'a été créée, puis (à la prochaine release) que `X.Y.Z`
  et `latest` apparaissent.
- `docker inspect` de l'image serveur publiée : `User=api` (non root).
- Déployer avec `docker compose -f docker-compose.prod.yml --profile pg …`
  sur la machine cible : ~~sans `TAPITASK_VERSION` dans `.env`, docker compose
  doit refuser en nommant la variable.~~ Remplacé par la correction §3.3
  ci-dessous : sans `TAPITASK_VERSION`, le compose déploie `latest`.

## Correction §3.3 (arbitrage utilisateur 2026-12-06)

### Changement de règle

`TAPITASK_VERSION` dans `.env` n'est **plus obligatoire**. Renseignée, elle
épingle la version des images déployées ; absente **ou vide**,
`docker-compose.prod.yml` retombe sur l'étiquette `latest`
(syntaxe compose `${TAPITASK_VERSION:-latest}`). La spec §3.3 a été mise à
jour en ce sens par l'utilisateur.

### Fichiers touchés

1. `server/tests/test_compose_prod.py` :
   - `test_missing_tapitask_version_is_refused_with_a_clear_message` remplacé
     par `test_missing_tapitask_version_falls_back_to_latest` : sans
     `TAPITASK_VERSION` dans l'env-file hermetique, `docker compose config`
     réussit (returncode 0) et rend les images
     `ghcr.io/benetnath/tapitask-server:latest` et
     `ghcr.io/benetnath/tapitask-web:latest`. Le compte de tests reste à 8.
   - `test_config_renders_the_published_image_tags` (9.9.9 → épinglage) conservé
     tel quel.
   - Docstrings « obligatoire » / « refusé » mises à jour (docstring du module
     et de `test_env_example_documents_tapitask_version`).
   - Helper `_compose_config` : `TAPITASK_VERSION` est filtré de l'env du
     processus transmis à `docker compose` (une ligne). Raison : dans compose,
     l'env du processus prime sur l'env-file — sans ce filtre, un
     `TAPITASK_VERSION` exporté sur la machine rendrait le test de fallback
     non hermetique. Aucun autre test n'est affecté (les autres passent la
     valeur explicitement via l'env-file).
2. `docker-compose.prod.yml` : les deux étiquettes d'images passent de
   `${TAPITASK_VERSION:?set TAPITASK_VERSION in .env (…)}` à
   `${TAPITASK_VERSION:-latest}` ; commentaire d'en-tête mis à jour
   (« OBLIGATOIRE » → « OPTIONNELLE (arbitrage utilisateur 2026-12-06) :
   renseignée, elle épingle l'étiquette ; absente ou vide, `latest` »).
   Rien d'autre dans le fichier.
3. `.env.example` : commentaire du bloc « Déploiement par images » mis à jour
   (variable optionnelle — absente, le compose déploie `latest` ; renseignée,
   elle épingle X.Y.Z d'une release publiée). **Arbitrage : la valeur est
   commentée** (`# TAPITASK_VERSION=0.6.1`) — décommentée, une valeur
   obsolète épinglerait en silence une vieille release au lieu du `latest`
   attendu par défaut. Le test `test_env_example_documents_tapitask_version`
   (présence de la chaîne `TAPITASK_VERSION`) passe toujours.

Workflows, Dockerfile, Caddyfile, autres compose, code serveur/app : non
touchés (conformément au périmètre).

### Preuve du rouge (avant correction du compose)

Exécution du seul nouveau test, compose encore en `${TAPITASK_VERSION:?…}` :

```
______________ test_missing_tapitask_version_falls_back_to_latest ______________
    def test_missing_tapitask_version_falls_back_to_latest():
        """§3.3 : sans TAPITASK_VERSION, le compose retombe sur l'étiquette latest."""
        _docker_or_skip()
        result = _compose_config({})
>       assert result.returncode == 0, result.stderr
E       AssertionError: error while interpolating services.api.image: required variable
E         TAPITASK_VERSION is missing a value: set TAPITASK_VERSION in .env (la version
E         X.Y.Z d'une release publiée)
E       assert 1 == 0
FAILED tests/test_compose_prod.py::test_missing_tapitask_version_falls_back_to_latest
1 failed in 0.27s
```

Après correction du compose : vert.

### Gates de fin de run (correction)

1. Rouge observé : ci-dessus (avant modification de `docker-compose.prod.yml`).
2. `cd server && env -u PYTHONPATH -u VIRTUAL_ENV -u REDIS_URL ../.venv/bin/python -m pytest -q`
   → **283 passed, 3 skipped** (inchangé vs baseline : remplacement 1:1 du
   test). Vert, un seul pytest au premier plan.
3. `ruff check . && ruff format --check .` → **Ruff: No issues found** /
   **64 files already formatted**. Vert.
4. `git status --short` → uniquement les fichiers du lot A (`.env.example`,
   spec mise à jour par l'utilisateur, workflows images, `docker-compose.prod.yml`,
   `server/tests/test_compose_prod.py`, ce rapport) + les untracked préexistants
   hors lot (`app/mockups/`, `specs/2026-11-*`, `specs/2026-11-30-*`) intacts.
   Aucun commit, aucun push.

## Vérification par workflow_dispatch (2026-12-06, post-lots A-D)

Les deux workflows ont été lancés à la main sur `main` (`workflow_dispatch`,
HEAD `f583e22`) — les deux runs sont verts au niveau étape :

- **Server image** (run 47675616797) : `Construire l'image` et
  `Smoke test — démarre et GET /version au numéro attendu` en success ;
  `Connexion au registre GHCR` et `Publier X.Y.Z et latest` correctement
  **skipped** (dispatch → `push=false`, aucune étiquette publiée).
- **Web image** (run 47675619683) : `Pub get + codegen`, `Build web
  (release, APP_VERSION injecté)`, `Image nginx (MIME application/wasm)` et
  `Smoke test — sqlite3.wasm en application/wasm + accueil` en success ;
  publication également skipped.

Interpolation de `docker-compose.prod.yml` validée au docker compose réel
(2.40.3, `config --profile pg --profile web --profile caddy`) :

- `TAPITASK_VERSION` absente → `ghcr.io/benetnath/tapitask-server:latest`
  et `-web:latest` (fallback §3.3) ;
- `TAPITASK_VERSION=` (vide) → idem, `latest` (sémantique `:-`) ;
- `TAPITASK_VERSION=0.6.1` → étiquettes épinglées `:0.6.1` ;
- `RELEASES_DIR` par défaut → bind `./releases` du repo en `read_only: true` ;
  `RELEASES_DIR=/srv/tapitask/releases` → cette source, en lecture seule.

Reste à valider au premier run réel (release published) : poussée GHCR
effective des étiquettes et utilisateur non root du conteneur
(`docker inspect User=api`).

## Premier run réel — pré-release v0.6.2 (2026-12-06)

`scripts/release.sh 0.6.2` lancé avec `--prerelease` injecté (shim `gh` — le
script n'a pas d'option prerelease ; amélioration possible). Résultat :
pré-release <https://github.com/BENETNATH/tapitask/releases/tag/v0.6.2>
(tag `v0.6.2` → `d2bc424`, `server/VERSION` = 0.6.2).

- **Web image** : poussée `0.6.2` + `latest` (digest `sha256:c231e69b…`) —
  paquet GHCR **public** (`docker manifest inspect` anonyme OK : le
  `docker compose pull` du serveur n'exige aucun login GHCR).
- **Server image** : premier push échoué « error from registry: denied » au
  stage MANIFESTE (layers pourtant poussés, login GHCR OK, mécanisme
  identique au web qui passe) → glitch transitoire du registre ;
  `gh run rerun <id> --failed` → **succès**, poussée `0.6.2` + `latest`
  (digest `sha256:74b058da…`). Leçon : devant un « denied » sur un premier
  push, relancer le job avant de toucher aux permissions du repo.
- Image serveur pullée et inspectée localement : `User = api`
  (non-root, Dockerfile ligne 21) — vérifié sur l'image POUSSÉE, pas sur
  le Dockerfile seul.
- **Release artifacts** : job android échoué à « Build APK (release, signé) »
  — diagnostic en cours (reproduction locale + log CI), hors périmètre lot A.
