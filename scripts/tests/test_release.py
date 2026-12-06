"""Tests du script de publication (scripts/release.sh) — cas de refus seuls.

Spec 2026-12-06 §4.2 : le script refuse avant toute action si le dépôt a des
modifications non commitées, si la version n'est pas au format X.Y.Z, ou si
le tag vX.Y.Z existe déjà (local ou origin). Aucun cas de succès n'est testé
ici : il créerait une version réelle (commit, tag, release GitHub).

Sécurité des tests : le remote « origin » est un dépôt bare local (aucun
réseau), et `gh` est remplacé par un bouchon qui échoue — jamais d'appel
GitHub réel, quelle que soit l'exécution du script.
"""

import os
import shutil
import subprocess
from pathlib import Path

import pytest


def find_scripts() -> Path:
    """Localise le scripts/ du harness : le plus proche ancêtre du fichier
    de test contenant review.py (directement ou dans un scripts/)."""
    p = Path(__file__).resolve().parent
    for _ in range(5):
        if (p / "review.py").exists():
            return p
        if (p / "scripts" / "review.py").exists():
            return p / "scripts"
        p = p.parent
    raise RuntimeError("scripts/ du harness introuvable")


SCRIPTS = find_scripts()


def git(cwd, *args):
    return subprocess.run(
        ["git", *args], cwd=cwd, capture_output=True, text=True, check=True
    )


@pytest.fixture
def repo(tmp_path):
    """Dépôt temporaire + remote bare local, scripts du harness copiés."""
    remote = tmp_path / "remote.git"
    subprocess.run(
        ["git", "init", "--bare", "-q", str(remote)],
        check=True,
        capture_output=True,
    )
    r = tmp_path / "repo"
    r.mkdir()
    git(r, "init", "-q")
    git(r, "config", "user.email", "t@t.t")
    git(r, "config", "user.name", "t")
    git(r, "remote", "add", "origin", str(remote))
    shutil.copytree(
        SCRIPTS, r / "scripts", ignore=shutil.ignore_patterns("__pycache__")
    )
    (r / "server").mkdir()
    (r / "server" / "VERSION").write_text("0.0.0\n")
    (r / "base.txt").write_text("base\n")
    git(r, "add", ".")
    git(r, "commit", "-q", "-m", "chore: base")
    assert (r / "scripts" / "release.sh").is_file(), (
        "scripts/release.sh manquant (lot B, spec 2026-12-06 §4)"
    )
    return r


@pytest.fixture(autouse=True)
def gh_bouchon(tmp_path):
    """Bouchon gh : tout appel GitHub échoue (exit 99), jamais d'appel réel."""
    bindir = tmp_path / "fakebin"
    bindir.mkdir()
    stub = bindir / "gh"
    stub.write_text('#!/bin/sh\necho "gh: interdit dans les tests" >&2\nexit 99\n')
    stub.chmod(0o755)
    return str(bindir)


def run_release(repo, *args, gh_bindir):
    """Lance release.sh du dépôt fixture avec le bouchon gh en tête de PATH."""
    env = {**os.environ, "PATH": f"{gh_bindir}:{os.environ.get('PATH', '')}"}
    return subprocess.run(
        ["bash", str(repo / "scripts" / "release.sh"), *args],
        cwd=repo,
        env=env,
        capture_output=True,
        text=True,
        stdin=subprocess.DEVNULL,
    )


def log_lines(repo):
    return git(repo, "log", "--oneline").stdout.count("\n")


def test_sans_version_refuse_usage(repo, gh_bouchon):
    res = run_release(repo, gh_bindir=gh_bouchon)
    assert res.returncode != 0
    assert "X.Y.Z" in res.stderr + res.stdout


def test_depot_modifie_refuse(repo, gh_bouchon):
    (repo / "base.txt").write_text("modifié\n")
    res = run_release(repo, "9.9.9", gh_bindir=gh_bouchon)
    out = res.stderr + res.stdout
    assert res.returncode != 0
    assert "non commitées" in out
    # refus avant toute action : pas de commit, pas de tag, VERSION intacte
    assert log_lines(repo) == 1
    assert (repo / "server" / "VERSION").read_text().strip() == "0.0.0"
    assert "v9.9.9" not in git(repo, "tag").stdout


@pytest.mark.parametrize("version", ["1.2", "1.2.3.4", "v1.2.3", "1.2.3-rc1", "abc"])
def test_version_mal_formee_refusee(repo, gh_bouchon, version):
    res = run_release(repo, version, gh_bindir=gh_bouchon)
    out = res.stderr + res.stdout
    assert res.returncode != 0
    assert "X.Y.Z" in out
    assert log_lines(repo) == 1
    assert (repo / "server" / "VERSION").read_text().strip() == "0.0.0"


def test_tag_local_existant_refuse(repo, gh_bouchon):
    git(repo, "tag", "v9.9.9")
    res = run_release(repo, "9.9.9", gh_bindir=gh_bouchon)
    out = res.stderr + res.stdout
    assert res.returncode != 0
    assert "existe déjà" in out
    assert "local" in out
    assert log_lines(repo) == 1
    assert (repo / "server" / "VERSION").read_text().strip() == "0.0.0"


def test_tag_existant_sur_origin_refuse(repo, gh_bouchon):
    git(repo, "tag", "v9.9.9")
    git(repo, "push", "-q", "origin", "v9.9.9")  # remote bare local, pas réseau
    git(repo, "tag", "-d", "v9.9.9")  # le tag n'existe plus que sur origin
    res = run_release(repo, "9.9.9", gh_bindir=gh_bouchon)
    out = res.stderr + res.stdout
    assert res.returncode != 0
    assert "existe déjà" in out
    assert "origin" in out
    assert log_lines(repo) == 1
    assert (repo / "server" / "VERSION").read_text().strip() == "0.0.0"
