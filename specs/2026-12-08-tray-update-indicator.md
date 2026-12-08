# Indicateur de mise à jour — tray Windows + ligne de tête du flyout

Maquette validée : `specs/mockups/2026-12-08-tray-update-indicator/` (PNG + HTML).
Périmètre : surfaces NATIVES Windows uniquement (tray + flyout Win32). Zéro
changement Android/iOS/web. Le flux de vérification des MAJ existant
(check au boot + check manuel réglages) est inchangé — comportement
silencieux conservé.

## 1. État porté côté Dart → natif

`update_service.dart` calcule déjà `clientAvailable` / `serverRequired` /
`latest` / `serverVersion`. Nouveau module pur
`lib/data/update_indicator.dart` :

- `UpdateIndicator { kind, clientLatest, serverLatest, serverRequired }`
  avec `kind ∈ {"client", "server", "none"}`.
- `updateIndicatorFor(UpdateInfo?)` — mapping :
  - `info == null` ou `info.latest` vide → `none` (ligne cachée, icône statique) ;
  - `clientAvailable` → `client` (priorité d'affichage client ≥ serveur) ;
  - sinon `serverRequired` → `server` ;
  - sinon (tout à jour) → `none`.
  - `clientLatest = info.latest`, `serverLatest = info.serverVersion ?? ""`.
- `updateIndicatorMessages(ind)` — ligne localisée du flyout :
  - `client` : titre « Mise à jour client dispo : », version = `clientLatest`
    (gris ambre gras côté natif), sous-ligne :
    - `serverLatest` vide → pas de sous-ligne ;
    - serveur OK → « le serveur <serverLatest> est compatible » ;
    - serveur en retard → « le serveur <serverLatest> a une mise à jour »
      (état serveur exact).
  - `server` : titre « Mise à jour serveur dispo : », version = `clientLatest`
    (la version cible que le serveur doit atteindre — voir §5 mapping),
    sous-ligne « côté serveur, contactez l'admin » (le serveur se met à jour
    côté Docker, pas via l'app).
  - EN : « Client update available: » / « Server update available: » /
    « server X is compatible » / « server X has an update » /
    « server-side, contact your admin ».
- `updateIndicatorPayload(ind)` — manifest envoyé au natif :
  `{kind, clientLatest, serverLatest, title, version, sub}`.
- `updateIndicatorKey(ind)` — dédup : la notif n'est renvoyée qu'au
  changement réel d'état (kind, versions, langue).

Câblage (channel EXISTANT `tapitask/win32`) :

- nouvelle méthode Dart→natif `setUpdateIndicator` (payload ci-dessus) ;
- poussée à chaque changement d'état : check au boot (`AppState.setUpdateInfo`)
  et check manuel des réglages (`AppState.setUpdateIndicator`, sans toucher
  au badge home) ; dédup par clé ;
- `FlyoutBridge.pushUpdateIndicator` (channel existant, erreurs avalées comme
  le reste du pont) ;
- `TrayController` écoute `AppState` et pousse l'indicateur + commute
  l'icône tray (désabonné au `quit()` — « deregistree au dispose »).

Clic natif → Dart : action `openUpdate` sur `flyoutEvent` (channel existant) ;
`FlyoutBridge` appelle `AppState.requestOpenUpdate()` (restaure la fenêtre
principale + flag) ; `_ChecklistsAppState` ouvre l'UpdateDialog EXISTANT en
mode legacy (même surface que le tap du badge home, `info = indicatorInfo ??
updateInfo`). Absence de MAJ : la ligne n'existe pas côté natif.

## 2. Icône tray — DÉVIATION documentée (contrat vs réalité du code)

La spec d'origine demandait : composite GDI dans le runner
(`IDI_APP_ICON` + pastille ambre offscreen) puis `Shell_NotifyIcon` avec le
nouvel HICON. **Impossible en l'état du repo** : l'icône tray n'est pas
possédée par le runner — `tray_manager 0.9` la crée via `nativeapi`/
`cnativeapi` (FFI, `Shell_NotifyIconW` vit dans le pub cache,
`tray_icon_windows.cpp`). Le runner C++ n'a aucun `Shell_NotifyIcon` ;
toucher au `NOTIFYICONDATA` du plugin depuis le runner est inviable (HWND/uID
internes non exposés, et le plugin réécrit son icône à chaque
`SetTooltip`/`UpdateIcon`). Un second `Shell_NotifyIcon` du runner ferait
deux icônes.

Choix retenu (même rendu visuel, changement minimal) : asset pré-composé
`assets/tray_icon_badge.ico` (icône existante + pastille ambre #f59e0b en
haut à droite, ellipse ~1/3 du diamètre, liseré sombre type maquette) +
commutation Dart `trayIcon.icon` entre l'asset statique et l'asset badge —
le plugin fait le `Shell_NotifyIconW(NIM_MODIFY)` avec le HICON qu'il
reconstruit. Zéro code GDI tray côté runner, zéro fuite GDI possible de ce
côté. Le badge composite est généré une fois (PIL) à partir de
`assets/tray_icon.ico`, toutes tailles (16/24/32/48/64/256).

## 3. Ligne de tête du flyout (natif, flyout_window.cpp)

- bouton owner-draw `update_btn_` (CtlID 9), créé caché ;
- visible seulement si `kind != "none"` (`SetUpdateIndicator`) ;
- Layout : inséré entre la ligne de titre et les chips (haut de liste),
  hauteur 48 px ; les chips descendent (RebuildChips paramétré par le top,
  dédup élargie au top — pas de reconstruction inutile) ;
- dessin GDI dans le pattern du fichier (DrawChip) : fond teinté ambre 10 %
  (16 % hover/press) mélangé à `c_bg_`, pastille ambre 9 px, titre texte +
  version ambre gras (deux `DrawTextW` — GDI ne change pas de couleur en
  milieu de ligne), sous-ligne `c_subtle_` ; chaque `CreateSolidBrush` /
  `CreatePen` apparié à un `DeleteObject`, `SelectObject` old restauré ;
- hover : suivi `TrackMouseEvent` comme pin/close/add (`SubProc`) ;
- clic : `Hide()` + `SendEvent("openUpdate")` (pattern openApp/openTask) ;
- `setUpdateIndicator` (flutter_window.cpp) : lit kind/version/title/sub et
  appelle `FlyoutWindow::SetUpdateIndicator` — même handler channel que
  `setStartHidden`/`toggleFlyout`/`updateFlyoutData`.

## 4. Tests (TDD)

`test/update_indicator_test.dart` : mapping (client > server, none cache,
champs), messages FR/EN, payload manifest, dédup (même état → une seule
notif ; changement de kind → nouvelle notif — canal mocké).

## 5. Décisions de mapping consignées

- « Mise à jour serveur dispo : <version> » affiche `clientLatest`
  (= dernière release connue, la version cible du serveur) et non la version
  serveur courante : la version courante est déjà celle installée, l'afficher
  comme « dispo » serait faux. Le champ manifest `serverLatest` porte la
  version serveur courante (utilisée par les sous-lignes `client`).
- `serverLatest` voyage dans le manifest (spec) mais le natif n'en a pas
  besoin : la sous-ligne localisée l'incorpore déjà.
- Pas de sous-ligne côté natif quand la version serveur est inconnue
  (serveur muet) : rien à dire d'exact.

## 6. Risques compile (pas de build natif ici)

- C++ : aucun nouveau parse hors pattern tab/str_arg existant ; GDI appairé ;
  `RebuildChips` signature changée (2 call-sites : Layout + aucun autre —
  vérifié) ; CtlID 9 libre (1,2,3,5,6,7,8 pris ; chips ≥ 100).
- CI artifact-build compilera ; relecture stricte faite en l'absence de
  compilateur MSVC ici.