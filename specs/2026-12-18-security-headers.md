# Headers de sécurité : image web nginx + middleware API (2026-12-18)

## Contexte
Le scan ZAP hebdo (run 50302274961, vert, artefacts `zap-reports`) a trouvé sur tapitask :
- web (image nginx nue, `ghcr.io/benetnath/tapitask-web`, :8080) : CSP non définie
  (Medium ×4), anti-clickjacking manquant (Medium ×2), Server fuite version (Low systémique),
  `X-Content-Type-Options` absent (Low systémique), Permissions-Policy (Low ×5),
  COOP/COEP/CORP (Low).
- API (FastAPI :8000) : CORP manquant (Low ×3), nosniff absent (Low ×1).

La prod (Caddyfile) a déjà HSTS/nosniff/DENY/-Server ; les findings ciblent l'image web
auto-hébergeable et l'API nue. Correctifs ici, à la source.

## Périmètre
1. `.github/workflows/web-image.yml` — le Dockerfile généré (heredoc, `FROM nginx:alpine`)
   écrit aussi un `/etc/nginx/conf.d/default.conf` personnalisé : bloc server au comportement
   strictement identique au stock (root html, index.html, 50x) + headers de sécurité +
   `server_tokens off`. `conf.d/wasm.conf` (types application/wasm) inchangé.
2. Smoke test de `web-image.yml` étendu : vérifier les headers de sécurité sur
   `curl -sI http://127.0.0.1:8080/` (CSP, X-Frame-Options, X-Content-Type-Options, COOP,
   CORP présents ; `Server` sans version).
3. `server/app/main.py` — middleware de headers de sécurité sur toutes les réponses :
   `X-Content-Type-Options: nosniff` + `Cross-Origin-Resource-Policy: same-origin`.
   **TDD** : test d'abord (RED), puis implémentation (GREEN).

## Micro-décisions
- MD-1 CSP web : `default-src 'self'; script-src 'self' 'wasm-unsafe-eval';
  style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src 'self' data:;
  connect-src 'self'; frame-ancestors 'none'; base-uri 'self'; form-action 'self';
  worker-src 'self' blob:; object-src 'none'`.
  Faits : `app/build/web/index.html` n'a AUCUN script inline
  (`<script src="flutter_bootstrap.js" async>`) ; sqlite3.wasm ⇒ `'wasm-unsafe-eval'`
  requis sous CSP. `'unsafe-inline'` conservé pour style-src uniquement (Flutter peut
  injecter des styles ; risque faible, arbitrage documenté — pareil que diggy).
- MD-2 `connect-src 'self'` : l'origine de la page est l'origine API par défaut
  (`api_client.dart:25`, `--dart-define=SERVER_URL` au build) et la prod est mono-origine
  (Caddyfile : tout en `reverse_proxy api:8000`). Limite documentée : un utilisateur qui
  configure une URL serveur cross-origine à l'exécution (prefs `server_url`) sera bloqué
  par la CSP — accepté, on ne relâche pas la CSP pour ça.
- MD-3 Headers web = alignés sur diggy : nosniff, `X-Frame-Options "DENY"`,
  `Referrer-Policy "same-origin"`, `Permissions-Policy "camera=(), microphone=(),
  geolocation=()"`, COOP `same-origin`, CORP `same-origin`, `server_tokens off`.
  COEP volontairement absent (aucun ressource cross-origin à protéger côté image web).
- MD-4 API : middleware nosniff + CORP seulement — API JSON, pas de HTML : pas de CSP ni
  de frame headers (les findings ZAP API étaient CORP+nosniff). Style repo :
  `@app.middleware("http")` ou classe ASGI, selon ce que main.py autorise le plus lisiblement.

## Tests (avant push)
- RED→GREEN : `server/tests/test_security_headers.py` sur le pattern existant
  (conftest autouse `setup_db`, client des autres tests) : `GET /health` →
  les deux headers présents avec les valeurs attendues. Le test échoue AVANT le middleware.
- Suite complète tapitask verte (gates harness).
- Statique : `yaml.safe_load` du workflow ; `bash -n` sur les blocs run modifiés ;
  grep des headers dans le default.conf généré.
- Preuve réelle (après push) : `workflow_dispatch` web-image.yml → build + smoke avec
  assertions headers ; dispatch zap-weekly → les Medium CSP/clickjacking disparaissent.

## Hors périmètre
- COEP, chantier CSP à nonces, Caddyfile (déjà bon), findings Info/ZAP bruit
  (robots.txt « banner », « Suspicious Comments » = commentaires de build Flutter),
  re-scan (le weekly + dispatch font la preuve).

## Faits vérifiés — ne pas re-vérifier
- web-image.yml : Dockerfile généré en heredoc (`FROM nginx:alpine`, `COPY . /usr/share/nginx/html`,
  `wasm.conf` types) ; smoke = page 200 + MIME sqlite3.wasm ; dispatch = build+smoke sans
  publier de tag (push=false) ; build Flutter `app/` avec `--dart-define=APP_VERSION`.
- `app/build/web/index.html` : un seul script externe `flutter_bootstrap.js`, zéro inline.
- `api_client.dart:25` : origine de la page par défaut ; `SERVER_URL` dart-define au build ;
  prefs `server_url` persistées (`persist()`).
- Caddyfile racine : mono-origine, headers HSTS/nosniff/DENY/Referrer-Policy/-Server déjà posés.
- `server/app/main.py:60-74` : FastAPI + CORSMiddleware + GZipMiddleware ; `/health` existe
  (ligne 99, `include_in_schema=False`) ; tests dans `server/tests/` (conftest.py autouse setup_db).
- ZAP run 50302274961 : web rc=2 (0H/2M/7L), api rc=2 (0H/0M/2L), artefacts complets.