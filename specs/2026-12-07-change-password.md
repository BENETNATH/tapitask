# Spec 2026-12-07 — Changement de mot de passe (self-service)

**Statut** : validée (user, 2026-12-07 — tâche détaillée en entrée).
**Périmètre** : serveur FastAPI (`POST /auth/change-password`) + app Flutter
(réglages → Compte). Constat : fonction inexistante (endpoint + UI absents).

**Contexte** : un utilisateur connecté ne peut pas changer son mot de passe
seul — seulement un admin via `PATCH /admin/users/{id}` (qui révoque les
sessions). `change-email` existe comme modèle d'action step-up authentifiée.

## Micro-décisions

- **MD-1 — Forme.** `POST /auth/change-password` (pas `PATCH /me` : `/me`
  porte les settings ; POST pour l'action, symétrique avec `/auth/change-email`
  que `login_screen`/réglages utilisent déjà). Guard : bearer
  (`get_principal`, JWT ou clé API — comme toutes les routes authentifiées).
- **MD-2 — Révocation des sessions (DÉCISION CENTRALE).** Révoquer TOUS les
  `refresh_tokens` du user (`UPDATE revoked=true`) — y compris la session
  courante — ET renvoyer de nouveaux tokens pour la session courante
  (200 + `TokenOut`, comme `/auth/login`). Justification : dureté acceptable
  (changement de mdp rare, les autres appareils se reconnectent), la session
  courante n'est pas interrompue (pas de « session expirée » côté client).
  Compatibilité matrice de tests vérifiée : aucun test existant ne touche
  cet endpoint ; le reset admin (`test_audit_prod4.py` S5) révoque déjà tous
  les refresh — même sémantique, mécanisme UPDATE plutôt que DELETE.
- **MD-3 — Règle du nouveau mot de passe = MÊME que register**
  (`RegisterIn` : 10–128 caractères + blacklist « password123 » /
  « motdepasse123 »). Mécanisme : l'endpoint répond 400 avec détail
  explicite FR (register le fait porter par pydantic → 422 ; substance
  identique). La blacklist est extraite dans `schemas.COMMON_PASSWORDS`,
  partagée par `RegisterIn` et l'endpoint (source unique).
- **MD-4 — Arbitres.** `current_password` faux → 401 générique
  (« Invalid credentials », même message que le login — pas d'oracle).
  `new_password == current_password` → 400. Ordre : vérifier le current
  D'ABORD (comme `change-email`, audit lot T).
- **MD-5 — Pas de rate-limit ni TOTP sur cet endpoint** (hors spec,
  documenté) : il exige déjà bearer + mot de passe actuel valide (argon2) ;
  un token volé donne de toute façon accès à tout le compte. Le lockout
  existant couvre `/auth/login`.
- **MD-6 — Client Flutter.** `ApiClient.changePassword(current, new)` :
  POST authentifié, persiste les nouveaux tokens (même chemin que login).
  Défense : réponse 200 SANS tokens (serveur plus ancien) → tokens nuls +
  `onSessionExpired` (mécanisme C2.7 existant). UI : ligne « Changer le mot
  de passe » dans la section Compte → dialogue 3 champs (actuel, nouveau,
  confirmation) ; succès → snackbar ; 401/400 → strings S dédiées ;
  mismatch local nouveau/confirmation → string dédiée, aucun appel.
  Branche « sans tokens » → retour `/login` (comme `_logout`).

## Tests (TDD rouge avant implé)

- Serveur `server/tests/test_change_password.py` : succès 200 + rotation
  (anciens refresh révoqués, nouveau refresh valide, nouveau mdp login OK,
  ancien mdp 401) ; 401 current faux (générique + rien ne change) ; 400
  faible new (court / blacklisté / trop long / identique à current) ;
  401 sans bearer.
- App `app/test/change_password_test.dart` : succès (payload exact, tokens
  persistés, snackbar) ; 401 ; 400 ; mismatch local ; callback
  session-expired (200 sans tokens → `onSessionExpired` + `/login`).

## Hors périmètre

- Réinitialisation forgot-password par email (flux SMTP séparé).
- Révocation des clés API au changement de mdp (le reset admin le fait ;
  la spec le scope aux refresh tokens — à réévaluer si audit le demande).
- Exigence TOTP step-up (MD-5).
