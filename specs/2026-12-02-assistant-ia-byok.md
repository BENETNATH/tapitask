# Spec 2026-12-02 — Agent IA : accès API/agent externe via MCP + clé API

**Statut** : §1 implémenté (2026-12-02, commit `57f909b`, CI vert).
**§2 revu le 2026-12-02 sur décision user** : pas d'assistant dans l'app —
l'user veut UN SEUL accès API : son propre agent (sur un de ses clients)
interagit avec le serveur via MCP avec une clé API. Aucun code serveur
nouveau n'est requis : l'auth MCP par clé API (`chk_`) existe déjà
(`get_principal`) et est couverte par les tests du §1.
**Périmètre** : serveur (`server/`) uniquement.

**Contexte** : le serveur expose l'endpoint MCP (`/mcp/sse` +
`/mcp/messages`, JSON-RPC 2024-11-05) avec le toolset complet du §1
(13 outils) et les sémantiques de permissions identiques au REST
(`accessible_list`, rôles, `list_scope`, `read_only`). `get_principal`
résout déjà un Bearer `chk_…` en clé API (hash, révocation,
`read_only`, `list_scope`) — c'est le chemin d'accès de l'agent externe.

## Micro-décisions (réversables)

- **MD-1 (reprise 2026-12-02) — Pas d'app, BYO agent.** L'inférence et
  l'agent vivent chez l'user (n'importe quel client : agent CLI, framework
  MCP, etc.). Le serveur n'expose que le MCP + les clés API : garde-fou
  « serveur zéro sortant » intact, zéro surface serveur pour l'inférence.
- **MD-2 — Les outils de l'agent = les outils MCP du serveur**, appelés
  avec la clé API (pas un JWT). Une seule logique d'autorisation
  (existante, testée) — zéro duplication.
- **MD-3 — Toolset MCP aux pleins droits** (fait, §1) : `list_lists`,
  `get_list`, `get_summary`, `add_items`, `check_item` + `create_list`,
  `patch_list`, `delete_list`, `add_item`, `update_item` (SANS `done`),
  `delete_item`, `clear_done`, `search_items`. Chaque outil respecte
  `principal.list_scope` / `principal.read_only` et produit les mêmes
  effets de bord que le REST (spawn récurrence, `record_change`,
  `notify_list`).
- **MD-4 (reprise) — Confirmation destructive côté agent.** Le serveur ne
  impose aucun gate : c'est l'agent de l'user qui gère la confirmation de
  `delete_list` / `delete_item` / `clear_done` (à son niveau de confiance).
  Recommandation : les exiger dans le système prompt de l'agent.
- **MD-5 (reprise) — Système prompt (FR, chez l'agent).** Recommandé :
  « Tu gères les listes et tâches de Tapitask. Réponds en français,
  concis. Préfère `add_items` (bulk) à N `add_item` (rate limit serveur).
  Demande confirmation avant toute action destructive. Un résultat d'outil
  `isError` signale un refus ou un échec : explique, ne réessaie pas à
  l'aveugle. »
- **MD-6 — Rate limit.** Les tool calls passent par le rate limit principal
  (défaut 300/min, 20/min selon scope, `rate_limit_principal` sur
  `/mcp/messages`). Un 429 arrive comme résultat d'outil `isError`.

## §1 Serveur — toolset MCP complet (FAIT)

Extension de `server/app/mcp_http.py` : les 8 nouveaux outils de MD-3,
chacun réutilisant la logique et les guards de son endpoint REST
équivalent. Fait et testé (13 tests dans `test_mcp_http_batch.py`,
clé API réelle créée via `POST /api-keys`).

## §2 Accès externe — agent via clé API + MCP (documentation, aucun code)

L'agent de l'user fait tout ce qu'il fait lui-même :

1. **Créer la clé** (une fois, depuis un client de l'user, avec un JWT
   de session — `POST /auth/login` puis) :
   ```
   curl -s -X POST https://<domain>/api-keys \
     -H "Authorization: Bearer <JWT>" \
     -H "Content-Type: application/json" \
     -d '{"name": "agent", "read_only": false}'
   ```
   La clé `chk_…` est renvoyée UNE SEULE FOIS (stockage obligatoire ;
   listing = préfixes seulement). Variantes : `"read_only": true`
   (agent en lecture), `"list_scope": "<uuid>"` (agent limité à UNE
   liste).
2. **Brancher l'agent** (client MCP, transport SSE) :
   - `GET  https://<domain>/mcp/sse` — ouvre le flux SSE, renvoie la
     sessionId ;
   - `POST https://<domain>/mcp/messages?sessionId=<id>` — JSON-RPC
     (`initialize`, `tools/list`, `tools/call`) ;
   - header `Authorization: Bearer *** sur les deux.
   Snippet de configuration (format générique, à adapter au client) :
   ```json
   {
     "mcpServers": {
       "tapitask": {
         "url": "https://<domain>/mcp/sse",
         "headers": { "Authorization": "Bearer ***" }
       }
     }
   }
   ```
3. **Sémantiques** : même permission semantics que le REST pour le
   propriétaire de la clé (`list_scope`/`read_only`) ; les listes
   partagées ne sont pas accessibles via une clé API (le principal est
   l'owner, sans rôles de partage — documenté comme tel).

## Tests

- **Serveur** (faits avec le §1, `test_mcp_http_batch.py`) : pour chaque
  outil — happy path ; refus sur rôles insuffisants ; clé `read_only`
  refusée sur TOUS les outils d'écriture ; clé `list_scope` ne
  voit/écrit que sa liste ; parité spawn récurrence ; `delete_item`
  inexistant → `isError` ; `clear_done` limité aux items faits ;
  `search_items` cas/scope/limit ; les 5 outils initiaux inchangés
  (régression). Les tests utilisent des clés API RÉELLES (helper
  `_api_key` → `POST /api-keys` → `Bearer chk_…`) — exactement le
  chemin de l'agent externe.
- **Aucun test app** : pas de code app dans cette spec.

## Hors périmètre

- Assistant chat DANS l'app (écarté par l'user, 2026-12-02) : écran
  chat, client LLM Dart, stockage de clé côté app, persistance du fil —
  tout retiré.
- Partages/invites/membres, import/export, admin, Google Tasks en outils
  d'agent (v1.1 candidats — un outil MCP de plus = une extension locale
  à `mcp_http.py`).
- Accès aux listes PARTAGÉES via clé API (principal owner uniquement).
- Suivi des coûts/tokens consommés (côté agent de l'user).
