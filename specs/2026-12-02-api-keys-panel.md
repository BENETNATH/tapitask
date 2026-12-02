# Spec 2026-12-02 — Panneau « Clés API » dans l'app

**Statut** : validée (user, 2026-12-02 — « parfait pour tout », maquette
approuvée y compris le badge scope = titre de la liste).
**Périmètre** : app Flutter (`app/`) uniquement. Le serveur a déjà tout
(`GET/POST /api-keys`, `DELETE /api-keys/{id}` — endpoints existants,
zéro code serveur).

**Contexte** : l'user crée des clés API `chk_…` pour brancher son agent
externes (spec 2026-12-02-assistant-ia-byok, §2). Aujourd'hui la création
passe par `curl` — l'user veut un panneau dans le client.

## Micro-décisions (réversables)

- **MD-1 — Emplacement.** Section « Clés API » dans `SettingsScreen`
  (design compact existant : `_header`/`_row`/`_divider`), ouvrant un
  écran dédié `ApiKeysScreen` (push Navigator, pattern `ShareScreen`).
  Pas d'écran admin : les clés sont celles de l'user connecté.
- **MD-2 — Liste des clés.** Une ligne par clé : nom, préfixe
  `key_prefix` (mono), badges plats « lecture seule » / « N listes »
  (le scope affiche le titre de la liste, pas l'uuid), date de création,
  action « Révoquer » (rouge) → dialog de confirmation (destructif) →
  `DELETE /api-keys/{id}` (204) → rechargement.
- **MD-3 — Création.** Button « Créer une clé » (AppBar) → dialog :
  nom (requis, 1–100), switch « Lecture seule », dropdown « Limitée à »
  (Aucune — toutes mes listes / une liste des SIENNES). `POST /api-keys`
  (201).
- **MD-4 — Affichage de la clé.** Réponse 201 : plein écran (push modal)
  avec la clé complète en mono + bouton **Copier** (clipboard,
  snackbar « Clé copiée »), bandeau rouge « Affichée une seule fois —
  conservez-la maintenant. » et bouton « Terminé » (pop, retour à la
  liste). Fermer sans copier = clé perdue (sémantique API, à
  documenter par le texte du bandeau).
- **MD-5 — L10n.** Toutes les chaînes en FR/EN (`l10n`), pas de
  hardcode.

## Tests (Dart, TDD rouge avant implé)

- `ApiClient` : `listApiKeys()` / `createApiKey({name, read_only,
  list_scope})` / `revokeApiKey(id)` sur transport fake (201/204/erreurs
  401 → `onSessionExpired`).
- Liste : clés rendues avec badges ; liste vide → état vide
  (« Aucune clé »).
- Création : payload exact (read_only/list_scope optionnels) ; après
  201, l'écran d'affichage montre la clé complète + copier fonctionne
  (clipboard mocké).
- Révocation : sans confirmation rien n'est envoyé ; après confirmation
  DELETE envoyé + liste rechargée (clé absente).

## Hors périmètre

- Modification d'une clé existante (nom/flags) — l'API ne le permet
  pas (créer/révoquer seulement).
- Suivi d'usage des clés (`last_used_at` non exposé par le serveur).
- Écran de création de JWT de partage / admin.
