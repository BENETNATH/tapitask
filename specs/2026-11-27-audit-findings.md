# Audit 2026-11-27 — qualité + sécurité (post PR #9 Google Tasks)

**Statut** : rapport de constats, PAS commité (convention : rapports en
local, specs de fix commitées séparément si l'utilisateur valide).
**Méthode** : 4 sous-agents en lecture seule, contextes indépendants
(pas de multi-modèle — découpage par rôle + validation empirique, cf.
mémoire utilisateur). Baseline établie AVANT recherche de constats dans
les 2 lots qualité (pytest/ruff serveur : 248 passed/3 skipped/0 échec,
ruff clean ; flutter analyze/test app : No issues/150 passed après
régénération drift).

## Priorité 1 — à corriger maintenant (bugs réels, pas du style)

### SEC-F1 [Élevé] `/import` contourne le `list_scope` d'une clé API
`server/app/routers/import_export.py` (`import_data`) ne vérifie pas
`principal.list_scope`, contrairement à `create_list`
(`lists.py:221-224`, garde Strix vuln-0002 déjà en place ailleurs). Une
clé API confinée à une liste peut créer une liste ENTIÈRE hors de son
scope via `POST /import` (`{"lists":[{"title":"injecté", ...}]}`) —
contournement de confinement démontré par lecture de code, aucun test
ne couvre ce chemin. Fix : même garde que `create_list`, 3 lignes.

### QUAL-SRV-1 [Élevé, bug fonctionnel] MCP `check_item` ne pose jamais `completed_at`
`server/app/mcp_http.py:445-448` — cocher/décocher via l'outil MCP
laisse `completed_at = None` dans tous les cas, contrairement à REST
(`lists.py:372-380`) et sync (`sync.py`) qui posent/effacent la date.
**Validé empiriquement** (script contre sqlite mémoire) : tri/affichage/
export par date de complétion est faux pour tout item coché via MCP.
Fix : répliquer la logique de `patch_item`, ou extraire un helper
partagé `_apply_done_transition(item, done)` consommé par REST/sync/MCP.

## Priorité 2 — sécurité, à corriger avant la prochaine release large

### SEC-F2 [Moyen] Plafond d'import non cumulatif → DoS en une requête
`MAX_IMPORTED_ITEMS=5000` vérifié PAR LISTE, pas au total ; avec
`MAX_IMPORTED_LISTS=100`, une seule requête `/import` peut insérer
jusqu'à 500 000 lignes `Item` en une transaction. Serveur mono-worker
uvicorn (contrainte connue, hub WebSocket in-process) → bloque l'event
loop pour tous les users pendant le commit. Un compte fraîchement
inscrit (register public 5/min) suffit. Fix : compteur cumulatif sur
l'ensemble de la requête dans `_validate_json_lists`.

### SEC-F3 [Faible] Fuite de message d'exception brut via MCP `tools/call`
`mcp_http.py:231-232` — un type d'erreur non prévu (`AttributeError` via
un paramètre mal typé, ex. `list_id` objet au lieu de chaîne) renvoie
`str(e)` tel quel au client JSON-RPC. Pas de secret exposé mais fuite de
détail interne. Fix : logguer + message générique dans le `except
Exception` catch-all, garder les branches typées (`ValueError`,
`HTTPException`) telles quelles.

## Priorité 3 — qualité, dette notée (pas bloquant)

**Serveur (Python)** :
- Logique « listes accessibles » dupliquée 4× (lists/sync/import_export/mcp_http) — à factoriser dans `deps.py`.
- N+1 dans l'export global (`import_export.py`, une requête par liste au lieu d'un `IN`).
- Index `ChangeLog` composite (`list_id, server_time`) inutilisable pour `/admin/audit` non filtré par liste — à mesurer si l'endpoint grossit.
- Parsing CSV incohérent (`WEBHOOK_ALLOWED_HOSTS` vs helper partagé), paramètres morts (`field` non lu dans les validateurs d'import), shadowing de variable (`raw`/`raw` dans `_build_items`), schéma mort (`InviteAcceptIn`), `except Exception: pass` trop large dans les migrations idempotentes.
- Dépendances : écarts mineurs seulement (fastapi/sqlalchemy/pyotp/httpx/redis), rien d'alarmant.

**App (Dart/Flutter)** :
- Retry 401 dupliqué 6× dans `ApiClient` — extraire `_withRetry<T>`.
- `database.dart:getList` avale toute erreur DB en `try/catch` au lieu de `.getSingleOrNull()` (comme `getItem`) — 1 ligne.
- `list_screen.dart` : `build()` de 534 lignes, menu contextuel à extraire.
- `today_screen.dart`/`todo_all_screen.dart` : ~60 lignes dupliquées (même squelette stream/état vide/liste) — widget partagé à extraire.
- `applyWidgetToggles()` : un `setDone` en échec reste quand même effacé de `clearToggles` → coche widget perdue silencieusement sans retry.
- ~20 `catch (_) {}` muets sans log, incohérent avec le reste du code qui `debugPrint` dans des cas similaires.
- `AppState` : 904 lignes / 59 méthodes, god object fonctionnel mais dette structurelle.
- **Zéro test** sur `admin_screen.dart` (gestion users) et `share_screen.dart` (partage/rôles) — logique métier réelle non couverte, écart à la convention TDD du projet.
- `SyncService` : chunking à 500 events jamais exercé >500 dans les tests ; backoff reconnect testé seulement pour « pas de doublon », pas les délais.

## Google Tasks (PR #9) — rien à signaler

Architecture native Android (Google Identity Services, SHA-1 de
certificat, pas de client_secret embarqué), zéro persistance de token
(ni local, ni serveur — le backend ignore totalement Google Tasks),
scope minimal (`tasks` uniquement), pas de state/CSRF applicable (flux
natif IPC, pas de redirection web), pas de SSRF (URLs construites via
`Uri(pathSegments:...)`, jamais d'interpolation), pas de fuite de token
dans les logs, pas de croisement cross-user trouvé. Seul host sortant
introduit : `tasks.googleapis.com` (conforme au garde-fou projet).

## Recommandation de traitement

1. SEC-F1 + QUAL-SRV-1 : deux fixes ciblés (1-5 lignes chacun), à
   spécifier et passer par opencode comme les fixes du volet. **Fait**
   (commit `8e6f512`).
2. SEC-F2 + SEC-F3 : bundlés avec le point 1. **Fait** (même commit).
3. Priorité 3 : dette notée, à traiter à la demande (aucune urgence,
   rien d'exploitable ni de bug utilisateur-visible). **Traité par
   specs dédiées** (2026-11-27) : `server-cleanup.md` (9 points
   serveur), `app-cleanup.md` (retry 401, getList, applyWidgetToggles,
   catch(_) muets), `app-refactor.md` (dédup today/todo_all),
   `app-tests.md` (admin_screen/share_screen/SyncService),
   `list-screen-split.md` (extraction menu `build()`).

## Décision — `AppState` god-object : split automatisé NON tenté

Évalué et écarté après analyse technique (pas un refus de principe) :
Dart ne permet PAS de scinder le CORPS d'une seule classe à travers
plusieurs fichiers (`part`/`part of` ne scinde que des déclarations de
niveau fichier/bibliothèque, pas le corps d'une classe unique — pas de
« classe partielle » façon C#). Les deux voies réelles :
- **Extension methods** dans des fichiers séparés (même bibliothèque
  via `part`, accès aux privés préservé) : casse dès qu'une méthode
  appelle `notifyListeners()` (`@protected` dans `ChangeNotifier`) —
  l'analyzer lève `invalid_use_of_protected_member` sur un appel
  depuis une extension (pas une sous-classe), ce qui casse le gate «
  flutter analyze : No issues found! » ou oblige à truffer le code
  d'`// ignore:` (exactement le boilerplate que ponytail proscrit).
  Et la quasi-totalité des méthodes mutantes d'`AppState` se terminent
  par `notifyListeners()`.
- **Composition réelle** (extraire des contrôleurs dédiés —
  `GoogleTasksController`, `WidgetBridge`, `SettingsCache` — possédés
  par `AppState` qui délègue) : la seule voie propre, mais c'est une
  vraie refonte architecturale (changer la propriété des champs privés,
  retoucher tous les call-sites internes), pas un fix mécanique
  automatisable en toute sécurité sur un objet d'état central touché
  par la quasi-totalité des écrans de l'app.
Conclusion : dette réelle mais non urgente (aucun bug, aucune
exploitation) — à traiter un jour comme un chantier de refonte
délibéré avec revue humaine à chaque étape, pas comme un item de «
corrige tout » automatisé.
