# Rapport — Lot D : déploiement & mise à jour au démarrage (§6–§10, app Flutter)

Spec : `specs/2026-12-06-deploiement-images-mise-a-jour.md` (§6 à §10).
Maquette validée : `specs/mockups/2026-12-06-mise-a-jour-demarrage/mise-a-jour-demarrage.html`
(états 1–6 = référence de libellés/mise en page).
Périmètre respecté : uniquement `app/` + ce rapport. Lots A/B/C intacts
(`server/`, `docker-compose.prod.yml`, `scripts/release.sh`, workflows non touchés).
Aucun commit ni push (règle harness). Contrat serveur figé (lot C) non modifié :
`GET /releases/latest` → `{version, notes, windows_url, android_url}` (+ champs
sha256 optionnels consommés s'ils existent — chemin conditionnel).

## Fichiers créés

| Fichier | Rôle |
|---|---|
| `app/lib/data/update_manager.dart` | Téléchargement arrière-plan : progression, annulation (suppression du partiel), reprise `Range` (206/200), cache uniquement, https only, vérification §8.1 (taille, archive lisible, checksum conditionnelle), repère « prête » persistant (§8.2), compteur d'échecs par version (§10.4) |
| `app/lib/state/update_controller.dart` | Orchestration : proposition (§6, garde §10.4), accept/later/panneau/annuler/réessayer, installation (§8.5 attente du sync via `syncIsBusy`, §8.3 fenêtre unique) |
| `app/lib/ui/update_flow.dart` | Widgets des états 2–6 de la maquette : `UpdateDownloadPanel`, `UpdateReadyMarker`, `UpdateReadyDialog`, `UpdateFailureDialog`, `UpdateInstallingDialog` |
| `app/test/update_source_test.dart` | 13 tests §6 (choix de source) |
| `app/test/update_manager_test.dart` | 20 tests §7/§8.1/§8.2/§10.4 (gestionnaire) |
| `app/test/update_controller_test.dart` | 12 tests §6.3/§7.1/§7.3/§7.6/§8.3/§8.5/§10.1/§10.2/§10.4 (controller) |
| `app/test/update_install_test.dart` | 4 tests §8.3/§9 (install depuis le cache, Windows + Android) |
| `app/test/update_state_dialogs_test.dart` | 11 tests états 1–6 + formatage l10n |

## Fichiers modifiés

- `app/lib/data/update_service.dart` — source serveur PRIORITAIRE (`GET {baseUrl}/releases/latest`, timeout 5 s `releaseCheckTimeout`), GitHub en repli (404/muet/payload illisible) ; URLs relatives résolues contre `baseUrl`, filtre https seul retenu (§7.9) ; champs `windowsSha256`/`androidSha256` (null si absents) ; notes = texte brut sans stripping. `isNewer`/`parseSemver` inchangés (0.6.10 > 0.6.9 par tuple).
- `app/lib/data/windows_updater.dart` — `prepareUpdateFromZip(zipPath, appDir:, tmpDir:)` (synchrone, injectable, testable) extrait le zip avec la garde Zip Slip EXISTANTE (`isSafeZipEntry` non réécrite, §8.9), écrit le bat EXISTANT (`buildUpdateBat`), supprime le zip ; `installUpdateZip(zipPath)` = prepare + lancement détaché + `exit(0)` ; `runSelfUpdate` (chemin manuel réglages) conservé avec ses gardes https/asset — délègue maintenant à `installUpdateZip`.
- `app/lib/data/android_updater.dart` — `installApkFromFile(apkPath)` (StateError si absent, canal natif EXISTANT `com.tapitask/tapitask/updater` inchangé) ; `installApk` (legacy) délègue ; rien n'est supprimé (refus installateur → fichier + repère conservés, §9.4).
- `app/lib/data/sync_service.dart` — getter `isSyncing` (expose `_running`) pour le hook §8.5.
- `app/lib/state/app_state.dart` — champ `late final UpdateController updates` (créé à la première utilisation ; `syncIsBusy: () => sync.isSyncing`).
- `app/lib/ui/update_dialog.dart` — mode PROPOSITION (état 1) en paramètres optionnels `onDownload`/`onLater` (+ `_showNotes` pour « Voir les notes ») ; mode legacy (réglages, tests existants) strictement inchangé quand `onDownload == null`.
- `app/lib/l10n/s.dart` — 12 clés fr+en (`updateDownloadBg`, `seeNotes`, `download`, `downloading`, `updateReady`, `readyBody`, `readySaved`, `restartNow`, `downloadFailedTitle`, `downloadFailedNext`, `retry`, `installingBody`), 4 messages paramétrés (`updateAvailableTitle`, `readyTitle`, `downloadFailedBody`, `installingTitle`), `formatSize` + `downloadProgress`. Réutilisations : `later` (« Plus tard »), `cancel` (« Annuler »), `close`.
- `app/lib/main.dart` — `appShell` devient un stateful (`_AppShell`) : bannière http existante + panneau état 2 (pendant le téléchargement, fermable sans stop) + repère état 3 (quand prêt) ; paramètre optionnel `navigatorKey` (le contexte du builder est au-dessus du Navigator — même contrainte que prod3 1.1) pour les dialogues 4–6 ; `_checkUpdatesAtBoot` : `loadPersisted` d'abord (§8.2), sinon check + `offer` (garde §10.4) + `setPendingBootUpdate` (seam existant conservé) ; `_showBootDialog` passe en mode proposition ; `_restartAndInstall` : état 6 → `controller.install(run:)` → plateforme (`installUpdateZip` / `installApkFromFile`), échec loggué sans crash.
- `app/pubspec.yaml` + `app/pubspec.lock` — `crypto: ^3.0.8` promu dépendance directe (sha256 §8.1) ; déjà transitif, commentaire de justification ajouté selon le motif D-7 existant.

## TDD — rouges observés (avant implémentation)

1. **Lot §6** (`update_source_test.dart`) : erreur de compilation `The getter 'windowsSha256' isn't defined for the type 'UpdateInfo'` (idem `androidSha256`) → rouge. Après implémentation : vert (13/13), dont un échec intermédiaire dû à un bug de mon fake (routage `http://`), corrigé côté test.
2. **Lot §7/§8/§10** (`update_manager_test.dart`) : `Error when reading 'lib/data/update_manager.dart': No such file or directory` → rouge. Après implémentation : 18/19, échec `§10.2 Réessayer` diagnostiqué comme bug de TEST (4 octets arbitraires `add([1,2,3,4])` au lieu des 4 premiers octets du zip → en-tête corrompu à la reprise), corrigé côté test → 19/19 (+1 test dev-marker plus loin → 20/20).
3. **Lot §6–§10 UI/orchestration** (3 fichiers) : `Error when reading 'lib/state/update_controller.dart': No such file or directory`, `Method not found: 'UpdateController'`, symboles `update_flow.dart`/`prepareUpdateFromZip`/`installApkFromFile`/clés S introuvables → 3 fichiers en échec de compilation (00:00 +0 -3). Après implémentation : 25/27, deux échecs corrigés côté test (button « open » du harness compté dans `find.byType(TextButton)` → ciblage descendant d'`AlertDialog` ; flakiness de timing sous charge suite complète → helper `waitPhase` borné 5 s au lieu d'un nombre fixe de tours de boucle).
4. **Rouge complémentaire (découvert en revue)** : `§8.2 : version installée non parsable (build dev « dev ») → le repère est CONSERVÉ` — rouge sur l'implémentation (`isNewer("0.7.0", "dev")` = false → repère effacé à chaque relancement d'un build debug sans `APP_VERSION`) → corrigé dans `loadPersisted` (version courante non parsable = comparaison impossible = on ne détruit pas le repère).

Aucune assertion de test existant n'a été modifiée.

## Verdicts des gates

1. **Rouges observés** : oui — cf. ci-dessus (4 rouges, dont un rouge de revue aboutissant à un correctif d'implémentation).
2. **`flutter analyze`** : `No issues found! (ran in 3.5s)` ✅
3. **`flutter test` (app/)** : `01:00 +244: All tests passed!` — baseline 184 + 60 nouveaux, 0 échec, run unique au premier plan ; rejoué une fois de plus pour stability (même verdict) ✅
4. **Suite serveur intacte** : `cd server && env -u PYTHONPATH -u VIRTUAL_ENV -u REDIS_URL ../.venv/bin/python -m pytest -q` → `314 passed, 3 skipped, 1 warning in 81.81s` ✅
5. **`flutter build apk --debug`** (avec `ANDROID_HOME=$HOME/android-sdk`, `JAVA_HOME=/usr/lib/jvm/java-17-openjdk-amd64`) : `✓ Built build/app/outputs/flutter-apk/app-debug.apk` — premier build 612,0 s (avertissements Kotlin/SDK-XML préexistants, non bloquants), puis **relancé après le correctif Dart final `loadPersisted`** : `✓ Built build/app/outputs/flutter-apk/app-debug.apk` (26,4 s, build incrémental) ✅.
6. **`ruff check . && ruff format --check .`** (depuis la racine) : `Ruff: No issues found` / `67 files already formatted` ✅
7. **`git status --short`** : que des fichiers du lot (8 lib, 5 test, pubspec.yaml/lock) + les untracked PRÉEXISTANTS intacts (`app/mockups/`, `specs/2026-11-24-audit-security.md`, `specs/2026-11-27-audit-findings.md`, `specs/2026-11-27-update-badge.md`, `specs/2026-11-30-crestisland-sync-idee.md`) ✅

## Arbitrages et écarts à la spec (exhaustif)

1. **Repère état 3 dans l'app, pas dans la barre de titre native** (§7.3 « un repère dans la barre de titre ») : aucun mécanisme de title-bar native n'existe dans le code (le `tray_controller` ne fixe que le texte de la fenêtre) ; la maquette validée montre une pilule DANS l'app ; implanté via le motif de bannière existant (`appShell`), en tête de fenêtre. Écart d'emplacement, libellé conforme.
2. **Pas d'ETA « environ 20 s »** (légende maquette état 2) : §7.4 ne liste que pourcentage, taille reçue, totale si fournie, « Annuler ». Une estimation de vitesse serait de la logique non demandée.
3. **Progression invisible entre la fermeture du panneau et la fin** : §7.3 fixe le repère « dès que le téléchargement est terminé » ; la légende de la maquette état 2 (« sa progression reste visible dans la barre de titre ») suggère plus. La spec prime : après fermeture du panneau en cours de route, plus rien n'est affiché avant l'état 3.
4. **Chemin manuel des réglages (§10.4) conservé en mode legacy** : `_showUpdates` appelle toujours `checkForUpdates` + `UpdateDialog` + `runSelfUpdate`/`installApk` (téléchargement direct, zip Windows écrit dans `appDir` — comportement existant, tests existants). §10.4 n'exige que la DISPONIBILITÉ depuis les réglages ; le flux lot D (cache, arrière-plan, panneau) couvre le boot. Ne pas y toucher = diff minimal, zéro risque sur des chemins testés.
5. **État 4 unifié Windows/Android** : §9.3 « un clic sur le repère lance l'installeur du système » — le clic ouvre l'état 4 (confirmation « Redémarrer maintenant », comme §8.3/§8.4), puis l'installeur système Android (dont la confirmation propre est inévitable, §9.3 le reconnaît). Un lancement direct sans confirmation contredirait « Aucune installation ne démarre sans action de l'utilisateur » (§6.6).
6. **§8.5 « avec un message qui l'indique »** : l'attente du sync est couverte par la fenêtre état 6 affichée immédiatement après le clic (« Ne fermez pas cette fenêtre. L'application redémarre toute seule. ») + le message d'état 4 « Vos modifications sont enregistrées avant le redémarrage » (légende maquette). Pas de message « sync en cours » dédié ; attente bornée (~30 s max, pas de 200 ms).
7. **§8.7 « une fenêtre unique affiche la progression »** : l'état 6 suit la maquette (titre + corps, AUCUNE action) — pas de barre de progression : l'installation Windows = extraction puis `exit(0)`, il n'y a pas de progression granulaire exposée ; la maquette validée n'en montre pas.
8. **§8.8 échec d'installation** : pas de dialog dédié (l'état 5 est l'échec de TÉLÉCHARGEMENT, §10.1). Échec avant `exit(0)` (extraction) : l'ancienne version continue de tourner, le repère « prête » n'est JAMAIS effacé au déclenchement → il ressert au lancement suivant (= signalement §8). Échec après `exit(0)` : le bat existant (`xcopy` puis `start tapitask.exe`) relance l'ancienne version (« conservée, redémarrée »). Le repère n'est effacé qu'au lancement où la version installée rattrape la version prête (§8.2).
9. **État 1 = `UpdateDialog` étendu** (mode proposition en paramètres optionnels) au lieu d'un widget dédié : contrainte dure — `audit_prod3_test` 1.1 exige `find.byType(UpdateDialog)` après `setPendingBootUpdate` (assertion existante non modifiable). Mode legacy inchangé (`update_dialog_test`, prod3 1.2, réglages).
10. **Mode proposition sans la section serveur** (« Serveur X », « mise à jour serveur requise ») : la maquette état 1 ne la montre pas ; ces informations restent visibles en mode legacy (réglages).
11. **Pas de proposition si le paquet de la plateforme est absent** (`windows_url`/`android_url` null, §5) : `offer()` ignore — un état 1 avec « Télécharger » mort serait une impasse. La spec ne couvre pas ce cas explicitement.
12. **`crypto` promu en dépendance directe** : déjà transitif (3.0.8, verrouillé) ; promotion + commentaire de justification dans `pubspec.yaml` selon le motif D-7 existant. Aucune autre dépendance ajoutée.
13. **`loadPersisted` : version installée non parsable (« dev ») → repère conservé** : sans ce garde, tout build debug (sans `--dart-define=APP_VERSION`, cas de l'APK du gate 5) effacerait le repère à chaque relancement (`isNewer("0.7.0","dev")` = false). Rouge de revue → correctif (voir TDD 4).
14. **État 5 présenté une fois par épisode d'échec** (§10.1) : déclenché automatiquement en post-frame par `_AppShell` quand la phase passe à failed ; « Plus tard » ferme sans toucher au compteur ; `retry()`/`accept()` réarment le drapeau.
15. **Android : rien n'est supprimé après installation** (succès comme refus) — fichier + repère conservés (§9.4) ; le repère s'efface au lancement suivant si la version installée rattrape (logique §8.2 existante dans `loadPersisted`). Le cas « zip consommé par l'install » est testé.
16. **« Annuler » n'est pas un échec** : le compteur §10.4 n'est pas incrémenté (testé) — §7.6 ne parle que de la suppression du partiel et de l'absence de proposition avant le prochain lancement.

## Hors périmètre (non fait, assumé)

- Lots A/B/C (serveur, compose, release.sh, workflows) : intacts.
- Tests manuels §1-§5 (images, compose, script, routes serveur) : hors lot D.
- `app/android/local.properties` : préexistant, non recréé (gitignoré par le template).
- Réseau sortant : uniquement `flutter pub get` (résolution locale — `crypto` était déjà dans le verrou) et le téléchargement Gradle du build APK (autorisé).