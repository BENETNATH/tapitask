# Tapitask — auto-hébergement (bundle serveur)

Ce zip est le bundle serveur minimal (il remplace le clone du repo) :
serveur API + add-in Outlook servi par le serveur + fichiers de
déploiement docker.

## Contenu

- `server/app/`, `server/requirements.txt`, `server/Dockerfile`,
  `server/VERSION` — le serveur (image docker)
- `addins/outlook/` — l'add-in Outlook, servi par le serveur sur
  `/outlook/` (sans ses dossiers `test/` et `scripts/`)
- `docker-compose.yml` (mode postgres, défaut),
  `docker-compose.sqlite.yml` (mode sqlite)
- `.env.example` — modèle de configuration
- `scripts/compose-up.sh` — wrapper de lancement : choisit le compose
  selon `DB_BACKEND`
- `README-selfhost.md` — ce fichier

## Prérequis

- docker (plugin `docker compose`)
- openssl (pour générer le JWT secret)

## Installation

```
# 1. extraire le zip dans un dossier
cd tapitask-vX.Y.Z-server-selfhost

# 2. créer .env depuis le modèle
cp .env.example .env

# 3. générer un JWT_SECRET (32 octets en hex) et le coller dans .env
openssl rand -hex 32
#    → remplacer JWT_SECRET=change-me
#    (en mode postgres : aussi DB_PASSWORD=change-me)

# 4. lancer le serveur
scripts/compose-up.sh
#    lit DB_BACKEND dans .env : postgres (défaut) ou sqlite

# 5. smokes
curl -fsS http://localhost:8000/health
curl -fsS http://localhost:8000/outlook/ | head
#    (API_PORT=8000 par défaut ; derrière un reverse proxy : HTTPS sur
#    ton domaine)
```

## Installer l'add-in Outlook

Le mode par défaut est servi par le serveur (`/outlook/`, zéro CORS).
Pour l'installer dans Outlook (remplacement du domaine du manifest
placeholder + sideload), suivre le README de l'add-in :
`addins/outlook/README.md`.

Mode alternatif (add-in hébergé sur une autre origine HTTPS) :
`addins/outlook/config.js` (`API_BASE`) + origine statique à ajouter à
`CORS_ORIGINS` du serveur — documenté dans le même README, section
« Deux modes d'hébergement ».
