# Tapitask — Déploiement Ubuntu (de A à Z)

**Tout est assisté** : les scripts posent les questions et font les étapes.

| Étape | Où | Script |
|---|---|---|
| Déployer le serveur | sur le serveur Ubuntu | `bash scripts/deploy_server.sh` |
| Builder exe + APK + web (Linux/WSL) | machine de dev | `bash scripts/setup_tapitask.sh` |
| Builder exe + APK (Windows) | machine Windows | `scripts\setup_tapitask.ps1` |

Le guide détaillé ci-dessous explique ce que font les scripts, pour le dépannage.

Il couvre : transfert du projet sur le serveur, mise en ligne de l'API (Docker + HTTPS), build des clients (Windows, Android, webapp), et le serveur MCP pour les agents.

## Déploiement par images (production, recommandé)

Aucune compilation, aucun transfert de projet : `docker-compose.prod.yml` récupère les images
buildées, smoke-testées et publiées par GitHub à chaque release —
`ghcr.io/benetnath/tapitask-server` et `ghcr.io/benetnath/tapitask-web`, étiquetées
`X.Y.Z` + `latest`. Les paquets sont **publics** : aucun login registre requis.
(Les pré-releases publiées déplacent aussi l'étiquette `latest`.)

### Premier déploiement

Sur le serveur, dans le dossier cible :

```bash
curl -O https://raw.githubusercontent.com/BENETNATH/tapitask/main/docker-compose.prod.yml
curl -O https://raw.githubusercontent.com/BENETNATH/tapitask/main/.env.example
cp .env.example .env
nano .env    # au minimum : JWT_SECRET (openssl rand -hex 32), DB_PASSWORD ;
             # optionnel : TAPITASK_VERSION=0.6.2 (version épinglée ; vide = latest)
docker compose -f docker-compose.prod.yml --profile pg --profile web up -d
curl http://localhost:8000/version    # → {"version":"0.6.2"}
```

La webapp (profil `web`) est servie par sa propre image (fichiers embarqués) :
aucun transfert de `app/build/web` nécessaire. Reverse proxy externe : voir plus bas.

### Mise à jour

Renseigner `TAPITASK_VERSION` dans `.env` (version épinglée) ou laisser vide (`latest`), puis :

```bash
docker compose -f docker-compose.prod.yml --profile pg --profile web pull
docker compose -f docker-compose.prod.yml --profile pg --profile web up -d
```

### Migration depuis un stack buildé (données existantes)

Lancer le nouveau stack **depuis le même dossier** que l'ancien (même nom de projet
compose → même volume `pgdata`, les données sont conservées), avec le **même
`DB_PASSWORD`** : un volume déjà initialisé n'est pas reconfiguré par le `.env`.

### Mises à jour des clients — `RELEASES_DIR` (optionnel)

`RELEASES_DIR` dans `.env` = dossier hôte où le serveur expose les **paquets de
l'application cliente** (`tapitask-vX.Y.Z-windows-x64.zip`, `tapitask-vX.Y.Z-android.apk`,
`X.Y.Z-notes.txt` optionnel, `<nom-du-paquet>-sha256.txt` optionnel — la somme de
contrôle que le serveur publie sur `/releases/latest` pour que les apps vérifient
l'intégrité du téléchargement), monté en lecture seule dans le conteneur api. Les apps
installées vérifient au démarrage : ton serveur si les paquets y sont, sinon **repli
automatique sur les releases GitHub**.

Laisser vide si tu ne veux rien gérer — les mises à jour passent par GitHub. Pour alimenter :

```bash
mkdir -p /srv/tapitask/releases
gh release download v0.6.2 --pattern "tapitask-v0.6.2-*" --dir /srv/tapitask/releases
# puis RELEASES_DIR=/srv/tapitask/releases dans .env et redémarrer l'api
```

## Ports & reverse proxy externe (par défaut)

Par défaut, **l'API est exposée sur `API_PORT` (8000), en écoute loopback** (`API_BIND=127.0.0.1`) pour ton propre reverse proxy (TLS chez toi) :

```nginx
# Exemple nginx : TLS géré par ton proxy
server {
    server_name tapitask.mondomaine.fr;
    location / { proxy_pass http://127.0.0.1:8000; proxy_set_header Host $host; }
    # webapp : proxy_pass http://127.0.0.1:8080;  (--profile web)
}
```

- `API_PORT` / `WEB_PORT` dans `.env` — tout est configurable
- TLS intégré si tu préfères : `bash scripts/compose-up.sh --profile caddy` (Caddy + Let's Encrypt)
- Webapp : `bash scripts/compose-up.sh --profile web` (nginx sert `app/build/web`)
- `CORS_ORIGINS` doit contenir l'origine HTTPS de ton proxy
- Instance publique exposée sur Internet : `DISABLE_REGISTRATION=1` dans `.env` → `POST /auth/register` répond 403 « L'inscription est désactivée sur cette instance. ». Avec `SMTP_ENABLED=0` (défaut), l'inscription délivre directement un jeton (vérification d'email contournée) : sans ce flag, n'importe quel visiteur peut créer un compte.

## Options avancées (.env)

- `SMTP_ENABLED=1` + `SMTP_HOST/PORT/USER/PASSWORD/FROM` → vérification d'email obligatoire
- `REDIS_URL=redis://…` → rate limiting partagé (ajoute un service redis au compose si besoin)
- 2FA : dans l'app → appel `/auth/totp/setup` (QR) puis `/auth/totp/enable`

## Compte admin par défaut

Dans `.env` : `ADMIN_EMAIL` + `ADMIN_PASSWORD` → le compte est **créé automatiquement au démarrage** s'il n'existe pas (idempotent). Le script de déploiement demande ces valeurs et peut générer le mot de passe.

## 0. Prérequis serveur

- Ubuntu 22.04/24.04, accès root/sudo
- Un domaine pointant vers le serveur (ex. `tapitask.mondomaine.fr`) — requis pour le HTTPS automatique
- Ports 80/443 ouverts

## 1. Transférer le projet sur le serveur

Depuis ta machine :

```bash
rsync -av --exclude '.venv' --exclude '__pycache__' --exclude 'build' \
  tapitask/ utilisateur@ton-serveur:/opt/tapitask/
```

(ou `scp -r tapitask utilisateur@ton-serveur:/opt/tapitask`)

## 2. Serveur : Docker + l'API (mode build)

> Mode **production par images** (recommandé, zéro compilation) : voir la section
> « Déploiement par images » au début de ce document. Ci-dessous, le mode build
> depuis les sources (transfert du projet, compilation sur le serveur).

```bash
sudo apt update && sudo apt install -y docker.io docker-compose-v2
sudo systemctl enable --now docker
sudo usermod -aG docker $USER   # puis se déconnecter/revenir

cd /opt/tapitask
cp .env.example .env
openssl rand -hex 32   # → DB_PASSWORD
openssl rand -hex 32   # → JWT_SECRET
nano .env              # DOMAIN=tapitask.mondomaine.fr, les 2 secrets, CORS_ORIGINS=https://tapitask.mondomaine.fr

bash scripts/compose-up.sh --build --profile caddy   # lit DB_BACKEND (.env, défaut postgres)
curl https://tapitask.mondomaine.fr/health   # → {"status":"ok"}
```

Caddy obtient et renouvelle le certificat Let's Encrypt automatiquement. L'API est documentée sur `https://tapitask.mondomaine.fr/docs`.

**Mises à jour** : `git pull` (ou rsync) puis `bash scripts/compose-up.sh --build --profile caddy`.

### Backend SQLite (optionnel)

`DB_BACKEND=sqlite` dans `.env` (aucun `DB_PASSWORD` requis) : la base vit dans
un fichier `checklists.db` sur le volume nommé `data` (survit au rebuild).
Le serveur active WAL + `busy_timeout` (10 s) sur le SQLite fichier au connect.

```bash
nano .env              # DB_BACKEND=sqlite
bash scripts/compose-up.sh --build
docker compose -f docker-compose.sqlite.yml ps   # → api uniquement
```

**Migration PG → SQLite** (sur le serveur) :

1. Export JSON global depuis le compte concerné (app : Réglages → Exporter,
   ou `GET /export.json?scope=all` avec le token du compte) → fichier `export.json`.
2. Sur le serveur : `DB_BACKEND=sqlite` dans `.env`, puis
   `bash scripts/compose-up.sh --build`.
3. Import : app → Importer (fichier `export.json`), ou
   `curl -X POST -H "Authorization: Bearer <token>" --data-binary @export.json http://localhost:$API_PORT/import`.
   L'import crée toujours de **nouvelles** listes (jamais de merge) :
   vérifie puis supprime l'ancienne instance PG si besoin.

## 3. Tests du serveur (optionnel, sur le serveur ou en local)

```bash
cd /opt/tapitask/server
python3 -m venv .venv && .venv/bin/pip install -r requirements.txt
JWT_SECRET=test .venv/bin/python -m pytest -q   # 249 tests (3 skipped sans DSN Postgres)
```

## 4. Build des clients (sur ta machine de dev, pas le serveur)

> Inutile pour un usage simple : chaque GitHub Release fournit des binaires
> pré-buildés `tapitask-<tag>-windows-x64.zip` et `tapitask-<tag>-android.apk` signé,
> et l'app se propose elle-même ses mises à jour au démarrage (voir « Mises à jour des
> clients — `RELEASES_DIR` » plus haut). Le build depuis les sources reste possible
> pour qui veut personnaliser ou contribuer.

Prérequis : Flutter SDK ≥ 3.4 (`snap install flutter --classic` ou [flutter.dev](https://flutter.dev)). Pour Windows : Visual Studio Build Tools (C++). Pour Android : Android Studio.

```bash
cd tapitask
bash scripts/init_flutter.sh    # génère les plateformes, applique le nom Tapitask, le widget et les permissions
```

### Windows (tray + app)

```bash
cd app
flutter build windows --release
# Exécutable : app/build/windows/x64/runner/Release/tapitask.exe
# L'icône tray assets/tray_icon.ico (le « T ») est déjà déclarée.
```

Pour le démarrage automatique : `shell:startup` (Win+R) → raccourci vers `tapitask.exe`.

### Android (app + widget)

```bash
cd app
flutter build apk --release
# APK : app/build/app/outputs/flutter-apk/app-release.apk
# (pour le Play Store : flutter build appbundle)
```

Installer l'APK sur le téléphone, ajouter le widget « Tapitask » sur l'écran d'accueil. Icône de l'app : `assets/app_icon.png` (à passer via `flutter_launcher_icons` si tu veux la personnaliser).

### Webapp (frontend dans Docker)

Le frontend web est le même client Flutter compilé pour le navigateur.
Le service `web` est déjà défini dans le `docker-compose.yml` (profil `web`) :
nginx sert le dossier `app/build/web`.

**1. Builder le frontend** (machine de dev avec Flutter) :

```bash
cd app
flutter build web --release
# optionnel : --dart-define=SERVER_URL=https://… pour forcer l'URL du serveur
# (défaut web : l'origine de la page = le serveur)
# le résultat est dans app/build/web — transférez-le sur le serveur
# (rsync : rsync -a app/build/web/ serveur:~/tapitask/app/build/web/)
```

**2. Lancer le conteneur frontend** (sur le serveur) :

```bash
bash scripts/compose-up.sh --profile web
# La webapp est servie sur http://serveur:8080 (WEB_PORT dans .env)
```

**3. (Re)builder après chaque nouvelle version** : relancez `flutter build web --release`
et `bash scripts/compose-up.sh --profile web` (le volume nginx pointe directement
sur `app/build/web`, aucun rebuild d'image nécessaire).

**4. Option recommandée — même domaine que l'API** derrière votre reverse proxy :
pointez `/` sur `WEB_PORT` (ex. nginx : `location / { proxy_pass http://127.0.0.1:8080; }`)
et gardez `/api`, `/docs`, `/ws` sur `API_PORT`. Dans ce cas mettez
`CORS_ORIGINS=https://tapitask.mondomaine.fr` dans le `.env` et `bash scripts/compose-up.sh`.

(sur web, l'URL du serveur est pré-remplie avec l'origine de la page — le champ « URL du serveur » de l'écran de login reste éditable ; `CORS_ORIGINS` du `.env` doit inclure le domaine)

## 5. Premier compte + partage

1. Lancer l'app → écran « Compte & serveur » → URL `https://tapitask.mondomaine.fr` → créer un compte
2. Créer une liste, l'épingler (icône punaise) pour la voir dans le tray Windows
3. Partager : depuis l'app (bouton « Partager » sur une liste → code, email, rôles) ou l'API (`POST /lists/{id}/members`)

## 6. Serveur MCP (agents)

```bash
cd /opt/tapitask/server
# créer une clé API (lecture seule pour un agent) :
curl -X POST https://tapitask.mondomaine.fr/api-keys \
  -H "Authorization: Bearer <access_token>" \
  -H "Content-Type: application/json" \
  -d '{"name":"agent","read_only":false}'
# → conserver la clé chk_... affichée une seule fois

export CHECKLISTS_URL=https://tapitask.mondomaine.fr
export CHECKLISTS_API_KEY=chk_...
python3 mcp_server.py
```

## 7. Sauvegardes

```bash
# crontab -e  (quotidien 3h)
0 3 * * * docker exec tapitask-db-1 pg_dump -U checklists checklists | gzip > /var/backups/tapitask-$(date +\%F).sql.gz
```

Mode SQLite : le volume `data` contient `checklists.db` (+ WAL/SHM) — tar du volume :

```bash
0 3 * * * docker run --rm -v tapitask_data:/data:ro -v /var/backups:/backup alpine tar czf /backup/tapitask-$(date +\%F).db.tar.gz -C /data .
```

## 8. Checklist finale

- [ ] `.env` renseigné (DOMAIN, DB_PASSWORD, JWT_SECRET, CORS_ORIGINS)
- [ ] `docker compose --profile pg ps` : db + api « running/healthy » (et caddy si profil actif ; mode sqlite : api seul)
- [ ] `https://…/health` répond, `https://…/docs` s'affiche
- [ ] App Windows : login OK, liste créée, coche instantanée, tray « T » visible
- [ ] Android : APK installé, widget affiche la liste épinglée
- [ ] MCP : `list_lists` renvoie les listes
