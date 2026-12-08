# Exposition web — gate d'authentification, URL serveur pré-remplie, inscription fermable

Statut : implémentée (5c83b48, 0274f80). Après connexion, la pile se
réduit au gate (route "/") : une expiration de session ramène à l'écran
de connexion.
Date : 2026-12-07
Type : sécurité / UX publique

## Contexte

L'instance publique `https://tasks.benetnath.fr` (web Flutter servi via Nginx Proxy Manager → API) présente trois défauts d'exposition, confirmés empiriquement le 2026-12-07 :

1. **`app/lib/main.dart:432` : `home: HomeScreen(state: appState)`** — l'app boote toujours sur l'HomeScreen, sans gate d'authentification. En navigation privée (aucune session), on tombe directement sur l'écran d'accueil (vide mais visible, listes locales créables). Les données serveur ne fuient pas (API → 401), mais l'absence de login obligatoire sur une instance ouverte sur Internet est le défaut de cadrage central (`/login` n'est qu'une route optionnelle).
2. **L'écran de login demande au visiteur la « URL du serveur »** (`login_screen.dart:42`, hint « https://checklists.mondomaine.fr ») même sur le déploiement web où le serveur est par construction l'origine de la page — redondant et déroutant. Le format multi-instance reste pertinent sur mobile.
3. **`POST /api/auth/register` est accessible sans possibilité de fermeture** : aucun flag serveur ne permet de refuser l'inscription. Couplé à `SMTP_ENABLED` vide (vérification d'email alors contournée au login, `auth.py:213`), l'inscription anonyme sauvage est possible sur une instance publique (création 201 + connexion immédiate).

Décision produit (validée) : le gate est **strict** — pas de mode hors-ligne anonyme au premier boot. Le mode hors-ligne reste utilisable après login (session persistée 30 jours + cache local).

## Spécification

### 1. Gate d'authentification au boot

- Au boot (`main.dart`), le widget racine affiche `HomeScreen` **uniquement si** `appState.api.accessToken != null` après la tentative de restauration de session (le boot charge la session persistée + tente un refresh ; si le refresh échoue ou n'existe pas, rester sur login).
- Sinon → `LoginScreen`. La restauration de session se fait exactement comme aujourd'hui (aucune modification du mécanisme de session/refresh).
- Widget de gate minimal (pas de framework de routage ajouté). Le pattern existant (`_BootUpdateGate` ou équivalent récent) sert de modèle de montage le plus économe.
- Écran de chargement : le boot actuel affiche-t-il un spinner ? Le conserver tant que la restauration n'est pas tranchée (éviter le flash login → home pour un utilisateur authentifié).
- 2FA : aucun impact (le login existant le gère).

### 2. URL serveur pré-remplie sur web

- Sur web (`kIsWeb`), la valeur par défaut de `serverUrl` = `Uri.base.origin` (l'origine de la page = le serveur, dans tout déploiement type NPM/Cloudflare-Tunnel).
- Ordre de précédence : `--dart-define=SERVER_URL` (s'il est fourni au build) > `Uri.base.origin` sur web > champ vide sur mobile (comportement mobile inchangé).
- Quand la valeur est déterminée hors saisie utilisateur, le champ « URL du serveur » de l'écran de login est **pré-rempli** (valeur visible, éditable — ne PAS le masquer complètement : l'écran « Compte & serveur » mentionné se refondra dans un lot ultérieur si besoin). La valeur persistée dans les prefs reprend exactement ce qui a servi à la connexion (comportement actuel conservé : on n'affiche jamais une URL différente de la réalité).
- Rien à griser côté build Docker : l'image web générique ghcr.io/benetnath/tapitask-web reste universelle (origine dynamique).

### 3. Flag serveur `DISABLE_REGISTRATION`

- `server/app/config.py` : nouveau flag `DISABLE_REGISTRATION: bool` lu de l'env du même nom, défaut `false` (compat solo selfhost inchangée).
- `POST /api/auth/register` : quand le flag est vrai → **HTTP 403**, corps JSON `{"detail": <message clair>}` (message FR, texte simple, homogène avec les autres `detail` du projet — ex. « L'inscription est désactivée sur cette instance. »).
- L'erreur 403 traverse telle quelle via NPM/CF (voir login 401 traçé le 2026-12-07). Vérifier dans le test que le code/corps ressort bien du client HTTP de l'app (le client générique `detail` suffit si l'app l'affiche ; sinon ajouter la chaîne l10n la plus économe, les deux langues).
- Un log serveur INFO « register refused (DISABLE_REGISTRATION) » avec la clé client (le pattern `_register_failed_login` montre le style requis) — pas d'email ni de header versé dans le log.

## Gates obligatoires

1. **TDD strict** : tests rouges écrits d'abord, puis implémentation ++ tests verts.
   - Server (pytest) : register 403 quand flag vrai (message exact), register OK quand flag absent/false (non-régression totale sur la suite auth existante), flag parsé depuis l'env (values truthy `true/1/yes` selon le pattern des autres bools du config.py) : test unitaire.
   - App (flutter test) : gate — token null → LoginScreen affiché (widget test), token présent → HomeScreen ; restauration réussie reste sur HomeScreen, restauration ratée (401 refresh mocké) → LoginScreen ; preset URL web : le champ pré-rempli avec l'origine mockée (test widget) + test unitaire de la fonction de précédence (define > origin > vide).
   - Les tests existants ne sont ni supprimés ni vidés : toute adaptation d'un test existant est justifiée dans le rapport (comportement demandé par la spec en contradiction).
2. **Ponytail** : surface minimale. Pas de refonte de login_screen, pas de changer-de-serveur screen, pas de go_router ajouté, pas de refonte de session. Les features non demandées sont listées « non fait » dans le rapport.
3. **Gates finales** (completes, attendues, vertes) : `flutter analyze` 0 issue ; `flutter test` 100 % (+ signalement compte avant/après) dans app/ ; `cd server && pytest` complet ; `ruff check` + `ruff format --check` server ; build web `flutter build web --release` (pas de dart-define requis — le défaut origine marche pour l'image) ; build APK `flutter build apk --debug`. Citer les comptes dans le rapport.
4. **Pas de commit** (harness) ; aucune modif dans `server/deploy/`, `web/`-build artifacts versionnés (main.dart.js n'est pas commité), `specs/*` autres que celle-ci.
5. **Rapport final en français** : diff par fichier, tests ajoutés (compte / fichier), gates avec comptes, décisions prises, points « non fait ».

## Non-périmètre

- Pas de fermeture par défaut de l'inscription (flag false par défaut — l'activation `DISABLE_REGISTRATION=true` se fera côté stack DOCKER après déploiement).
- Pas de refonte de l'écran login ni d'écran « Changer de serveur » (lot ultérieur possible).
- Pas de 2FA obligatoire (inoffensif ici).
- Version : bump catalogué selon la convention du repo (si les lots précédents ont bumpé le numéro, faire de même — vérifier le dernier commit release/tag).
