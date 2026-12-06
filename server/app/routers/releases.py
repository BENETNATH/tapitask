"""Spec 2026-12-06 §5 — serveur de mise à jour de l'application.

Routes PUBLIQUES (l'app les appelle avant toute connexion) et SANS limite de
débit (§5.5 : aucun compte à appliquer — aucune dépendance rate-limit ici).
Les paquets vivent dans RELEASES_DIR (variable d'environnement, montée en
lecture seule en prod) ; dossier absent, vide ou sans paquet au motif → 404
propre, sans erreur (§5.3).
"""

from __future__ import annotations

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


@router.get("/latest")
async def latest_release():
    """§5.1 : version la plus récente publiée sur ce serveur, ses notes
    (texte brut) et les URLs de ses paquets (null si absent)."""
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
    return {
        "version": canonical,
        "notes": notes,
        "windows_url": _download_url(files.get("windows-x64.zip")),
        "android_url": _download_url(files.get("android.apk")),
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
