#!/usr/bin/env bash
# Tapitask — publication d'une version (spec 2026-12-06, §4).
#   scripts/release.sh X.Y.Z
# Écrit la version dans server/VERSION, enregistre la review du harness,
# commit, tag vX.Y.Z, pousse branche + tag, crée la release GitHub (titre et
# notes proposés, modifiables par l'utilisateur), puis attend les
# constructions déclenchées par la release (release-artifacts, server-image,
# web-image) et affiche leur résultat. Termine par un RAPPEL de la copie
# manuelle des paquets vers le serveur de mise à jour (§5.6 — le script n'a
# pas accès au serveur, il n'exécute rien de plus).
# Aucun secret n'est écrit par ce script : il utilise le gh déjà authentifié
# sur la machine (§4.6).
set -euo pipefail

cd "$(dirname "$0")/.."

ok()   { echo -e "\e[32m✔ $1\e[0m"; }
fail() { echo -e "\e[31m✘ $1\e[0m" >&2; exit 1; }

# --- 1. Refus avant toute action (spec §4.2) ----------------------------------
[ $# -eq 1 ] || fail "Usage : scripts/release.sh <X.Y.Z>"

VERSION=$1
TAG=v$VERSION

# Modifications suivies uniquement (staged ou non) : les fichiers non
# suivis (untracked) sont laissés intacts — le commit ne staged que
# server/VERSION, ils ne peuvent pas fuitre dans la release.
if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
  fail "Le dépôt a des modifications non commitées — commiter ou remiser avant de publier."
fi

if [[ ! $VERSION =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  fail "Version « $VERSION » : format invalide, attendu X.Y.Z (ex. 0.7.0)."
fi

BRANCH=$(git branch --show-current)
[ -n "$BRANCH" ] || fail "HEAD détaché — se placer sur une branche avant de publier."

git remote get-url origin >/dev/null 2>&1 || fail "Aucun remote « origin » configuré."

if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null 2>&1; then
  fail "Le tag $TAG existe déjà en local."
fi
if ! remote_tags=$(git ls-remote --tags origin "refs/tags/$TAG" 2>/dev/null); then
  fail "Impossible de joindre « origin » pour vérifier les tags distants (réseau ?)."
fi
if [ -n "$remote_tags" ]; then
  fail "Le tag $TAG existe déjà sur origin."
fi

# gh doit être présent et authentifié (§4.6) — vérifié avant de pousser le
# tag, pour ne pas publier un tag sans release derrière.
command -v gh >/dev/null 2>&1 \
  || fail "GitHub CLI (gh) introuvable — l'installer puis « gh auth login »."
gh auth status >/dev/null 2>&1 \
  || fail "gh non authentifié — lancer « gh auth login » d'abord."

# --- 2. Version, review, commit, tag, push (spec §4.3) ------------------------
echo "$VERSION" > server/VERSION
git add server/VERSION

# Porte de revue du harness : le pre-commit refuse tout commit dont un
# fichier staged n'a pas été vu par la review.
python3 scripts/review.py record

git commit -q -m "chore(release): $TAG"
git tag -a "$TAG" -m "Release $TAG"

git push origin "$BRANCH" "$TAG"
ok "Version $VERSION commitée, taguée ($TAG), poussée (branche $BRANCH)."

# --- 3. Publication GitHub (spec §4.4) ----------------------------------------
# gh exige un tag EXISTANT et le SHA COMPLET du commit ciblé : un SHA court
# donne « Release.target_commitish is invalid ».
SHA=$(git rev-parse HEAD)
NOTES=$(mktemp)
trap 'rm -f "$NOTES"' EXIT

TITLE=$TAG
# Notes proposées : les commits depuis le tag précédent, s'il existe.
prev=$(git describe --tags --abbrev=0 HEAD^ 2>/dev/null) || prev=""
if [ -n "$prev" ]; then
  git log --pretty=format:'- %s' "$prev..HEAD" > "$NOTES"
  echo "" >> "$NOTES"
else
  echo "Release $TAG." > "$NOTES"
fi

echo ""
echo "Titre proposé : $TITLE"
read -rp "Titre de la release [$TITLE] : " answer \
  || fail "Lecture annulée (fin du flux d'entrée)."
TITLE=${answer:-$TITLE}

echo ""
echo "Notes proposées :"
cat "$NOTES"
echo ""
if [ -n "${EDITOR:-}" ]; then
  read -rp "Modifier les notes avec l'éditeur (\$EDITOR = $EDITOR) ? [o/N] : " answer \
    || fail "Lecture annulée (fin du flux d'entrée)."
  if [[ ${answer,,} == o || ${answer,,} == oui ]]; then
    # $EDITOR non volontairement entre guillemets : peut contenir des
    # arguments (ex. « code -w »).
    $EDITOR "$NOTES"
  fi
fi

echo ""
echo "Notes finales :"
cat "$NOTES"
read -rp "Publier la release $TAG ? [O/n] : " answer \
  || fail "Lecture annulée (fin du flux d'entrée)."
if [[ ${answer,,} == n || ${answer,,} == non ]]; then
  fail "Publication annulée — le tag $TAG est déjà créé et poussé ; le supprimer si souhaité : git push origin :refs/tags/$TAG"
fi

gh release create "$TAG" --target "$SHA" --title "$TITLE" --notes-file "$NOTES"
ok "Release $TAG publiée."

# --- 4. Attente des constructions déclenchées (spec §4.5) ----------------------
# Les trois workflows déclenchés par la release. Chaque construction est
# attendue puis affichée ; un seul échec suffit à faire échouer le script —
# pas d'arrêt sur un succès partiel, mais toutes sont vérifiées.
WORKFLOWS=(release-artifacts.yml server-image.yml web-image.yml)
POLL=20            # intervalle d'interrogation de l'état d'un run (secondes)
WAIT_TIMEOUT=3600  # attente max par construction (secondes) — un build Flutter peut durer
SEARCH_TIMEOUT=120 # attente max de la création du run après la release (secondes)

echo ""
echo "==> Attente des constructions GitHub déclenchées par la release $TAG..."
echecs=0
for wf in "${WORKFLOWS[@]}"; do
  # Le run peut mettre quelques secondes à être créé après la release ; on
  # l'identifie au SHA du commit tagué et à l'événement release.
  run_id=""
  deadline=$((SECONDS + SEARCH_TIMEOUT))
  while [ -z "$run_id" ]; do
    run_id=$(gh run list --workflow "$wf" --limit 50 \
      --json databaseId,headSha,event \
      --jq "map(select(.headSha == \"$SHA\" and .event == \"release\")) | .[0].databaseId // empty" \
      2>/dev/null) || run_id=""
    if [ -n "$run_id" ]; then break; fi
    if [ "$SECONDS" -ge "$deadline" ]; then break; fi
    sleep 5
  done
  if [ -z "$run_id" ]; then
    echo -e "\e[31m✘ $wf : aucun run trouvé pour le commit $SHA\e[0m"
    echecs=$((echecs + 1))
    continue
  fi
  # Polling jusqu'à la fin du run (ou timeout). Une erreur gh passagère
  # (réseau) ne tue pas l'attente : on continue de sonder.
  deadline=$((SECONDS + WAIT_TIMEOUT))
  conclusion=""
  url=""
  while :; do
    if info=$(gh run view "$run_id" --json status,conclusion,url \
        --jq '.status + "|" + (.conclusion // "") + "|" + .url' 2>/dev/null); then
      IFS='|' read -r statut conclusion url <<< "$info"
      if [ "$statut" = completed ]; then break; fi
    fi
    if [ "$SECONDS" -ge "$deadline" ]; then
      conclusion="timeout"
      break
    fi
    sleep "$POLL"
  done
  if [ "$conclusion" = success ]; then
    ok "$wf : construction réussie"
  else
    echo -e "\e[31m✘ $wf : construction en ${conclusion:-conclusion inconnue} — ${url:-lien inconnu}\e[0m"
    echecs=$((echecs + 1))
  fi
done

if [ "$echecs" -gt 0 ]; then
  fail "$echecs construction(s) en échec — voir les liens ci-dessus (détail : gh run list --workflow <fichier>)."
fi
ok "Release $TAG publiée, toutes les constructions ont réussi."

# --- 5. Rappel : copie manuelle des paquets vers le serveur de mise à jour ----
# (§5.6 — le script n'a PAS accès au serveur de mise à jour : il n'exécute
# rien de plus. Ces commandes sont indicatives, à lancer depuis une machine
# qui a accès à la fois à GitHub et au serveur.)
echo ""
echo "==> Paquets de la release $TAG à copier vers le RELEASES_DIR du serveur (§5.6, manuel) :"
echo ""
echo "    # 1. Télécharger les paquets de la release (noms = tag git, cf. release-artifacts.yml) :"
echo "    gh release download \"$TAG\" \\"
echo "      --pattern \"tapitask-v${VERSION}-windows-x64.zip\" \\"
echo "      --pattern \"tapitask-v${VERSION}-android.apk\" \\"
echo "      --dir ./dist"
echo ""
echo "    # 2. Les copier vers le dossier RELEASES_DIR du serveur (monté en lecture seule"
echo "    #    dans le conteneur api, spec §5.3) :"
echo "    scp ./dist/tapitask-v${VERSION}-* utilisateur@serveur:/chemin/RELEASES_DIR/"
echo ""
echo "    # 3. Optionnel — notes de la version (fichier compagnon X.Y.Z-notes.txt, §5.1) :"
echo "    gh release view \"$TAG\" --json body --jq .body > ./dist/${VERSION}-notes.txt"
echo "    scp ./dist/${VERSION}-notes.txt utilisateur@serveur:/chemin/RELEASES_DIR/"
