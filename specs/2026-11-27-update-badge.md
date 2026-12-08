# Spec 2026-11-27 — Badge « Mise à jour requise » au boot (client vs serveur)

**Statut** : implémentée (d45636a, v2 amendée le 2026-12-07). Le menu ⋮
de MD-5 ne s'applique que sous 600 logiques.

## Amendement v2 (2026-12-07) — relecture contre le lot D

Le lot D (2026-12-06, f583e22) a livré entre-temps la proposition de MAJ au
boot (état 1), le téléchargement en arrière-plan (état 2), le repère « prête »
(état 3, `UpdateReadyMarker` en pill dans `main.dart`) et l'installation. La
spec 2026-11-27 reste valable sur son périmètre propre, avec ces arbitrages :

- **AM-1 — Le cas serveur-seul reste non couvert par le lot D** : le boot
  dialog (`shouldShowBootUpdateDialog`, `main.dart:240`) ne se déclenche que
  sur `clientAvailable` (desktop Windows/Android). Un serveur à mettre à jour
  (client déjà à jour) n'est visible **que** dans Réglages → Mises à jour.
  Le badge est donc la surface unique de ce cas — il reste la motivation
  principale de la spec.
- **AM-2 — Cohabitation lot D / badge** : le mode PROPOSITION de
  `UpdateDialog` (champ `onDownload` non-null) est réservé au boot
  (clientAvailable desktop). Le badge ouvre le dialog en **mode legacy**
  (comme Réglages → Mises à jour : `onDownload` null), jamais en proposition
  — pas de conflit avec le flux lot D, pas de double téléchargement.
- **AM-3 — Bouton « Ouvrir la page release »** : aujourd'hui le lien n'existe
  qu'en mode web (`kIsWeb`, GestureDetector). La spec v2 le généralise : en
  **mode legacy**, un `TextButton` « Ouvrir la page release » (via
  `url_launcher`, déjà en dépendance) est ajouté pour TOUTES les plateformes,
  placé avant « Fermer ». Le mode proposition est inchangé (le bouton
  « Télécharger » y est l'action prioritaire). Ordre des actions legacy :
  [« Mettre à jour » si clientAvailable non-web] [« Ouvrir la page release »]
  [« Fermer »]. Échec `launchUrl` → texte d'erreur dans le dialog (champ
  `_error` existant).
- **AM-4 — Champ d'état** : le lot D a introduit
  `AppState.updates` (contrôleur du flux client) — hors périmètre ici. Le
  badge utilise son propre champ `AppState.updateInfo: UpdateInfo?` posé par
  `_checkUpdatesAtBoot()` quand `info.latest.isNotEmpty` (toujours — y
  compris serveur-seul, y compris web), `null` sinon (neutre / échec réseau →
  pas de badge). Ne pas réutiliser `pendingBootUpdate` (rôle différent : la
  proposition boot du lot D).
- **AM-5 — AppBar réelle (mesurée 2026-12-07)** : actions = checklist,
  today, calendar, search, [admin si is_admin], settings = 5 à 6 icônes.
  Le badge est inséré AVANT `settings` (après `[admin]`). Géométrie 320
  logique verrouillée par le widget test ; si overflow → MD-5 (⋮ absorbe
  search + calendar). Décision après mesure, documentée dans le test.
- **AM-6 — Sémantique de l'icône conservée** (MD-2) : serveur seul →
  `cloud_update_outlined` ; client seul → `system_update_alt` ; les deux →
  `cloud_update`. Le repère « prête » du lot D (état 3) est un élément
  distinct (pill dans le bandeau de fenêtre) — le badge ne le remplace pas et
  n'est pas masqué quand il est présent.

## Contexte original (2026-11-27)

« mise à jour serveur requise » : le check de boot (`checkForUpdates`) compare
le client (`APP_VERSION`) et le serveur (`GET /version`) au dernier release
GitHub. Le dialog de boot n'existe QUE pour `clientAvailable` — le cas
**serveur seul** (VM reconstruite sur un serveur 0.5.0 alors que le client
fait 0.6.0) n'est visible qu'en ouvrant le dialog « Mises à jour » des
Réglages. Le badge rend ce cas visible à l'ouverture, avec un pointeur
GitHub.

**Périmètre** : app uniquement (`app/`) — zéro changement serveur.

## Micro-décisions (réversables)

- **MD-1** : le badge vit dans l'AppBar de `HomeScreen` (1er écran, toutes
  plateformes : Windows / Android / web). Le flyout natif Win32
  (`flyout_window.cpp`) n'est PAS touché (hors périmètre).
- **MD-2** : UN SEUL badge, pas deux. Icône :
  - serveur seul → `Icons.cloud_update_outlined`
  - client seul → `Icons.system_update_alt`
  - les deux → `Icons.cloud_update`
  Tooltip (pattern existant tapable des réglages — tap tactile = petit
  dialog d'aide, hover desktop = tooltip) : une ligne par cas,
  « Serveur à mettre à jour : v0.5.0 → v0.6.0 » /
  « App à mettre à jour : v0.5.0 → v0.6.0 ».
- **MD-3** : le tap du badge ouvre le `UpdateDialog` EXISTANT (pas de
  nouveau dialog). `UpdateDialog` gagne un bouton « Ouvrir le release
  GitHub » sur TOUTES les plateformes (aujourd'hui web seul) :
  `launchUrl(kReleasePageUrl)` via `url_launcher` (déjà en dépendance) ; le
  chemin web (`openReleasePage`) reste tel quel.
- **MD-4** : l'état du badge = résultat du check de boot UNIQUEMENT (pas de
  re-check périodique ni au retour foreground — hors périmètre).
  `AppState.updateInfo: UpdateInfo?` (nouveau champ) : posé par
  `_checkUpdatesAtBoot()` quand `info.latest.isNotEmpty` (GitHub a répondu
  → les deux côtés sont évaluables) ; `null` sinon (neutre / échec réseau →
  pas de badge, pas d'alerte fausse). Le dialog de boot `clientAvailable`
  reste inchangé.
- **MD-5** : géométrie — l'AppBar du home a déjà 5–6 actions (checklist,
  today, calendar, search, [admin], settings). Le badge est inséré AVANT
  `settings`. Le widget test device-faithful (320 logique) doit passer sans
  RenderFlex overflow (voir Tests) ; SI le test mesure un overflow, le
  remède imposé est un `PopupMenuButton` ⋮ qui absorbe `search` +
  `calendar` (les 2 actions les moins critiques), conservant checklist,
  today, [admin], settings + badge. Décision après la mesure, documentée
  dans le test.

## Comportement

1. Au boot : `checkForUpdates` (inchangé) → si `latest.isNotEmpty`,
   `appState.updateInfo = info` (toujours, y compris si le client est à
   jour mais pas le serveur).
2. `HomeScreen` : le badge s'affiche si `updateInfo != null` ET
   (`serverRequired` OU `clientAvailable`). Aucun des deux → rien (un
   serveur et un client à jour = zéro surface).
3. Tap badge → `showDialog(UpdateDialog(info: updateInfo))` — le dialog
   existant affiche déjà les deux sections (app / serveur).
4. `UpdateDialog` : bouton `S.openRelease` (réutilisé : « Ouvrir la page
   release ») au-dessus de « Fermer », visible hors web →
   `launchUrl(kReleasePageUrl)`. Échec `launchUrl` (schéma non géré) →
   texte d'erreur dans le dialog (champ `_error` existant).
5. l10n (FR + EN, `S.dart`) : nouvelles chaînes pour les tooltips du badge
   (lignes serveur / client / versions). `openRelease` réutilisé tel quel.

## Tests

- **Unit** (pure, testable sans widget) : fonction
  `updateBadge(UpdateInfo?) → (Icon, [lignes tooltip])? | null` :
  - `latest` vide (neutre) → null
  - serveur seul → `cloud_update_outlined` + 1 ligne serveur
  - client seul → `system_update_alt` + 1 ligne client
  - les deux → `cloud_update` + 2 lignes
  - ni l'un ni l'autre (tout à jour) → null
- **Widget** :
  - `HomeScreen` : badge visible/invisible selon `updateInfo`
    (4 états ci-dessus, injecté via le state mock) ; tap → `UpdateDialog`
    affiché (title « Mises à jour »).
  - **Géométrie 320** (device-faithful : `physicalSize 640×1280`,
    `devicePixelRatio 2`) : AppBar du home sans overflow
    (`tester.takeException()` null) avec badge + toutes les actions ;
    si overflow mesuré → implémenter MD-5 (⋮) et le test verrouille la
    géométrie du menu.
  - `UpdateDialog` : bouton « Ouvrir la page release » présent sur VM
    (kIsWeb=false), absent sur web (test web si existant, sinon la
    condition est déjà couverte par le code de la branche).
- **Suite** : `flutter test` (complète) ; `flutter build apk --debug` ;
  `flutter build web --release`.

## Hors périmètre

- Re-check de MAJ périodique / au foreground (le check reste au boot).
- Badge dans le flyout natif Windows (C++ Win32).
- Mise à jour automatique du serveur (infra, runbook DEPLOIEMENT-UBUNTU).
- Changer la logique de `checkForUpdates` ou le endpoint `/version`.
- Android auto-update (le flux APK/release existant est conservé).

## Note serveur (déjà traité, hors de cette spec)

`server/VERSION` bumpé 0.5.0 → 0.6.0 au commit 69c4a2a (oublié à la
release). Sur la VM de staging : `git pull` puis le même
`docker compose --profile pg up -d --build` (ou `-f docker-compose.sqlite.yml`)
→ le serveur sert 0.6.0 et le badge serveur disparaît au prochain boot.
