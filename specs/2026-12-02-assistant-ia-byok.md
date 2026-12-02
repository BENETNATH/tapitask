# Spec 2026-12-02 — Assistant IA dans l'app : BYOK, agent aux pleins droits

**Statut** : brouillon — en attente de validation user.
**Périmètre** : serveur (`server/`) §1 + app Flutter (`app/`) §2.
**Contexte** : l'user veut un assistant IA dans Tapitask capable de faire
tout ce qu'il fait lui-même (gestion complète des listes/tâches), avec SA
clé API (BYOK). Le serveur expose déjà un endpoint MCP (`/mcp/sse` +
`/mcp/messages`, 5 outils, sémantiques de permissions identiques au REST —
`accessible_list`, rôles, `list_scope`, `read_only`) : c'est la base de
l'agent.

## Micro-décisions (réversables)

- **MD-1 — Inférence côté client (BYOK).** L'app appelle directement
  l'endpoint chat complet du fournisseur (format OpenAI-compatible :
  `POST {base_url}/chat/completions`, `stream: true`, `tools`) avec la clé
  de l'user. Le serveur n'appelle AUCUN fournisseur : garde-fou
  « serveur zéro sortant » intact, zéro surface serveur pour l'inférence,
  zéro coût par utilisateur. Fournisseurs supportés v1 : OpenAI,
  OpenRouter, Groq, Ollama local, Custom (URL de base libre) — un seul
  format HTTP, un seul client Dart.
- **MD-2 — Les outils de l'agent = les outils MCP du serveur.** L'app
  exécute les tool calls du modèle en parlant à SON PROPRE endpoint MCP
  (GET `/mcp/sse` + POST `/mcp/messages`, JSON-RPC 2024-11-05) avec le JWT
  utilisateur. Une seule logique d'autorisation (celle existante, déjà
  testée) — zéro duplication de permissions en Dart. Le client MCP côté
  Dart est petit : stream SSE (réponse `text/event-stream` via le package
  `http` streamé) + POST JSON-RPC, pas de dépendance MCP existante à
  ajouter.
- **MD-3 — Extension du toolset MCP aux pleins droits** (v1, 8 nouveaux
  outils ; les 5 existants — `list_lists`, `get_list`, `get_summary`,
  `add_items`, `check_item` — sont conservés inchangés) :
  - `create_list {title, color?, folder?}` — mêmes validations que
    POST `/lists` (`ChecklistIn`).
  - `patch_list {list_id, title?, color?, folder?}` — PATCH `/lists/{id}`.
  - `delete_list {list_id}` — DELETE `/lists/{id}` (destructif, MD-4).
  - `add_item {list_id, label, notes?, due_date?, recurrence?, parent_id?}`
    — `ItemIn` complet (l'outil `add_items` existant reste le chemin bulk,
    label par ligne).
  - `update_item {item_id, label?, notes?, due_date?, recurrence?,
    parent_id?, position?}` — mêmes sémantiques que PATCH
    `/lists/{list_id}/items/{item_id}` SANS le champ `done` (le changement
    de `done` passe par `check_item` existant, qui gère déjà le spawn
    récurrence + `completed_at`). L'implémentation REUTILISE la fonction
    interne du PATCH REST (extrait si nécessaire) — pas de copie de
    logique.
  - `delete_item {item_id}` — DELETE de l'item (destructif, MD-4).
  - `clear_done {list_id}` — DELETE `/lists/{id}/done-items`
    (destructif, MD-4).
  - `search_items {query, limit?}` — recherche insensible à la casse
    (ILIKE) sur `label` et `notes` des listes accessibles par le
    principal ; renvoie `[{list_id, list_title, item_id, label, done,
    due_date}]` (limit défaut 20, max 100).
  Chaque outil respecte les mêmes accès que son équivalent REST
  (`accessible_list`, `min_role`, `principal.list_scope`,
  `principal.read_only` refusé pour tout outil d'écriture) et produit les
  mêmes effets de bord (recurrence spawn, `record_change`, `notify_list`).
- **MD-4 — Confirmation des actions destructives.** `delete_list`,
  `delete_item`, `clear_done` : l'app n'exécute PAS le tool call avant une
  carte de confirmation dans le chat (action + cible : titre de la liste /
  label de l'item) avec boutons **Confirmer** / **Annuler**. Annuler → le
  résultat « action annulée par l'utilisateur » est renvoyé au modèle
  (qui en tient compte). Tout le reste s'exécute directement.
- **MD-5 — Écran chat.** Nouveau `ChatScreen` (route `/chat`), accessible
  depuis le menu ⋮ d'overflow du home (PAS une 7e action d'AppBar —
  l'AppBar est déjà saturé, géométrie verrouillée lot P). Un SEUL fil de
  conversation, persistant (table drift `ai_messages` : id, role, content,
  tool_name NULL, created_at) + menu « Effacer la conversation ». Sans
  clé configurée : message + bouton vers Réglages.
- **MD-6 — Réglages « Assistant IA ».** Nouvelle section : fournisseur
  (présets : OpenAI / OpenRouter / Groq / Ollama local / Custom) → base
  URL + modèle + clé API (champ masqué). Stockage : `FlutterSecureStorage`
  (même pattern que les tokens `ApiClient` — clé statique injectable en
  tests). Bouton « Tester la connexion » : appel trivial (listing des
  modèles ou complétion d'un token), résultat OK/erreur affiché. Perso
  non connecté (local-only) : l'assistant est désactivé (les outils
  passent par le serveur avec JWT).
- **MD-7 — Streaming + statut.** Affichage du texte au fil de l'eau
  (SSE `stream: true`). Pendant l'exécution d'un tool call : ligne de
  statut « Création d'un item dans « Courses »… » avec indicateur
  (icône Material + spin — PAS d'emoji dans les chaînes, convention app).
- **MD-8 — Système prompt (FR).** Présente Tapitask (listes, items avec
  échéance/notes/sous-tâches/récurrence) et les règles : répondre en
  français, concis ; préférer `add_items` (bulk) à N `add_item` (rate
  limit serveur 20 appels/min par user, MD-9) ; les actions destructives
  seront confirmées par l'app — les proposer, pas les supposer faites.
- **MD-9 — Rate limit.** Les tool calls de l'agent passent par les
  endpoints MCP rate-limités comme le REST (`PRINCIPAL_RATE_LIMIT_PER_MINUTE`
  défaut 300, `RATE_LIMIT_PER_MINUTE` 20 selon scope). Un 429 arrive comme
  résultat d'outil `isError` → le modèle l'explique ou réorganise ; pas de
  retry automatique côté app.

## §1 Serveur — toolset MCP complet

Extension de `server/app/mcp_http.py` : les 8 outils de MD-3, chacun
réutilisant la logique et les guards de son endpoint REST équivalent
(aucune copie de logique d'autorisation). `tools/list` renvoie le set
complet ; le wire (SSE + JSON-RPC) est inchangé — les clients MCP existants
(reste de l'agent externe) continuent de fonctionner, le set d'outils
s'élargit seulement.

## §2 App — assistant IA (BYOK)

- Client chat complet OpenAI-compatible (Dart, `http` streamé) :
  `chat/completions` avec `tools` (le JSON d'outils = `tools/list` du MCP,
  fetché à l'ouverture du chat) + `stream: true`.
- Client MCP Dart (SSE + JSON-RPC 2024-11-05) avec le JWT de la session,
  pour l'exécution des tool calls (MD-2).
- Boucle agent : message user → provider → (tool calls → exécution MCP →
  résultats) → réponse ; les messages et tool calls sont persistés en
  `ai_messages` (MD-5) et joués au rechargement.
- Gate de confirmation des outils destructifs (MD-4).
- Écran chat + section Réglages (MD-5/MD-6/MD-7).

## Tests

- **Serveur** (pytest, suite MCP existante : `test_mcp_http_batch.py`,
  `test_mcp_setup.py`) — pour chaque nouvel outil :
  - happy path (résultat conforme à l'équivalent REST) ;
  - refus `viewer` / rôle insuffisant sur les outils d'écriture (403 →
    résultat `isError`, pas d'effet de bord) ;
  - `read_only` (clé scopée) refusé sur tous les outils d'écriture ;
  - `list_scope` : une clé scopée ne voit/écrit QUE sa liste ;
  - `update_item` sur item récurrent non fait : transition done via
    `check_item` spawn la prochaine occurrence (mêmes sémantiques que le
    PATCH REST — test de parité) ;
  - `delete_item` inexistant → résultat `isError` « item not found »
    (pas une erreur JSON-RPC) ;
  - `clear_done` : ne supprime que les items faits de la liste ;
  - `search_items` : insensible à la casse, limité aux listes accessibles,
    `limit` borné ;
  - wire inchangé : les 5 outils existants passent encore (régression).
- **App** (Dart, TDD rouge avant implé) :
  - client MCP Dart : framing JSON-RPC `initialize` / `tools/list` /
    `tools/call` sur un flux SSE mocké ; notification sans `id` non
    répondue ;
  - routage tool call : (nom, args) → request MCP attendue (transport
    fake comptant les envois) ;
  - gate destructive : `delete_list` n'est PAS envoyé sans confirmation ;
    envoyé après « Confirmer » ; le modèle reçoit « annulé » après
    « Annuler » ;
  - boucle chat : streaming → bulle de texte ; tool call → ligne de statut
    ; résultat d'outil → génération de la suite (tous providers mockés,
    AUCUN appel réel dans les tests) ;
  - persistance : les messages survivent à un redémarrage (drift) ; bouton
    « Effacer » vide la table ;
  - réglages : clé écrite en secure storage (mock injecté), champ masqué ;
    « Tester la connexion » avec un client mocké (200 → OK, 401 → erreur
    affichée).
- Gates de fin de run : suite serveur complète + `flutter analyze` +
  `flutter test` + `flutter build apk --debug` + `flutter build web
  --release` (la feature est multiplateforme).

## Hors périmètre (noté, non tranché)

- Partages/invites/membres, import/export, clés API, admin, Google Tasks
  en outils d'agent (v1.1 candidats — ajouter un outil MCP = une
  extension locale à `mcp_http.py`).
- Plusieurs fils de conversation ; attachments dans le chat.
- Agent côté serveur / tâches background (l'inférence est strictement
  côté app, MD-1).
- Suivi des coûts/tokens consommés.
- Web : la clé vit en localStorage (comme les tokens, pattern C2.1
  documenté) ; Ollama local + build web exige `OLLAMA_ORIGINS` sur la
  machine d'Ollama — cas noté, pas traité.
