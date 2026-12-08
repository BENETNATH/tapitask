"""JWT_SECRET length guard, tested in a subprocess: the guard runs at import.

The production exception path is controlled by the orthogonal TEST_ENV marker
(exact value "1"), never by the secret's content (audit run-2,
tapitask.config.jwt_secret.test_prefix_bypass).
"""

from __future__ import annotations

import os
import subprocess
import sys

import pytest

SERVER_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def _import_config(extra_env: dict[str, str]) -> subprocess.CompletedProcess:
    env = {k: v for k, v in os.environ.items() if k not in ("JWT_SECRET", "TEST_ENV")}
    env.update(extra_env)
    env["PYTHONPATH"] = SERVER_DIR
    return subprocess.run(
        [sys.executable, "-c", "import app.config"],
        cwd=SERVER_DIR,
        env=env,
        capture_output=True,
        text=True,
    )


def test_short_secret_rejected_without_test_env():
    r = _import_config({"JWT_SECRET": "short-secret"})
    assert r.returncode != 0
    assert "RuntimeError" in r.stderr


def test_short_secret_accepted_with_test_env():
    r = _import_config({"JWT_SECRET": "short-secret", "TEST_ENV": "1"})
    assert r.returncode == 0, r.stderr


def test_test_prefix_alone_is_not_a_bypass():
    # regression: "test-abc" (7 chars of payload) must be rejected in prod
    r = _import_config({"JWT_SECRET": "test-abc"})
    assert r.returncode != 0
    assert "RuntimeError" in r.stderr


def test_32_byte_secret_accepted_without_test_env():
    r = _import_config({"JWT_SECRET": "a" * 32})
    assert r.returncode == 0, r.stderr


def test_webhook_allowed_hosts_default_empty_list():
    """WEBHOOK_ALLOWED_HOSTS passe par _parse_csv comme CORS_ORIGINS /
    TRUSTED_PROXIES — défaut (env absente) → [] (pas [''])."""
    env = {
        k: v
        for k, v in os.environ.items()
        if k not in ("JWT_SECRET", "TEST_ENV", "WEBHOOK_ALLOWED_HOSTS")
    }
    env.update({"JWT_SECRET": "a" * 32})
    env["PYTHONPATH"] = SERVER_DIR
    r = subprocess.run(
        [
            sys.executable,
            "-c",
            "import app.config as c; print(c.settings.WEBHOOK_ALLOWED_HOSTS)",
        ],
        cwd=SERVER_DIR,
        env=env,
        capture_output=True,
        text=True,
    )
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() == "[]", r.stdout


def test_cors_origins_csv_stripped():
    """M4 (prod4) : CORS_ORIGINS passe par _parse_csv — "a, b" → ["a", "b"]
    (espaces stripés, vides écartés), pas ["a", " b"]."""
    env = {k: v for k, v in os.environ.items() if k not in ("JWT_SECRET", "TEST_ENV")}
    env.update(
        {"JWT_SECRET": "a" * 32, "CORS_ORIGINS": "http://a.com, http://b.com,  "}
    )
    env["PYTHONPATH"] = SERVER_DIR
    r = subprocess.run(
        [
            sys.executable,
            "-c",
            "import app.config as c; print(c.settings.CORS_ORIGINS)",
        ],
        cwd=SERVER_DIR,
        env=env,
        capture_output=True,
        text=True,
    )
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() == "['http://a.com', 'http://b.com']", r.stdout


def _print_disable_registration(
    extra_env: dict[str, str],
) -> subprocess.CompletedProcess:
    env = {
        k: v
        for k, v in os.environ.items()
        if k not in ("JWT_SECRET", "TEST_ENV", "DISABLE_REGISTRATION")
    }
    env.update(extra_env)
    env["PYTHONPATH"] = SERVER_DIR
    return subprocess.run(
        [
            sys.executable,
            "-c",
            "import app.config as c; print(c.settings.DISABLE_REGISTRATION)",
        ],
        cwd=SERVER_DIR,
        env=env,
        capture_output=True,
        text=True,
    )


def test_disable_registration_default_false():
    """Spec 2026-12-07 §3 : défaut false (compat solo selfhost inchangée)."""
    r = _print_disable_registration({"JWT_SECRET": "a" * 32})
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() == "False", r.stdout


@pytest.mark.parametrize("value", ["1", "true", "True", "TRUE", "yes", "Yes"])
def test_disable_registration_truthy_values(value):
    """Spec 2026-12-07 §3 : valeurs truthy true/1/yes (l'activation Docker
    prévue par la spec utilise « true »)."""
    r = _print_disable_registration(
        {"JWT_SECRET": "a" * 32, "DISABLE_REGISTRATION": value}
    )
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() == "True", r.stdout


@pytest.mark.parametrize("value", ["0", "false", "no", ""])
def test_disable_registration_falsy_values(value):
    r = _print_disable_registration(
        {"JWT_SECRET": "a" * 32, "DISABLE_REGISTRATION": value}
    )
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() == "False", r.stdout


def _import_with_purge(extra_env: dict[str, str]) -> subprocess.CompletedProcess:
    env = {
        k: v
        for k, v in os.environ.items()
        if k not in ("TEST_ENV", "PURGE_CHANGE_LOG_DAYS", "PURGE_TOMBSTONE_DAYS")
    }
    env.update({"JWT_SECRET": "a" * 32, **extra_env})
    env["PYTHONPATH"] = SERVER_DIR
    return subprocess.run(
        [sys.executable, "-c", "import app.config"],
        cwd=SERVER_DIR,
        env=env,
        capture_output=True,
        text=True,
    )


@pytest.mark.parametrize("var", ["PURGE_CHANGE_LOG_DAYS", "PURGE_TOMBSTONE_DAYS"])
@pytest.mark.parametrize("value", ["0", "-5"])
def test_purge_retention_below_one_day_rejected(var, value):
    """Une rétention de 0 jour ou moins purgerait au prochain cycle toutes les
    suppressions et tout le journal : refus au chargement de la config."""
    r = _import_with_purge({var: value})
    assert r.returncode != 0
    assert "RuntimeError" in r.stderr and var in r.stderr, r.stderr


def test_purge_retention_one_day_accepted():
    r = _import_with_purge({"PURGE_CHANGE_LOG_DAYS": "1", "PURGE_TOMBSTONE_DAYS": "1"})
    assert r.returncode == 0, r.stderr
