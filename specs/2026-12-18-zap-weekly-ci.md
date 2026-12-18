# Spec — Scan sécurité ZAP hebdomadaire (instance éphémère sur la CI GitHub)

Statut : validée user 2026-12-18 (flow complet : spec + run opencode ; cible « instance éphémère montée par le runner GitHub » choisie par l'user — le staging task.benetnath.fr est mort, 502, VM Oracle en arrêt).

## Objectif

Ajouter `.github/workflows/zap-weekly.yml` : chaque lundi, un runner GitHub démarre une instance éphémère de l'app (images GHCR publiques + DB jetable), y lance les scans OWASP ZAP (scan complet web + scan de la spec API si présente), téléverse les rapports en artefacts, puis détruit l'instance. Aucune dépendance à une instance qui tourne, pas de Cloudflare, scan actif sûr (instance jetable, aucune donnée réelle).

## Micro-décisions (réversibles par l'user)

- MD-1 : cible = images GHCR `latest` (TAPITASK_VERSION non renseignée ; images publiques, pull anonyme vérifié le 2026-12-06). Alternative : épingler une version.
- MD-2 : scan actif complet (`zap-full-scan.py`, spider Ajax par défaut) sur le web + scan de la spec API (`zap-api-scan.py -f openapi`) si `/openapi.json` répond. Pas de scan authentifié (forced-user = backlog).
- MD-3 : le job reste VERT sur des findings (les rapports sont le signal hebdo, lus à la main) ; seule une erreur d'infra le rouge. Sémantique vérifiée des codes de sortie de `zap-full-scan.py` (zaproxy.org/docs/docker/full-scan) : 0 = succès, 1 = au moins un FAIL, 2 = WARN sans FAIL, 3 = toute autre erreur → rc ≤ 2 = scan achevé (vert), rc = 3 = rouge.
- MD-4 : cron lundi 06h00 UTC + `workflow_dispatch` ; `timeout-minutes: 45` ; image ZAP `ghcr.io/zaproxy/zaproxy:stable` (tag flottant).
- MD-5 : rapports (HTML/JSON/MD) dans un seul artefact, rétention 30 jours.

## Périmètre

UN seul fichier : `.github/workflows/zap-weekly.yml`. Aucun autre fichier modifié. Le run ne committe pas.

### Faits vérifiés — ne pas re-vérifier

- `docker-compose.prod.yml` : service `db` (postgres:19-alpine, profiles ["pg"], user/DB `checklists`, variable requise DB_PASSWORD marquée `:?`) ; service `api` (image `ghcr.io/benetnath/tapitask-server:${TAPITASK_VERSION:-latest}`, pas de profile, ports `${API_BIND:-127.0.0.1}:${API_PORT:-8000}:8000`, variable requise JWT_SECRET marquée `:?` — au moins 32 octets sinon RuntimeError au boot, DATABASE_URL construit depuis DB_PASSWORD) ; service `web` (image `ghcr.io/benetnath/tapitask-web:${TAPITASK_VERSION:-latest}`, profiles ["web"], ports `${WEB_BIND:-127.0.0.1}:${WEB_PORT:-8080}:80`) ; service `caddy` (profiles ["caddy"] — non utilisé).
- E2E complet de ce compose avec .env jetable validé localement le 2026-12-06 : db/api/web Healthy, route /version OK. Piège connu : `up -d --wait` peut rendre la main avant qu'uvicorn accepte les connexions → boucle curl de reprise obligatoire.
- FastAPI sert la spec OpenAPI à `/openapi.json` (server/app/main.py, description de l'app).
- Runner ubuntu-latest : docker disponible, ~7 Go RAM, ~14 Go disque — la stack (postgres + api + web) tient largement.
- `docker compose` de ce stack porte TOUJOURS `--profile pg --profile web` (sinon « service api depends on undefined service db »).

### Étapes du workflow (job unique, ubuntu-latest, permissions contents: read)

1. `actions/checkout`.
2. Générer un `.env` jetable dans le workspace du runner (jamais commité, jamais affiché dans les logs) : valeurs aléatoires pour DB_PASSWORD (openssl rand -hex 16) et JWT_SECRET (openssl rand -hex 32). Construites à runtime dans le workflow, aucune valeur en dur dans le repo.
3. `docker compose -f docker-compose.prod.yml --profile pg --profile web up -d --wait`.
4. Attente active : boucle curl (max ~2 min) sur `GET http://127.0.0.1:8000/version` → HTTP 200 avec JSON ; sonde `GET http://127.0.0.1:8000/openapi.json` → 200 = scan API possible.
5. Scans ZAP via `docker run --network host -v "$PWD/zap-reports:/zap/wrk:rw" ghcr.io/zaproxy/zaproxy:stable` (réseau host pour joindre les ports 127.0.0.1 du runner) :
   - web : `zap-full-scan.py -t http://127.0.0.1:8080 -r zap-web.html -J zap-web.json -w zap-web.md` ;
   - API (si spec présente) : `zap-api-scan.py -t http://127.0.0.1:8000/openapi.json -f openapi -r zap-api.html -J zap-api.json -w zap-api.md` ;
   - rapports écrits directement dans le dossier monté `$PWD/zap-reports` (upload-artifact le lit directement, pas de copie intermédiaire) ; `chmod 777 zap-reports` après `mkdir -p` est indispensable : le conteneur ZAP tourne en utilisateur non-root et ne peut pas écrire dans un dossier détenu par le runner (prouvé par le run 50297952210 : PermissionError /zap/wrk/zap-web.html → rc=3 → job rouge) ; runner éphémère, aucun secret dans ce dossier ;
   - codes de sortie selon MD-3 : rc ≤ 2 toléré (echo du code), rc = 3 → l'étape échoue.
6. `actions/upload-artifact` du dossier zap-reports, `if: always()`.
7. Teardown `docker compose -f docker-compose.prod.yml --profile pg --profile web down -v`, `if: always()`.

## Tests (vérifications disponibles AVANT push — le run ne lance AUCUNE stack, AUCUN build, AUCUN pull d'image localement)

1. YAML valide : `python3 -c "import yaml; yaml.safe_load(open('.github/workflows/zap-weekly.yml'))"` → OK.
2. Interpolation compose : `docker compose -f docker-compose.prod.yml --profile pg --profile web config` avec un fichier env JETABLE dans scratch (valeurs fictives pour DB_PASSWORD et JWT_SECRET — ne jamais créer ni modifier un .env dans le repo) → exit 0.
3. Chaque bloc `run:` du workflow : script extrait dans un fichier scratch, `bash -n` → OK.
4. `actionlint` si présent sur la machine (`command -v actionlint`) ; sinon noter son absence (pas de pull d'image pour l'installer).
5. Preuve finale (assistante, APRÈS push, hors périmètre du run) : run `workflow_dispatch` vert + artefacts présents.

## Hors périmètre

- Code applicatif, workflows existants, scan authentifié (forced-user), création d'issue sur findings, cache de build, lancement de stack locale.

## Consignes au run

- Ne pose AUCUNE question, ne t'arrête à aucune étape intermédiaire ; l'unique sortie autorisée est le rapport final complet.
- Écris EXACTEMENT un fichier : `.github/workflows/zap-weekly.yml`. Ne touche à rien d'autre.
- Lis la spec entière avant d'écrire ; la section « Faits vérifiés » ne se re-vérifie pas.
- Le workflow doit être robuste seul : boucles de reprise pour le démarrage des services, upload d'artefacts et teardown en `if: always()`.
- Pas de commit (mécaniquement bloqué) ; aucune commande sortante dans le workflow en dehors de son exécution future sur le runner.
- Rapport final : fichiers écrits (chemin + nombre de lignes), chaque vérification avec sa sortie réelle, écarts à la spec le cas échéant avec justification, puis le marqueur `JALON_ZAP_TAPITASK_OK` sur sa propre ligne.