"""Spec 2026-12-06 §5 — serveur de mise à jour : routes publiques
/releases/latest et /releases/download/{fichier}.

Propriétés testées (§ Tests, lot §5) :
- version la plus récente (comparaison numérique X.Y.Z, pas lexicographique),
  URLs des paquets de cette version, notes vides / notes du fichier compagnon ;
- sha256 optionnel (audit F1 2026-12-08) : fichier compagnon
  <paquet>-sha256.txt publié, sinon null — jamais 500 sur contenu corrompu ;
- 404 propre : dossier absent, vide, ou sans paquet au motif ;
- download : paquet servi (contenu + content-type), nom hors motif refusé,
  remontée refusée (../ et formes encodées) ;
- exclusion de la limite de débit (rafale > RATE_LIMIT_PER_MINUTE, jamais 429) ;
- routes accessibles SANS jeton d'authentification (publiques, §5.5).

Aucun réseau : dossier RELEASES_DIR factice via tmp_path + monkeypatch du
setting, client ASGI existant (convention test_version.py).
"""

from __future__ import annotations

import logging

import pytest
from app.config import settings
from app.main import app
from httpx import ASGITransport, AsyncClient

ZIP = b"PK\x03\x04contenu-factice-zip"
APK = b"contenu-factice-apk"


@pytest.fixture
async def client():
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as c:
        yield c


@pytest.fixture
def releases_dir(tmp_path, monkeypatch):
    """Dossier RELEASES_DIR factice (vide) — monkeypatch du setting."""
    d = tmp_path / "releases"
    d.mkdir()
    monkeypatch.setattr(settings, "RELEASES_DIR", str(d))
    return d


def _pkg(d, name, content=ZIP):
    (d / name).write_bytes(content)


# --- GET /releases/latest ----------------------------------------------------


@pytest.mark.asyncio
async def test_latest_version_la_plus_recente_comparaison_numerique(
    client, releases_dir
):
    # 0.6.10 > 0.6.9 : comparaison de tuples entiers, pas lexicographique.
    _pkg(releases_dir, "tapitask-v0.6.9-windows-x64.zip")
    _pkg(releases_dir, "tapitask-v0.6.9-android.apk")
    _pkg(releases_dir, "tapitask-0.6.10-windows-x64.zip")
    _pkg(releases_dir, "tapitask-v0.6.10-android.apk", APK)
    r = await client.get("/releases/latest")
    assert r.status_code == 200
    body = r.json()
    assert body["version"] == "0.6.10"
    # URLs = chemins relatifs /releases/download/<fichier> (l'app les résout
    # contre l'adresse de son serveur), nom exact du paquet de la version.
    assert body["windows_url"] == "/releases/download/tapitask-0.6.10-windows-x64.zip"
    assert body["android_url"] == "/releases/download/tapitask-v0.6.10-android.apk"


@pytest.mark.asyncio
async def test_latest_notes_vide_sans_compagnon(client, releases_dir):
    _pkg(releases_dir, "tapitask-v0.6.10-android.apk", APK)
    body = (await client.get("/releases/latest")).json()
    assert body["notes"] == ""


@pytest.mark.asyncio
async def test_latest_notes_fichier_compagnon(client, releases_dir):
    # Convention : <X.Y.Z>-notes.txt (version sans « v »), à côté des paquets.
    _pkg(releases_dir, "tapitask-v0.6.10-android.apk", APK)
    (releases_dir / "0.6.10-notes.txt").write_text(
        "Correctifs divers\n", encoding="utf-8"
    )
    body = (await client.get("/releases/latest")).json()
    assert body["notes"] == "Correctifs divers"


@pytest.mark.asyncio
async def test_latest_paquet_absent_cle_nulle(client, releases_dir):
    # Version la plus récente sans paquet Windows → windows_url vaut null.
    _pkg(releases_dir, "tapitask-v0.6.9-windows-x64.zip")
    _pkg(releases_dir, "tapitask-v0.6.10-android.apk", APK)
    body = (await client.get("/releases/latest")).json()
    assert body["version"] == "0.6.10"
    assert body["android_url"] == "/releases/download/tapitask-v0.6.10-android.apk"
    assert body["windows_url"] is None


@pytest.mark.asyncio
@pytest.mark.parametrize(
    "dossier",
    ["absent", "vide", "sans-motif"],
)
async def test_latest_404_propre(client, tmp_path, monkeypatch, dossier):
    # §5.3 : dossier absent, vide ou sans paquet au motif → 404 sans erreur.
    if dossier == "absent":
        monkeypatch.setattr(settings, "RELEASES_DIR", str(tmp_path / "nexiste-pas"))
    elif dossier == "vide":
        d = tmp_path / "vide"
        d.mkdir()
        monkeypatch.setattr(settings, "RELEASES_DIR", str(d))
    else:
        d = tmp_path / "bruit"
        d.mkdir()
        (d / "mot-de-passe.txt").write_text("secret", encoding="utf-8")
        (d / "tapitask-0.6.2-linux-x64.zip").write_bytes(ZIP)
        monkeypatch.setattr(settings, "RELEASES_DIR", str(d))
    r = await client.get("/releases/latest")
    assert r.status_code == 404


@pytest.mark.asyncio
async def test_latest_variable_vide_404(client, tmp_path, monkeypatch):
    # §5.3 : RELEASES_DIR absente/vide → dossier traité absent → 404.
    monkeypatch.setattr(settings, "RELEASES_DIR", "")
    assert (await client.get("/releases/latest")).status_code == 404


# --- GET /releases/latest : sha256 par fichier compagnon (audit F1) -----------


@pytest.mark.asyncio
async def test_latest_sha256_compagnon_format_sha256sum(client, releases_dir):
    # Compagnon <nom-du-paquet>-sha256.txt, format sha256sum : <hex64>  <nom>.
    _pkg(releases_dir, "tapitask-v0.6.10-windows-x64.zip")
    _pkg(releases_dir, "tapitask-v0.6.10-android.apk", APK)
    (releases_dir / "tapitask-v0.6.10-windows-x64.zip-sha256.txt").write_text(
        f"{'a' * 64}  tapitask-v0.6.10-windows-x64.zip\n", encoding="utf-8"
    )
    (releases_dir / "tapitask-v0.6.10-android.apk-sha256.txt").write_text(
        f"{'b' * 64}  tapitask-v0.6.10-android.apk\n", encoding="utf-8"
    )
    body = (await client.get("/releases/latest")).json()
    assert body["windows_sha256"] == "a" * 64
    assert body["android_sha256"] == "b" * 64


@pytest.mark.asyncio
async def test_latest_sha256_hex_nu_accepte(client, releases_dir):
    # Tolérance documentée (spec MD-2) : l'hex NU (ligne unique) passe le même
    # parser. Pas de paquet Windows → windows_sha256 null.
    _pkg(releases_dir, "tapitask-v0.6.10-android.apk", APK)
    (releases_dir / "tapitask-v0.6.10-android.apk-sha256.txt").write_text(
        f"{'c' * 64}\n", encoding="utf-8"
    )
    body = (await client.get("/releases/latest")).json()
    assert body["android_sha256"] == "c" * 64
    assert body["windows_sha256"] is None


@pytest.mark.asyncio
async def test_latest_sha256_majuscules_normalisees(client, releases_dir):
    # Get-FileHash (Windows) sort du MAJUSCULE : le serveur normalise en
    # minuscules — le client compare à l'hex Dart (minuscule).
    _pkg(releases_dir, "tapitask-v0.6.10-android.apk", APK)
    (releases_dir / "tapitask-v0.6.10-android.apk-sha256.txt").write_text(
        f"{'D' * 64}  tapitask-v0.6.10-android.apk\n", encoding="utf-8"
    )
    body = (await client.get("/releases/latest")).json()
    assert body["android_sha256"] == "d" * 64


@pytest.mark.asyncio
async def test_latest_sha256_absent_compagnon_null(client, releases_dir):
    # Rétro-compat : les champs sont TOUJOURS présents ; compagnon absent →
    # null (le client skippe la vérification — comportement actuel). Un
    # compagnon orphelin (paquet absent) est ignoré.
    _pkg(releases_dir, "tapitask-v0.6.10-android.apk", APK)
    (releases_dir / "tapitask-v0.6.10-windows-x64.zip-sha256.txt").write_text(
        f"{'e' * 64}  tapitask-v0.6.10-windows-x64.zip\n", encoding="utf-8"
    )
    body = (await client.get("/releases/latest")).json()
    assert body["android_sha256"] is None
    assert body["windows_sha256"] is None


@pytest.mark.asyncio
@pytest.mark.parametrize(
    "corrompu",
    [
        b"",  # fichier vide
        b"pas-un-sha\n",  # texte non hexa
        b"a" * 63,  # hexa trop court
        b"a" * 65,  # hexa trop long
        b"\xff\xfe\x00blob",  # non décodable en utf-8
    ],
    ids=["vide", "texte", "hex63", "hex65", "binaire"],
)
async def test_latest_sha256_corrompu_null_plus_warn(
    client, releases_dir, caplog, corrompu
):
    # Compagnon invalide → champ null + WARNING, JAMAIS de 500 : la réponse
    # /latest reste valide (le client skippe la vérification).
    _pkg(releases_dir, "tapitask-v0.6.10-android.apk", APK)
    (releases_dir / "tapitask-v0.6.10-android.apk-sha256.txt").write_bytes(corrompu)
    with caplog.at_level(logging.WARNING, logger="tapitask"):
        r = await client.get("/releases/latest")
    assert r.status_code == 200
    body = r.json()
    assert body["version"] == "0.6.10"
    assert body["android_sha256"] is None
    warns = [
        rec
        for rec in caplog.records
        if rec.levelno >= logging.WARNING and "sha256" in rec.getMessage()
    ]
    assert warns, "WARNING attendu sur le compagnon sha256 invalide"


@pytest.mark.asyncio
async def test_latest_shape_complet_retrocompat(client, releases_dir):
    # Rétro-compat (audit F1) : /latest répond TOUJOURS les 6 mêmes clés —
    # les 4 historiques + les 2 sha256 optionnels. Rien n'est retiré ; un
    # client qui ignore des clés inconnues reste intact.
    _pkg(releases_dir, "tapitask-v0.6.10-android.apk", APK)
    body = (await client.get("/releases/latest")).json()
    assert set(body) == {
        "version",
        "notes",
        "windows_url",
        "android_url",
        "windows_sha256",
        "android_sha256",
    }


# --- GET /releases/download/{fichier} -----------------------------------------


@pytest.mark.asyncio
@pytest.mark.parametrize(
    ("nom", "contenu", "content_type"),
    [
        ("tapitask-v0.6.10-windows-x64.zip", ZIP, "application/zip"),
        ("tapitask-0.6.10-android.apk", APK, "application/vnd.android.package-archive"),
    ],
)
async def test_download_sert_le_paquet(
    client, releases_dir, nom, contenu, content_type
):
    _pkg(releases_dir, nom, contenu)
    r = await client.get(f"/releases/download/{nom}")
    assert r.status_code == 200
    assert r.content == contenu
    assert r.headers["content-type"] == content_type


@pytest.mark.asyncio
@pytest.mark.parametrize(
    "nom",
    [
        "tapitask-0.6.2-linux-x64.zip",  # plateforme hors motif (§5.2)
        "mot-de-passe.txt",  # pas un paquet
        "tapitask-v0.6.2-android.exe",  # extension hors motif
        "tapitask-v0.6.2-android.ZIP",  # casse hors motif
        "tapitask-v1-windows-x64.zip",  # version pas X.Y.Z
        "tapitask-android.apk",  # version manquante
        "tapitask-vv0.6.2-android.apk",  # double v
        "",  # nom vide
    ],
)
async def test_download_nom_hors_motif_refuse(client, releases_dir, nom):
    # §5.2 : toute valeur hors motif est refusée — même si le fichier existe.
    (releases_dir / (nom or "vide")).write_bytes(ZIP)
    r = await client.get(f"/releases/download/{nom}")
    assert r.status_code == 404


@pytest.mark.asyncio
async def test_download_nom_valide_fichier_absent_404(client, releases_dir):
    r = await client.get("/releases/download/tapitask-v0.6.2-android.apk")
    assert r.status_code == 404


@pytest.mark.asyncio
@pytest.mark.parametrize(
    "url",
    [
        "/releases/download/..%2F..%2Fsecret.txt",  # ../ encodé
        "/releases/download/%2e%2e%2f%2e%2e%2fsecret.txt",  # ../ encodé, points aussi
        "/releases/download/%2E%2E%5CTAPITASK%5Csecret.txt",
        "/releases/download/..%252f..%252fsecret.txt",  # double encodage
    ],
)
async def test_download_remontee_refusee(
    client, releases_dir, tmp_path, monkeypatch, url
):
    # §5.4 : aucun fichier hors RELEASES_DIR accessible — motif + chemin
    # résolu dans le dossier, quelles que soient les formes encodées.
    secret = tmp_path / "secret.txt"
    secret.write_text("fuite", encoding="utf-8")
    monkeypatch.setattr(settings, "RELEASES_DIR", str(releases_dir))
    r = await client.get(url)
    assert r.status_code == 404
    assert "fuite" not in r.text


@pytest.mark.asyncio
async def test_download_symlink_hors_dossier_refuse(client, releases_dir, tmp_path):
    # §5.4 : le garde-fou « chemin résolu dans le dossier » catche le cas
    # classique qu'aucun motif ne bloque seul — un symlink AU DÉSI du
    # dossier, nommé comme un paquet. Starlette 1.10 rejette déjà les %2F au
    # routage ; ce test exercise directement la garde du handler.
    secret = tmp_path / "secret.txt"
    secret.write_text("fuite", encoding="utf-8")
    (releases_dir / "tapitask-v0.6.2-android.apk").symlink_to(secret)
    r = await client.get("/releases/download/tapitask-v0.6.2-android.apk")
    assert r.status_code == 404
    assert "fuite" not in r.text


@pytest.mark.asyncio
async def test_download_dossier_absent_404(client, tmp_path, monkeypatch):
    monkeypatch.setattr(settings, "RELEASES_DIR", str(tmp_path / "nexiste-pas"))
    r = await client.get("/releases/download/tapitask-v0.6.2-android.apk")
    assert r.status_code == 404


# --- Public (sans jeton) + exclusion de la limite de débit (§5.5) -------------


@pytest.mark.asyncio
async def test_routes_publiques_sans_jeton(client, releases_dir):
    # §5.5 : l'app appelle ces routes avant toute connexion — aucun 401.
    _pkg(releases_dir, "tapitask-v0.6.10-android.apk", APK)
    assert (await client.get("/releases/latest")).status_code == 200
    assert (
        await client.get("/releases/download/tapitask-v0.6.10-android.apk")
    ).status_code == 200


@pytest.mark.asyncio
async def test_rafale_sans_ligne_de_debit(client, releases_dir):
    # §5.5 : rafale > RATE_LIMIT_PER_MINUTE sur les deux routes → jamais 429.
    _pkg(releases_dir, "tapitask-v0.6.10-android.apk", APK)
    url = "/releases/download/tapitask-v0.6.10-android.apk"
    n = settings.RATE_LIMIT_PER_MINUTE + 5
    for _ in range(n):
        assert (await client.get("/releases/latest")).status_code == 200
        assert (await client.get(url)).status_code == 200
