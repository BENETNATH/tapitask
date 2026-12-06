# Spec : Clés d'API — portée respectée par la synchronisation, administration fermée, invalidation

Date : 2026-12-06 — Statut : validée

## Contexte

L'audit du 2026-12-05 a établi, par exécution sur la suite de test du serveur, trois défauts sur
les clés d'API :

1. Une clé limitée à une liste crée une liste par la synchronisation (`POST /sync`), alors que la
   route normale (`POST /lists`) la refuse.
2. Une clé d'API d'un compte administrateur ouvre les routes d'administration, même limitée à
   une liste : elle obtient la liste de tous les comptes avec leurs adresses.
3. Après une réinitialisation de mot de passe faite par un administrateur, les clés d'API du
   compte restent valables, alors que les jetons de session sont bien révoqués.

Ces trois corrections ne changent rien pour un usage normal des clés.

## Périmètre

Couvert : les trois défauts ci-dessus.

Non couvert : la durée de vie du jeton d'accès après déconnexion ; l'abandon des modifications
hors-ligne anciennes ; les autres constats de l'audit.

## Décisions prises par l'assistant

- MD-1 : une clé d'API ne peut jamais accéder aux routes d'administration, quel que soit le
  rôle du compte. L'administration passe par une session normale.
- MD-2 : une clé limitée à une liste ne peut pas créer de liste, par aucune voie.
- MD-3 : une réinitialisation de mot de passe par un administrateur révoque les clés d'API du
  compte. La personne recrée ses clés.

## §1 — La synchronisation respecte la portée de la clé (MD-2)

- Une clé limitée à une liste ne peut créer aucune liste, par aucune voie.
- Un événement `list.create` envoyé avec une clé limitée est refusé quand il désigne une liste
  qui n'existe pas encore : il figure dans la liste des événements refusés de la réponse, aucune
  liste n'est créée.
- Un événement `list.create` qui désigne la liste autorisée est une mise à jour de cette liste
  (titre, couleur, dossier) : il est accepté, comme `list.rename`.
- Un événement `list.create` qui désigne une autre liste est refusé.
- Les autres événements envoyés avec une clé limitée restent soumis à la règle existante : ils
  ne s'appliquent qu'à la liste autorisée.
- Le code de refus et le message sont les mêmes que ceux de la route `POST /lists`.

## §2 — Les routes d'administration refusent les clés d'API (MD-1)

- Les routes d'administration (`GET /admin/users`, `POST /admin/users`,
  `PATCH /admin/users/{id}`, `DELETE /admin/users/{id}` et `GET /admin/audit`) répondent 403
  quand la requête porte une clé d'API, même si le compte est administrateur.
- Elles continuent d'accepter un jeton de session d'un compte administrateur.
- Un jeton de session d'un compte non administrateur continue d'être refusé.

## §3 — Révocation des clés à la réinitialisation du mot de passe (MD-3)

- Quand un administrateur réinitialise le mot de passe d'un compte, toutes les clés d'API de ce
  compte sont marquées révoquées, en même temps que les jetons de session.
- Une clé révoquée est refusée comme une clé déjà révoquée l'est aujourd'hui.
- Les autres modifications faites par l'administrateur (activation, rôle) ne révoquent rien.

## Tests

TDD : test rouge avant l'implémentation pour chaque propriété.

- §1 : clé limitée à la liste A ; `POST /sync` avec un `list.create` → la liste n'est pas créée,
  l'événement est dans les refus ; un `item.upsert` sur la liste A avec la même clé → accepté.
- §2 : clé d'un compte administrateur sur les quatre routes d'administration → 403 ; jeton de
  session du même compte → 200 (ou 201 pour la création) ; jeton d'un compte non administrateur →
  403.
- §3 : clé créée, réinitialisation par un administrateur → la clé est refusée ; une
  désactivation puis réactivation du compte → la clé reste valable.
- Aucun test existant ne doit être modifié dans ses assertions.
- Suite complète à la fin du run.

## Environnement

- Depuis `server/` : `../.venv/bin/python -m pytest -q -p no:cacheprovider`
- **Toujours lancer les tests avec un environnement propre** :
  `env -u PYTHONPATH -u VIRTUAL_ENV -u REDIS_URL ../.venv/bin/python -m pytest …`
  (un `REDIS_URL` hérité d'un autre projet envoie les compteurs de limite de débit dans un autre
  Redis et provoque de faux « Too many requests »).
- Un seul pytest à la fois, au premier plan. Jamais de tests en arrière-plan.
- Baseline : **270 tests réussis**, 3 ignorés, 0 échec.
- Style : `../.venv/bin/ruff check .` et `../.venv/bin/ruff format --check .`.

## Gates de fin

1. Tests nouveaux verts ; suite complète : 270 + nouveaux, 0 échec.
2. Style propre.
3. Aucune tâche réseau sortante ; aucun secret en clair dans le code.

## Rapport

`specs/2026-12-06-api-keys-lot1-rapport.md` : tests ajoutés, écarts, tests existants modifiés.

## Hors périmètre (noté, non tranché)

- Jeton d'accès valable après déconnexion (durée de 15 minutes) : à arbitrer.
- Modification hors-ligne de plus de 5 secondes abandonnée sans prévenir : à arbitrer.
- Courriels sortants sans vérification du certificat du relais : à corriger dans un lot suivant.
