# Spec 2026-12-08 — Volet Windows : chips « fantôme » des listes épinglées (style B)

**Statut** : implémentée (05d2a7a), non compilée ni vérifiée sur Windows.
**Périmètre** : `app/windows/runner/flyout_window.cpp` — fonction `DrawChip`
UNIQUEMENT. Aucun changement de signature, aucun changement de paint cycle
(WM_DRAWITEM/RebuildChips/SubProc intouchés), zéro changement Dart.

## Décision utilisateur (2026-12-08) : style B « fantôme »

Fin du « fond rectangulaire gris derrière la puce » (rect `c_field_` peint
dans le rect entier par l'ancien `DrawChip`), et suppression des résidus
fantômes aux coins du pill.

### Puce INACTIVE (nouveau rendu)

- Fond TRANSPARENT = couleur de fond du volet (`c_bg_`) — plus de `c_field_`.
- Bordure fine 1 px (le pill seul est cerclé, pas le rect enfant).
- POINT coloré 8×8 (circle) devant le texte, de la couleur de liste — il
  confirme l'identité chromatique de la liste même inactive.
- Texte `c_text_`.

### Puce ACTIVE (inchangée conceptuellement)

- Fond plein `list.color` avec texte au luminance (≤ 150 → blanc, sinon noir) ;
  `accent` si la liste n'a pas de couleur.
- NOUVEAU : liseré de contraste si la couleur est très pâle EN THÈME CLAIR
  (voir choix documentés).

### Hover / pressed

- HOVER : fond `c_hover_` + bordure renforcée.
- PRESSED : idem hover + texte `accent`.

### Effet bord (bugs fantômes)

La fenêtre enfant de chaque chip est RECTANGULAIRE alors que le pill est un
RoundRect : les coins hors pill n'étaient jamais repeints → résidus
fantômes (ce que l'utilisateur a signalé). Fix : `FillRect` de TOUT le
`rcItem` avec `bg_brush_` (`c_bg_`) AVANT le RoundRect + pen, dans tous les
états (actif compris — même problème aux coins).

## Choix documentés (demandés par la décision)

1. **Couleur de bordure inactive** : `c_subtle_` (base) — la palette native
   n'a pas de token `scheme-outlineVariant` ; `c_subtle_` (117/152) donne un
   contraste 1 px fiable sur `c_bg_` (255 clair / 32 sombre) dans les deux
   thèmes. Un gris « Win11 exact » plus pâle (~224 clair) quasi disparaîtrait
   sur le blanc pur du volet. **Bordure renforcée hover/pressed** :
   `c_text_` (contraste maximal de la palette sur `c_hover_`).
2. **Point sans couleur de liste** : fallback `accent` — même repli que la
   puce active sans couleur ; évite un puceau sans point (position du texte
   stable d'une chip à l'autre).
3. **Géométrie du point** : 8×8 px (`Ellipse`, bounding box 8 px), centré
   verticalement ; le groupe (point + interligne 6 px + label) est centré
   dans la chip ; label en `DT_END_ELLIPSIS` (la chip est plafonnée à 150 px
   par `RebuildChips`, inchangé).
4. **Liseré actif très pâle** : thème clair + `Luminance(list.color) > 200`
   (« très pâle », plus strict que le seuil texte 150) → pen = couleur
   × 2/3 par canal (même teinte, assombrie — liseré cohérent avec le rempl-
   age, pas un gris étranger). Pas de liseré en thème sombre : un fond pâle
   contraste déjà fortement sur `c_bg_` = 32.

## Analyse du tout premier erase (WM_ERASEBKGND enfant) — vérifié, documenté

- Le `WM_ERASEBKGND` des chips n'est PAS intercepté par `SubProc` : il
  tombe dans le proc BUTTON par défaut → brosse de classe système « BUTTON »
  (couleur non vérifiable depuis cette machine Linux — pas de toolchain
  Windows ici).
- **Sans impact sur le rendu final** : le `FillRect(c_bg_)` de `DrawChip`
  repeint le rect ENTIER à chaque peinture ; erase → paint se produisent
  dans le même cycle `WM_PAINT` (pas de flicker écran : le DC n'est
  présenté qu'à `EndPaint`). Les invalidations existantes (hover, changement
  d'actif dans `RebuildChips`) peinent donc toujours juste.
- Seul résidu théorique : la couleur transitoire de la brosse de classe
  entre la création et la première peinture — invisible en pratique (les
  chips sont créées pendant que le volet est caché ; la première peinture
  a lieu au `ShowWindow`).
- **Décision** : ne PAS toucher `SubProc` ni ajouter de gestion
  `WM_ERASEBKGND` (changement minimal ; le fix `FillRect` rend la couleur
  d'erase sans importance pour les pixels finaux).

## Hors périmètre

- `RebuildChips`, dispatch `WM_DRAWITEM`, `SubProc`, largeurs/hauteurs de
  chips : inchangés.
- Dart : inchangé (protocole `L\t<id>\t<title>\t<color>` inchangé).
- Invalidation des chips au changement de thème (`WM_SETTINGCHANGE`
  n'invalide que la fenêtre parente) : comportement PRÉEXISTANT, non
  signalé par l'utilisateur, non corrigé ici.

## Vérification

- Pas de toolchain Windows locale (pas de mingw ; `clang++` présent mais
  sans en-têtes Windows) → relecture compilementale ligne à ligne, avec
  attention aux drapeaux `/W4 /WX` du runner CMake (aucun avertissement
  attendu : pas de conversion non siglée, pas de variable non initialisée,
  pas de shadowing).
- CI : `harness.yml` (push/PR main) = commits + pytest gates + scan web —
  **ne build PAS Windows** ; `release-artifacts.yml` (windows-latest) ne se
  déclenche QU'à la publication d'un release. Risque assumé : la première
  compilation réelle du change a lieu au prochain release (décision
  mainteneur — pas de nouveau workflow créé).
- Gates locales : `flutter analyze` (attendu : inchangé — aucun Dart touché)
  + `git diff --stat`.