# Audit sécurité indépendant — Tapitask (serveur FastAPI + client Flutter)

- **Date** : 2026-11-24
- **HEAD vérifié** : `f3daae7` (fix(ui): badge d'échéance… ), worktree clean, `.env` non tracké (seul `.env.example` est dans git — vérifié via `git ls-files`)
- **Mode** : lecture de code uniquement — aucune exécution du serveur, aucun scan réseau sortant, aucun test actif

## Méthode (5 lignes)

1. Lecture complète du serveur (`server/app/**`, `mcp_server.py`, `mcp_setup.py`, `Dockerfile`, `requirements.txt`), du déploiement (`docker-compose.yml`, `Caddyfile`, `.env.example`, `.github/workflows/`) et du client Flutter (`app/lib/**`), à HEAD `f3daae7`.
2. Recoupement des commits de sécurité précédents (`977cf9a`, `ca7a372`, `7468e5b`, `feceb73`) et des specs `2026-11-16-audit-fixes-a/b.md`, `2026-11-17-audit-fixes-d.md`, `2026-11-17-server-security-j.md` : chaque fix revendiqué a été vérifié empiriquement dans le code présent, pas dans l'historique.
3. Traçage des frontières de confiance : JWT / clés API / rôles, tenancy par liste (REST, sync, MCP, webhooks), SSRF, WebSocket, sessions et refresh, stockage côté client.
4. Lecture de la suite de tests `server/tests/` (157 tests, verte selon le contexte fourni — non relancée) pour identifier la couverture sécurité et ses trous.
5. Vérifications ponctuelles hors-ligne, sans réseau : refus CRLF des en-têtes email (stdlib Python 3.12, exécuté localement) et sémantique de vérification TLS d'`httpx` avec IP pinnée (lecture du code de `httpx`/`httpcore` dans le venv).

---

## 1. Recoupement avec les fixes précédents (vérification empirique)

| Fix (commit) | Présent dans le code ? |
|---|---|
| Register uniforme (201/202 + tokens inertes si SMTP off) — `977cf9a` / spec J1 | ✅ `routers/auth.py` L108-149 |
| Gate `read_only` global sur toute mutation (excl. `/mcp/` gardé per-tool) — J2 | ✅ `deps.py` L115-121 ; refus per-tool dans `mcp_http._call_tool` (`add_items`, `check_item`) |
| `list_scope` filtré dans `my_lists`, delta sync, création de clés — J3 | ✅ `lists.py` L38-56, `sync.py` L194-206, `apikeys.py` L24-31 |
| Allowlist + bloc SSRF webhook (privés, loopback, metadata, CGNAT) + pin DNS — J4 / `7468e5b` | ✅ `events.py` L14-23, L26-86, L142-180, L217-228 (voir §7 obs-1) |
| `JWT_SECRET` ≥ 32 octets avec marqueur `TEST_ENV` orthogonal — `ca7a372` / lot A | ✅ `config.py` L49-59 |
| Bind API loopback par défaut dans compose — lot A | ✅ `docker-compose.yml` L45 (`${API_BIND:-127.0.0.1}`) |
| Secret webhook lisible par le propriétaire/admin uniquement — lot A | ✅ `lists.py` L487-502 (`can_read_secret`) |
| Refresh rejette un user désactivé — lot A | ✅ `auth.py` L197-198 (test `test_refresh_rejects_disabled_user`) |
| Clamp horloge client côté futur (LWW + curseur) — `7468e5b` / lot B | ✅ `sync.py` L24-33 (`SYNC_CLOCK_TOLERANCE`) ; **résidu côté passé → trouvaille T4** |
| CGNAT bloqué — lot B | ✅ `events.py` L13-23 |
| WS : re-vérification `is_active` à chaque ping, close 4401 — lot B | ✅ `ws.py` L37-57 (tests `test_ws_*`) |
| Advisory lock tenu pendant toute l'init — lot B | ✅ `main.py` L184-191 (unlock + commit dans le `finally`, sans commit intermédiaire) |
| Changement d'email : `pending_email` + step-up 2FA + mot de passe — `feceb73` | ✅ `auth.py` L270-302, L235-247 ; **résidu : pas de rate limit → trouvaille T3** |

Aucune de ces vulnérabilités déjà corrigées n'est re-signalée.

## 2. Frontières vérifiées et tenues (aucune trouvaille)

- **Auth** : register uniforme (impossibilité d'enumérer un email, tokens inertes sans SMTP) ; lockout 10 échecs / 15 min + rate limit login 20/min et register 5/min, clés de bucket résistantes à la rotation de `X-Forwarded-For` sauf proxy de confiance (`deps.client_key`) ; argon2id ; TOTP `valid_window=1` ; refresh rotation avec révocation ; désactivation admin bloquant JWT (`get_principal`), refresh, API keys et WS.
- **Tenancy** : `accessible_list` appliqué sur tous les endpoints REST (lecture, écriture, webhooks, membres, summary, purge) ; rôles viewer/editor/owner respectés ; sync : re-parenting gardé sur la liste **d'origine** (`sync.py` L274-276, L312-313), `list.delete` owner-only, `list.create` sur id existant owner-only, viewer refusé sur toute écriture sync, savepoint par événement, 500 infra ≠ rejet silencieux.
- **Clés API** : hachage SHA-256, révocation, scope non élargissable (`apikeys.py` L24-31), scope validé contre l'accès réel au moment de la création, re-vérifié à chaque requête.
- **SQL** : aucune requête brute avec interpolation de données utilisateur ; les f-strings ne concernent que les DDL de migration à noms de tables/colonnes statiques (`main.py` L149-158).
- **WebSocket** : token envoyé dans le premier message (jamais en query string), aucun code exécuté à partir des messages entrants, hub borné (queue 100), re-vérification d'état du compte à chaque ping.
- **MCP** : sessions par connexion avec `uuid4` non devinable, isolation par `user_id` (`_resolve_session`), écritures per-tool gardées (rôle editor + refus read-only), erreurs `isError` sans fuite.
- **CORS** : origins par variable, `allow_credentials=False` ; en-têtes de durcissement dans le Caddyfile (HSTS, nosniff, X-Frame-Options DENY).
- **Injections email** : les en-têtes sont assignés via `email.message.EmailMessage`, qui **lève une `ValueError` sur tout CRLF** (vérifié localement, Python 3.12) → pas d'injection d'en-tête possible via un titre de liste ; un titre avec CRLF ne fait qu'échouer l'envoi de ce mail. Le champ `To` est validé `EmailStr`.

## 3. Inventaire des endpoints sortants (exfiltration)

**Serveur** — sorties identifiées dans le code :
- `DATABASE_URL`, `REDIS_URL` (optionnel), `SMTP_HOST` (optionnel) : destinations **fixées par l'opérateur** dans la configuration, pas pilotables par un utilisateur. Le SMTP emporte des destinataires partiellement choisis par l'utilisateur (invites, partages) mais vers le relais opérateur : conforme à la politique de configuration, pas un endpoint exfiltration.
- Webhooks : l'unique sortie **pilotée par l'utilisateur** ; opt-in explicite, guard SSRF complet (privés/loopback/link-local/metadata/CGNAT/réservés/multicast, allowlist `WEBHOOK_ALLOWED_HOSTS`, pin DNS anti-rebinding, `follow_redirects=False`, timeout 5 s). Exclu de l'exigence par le contexte, conforme.
- **Verdict serveur : aucun endpoint sortant autre que les webhooks et la configuration opérateur.** ✅

**Client Flutter** — sorties identifiées :
- `{baseUrl}/...` (API de l'app, chemins relatifs sur le serveur configuré) + `ws/wss://{baseUrl}/ws` : autorisés.
- `GET https://api.github.com/repos/BENETNATH/tapitask/releases/latest` (`update_service.dart` L32-33) : autorisé.
- **Écarts documentés, initialisés par l'utilisateur** (non comptés comme exfiltration, signalés pour arbitrage) :
  - téléchargement de l'asset de self-update (Windows §B.5 / APK §B.6) : URL `browser_download_url` **issue de la réponse de l'endpoint GitHub autorisé**, lancée uniquement sur clic « Mettre à jour » (`settings_screen.dart` L210-212) ;
  - ouverture dans le navigateur externe de `https://github.com/BENETNATH/tapitask/releases/latest` (web uniquement, `update_dialog.dart` L44, sur clic).
- Aucune autre sortie dans `app/lib` (notifications, widgets, tray, flyout : locaux).

## 4. Trouvailles

### T1 — Le tool MCP `list_lists` contourne le `list_scope` des clés API — **moyen**
- `server/app/mcp_http.py` L236-246 :
  ```python
  owned = await session.execute(
      select(Checklist).where(
          Checklist.owner_id == principal.user_id, Checklist.deleted.is_(False)
      )
  )
  ```
- **Description** : un principal portant une clé API scopée (`list_scope=X`) voit, via `list_lists`, **toutes** les listes du compte (ids, titres, rôles) au lieu de sa seule liste scopée. Le scope est appliqué partout ailleurs (`deps.accessible_list`, `my_lists`, delta sync, création de clés, `get_list`/`get_summary` MCP qui passent par `accessible_list`) ; seul ce tool s'en dispense. Une clé déléguée (ex. donnée à un agent) peut donc énumérer l'arborescence de listes du compte — le contrôle explicite `list_scope` est défait sur cette surface. Les ids obtenus restent inutiles en contenu (`get_list` reste scopé), d'où « moyen » et non « élevé ».
- **Couverture tests** : `test_mcp_cross_tenant_isolation` vérifie le scope sur `get_list` seulement, jamais sur `list_lists`.
- **Fix minimal** : dans `_call_tool`, brancher la même règle que `my_lists` (`lists.py` L38-56) — si `principal.list_scope` n'est pas None, ne renvoyer que cette liste (et uniquement si le principal y a accès).
- **Statut** : ouvert. (Le périmètre « list_scope » de `977cf9a`/lot D a couvert REST+sync+my_lists, pas ce tool MCP.)

### T2 — Rotation du refresh token : rejeu concurrent (double émission) — **faible**
- `server/app/routers/auth.py` L189-200 :
  ```python
  stored = result.scalar_one_or_none()
  if stored is None or stored.revoked or is_expired(stored.expires_at):
      ...
  stored.revoked = True
  ```
- **Description** : la révocation est un SELECT puis UPDATE sans verrou ni atomicité. Deux appels `/auth/refresh` **concurrents** avec le même token vident tous les deux `revoked=False` (read committed), puis chacun insère un nouveau `RefreshToken` et émet une paire complète : un attaquant détenteur d'un refresh volé peut gagner la course au moment précis du refresh légitime et obtenir un jeton de session qui survit à la rotation. Nécessite un timing concurrent précis ; impact borné (le refresh volé reste révocable par la prochaine rotation).
- **Fix minimal** : invalidation atomique — `UPDATE refresh_tokens SET revoked=true WHERE token_hash=:h AND revoked=false` et n'émettre que si `rowcount == 1` (supprime le SELECT préalable).
- **Statut** : ouvert.

### T3 — `/auth/change-email` : pas de rate limit, oracle TOTP avant le mot de passe — **faible**
- `server/app/routers/auth.py` L270-286 (l'endpoint introduit par `feceb73`) :
  ```python
  if user.totp_secret and not (data.totp_code and verify_totp(...)):
      raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Code 2FA requis ou invalide")
  if not verify_password(user.password_hash, data.password):
      ...
  ```
- **Description** : contrairement à `/login`, `/register`, `/resend-verification`, aucun limiteur ne protège cet endpoint. L'ordre des checks (TOTP d'abord, sans coût argon2 tant que le code est faux) offre à un détenteur de **session volée** (access + refresh) une brute-force illimitée du code TOTP en ligne — le facteur 2FA du step-up change d'email est ainsi rogné, même si le mot de passe reste exigé à l'étape suivante (mitigation). Les messages d'erreur distinguent aussi « 2FA requis/invalide » de « Invalid credentials » (fuite d'information : l'existence de la 2FA).
- **Fix minimal** : une ligne — `await _login_limiter.check(f"change-email:{client_key(request)}")` en tête du handler (ou limiteur dédié plus strict).
- **Statut** : ouvert (fonction postérieure au dernier pentest).

### T4 — Sync : horodatage passé non borné → nouvel item invisible pour les autres clients (curseur delta) — **faible**
- `server/app/routers/sync.py` L261-266, L277-289 :
  ```python
  stamp = _clamp_client_dt(event.updated_at)  # borne HAUTE seulement (now + 5 s)
  ...
  if item is None:
      item = Item(id=event.id, list_id=event.list_id, created_at=stamp)
  ```
- **Description** : le clamp de `7468e5b` borne le futur uniquement ; un `item.upsert` (ou `list.create`) portant `updated_at` dans le passé (ex. 1970, horloge cassée ou événement empoisonné) crée l'objet avec ce horodatage. Les items **existants** sont protégés (LWW : `item.updated_at >= stamp → return`), mais un **nouvel** objet scellé dans le passé ne satisfait jamais le filtre du delta `updated_at > since` des autres membres (`sync.py` L92-96) : il existe côté serveur et en lecture REST, mais ne sera jamais propagé aux autres clients → divergence silencieuse de l'état partagé. Précondition : rôle editor sur la liste (contrôle d'accès intact).
- **Fix minimal** : borne basse symétrique — refuser (rejet dans `rejected`) ou clamp les stamps antérieurs à `now - SYNC_CLOCK_TOLERANCE`, dans `_clamp_client_dt`.
- **Statut** : ouvert (résidu du fix `7468e5b`, qui ne clampe que le futur ; le clamp REST du lot D est lui aussi borné haut seulement — `lists.py` L205-209, mais n'abaisse jamais `updated_at`).

### T5 — Webhooks : pas de plafond par liste + `fire_webhooks` en gather illimité — **faible**
- `server/app/routers/lists.py` L468-484 (aucun contrôle de nombre à la création) ; `server/app/events.py` L183-239 :
  ```python
  await asyncio.gather(*(_fire(h) for h in hooks))  # 1 AsyncClient par hook, timeout 5 s
  ```
- **Description** : un editor peut créer un nombre illimité de webhooks sur une liste ; chaque modification d'item déclenche autant de POST concurrents (un client httpx par hook). Avec N hooks, une seule action produit N connexions sortantes : amplification DoS (ressource serveur, event loop mono-worker, et inondation des cibles). Le guard SSRF n'est pas concerné — c'est le volume.
- **Fix minimal** : plafonner le nombre de hooks par liste à la création (ex. 20 → 400 « trop de webhooks ») ; rien d'autre à toucher.
- **Statut** : ouvert.

### T6 — Aucun rate limit par principal sur les endpoints authentifiés — **faible**
- `server/app/deps.py` L30-66 : le `RateLimiter` n'est instancié que pour `/auth/{login,register,resend-verification}` (`auth.py` L75-76).
- **Description** : sur un serveur partagé (1 worker uvicorn), un principal authentifié — ou une clé API volée, y compris read-only — peut inonder `/sync` (jusqu'à 1000 events par appel), `/lists/{id}/items/bulk`, `/mcp/messages`, et déclencher l'amplification T5, sans aucune limite par compte. L'impact est availability envers les autres utilisateurs du serveur ; la surface n'est pas anonyme, d'où « faible ».
- **Fix minimal** : limiter par principal (préfixe de clé `rl:{principal}`) sur les routes coûteuses (`/sync`, bulk, MCP), en réutilisant le `RateLimiter` existant (Redis pour les deployments multi-workers).
- **Statut** : ouvert (jamais signalé dans les specs précédentes).

### T7 — Client : access + refresh tokens stockés en clair dans SharedPreferences — **moyen**
- `app/lib/data/api_client.dart` L20-34 :
  ```dart
  client.accessToken = prefs.getString("access_token");
  client.refreshTokenValue = prefs.getString("refresh_token");
  ...
  await prefs.setString("refresh_token", refreshTokenValue ?? "");
  ```
- **Description** : le refresh token, valable 30 jours (`REFRESH_TOKEN_TTL` par défaut), repose dans un store non chiffré (`shared_preferences` : XML/plist ; aucun `flutter_secure_storage` dans `pubspec.yaml`). Sur Android rooted/backup, iOS jailbreak, ou sur le **desktop Windows** cible de l'app (fichier lisible par tout processus du même utilisateur), un jeton à vie longue est récupérable → prise de compte complète sans le mot de passe. La frontière « store de crédentiaux de l'app vs. autres logiciels de la machine » est réelle ; l'impact est total mais exige un accès à l'appareil, d'où « moyen » et non « élevé ».
- **Fix minimal** : migrer les deux tokens (et le `server_url`) vers `flutter_secure_storage` (Keychain/Keystore ; sur Windows, DPAPI) — remplacement localisé dans `ApiClient.load/persist`.
- **Statut** : ouvert.

### T8 — Client : aucune exigence TLS sur l'URL du serveur configurée — **faible**
- `app/lib/ui/login_screen.dart` L97 (`api.baseUrl = _server.text.trim()...`, pas de contrôle de schéma) ; `app/lib/data/sync_service.dart` L276 (`api.baseUrl.replaceFirst("http", "ws")`).
- **Description** : `http://` est accepté sans avertissement : tokens, données et WebSocket (`ws://`) transitaient alors en clair sur le réseau ; l'utilisateur peut se tromper sans le savoir (le hint suggère `https://` mais rien ne l'impose).
- **Fix minimal** : à la saisie (login + settings), refuser ou avertir explicitement tout schéma non `https` hors `localhost`.
- **Statut** : ouvert.

### T9 — CI : `npx -y modern-web-guidance@latest` exécute un paquet non figé sur le runner — **faible**
- `.github/workflows/harness.yml` L62 :
  ```yaml
  npx -y modern-web-guidance@latest legacy-scan . --json > mwg-report.json || true
  ```
- **Description** : le tag `latest` installe et **exécute** le code du paquet au moment du push : une release compromise exécuterait du code arbitraire sur le runner GitHub. Atténué par le scope (`contents: read`, job advisory, uniquement `push` sur main, rapport lu sans exécution), d'où « faible ».
- **Fix minimal** : figer la version (`npx -y modern-web-guidance@<version>`), ou retirer le job de la CI (le rendre script local).
- **Statut** : ouvert.

### T10 — Dockerfile : conteneur API exécuté en root — **faible**
- `server/Dockerfile` (pas de directive `USER`) ; `CMD ["uvicorn", ...]`.
- **Description** : un éventuel compromis de l'API se propagerait en root du conteneur (écriture dans le filesystem, lecture de tout ce que le conteneur expose). L'image est fine (python:3.15-slim, un worker) ; l'exposition est limitée (bind loopback par défaut, réseau compose interne), d'où « faible ».
- **Fix minimal** : ajouter `USER` non-root avant le `CMD` (l'uvicorn ne nécessite aucun privilege ; le volume de données appartient au conteneur db, pas à celui-ci).
- **Statut** : ouvert.

### T11 — Compose : le profil `web` expose 0.0.0.0 par défaut, contrairement à l'API — **faible**
- `docker-compose.yml` L55 :
  ```yaml
  - "${WEB_PORT:-8080}:80"
  ```
- **Description** : l'API écoute `127.0.0.1` par défaut (fix `ca7a372`), mais le service `web` (nginx statique, profil optionnel) publie sur toutes les interfaces dès `--profile web`. Exposition involontaire du frontend sur un réseau non fiable ; les données restent derrière l'API loopback, d'où « faible ».
- **Fix minimal** : `"${WEB_BIND:-127.0.0.1}:${WEB_PORT:-8080}:80"`, symétrique à l'API.
- **Statut** : ouvert.

## 5. Observations (non comptées dans le total)

- **obs-1 — HTTPS + pin d'IP des webhooks (UNVÉRIFIÉ en livraison réelle)** : la livraison réécrit l'URL avec l'IP pinnée (`events.py` L217-228) ; `httpx` vérifie alors le certificat contre **l'IP** (pas de SNI) — un certificat sans SAN IP (cas général des certificats publics) échoue la vérification, donc les webhooks `https://` vers un hostname échoueraient en silence (log « webhook failed »). C'est un échec **vers le fermé** (pas de contournement de sécurité), mais le fix de pinning de `7468e5b` pourrait ainsi rendre inopérants les webhooks HTTPS en production. Non exécuté (pas de test de livraison live autorisé) : **UNVÉRIFIÉ** — à confirmer par un test de livraison sur un hôte public testé, ou en documentant que seuls les webhooks `http`/IP-littéral/allowlist sont garantis.
- **obs-2 — Dépendances** : versions figées et récentes (`fastapi==0.162.5`, `pyjwt==2.15.1`, `sqlalchemy==2.1.8`, `httpx==0.28.1`, `uvicorn==0.54.0`, `argon2-cffi==25.1.0`, …). Aucune CVE n'a pu être vérifiée (pas de scan réseau ni de `pip audit` hors-ligne disponible) : **UNVÉRIFIÉ** — relancer `pip audit`/`pip-audit` en réseau à l'occasion d'une mise à jour.
- **obs-3 — TOTP : `totp_setup` sans step-up** — une session compromise peut activer la 2FA et verrouiller le propriétaire (facteur self-impact, pas cross-boundary) ; non compté comme trouvaille.
- **obs-4 — WS entrant** : les messages après le premier ne sont jamais lus (design push-only) ; aucun code exécuté depuis l'entrée ; la mémoire est bornée par le backpressure TCP. Aucune surface d'inondation exploitable identifiée.
- **obs-5 — Lockout login par IP, pas par compte** : une brute-force distribuée sur de nombreuses IPs contourne le lockout de 10 essais ; le rate limit par IP (20/min) + le coût argon2 restent. Volontairement non compté (mesure de trade-off documentée, pas une violation de frontière exploitable seule) — à considérer si le compte admin est exposé.

## 6. Couverture tests (analyse, sans relance)

- **Couvert** : register uniforme (SMTP on/off), lockout + rate limiter, TOTP, change-email (chemin, 2FA requise, erreurs), refresh user désactivé, tenancy REST complète (rôles, 404 vs 403), sync (LWW, clamp futur, savepoint, infra-500, récurrence idempotente + race, list_scope, scoped key), webhooks (création interne refusée, CGNAT, allowlist, pin rebinding, HMAC, redirect non suivi, refus http remote), WS (auth, disable 4401, ping), MCP (isolation cross-tenant user-level, erreurs, notifications, undeliverable fast-fail), clés API (scope, read-only global, scoped non élargissable, revocation), admin (bootstrap, disable, self-guard), null bytes, migrations, compose (bind loopback), mcp_setup (rotation, revocation, 0600).
- **Trous** (chaque trou correspond à une trouvaille ci-dessus) : `list_lists` MCP avec clé scopée (T1) ; rejeu concurrent du refresh (T2) ; absence de limite sur change-email (T3) ; stamp passé dans sync (T4) ; plafond de webhooks (T5) ; aucun test rate-limit par principal (T6). Côté client : aucun test sur le stockage des tokens (T7) ni sur la validation de schéma de l'URL (T8).

## 7. Résumé par sévérité

| Sévérité | Nombre | Trouvailles |
|---|---|---|
| critique | 0 | — |
| élevé | 0 | — |
| moyen | 2 | T1 (MCP `list_lists` ignore `list_scope`), T7 (tokens en clair dans SharedPreferences) |
| faible | 9 | T2 (rejeu refresh concurrent), T3 (change-email sans rate limit), T4 (sync backdating), T5 (webhooks illimités), T6 (pas de rate limit par principal), T8 (pas de TLS exigé côté client), T9 (CI `npx @latest`), T10 (conteneur root), T11 (profil web sur 0.0.0.0) |

## 8. Recommandations ordonnées (impact / effort)

1. **T1** — scoper `list_lists` MCP (quelques lignes, règle déjà existante dans `my_lists`) + test dédié. Ferme la seule brèche de tenancy restante.
2. **T2** — invalidation atomique du refresh (1 statement UPDATE conditionnel). Élimine le rejeu concurrent sans toucher au reste de la rotation.
3. **T3** — limiter `/auth/change-email` (1 ligne). Protège le step-up 2FA introduit par `feceb73`.
4. **T4** — borne basse dans `_clamp_client_dt` (1 ligne symétrique). Rétablit la cohérence du delta.
5. **T7** — tokens vers `flutter_secure_storage`. Effort modéré côté client ; le plus gros gain « machine compromise ».
6. **T5** — plafond de webhooks par liste (1 check à la création).
7. **T8** — rejet/avertissement `http://` à la configuration du serveur.
8. **T6** — rate limit par principal sur `/sync`, bulk et MCP (réutiliser `RateLimiter`).
9. **T9** — figer la version du paquet `modern-web-guidance` (ou sortir le job de la CI).
10. **T10 / T11** — durcissement de déploiement : `USER` non-root dans le Dockerfile ; bind loopback par défaut pour le profil `web`.

*Incertitudes assumées : obs-1 (livraison HTTPS webhooks) et obs-2 (CVE des dépendances) sont marquées UNVÉRIFIÉ — aucun fait n'est présenté comme établi au-delà du code lu.*
