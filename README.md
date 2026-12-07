# Tapitask

**Listes de tâches à cocher hyper-réactives, offline-first, auto-hébergées.**
Client Windows (icône systray + volet rapide), Android (widgets d'écran d'accueil), webapp — avec un serveur de synchronisation et de partage auto-hébergé.

## Interface

| Accueil — vos listes | Écran d'une liste |
|---|---|
| ![](docs/screenshots/home-light.png) | ![](docs/screenshots/list-light.png) |
| ![](docs/screenshots/home-dark.png) | ![](docs/screenshots/list-dark.png) |

```
┌────────────┐   ┌────────────┐   ┌────────────┐
│  Windows   │   │  Android   │   │   Webapp   │
│ tray+volet │   │  widgets   │   │  (Flutter) │
└─────┬──────┘   └─────┬──────┘   └─────┬──────┘
      │      WebSocket + REST delta      │
      └──────────────┬───────────────────┘
                     ▼
        ┌─────────────────────────┐
        │  Serveur FastAPI        │
        │  Postgres / SQLite     │
        │  comptes, partage, 2FA │
        └─────────────────────────┘
```

## Pourquoi Tapitask

- **Instantané** : chaque action s'applique localement (SQLite) puis se synchronise en arrière-plan. Pas de spinner, jamais.
- **Minimaliste ou complet** : chaque utilisateur active les fonctions qu'il veut (dossiers, alertes, templates — les échéances sont toujours disponibles) — synchronisées entre tous ses appareils.
- **Présent partout** : volet rapide dans la barre des tâches Windows, widgets Android (liste cochable 2×2 + ajout rapide 1×1), webapp.
- **Partage** : invitations par code ou email, rôles viewer / editor / owner, dossiers partageables.
- **Auto-hébergé** : votre serveur, vos données, Docker Compose, HTTPS via votre reverse proxy (ou Caddy intégré).
- **Sécurisé** : Argon2id, JWT rotatifs, 2FA TOTP, clés API scopées, rate limiting (voir [SECURITY.md](SECURITY.md)).
- **Agentique** : API REST documentée (`/docs`), clés API, serveur MCP inclus.

## Fonctionnalités

| Domaine | Détail |
|---|---|
| Listes | création instantanée, couleurs, épinglage, duplication, listes locales (sans synchro) |
| Items | cochage, sous-tâches, notes, échéances, récurrence (quotidienne/hebdo/mensuelle), assignés |
| Vues transverses | « Aujourd'hui » : items dus ou en retard, toutes listes confondues · « À faire » : tous les items non cochés, groupés par liste |
| Ajout rapide | multi-lignes (1 ligne = 1 item), parseur de dates (« demain », « vendredi »…), mots-clés d'échéance personnels (« j+7 » → +7 jours), `#liste` |
| Réglages | choix des fonctions visibles (échéances, poubelle…), thème clair/sombre — tout synchronisé entre appareils |
| Dossiers | glisser-déposer des listes, partage d'un dossier (toutes les listes incluses) |
| Synchro | delta par curseur `since`, WebSocket push, synchro à chaque action + au retour au premier plan, poll configurable (désactivable) |
| Volet Windows | ancré près du tray, ajout rapide en bas, listes épinglées en chips, épingle « toujours visible », redimensionnable/déplaçable |
| Widgets Android | liste cochable 2×2 (redimensionnable), ◀▶ pour changer de liste, couleur par liste, bouton ＋ qui ouvre l'app sur la liste active (champ d'ajout focalisé), bouton « Ouvrir » en icône, widget 1×1 d'ajout rapide ; le cochage fait dans le widget est appliqué dans l'app au retour au premier plan |
| Partage | code d'invitation, email (SMTP), rôles, changement de rôle |
| Export / Import | par liste (menu « Exporter / Importer » : JSON, Markdown Obsidian, CSV) et global dans les réglages (Tout exporter JSON/CSV) ; l'import (JSON ou Markdown) crée toujours de nouvelles listes à nouveaux UUIDs — jamais de merge |
| Notifications | par appli et/ou par email, au choix de chaque utilisateur |
| Admin | création/désactivation de comptes, promotion admin, audit |
| Thème | clair / sombre / système (synchronisé) |

## Démarrage rapide — serveur (Ubuntu)

### Production : par images (recommandé)

Aucune compilation, aucun transfert de projet : `docker-compose.prod.yml` récupère les
images buildées et testées par GitHub (`ghcr.io/benetnath/tapitask-server` / `-web`,
publiées à chaque release, paquets publics).

```bash
curl -O https://raw.githubusercontent.com/BENETNATH/tapitask/main/docker-compose.prod.yml
curl -O https://raw.githubusercontent.com/BENETNATH/tapitask/main/.env.example
cp .env.example .env    # au minimum : JWT_SECRET (openssl rand -hex 32) + DB_PASSWORD
docker compose -f docker-compose.prod.yml --profile pg --profile web up -d
curl http://localhost:8000/version    # → {"version":"0.6.2"}
```

Mise à jour : `TAPITASK_VERSION` dans `.env` (version épinglée ; vide → `latest`), puis
`docker compose -f docker-compose.prod.yml --profile pg --profile web pull` et `up -d`.
Runbook complet (migration, webapp, clients) : [DEPLOIEMENT-UBUNTU.md](DEPLOIEMENT-UBUNTU.md).

### Depuis les sources (développement)

```bash
git clone <votre-repo> tapitask && cd tapitask
cp .env.example .env
# éditez .env : DB_PASSWORD (mode PG), JWT_SECRET (openssl rand -hex 32), ADMIN_EMAIL/PASSWORD…
bash scripts/compose-up.sh --build    # lit DB_BACKEND (défaut postgres) → le bon compose
curl http://localhost:8000/health     # {"status":"ok"}
```

L'API est exposée sur `API_PORT` (défaut 8000, écoute loopback par défaut — `API_BIND`) : pointez votre reverse proxy (nginx, Caddy…) dessus pour le TLS.
Alternative : TLS intégré avec `bash scripts/compose-up.sh --profile caddy` (renseignez `DOMAIN`).

Docs API : `http://VOTRE_DOMAINE/docs` (Swagger) — spec : `/openapi.json`.

### Configuration (`.env`)

Copiez `.env.example` (documenté) : mots de passe DB, secret JWT, compte admin créé au démarrage, ports (`API_PORT`, `WEB_PORT`), `CORS_ORIGINS`, SMTP (emails d'invitation et de partage), `REDIS_URL` optionnel (rate limiting multi-workers). En mode images, optionnellement `TAPITASK_VERSION` (épingle la version d'images déployée) et `RELEASES_DIR` (dossier où le serveur expose les paquets des clients — vide → les apps se mettent à jour depuis les releases GitHub).

## Démarrage rapide — clients

Chaque GitHub Release fournit des binaires **pré-buildés** : `tapitask-<tag>-windows-x64.zip`
et `tapitask-<tag>-android.apk` signé — aucune installation Flutter nécessaire. L'app
installée se propose ensuite elle-même les mises à jour au démarrage (depuis ton serveur
si `RELEASES_DIR` est renseigné, sinon depuis les releases GitHub). Le build depuis les
sources reste possible (instructions ci-dessous).

### Windows (exe)

Machine Windows avec Flutter + Visual Studio :

```powershell
cd app
flutter pub get
dart run build_runner build --delete-conflicting-outputs
flutter build windows --release
# => app/build/windows/x64/runner/Release/tapitask.exe
```

Ou tout-en-un assisté : `powershell -File scripts\setup_tapitask.ps1` (build + zip + keystore APK).

L'icône tray s'installe au lancement ; clic gauche = volet rapide, clic droit = menu.

### Android (apk)

```bash
cd app
flutter build apk --release
# => app/build/app/outputs/flutter-apk/app-release.apk
```

Ajoutez ensuite les widgets « Tapitask » (liste 2×2) et « Ajout rapide » (1×1)
sur l'écran d'accueil. Le keystore de signature est
`app/android/app/tapitask-release.jks` (avec `key.properties`) : gardez-le pour que les mises à jour s'installent par-dessus.

### Webapp

```bash
cd app && flutter build web --release
# => app/build/web
# optionnel : --dart-define=SERVER_URL=https://… (défaut web : origine de la page)
```

Sur web, l'URL du serveur est déduite de l'origine de la page (reverse proxy servant la webapp et l'API sous le même domaine) : le champ « URL du serveur » de l'écran de connexion est pré-rempli et reste éditable — une URL enregistrée par une connexion précédente prime. Au boot, l'app exige une session restaurée : sans elle, l'écran de connexion s'affiche dès le premier écran (pas d'accueil anonyme).

Persistence locale web (SQLite WASM) : servir `sqlite3.wasm` avec `Content-Type: application/wasm` (nginx : `types { application/wasm wasm; }`), et ajouter l'origine web à `CORS_ORIGINS` du serveur. Headers COOP/COEP optionnels (`Cross-Origin-Opener-Policy: same-origin`, `Cross-Origin-Embedder-Policy: require-corp`) pour la persistance performante (FileSystem Access API) — sans eux drift bascule sur IndexedDB (fonctionnel, plus lent).

La webapp se sert en statique par nginx (profil Docker `web`, port `WEB_PORT` 8080) :

```bash
bash scripts/compose-up.sh --profile web   # après transfert de app/build/web sur le serveur
```

Détails et intégration reverse proxy : [DEPLOIEMENT-UBUNTU.md](DEPLOIEMENT-UBUNTU.md).

## Structure du monorepo

```
├── docker-compose.yml      # db (Postgres, profil `pg`) + api + web (webapp) + caddy (optionnel)
├── docker-compose.prod.yml # production : images GHCR publiées (zéro build), mêmes profils
├── docker-compose.sqlite.yml # mode SQLite : api seul, fichier de base sur le volume `data`
├── .env.example            # configuration documentée
├── Caddyfile               # TLS intégré (optionnel)
├── DEPLOIEMENT-UBUNTU.md   # guide de déploiement pas à pas
├── SECURITY.md             # modèle de menace + bonnes pratiques
├── docs/screenshots/       # captures d'écran de l'interface (README)
├── server/                 # backend FastAPI (async) + 249 tests
│   ├── app/                # auth, listes, partage, sync, admin, clés API, MCP, import/export
│   ├── tests/              # pytest (SQLite) : auth, sync, partage, admin, webhooks, MCP, import/export, db
│   └── Dockerfile
├── app/                    # client Flutter (Windows / Android / Web)
│   ├── lib/                # UI, base locale Drift/SQLite, synchro, tray, widgets
│   ├── android/            # natif : ListWidgetProvider, QuickAddWidgetProvider, layouts
│   └── windows/            # runner + flyout Win32 natif (C++)
├── specs/                  # specs de développement (contrats d'implémentation)
├── .github/workflows/      # CI harness (gates) + images serveur/web (GHCR) + release-artifacts (binaires)
└── scripts/                # compose-up.sh (wrapper de lancement), release.sh (publication), setup assisté (.ps1/.sh), init_flutter
```

## Modèle de synchronisation

Le SQLite local est la source de vérité de l'UI. Chaque action est locale puis poussée
(`POST /sync`, delta par curseur, last-write-wins). Le serveur pousse les changements des
listes partagées via WebSocket ; le poll configurable n'est qu'un filet de secours
(désactivable pour l'autonomie de batterie). Synchro complète à l'ouverture, au retour
au premier plan et après chaque action.

## API agentique

1. **Clé API** : `POST /api-keys` (lecture seule ou lecture+écriture, scope par liste, révocable)
2. **REST** : `POST /lists/{id}/items/bulk` (texte multi-lignes), `/summary`, webhooks signés HMAC
3. **MCP** : `python server/mcp_server.py` (`CHECKLISTS_URL`, `CHECKLISTS_API_KEY_FILE`) — ou MCP HTTP/SSE intégré

### Exemple : brancher un agent (client MCP, transport stdio)

```bash
python server/mcp_setup.py --url https://checklists.example.com setup
```

L'assistant demande le mot de passe (sans écho) et, si le compte a la 2FA, le code, puis
liste vos listes : choisissez **une liste** ou **toutes**. La clé est **en lecture seule par
défaut** ; la lecture+écriture exige de taper `write`. La clé est enregistrée dans un fichier
`0600` d'un dossier `0700` (`~/.config/tapitask/`) et n'est jamais affichée. La commande
imprime ce qu'il faut déclarer dans votre client MCP (serveur MCP, transport stdio) :

```text
command: "/usr/bin/python3"
args: ["/chemin/vers/tapitask/server/mcp_server.py"]
environment:
  CHECKLISTS_URL=https://checklists.example.com
  CHECKLISTS_API_KEY_FILE=/home/vous/.config/tapitask/agent-groceries-ro.key
```

Rotation : `python server/mcp_setup.py rotate` crée la clé de remplacement (mêmes droits et
même liste), la **vérifie**, remplace le fichier, puis *propose* de révoquer l'ancienne (réponse
par défaut : non — rien n'est jamais révoqué automatiquement ; `mcp_setup.py revoke` le fait plus
tard). `mcp_server.py` relit le fichier à chaque requête : pas de redémarrage nécessaire.

## Environnement de développement — serveur

Le serveur est un projet **FastAPI / Python 3.12+** (image Docker :
`python:3.15-slim`). Toutes les dépendances (runtime **et** tests, dont
`aiohttp` pour le test de livraison HMAC des webhooks) sont déclarées dans
`server/requirements.txt`.

```bash
cd server
python3 -m venv .venv                 # Python 3.12+ ; `.venv` est dans .gitignore
.venv/bin/pip install --upgrade pip
.venv/bin/pip install -r requirements.txt
.venv/bin/pip check                   # aucune dépréciation / dépendance cassée
```

Lancer l'API (Postgres par défaut ; SQLite en dev via `DATABASE_URL=sqlite+aiosqlite:///./tapitask.db`) :

```bash
cd server
set -a; . ./.env; set +a              # .env local (cf .env.example) — jamais commité
.venv/bin/uvicorn app.main:app --reload --port 8000
```

Le venv (`.venv/`) et `.env` sont exclus du dépôt (voir `.gitignore`) : les secrets et
le keystore Android aussi.

## Tests

```bash
# Serveur — 249 tests (3 skipped sans DSN Postgres) :
# auth, sync, partage, admin, webhooks HMAC, MCP, import/export, rate limiting
cd server
.venv/bin/python -m pytest -q
```

Client (Flutter) — 139 tests :

```bash
# Prérequis système (Linux) : les plugins tray desktop déclenchent un build
# d'assets natifs (GTK 3, X11, Xi) + Clang :
#   sudo apt install libgtk-3-dev libx11-dev libxi-dev clang
cd app
flutter test
```

## CI / Releases

### Gares de commit — `harness.yml`

À chaque push sur `main` : vérification des commits (convention, pas d'attribution IA),
tests des gates du repo et scan des avis de sécurité web. Le commit lui-même est
gatemé localement (review gate + pre-commit).

### Images serveur & webapp — `server-image.yml` / `web-image.yml`

À chaque release publiée : build, smoke test (le serveur démarre et son `GET /version`
correspond au tag ; la webapp sert `sqlite3.wasm` en `application/wasm`), puis poussée
vers `ghcr.io/benetnath/tapitask-server` / `-web` avec les étiquettes `X.Y.Z` et `latest`.
Les paquets sont **publics** : le déploiement n'exige aucun login registre.
`workflow_dispatch` permet de tester les builds sur `main` sans rien pousser.

La publication se fait via `scripts/release.sh X.Y.Z` : bump de `server/VERSION`,
review gate, commit, tag annoté, GitHub Release, puis attente des trois workflows.

### Binaires — `release-artifacts.yml`

Le workflow [`.github/workflows/release-artifacts.yml`](.github/workflows/release-artifacts.yml)
construit, **à la publication d'un GitHub Release**, les deux binaires et les
attache au release :

| Artefact | Runner | Commande |
|---|---|---|
| `tapitask-<tag>-windows-x64.zip` (exe + data) | `windows-latest` | `flutter build windows --release` |
| `tapitask-<tag>-android.apk` (APK signé) | `ubuntu-26.04` | `flutter build apk --release` |

### Configuration du signing Android

Le keystore (`app/android/app/tapitask-release.jks`) et sa `key.properties`
restent **hors du dépôt** (gitignored). `build.gradle.kts` les lit s'ils existent,
sinon il signe en debug. Le CI les restaure depuis deux secrets
GitHub Actions (jamais dans le code) :

| Secret | Contenu |
|---|---|
| `TAPITASK_KEYSTORE_B64` | le `.jks` encodé en base64 (1 ligne) |
| `TAPITASK_KEY_PROPERTIES` | le contenu de `key.properties` (tel quel) |

Pour (re)configurer les secrets depuis un repo local propre :

```bash
gh secret set TAPITASK_KEYSTORE_B64 <(base64 -w0 app/android/app/tapitask-release.jks)
gh secret set TAPITASK_KEY_PROPERTIES app/android/app/key.properties
```

Puis publie un release (tag `vX.Y.Z`) : les artefacts apparaissent sur
`/releases` en quelques minutes.

> **Note — warning KGP sur `home_widget`** : le build Android affiche
> « *Your app uses the following plugins that apply Kotlin Gradle Plugin
> (KGP): home_widget* ». C'est un **faux positif** : l'outil Flutter détecte
> l'application du KGP par scan regex des fichiers des plugins, et matche la
> ligne `apply plugin: 'kotlin-android'` de `home_widget` alors qu'elle est
> conditionnée par `if (!useBuiltInKotlin)` (inactive sous AGP 9+). Le plugin
> (0.10.0, dernière version) est fonctionnellement migré — le mainteneur le
> confirme [ici](https://github.com/ABausG/home_widget/issues/421). Le build
> n'est pas impacté.

## Sécurité — voir [SECURITY.md](SECURITY.md)

Argon2id · JWT à courte durée + refresh rotatifs révocables · 2FA TOTP · clés API hachées ·
rate limiting + lockout · CORS strict · base non exposée (Postgres interne en mode PG,
fichier local en mode SQLite) · en-têtes de sécurité (Caddy).

## Licence

[MIT](LICENSE)
