"""Spec 2026-12-06 déploiement §3 : docker-compose.prod.yml déploie des
IMAGES PUBLIÉES (ghcr.io/benetnath/tapitask-server / -web) — aucune
directive build:, TAPITASK_VERSION optionnelle (absente ou vide : étiquette
`latest` ; renseignée : elle épingle la version), exposition loopback et
variables inchangées vs docker-compose.yml."""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import tempfile

import pytest
import yaml

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
PROD_FILE = "docker-compose.prod.yml"


def _prod_compose() -> dict:
    with open(os.path.join(REPO_ROOT, PROD_FILE), encoding="utf-8") as f:
        return yaml.safe_load(f)


def _compose_config(extra_env: dict[str, str]) -> subprocess.CompletedProcess:
    # hermetic: docker compose auto-load le .env du repo — env-file temporaire.
    env_file = tempfile.NamedTemporaryFile("w", suffix=".env", delete=False)
    env_file.write("DB_PASSWORD=" + "x" * 20 + "\n")
    env_file.write("JWT_SECRET=" + "a" * 40 + "\n")
    for key, value in extra_env.items():
        env_file.write(f"{key}={value}\n")
    env_file.close()
    try:
        return subprocess.run(
            [
                "docker",
                "compose",
                "--env-file",
                env_file.name,
                "-f",
                PROD_FILE,
                # --profile pg : api dépend de db ; --profile web : le test
                # d'exposition web a besoin du service web dans la config.
                "--profile",
                "pg",
                "--profile",
                "web",
                "config",
                "--format",
                "json",
            ],
            cwd=REPO_ROOT,
            capture_output=True,
            text=True,
            # hermetic: l'env du processus prime sur l'env-file dans compose —
            # TAPITASK_VERSION exporté par ailleurs ne doit pas influencer.
            env={k: v for k, v in os.environ.items() if k != "TAPITASK_VERSION"},
        )
    finally:
        os.unlink(env_file.name)


def _docker_or_skip() -> None:
    if shutil.which("docker") is None:
        pytest.skip("docker not available")


def test_no_build_directive():
    """§3.1 : le compose de déploiement ne compile rien."""
    for name, service in _prod_compose()["services"].items():
        assert "build" not in service, f"service {name} a une directive build:"


def test_images_are_published_images_with_version_variable():
    """§3.1/§3.3 : images ghcr.io étiquetées depuis ${TAPITASK_VERSION:...}."""
    services = _prod_compose()["services"]
    for service, repo in (("api", "tapitask-server"), ("web", "tapitask-web")):
        image = services[service]["image"]
        assert image.startswith(f"ghcr.io/benetnath/{repo}:${{TAPITASK_VERSION"), image


def test_missing_tapitask_version_falls_back_to_latest():
    """§3.3 : sans TAPITASK_VERSION, le compose retombe sur l'étiquette latest."""
    _docker_or_skip()
    result = _compose_config({})
    assert result.returncode == 0, result.stderr
    services = json.loads(result.stdout)["services"]
    assert services["api"]["image"] == "ghcr.io/benetnath/tapitask-server:latest"
    assert services["web"]["image"] == "ghcr.io/benetnath/tapitask-web:latest"


def test_config_renders_the_published_image_tags():
    """§3.3 : la variable .env donne l'étiquette des deux images."""
    _docker_or_skip()
    result = _compose_config({"TAPITASK_VERSION": "9.9.9"})
    assert result.returncode == 0, result.stderr
    services = json.loads(result.stdout)["services"]
    assert services["api"]["image"] == "ghcr.io/benetnath/tapitask-server:9.9.9"
    assert services["web"]["image"] == "ghcr.io/benetnath/tapitask-web:9.9.9"


def test_api_and_web_still_bind_loopback_by_default():
    """§3.4 : exposition inchangée — loopback 127.0.0.1 par défaut."""
    _docker_or_skip()
    result = _compose_config({"TAPITASK_VERSION": "9.9.9"})
    assert result.returncode == 0, result.stderr
    services = json.loads(result.stdout)["services"]
    api = [p for p in services["api"]["ports"] if p.get("target") == 8000]
    assert len(api) == 1, api
    assert api[0]["host_ip"] == "127.0.0.1" and api[0]["published"] == "8000", api
    web = [p for p in services["web"]["ports"] if p.get("target") == 80]
    assert len(web) == 1, web
    assert web[0]["host_ip"] == "127.0.0.1" and web[0]["published"] == "8080", web


def test_profiles_match_the_current_compose():
    """§3.2 : db sous pg, web sous web, caddy sous caddy, api toujours actif."""
    services = _prod_compose()["services"]
    assert services["db"].get("profiles") == ["pg"]
    assert services["web"].get("profiles") == ["web"]
    assert services["caddy"].get("profiles") == ["caddy"]
    assert "profiles" not in services["api"]


def test_api_environment_keeps_current_names_and_defaults():
    """§3.4 : les autres variables gardent leur nom et leur défaut actuels."""
    with open(os.path.join(REPO_ROOT, "docker-compose.yml"), encoding="utf-8") as f:
        current = yaml.safe_load(f)
    prod = dict(_prod_compose()["services"]["api"]["environment"])
    # Lot C (§5.3) : RELEASES_DIR est ajoutée au compose de prod SEULEMENT
    # (le compose dev reste inchangé) — les AUTRES variables gardent leurs
    # noms et défauts actuels.
    assert prod.pop("RELEASES_DIR", None) == "/releases"
    assert prod == (current["services"]["api"]["environment"])


def test_env_example_documents_tapitask_version():
    """§3.3 : le template .env.example mentionne la variable optionnelle."""
    with open(os.path.join(REPO_ROOT, ".env.example"), encoding="utf-8") as f:
        assert "TAPITASK_VERSION" in f.read()


# --- Lot C (§5.3) : montage du dossier de mises à jour en lecture seule -------


def test_prod_api_releases_dir_env_and_readonly_mount():
    """§5.3 : RELEASES_DIR est passé au conteneur et le dossier hôte y est
    monté EN LECTURE SEULE (pas de volume named — il cacherait des paquets)."""
    api = _prod_compose()["services"]["api"]
    assert api["environment"]["RELEASES_DIR"] == "/releases"
    mounts = [v for v in api.get("volumes") or [] if isinstance(v, dict)]
    releases = [m for m in mounts if m.get("target") == "/releases"]
    assert len(releases) == 1, mounts
    assert releases[0]["type"] == "bind"
    assert releases[0]["read_only"] is True
    # Source = variable d'environnement (dossier hôte), défaut inclus.
    assert str(releases[0]["source"]).startswith("${RELEASES_DIR")


def test_releases_mount_rendered_from_env_var():
    """§5.3 : RELEASES_DIR renseignée, le montage bind pointe sur ce dossier,
    en lecture seule, et le conteneur le voit à /releases."""
    _docker_or_skip()
    result = _compose_config({"RELEASES_DIR": "/srv/tapitask/releases"})
    assert result.returncode == 0, result.stderr
    api = json.loads(result.stdout)["services"]["api"]
    assert api["environment"]["RELEASES_DIR"] == "/releases"
    mounts = [m for m in api.get("volumes") or [] if m.get("target") == "/releases"]
    assert len(mounts) == 1, mounts
    assert mounts[0]["source"] == "/srv/tapitask/releases"
    assert mounts[0]["read_only"] is True


def test_releases_mount_defaults_without_env_var():
    """§5.3 : variable hôte absente → montage sur ./releases (défaut du
    compose, vide) → le serveur répond 404 ; pas de crash de config."""
    _docker_or_skip()
    result = _compose_config({})
    assert result.returncode == 0, result.stderr
    api = json.loads(result.stdout)["services"]["api"]
    mounts = [m for m in api.get("volumes") or [] if m.get("target") == "/releases"]
    assert len(mounts) == 1, mounts
    assert mounts[0]["source"] == os.path.join(REPO_ROOT, "releases")
    assert mounts[0]["read_only"] is True


def test_env_example_documents_releases_dir_commented():
    """§5.3 : le template .env.example documente RELEASES_DIR (ligne
    commentée, comme TAPITASK_VERSION)."""
    with open(os.path.join(REPO_ROOT, ".env.example"), encoding="utf-8") as f:
        assert "# RELEASES_DIR=" in f.read()
