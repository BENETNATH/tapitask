"""Spec 2026-12-06 §5 — serveur de mise à jour de l'application.

Routes PUBLIQUES (l'app les appelle avant toute connexion) et SANS limite de
débit (§5.5 : aucun compte à appliquer — aucune dépendance rate-limit ici).
Les paquets vivent dans RELEASES_DIR (variable d'environnement, montée en
lecture seule en prod) ; dossier absent, vide ou sans paquet au motif → 404
propre, sans erreur (§5.3).
"""

from __future__ import annotations

import logging
import re
from pathlib import Path

from fastapi import APIRouter, HTTPException, status
from fastapi.responses import FileResponse

from ..config import settings

router = APIRouter(prefix="/releases", tags=["releases"])

# §5.2 : tapitask-v?X.Y.Z-windows-x64.zip ou tapitask-v?X.Y.Z-android.apk —
# le « v » optionnel reprend le tag git dont héritent les artefacts GitHub.
_PACKAGE_RE = re.compile(
    r"tapitask-v?(?P<version>\d+\.\d+\.\d+)-"
    r"(?P<platform>windows-x64\.zip|android\.apk)"
)
_MEDIA_TYPES = {
    "windows-x64.zip": "application/zip",
    "android.apk": "application/vnd.android.package-archive",
}
# Audit F1 (2026-12-08) : hex sha256 — casse acceptée à la lecture, sortie
# normalisée en minuscules (le client compare à l'hex Dart, minuscule).
_SHA256_RE = re.compile(r"[0-9a-fA-F]{64}")


def _packages() -> dict[tuple[int, int, int], dict[str, str]]:
    """Paquets valides du dossier RELEASES_DIR : {version (tuple entier pour
    comparer 0.6.10 > 0.6.9) : {plateforme : nom de fichier}}.

    Dossier absent/vide/illisible ou aucun paquet au motif → {} (§5.3 : les
    routes répondent alors 404, sans erreur)."""
    root = settings.RELEASES_DIR
    if not root:
        return {}
    try:
        entries = [p for p in Path(root).iterdir() if p.is_file()]
    except OSError:
        return {}
    found: dict[tuple[int, int, int], dict[str, str]] = {}
    for p in entries:
        m = _PACKAGE_RE.fullmatch(p.name)
        if m is None:
            continue
        version_parts = m["version"].split(".")
        version = (int(version_parts[0]), int(version_parts[1]), int(version_parts[2]))
        if version not in found:
            found[version] = {}
        found[version][m["platform"]] = p.name
    return found


def _download_url(name: str | None) -> str | None:
    """Chemin relatif — l'app le résout contre l'adresse de son serveur."""
    return f"/releases/download/{name}" if name else None


def _sha256(name: str | None) -> str | None:
    """Somme sha256 d'un paquet via SON fichier compagnon
    « <nom-du-paquet>-sha256.txt » (audit F1 2026-12-08, spec
    2026-12-08-releases-sha256 MD-2) : contenu au format sha256sum
    « <hex64>  <nom> », ou hex nu — seul le premier token compte, il doit
    fullmatch 64 caractères hexa.

    Le serveur ne calcule JAMAIS la somme (il sert le contenu file-injecté) :
    paquet absent → None ; compagnon absent → None sans log (état normal — le
    client skippe alors sa vérification, comportement actuel) ; compagnon
    illisible/corrompu → None + WARNING, jamais d'erreur 500 (MD-3).

    Pas de traversal : <name> vient de _PACKAGE_RE.fullmatch (ni « / », ni
    « .. » possibles dans la valeur)."""
    if name is None:
        return None
    path = Path(settings.RELEASES_DIR) / f"{name}-sha256.txt"
    if not path.is_file():
        return None
    try:
        token = path.read_text(encoding="utf-8").split()[0]
    except (OSError, UnicodeDecodeError, IndexError):
        token = ""
    if _SHA256_RE.fullmatch(token) is None:
        logging.getLogger("tapitask").warning(
            "releases: fichier compagnon sha256 illisible ou invalide, ignoré : %s",
            path.name,
        )
        return None
    return token.lower()


@router.get("/latest")
async def latest_release():
    """§5.1 : version la plus récente publiée sur ce serveur, ses notes
    (texte brut) et les URLs de ses paquets (null si absent). Champs sha256
    optionnels (audit F1) : somme du fichier compagnon de chaque paquet,
    null si le compagnon est absent ou invalide."""
    packages = _packages()
    if not packages:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "No releases published")
    version = max(packages)
    files = packages[version]
    # Notes : fichier compagnon OPTIONNEL <X.Y.Z>-notes.txt (version sans « v »)
    # à côté des paquets — le serveur n'a pas accès à GitHub. Absent ou
    # illisible → chaîne vide.
    canonical = ".".join(str(part) for part in version)
    try:
        notes = (
            (Path(settings.RELEASES_DIR) / f"{canonical}-notes.txt")
            .read_text(encoding="utf-8")
            .strip()
        )
    except (OSError, UnicodeDecodeError):
        notes = ""
    windows = files.get("windows-x64.zip")
    android = files.get("android.apk")
    return {
        "version": canonical,
        "notes": notes,
        "windows_url": _download_url(windows),
        "android_url": _download_url(android),
        "windows_sha256": _sha256(windows),
        "android_sha256": _sha256(android),
    }


@router.get("/download/{filename}")
async def download_release(filename: str):
    """§5.2/§5.4 : sert un paquet depuis RELEASES_DIR. Double garde : le nom
    doit correspondre au motif (fullmatch — ni « / », ni « .. », ni encodage
    possible dans la valeur), et le chemin résolu doit rester DANS le dossier.
    Toute autre valeur, ou nom valide mais fichier absent → 404."""
    match = _PACKAGE_RE.fullmatch(filename)
    root = settings.RELEASES_DIR
    if match is None or not root:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Release not found")
    target = (Path(root).resolve() / filename).resolve()
    if not target.is_relative_to(Path(root).resolve()) or not target.is_file():
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Release not found")
    return FileResponse(target, media_type=_MEDIA_TYPES[match["platform"]])
