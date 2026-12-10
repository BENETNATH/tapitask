# Spec 2026-12-08 — W2 : /auth/change-password durci (rate-limit, TOTP, JWT scope)

**Statut** : contrat ferme donné par l'user (audit 2026-12-08 sur `65cffe9`).
**Périmètre** : serveur FastAPI (`POST /auth/change-password`, schemas,
conftest) + app Flutter (dialoge changement de mot de passe, ApiClient,
tests widget). TDD strict : chaque ligne du contrat = un test rouge d'abord.

**Constats d'audit (vérifiés)** : `65cffe9` a livré l'endpoint sans rate
limit, sans exigence TOTP, accessible aux clés d'API (alors que sa finalité
= prouver la possession du mot de passe courant — action humaine), et
émettant un JWT complet (trop large pour cet usage). MD-5 de la spec
2026-12-07 (« pas de rate-limit ni TOTP ») est EXPLICITEMENT remplacée par
ce contrat ; MD-2 (révocation de tous les refresh) est CONSERVÉ, seule
l'émission de nouveaux tokens est supprimée.

## Micro-décisions

- **W2-1 — Ancien mot de passe TOUJOURS requis.** `current_password` reste
  un champ requis du schéma (absent → rejet validation, qui passe en **400**
  dans cette app — handler `RequestValidationError` de main.py, pas 422) ;
  invalide → 401 générique « Invalid credentials » (inchangé). Le cas
  « compte n'ayant jamais eu d'ancien » n'est PAS exposé : le flux de
  création de compte (register — seul chemin existant dans le repo, aucun
  flow « lien magique » / `MagicSetPasswordScreen` : grep 0 occurrence)
  garde son endpoint dédié et ne passe jamais par change-password.
- **W2-2 — Rate limit dur : 5 échecs / 10 min, deux seaux inséparables.**
  Mécanique existante réutilisée : le compteur d'échecs `_failed_logins`
  (login) est généralisé en `_record_failure(bucket, key, ttl)` /
  `_is_bucket_locked(bucket, key, ttl, max)` — mêmes dicts `{key:
  (count, first_monotonic)}`, mêmes purges, comportement login inchangé
  (wrappers `_register_failed_login`/`_is_locked_out` conservés, seuil 10 /
  TTL 900 s extraits en constantes `_FAILED_LOGINS_MAX`/`_FAILED_LOGINS_TTL`).
  Seaux change-password : `cpw:<client_key>` (IP — comme tout le rate-limit
  existant, cf. `client_key`/TRUSTED_PROXIES) + `cpw-user:<user_id>`
  (compte). **Les deux sont actifs** : le verrou est vérifié AVANT argon2
  (le brute-force ne travaille pas) sur les deux seaux (un 429 suffit), et
  chaque échec est enregistré dans les deux. 429 avec le message existant
  du login (« Too many failed attempts, try later » — aucune string neuve).
  **Réinitialisation** : dès que `current_password` (et le TOTP éventuel)
  sont PROUVÉS — un `new_password` rejeté (400) n'est pas un « échec
  current_password » et ne doit pas verrouiller plus longtemps.
- **W2-3 — TOTP si activé.** `totp_code` ajouté à `ChangePasswordIn`
  (optionnel au schéma, comme `LoginIn`/`ChangeEmailIn`). Compte à
  `totp_secret` : code obligatoire et valide, sinon 401 « Code 2FA requis
  ou invalide » (message existant, parité login/change-email) ; mot de
  passe vérifié AVANT le TOTP (parité lot T3 : pas d'oracle 2FA).
  L'échec TOTP compte dans le verrou (parité lot T : sans ça, un porteur
  de session + mot de passe bons a un oracle TOTP non borné sur cet
  endpoint). Comptes SANS TOTP : rien ne change.
- **W2-4 — Clés d'API refusées (403).** Garde `principal.via != "jwt"`
  (même motif que `require_admin`) en tête d'endpoint, avant tout
  traitement. Message 403 en anglais, convention des 403 « credential »
  existantes (« Admin only », « Read-only credentials », deps.py).
  Autres endpoints inchangés (les clés d'API gardent leurs routes).
- **W2-5 — Réponse sans jeton.** `response_model` → `ChangePasswordOut`
  (`{"status": "ok"}`) : plus AUCUN champ token/jwt/access_token. MD-2
  conservé : TOUS les refresh tokens du compte sont révoqués (commit
  explicite — `_issue_tokens` ne commite plus pour cet endpoint). La
  session courante (y compris le poste ayant changé le mot de passe) se
  reconnecte. Front : la branche « 200 sans tokens → tokens nuls +
  onSessionExpired → retour /login » d'`ApiClient.changePassword` devient
  le CHEMIN NORMAL (re-login, sanctioned par le contrat) ; la branche
  « tokens présents » est conservée en défense pour les serveurs plus
  anciens (MD-6). flutter_window/flyout : aucun appelant de
  change-password hors du dialoge des réglages (grep 0) — rien à ajuster
  côté flyout.
- **W2-6 — Journal.** Logger « tapitask » (INFO, précédent register) :
  `auth.change_password success user=… ip=…` et
  `auth.change_password refused reason=<api_key|locked_out|bad_current|bad_totp>
  user=… ip=…`. Jamais de mot de passe ni de code TOTP dans les logs.
- **W2-7 — i18n.** Aucune string FR visible utilisateur ajoutée côté
  serveur (réuses : « Invalid credentials », « Code 2FA requis ou invalide »,
  « Too many failed attempts, try later »). Le seul détail neuf (403 clé
  d'API) suit la convention anglaise des 403 credential ; il n'est jamais
  affiché par l'app (qui n'envoie jamais de clé d'API sur ce endpoint).
  Côté app : strings FR+EN EXISTANTES réutilisées (`S.totpCode`,
  `S.passwordOrTotpInvalid`) — aucune string l10n neuve.

## Front (app Flutter)

- `ApiClient.changePassword(current, new, {totpCode})` : `totp_code` au
  payload si non vide (même motif que `changeEmail`/`login`) ; docstring
  mise à jour (re-login = chemin normal).
- Dialoge `_ChangePasswordDialog` : champ TOTP conditionnel
  (`widget.state.totp`, motif exact `_EmailDialog`), mapping 401 →
  `S.passwordOrTotpInvalid` si TOTP activé sinon `S.currentPasswordWrong`.

## Tests (TDD rouge avant implé)

Serveur (`server/tests/test_change_password.py`, helpers existants +
`_enable_totp` locale calquée sur test_audit_prod3) :

1. 7 appels `current_password` faux ⇒ codes [401×5, 429, 429] + compte non
   modifié (login OLD OK).
2. Seuil par compte ET par IP indépendants : 5 échecs depuis IP-A verrouillent
   le compte X même depuis IP-B (seau compte) ; le compte Y fresh depuis
   IP-A est aussi 429 (seau IP) — « les deux actifs ».
3. Compteur réinitialisé sur succès : 4 échecs → changement réussi (200) →
   4 échecs ⇒ aucun 429.
4. TOTP activé : mdp faux + code bon → 401 (mdp d'abord) ; mdp bon + code
   absent/mauvais → 401 + compte non modifié ; mdp bon + code bon → 200.
5. Échecs TOTP comptés dans le verrou (parité lot T) : 5× (mdp bon + code
   faux) → le 6e → 429.
6. Clé d'API ⇒ 403 + compte non modifié ; un autre endpoint (GET /lists)
   accepte toujours la clé (« autres endpoints inchangés »).
7. Réponse 200 sans AUCUN champ token/jwt/access_token/refresh_token/
   token_type.
8. `current_password` absent ⇒ 400 (validation) + compte non modifié.
9. Test qui N'appelle PAS change-password : register → 201 + login avec le
   mot de passe → 200 (le flux de création garde son endpoint dédié ; aucun
   cas « jamais eu d'ancien » exposé via change-password — avec le test 8).
10. Logs : caplog — succès + refus portent `auth.change_password` ; ni mot
    de passe ni code TOTP dans la sortie.
11. Tests existants ajustés (montrés dans le diff) :
    `test_change_password_success_rotates_sessions` supposait `TokenOut` en
    réponse → réécrit sur la confirmation + révocation de TOUS les refresh
    (y compris session courante) + login NEW OK / OLD 401. Les autres
    (401 current faux, 400 weak new, 401 sans bearer) inchangés.

App (`app/test/change_password_test.dart`, MockClient) :

- Succès contrat durci : payload exact (pas de `totp_code` si vide),
  réponse `{"status": "ok"}` → tokens nuls + `onSessionExpired` ×1 +
  retour /login (ancienne branche défense = chemin normal).
- Défense serveur ancien conservée : 200 avec tokens → tokens persistés +
  snackbar (test existant requalifié, inchangé dans le fond).
- 401/400/mismatch : inchangés.
- TOTP activé (`state.totp = true`) : 4 champs, payload avec `totp_code`,
  401 → `S.passwordOrTotpInvalid`.
- conftest serveur : `_change_pw_failures` vidé entre les tests (isolation,
  comme `_failed_logins`).

## Hors périmètre

- Flow « lien magique » / reset forgot-password par email (n'existe pas
  dans le repo — grep 0 ; le register garde son endpoint dédié).
- Révocation des clés API au changement de mdp (inchangé — spec 2026-12-07).
- Rate-limit Redis du verrou change-password : le lockout login est déjà
  mémoire-seule (documenté) ; même mécanique, pas de nouvelle infra.
- Champs `current_password` bornés en longueur (existant login compris —
  hors contrat).

## Gates

- `pytest` serveur COMPLET (server/.venv) + ruff check/format + ty (phase
  rapport) + bandit -ll sur le code auth (existant + nouveau).
- App touchée ⇒ `flutter test` complet + `flutter analyze` (pas de build
  APK demandé par le contrat — noté au rapport).
- Pas de commit, pas de push.