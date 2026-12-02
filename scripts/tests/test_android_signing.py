"""Offline contract tests: fake apksigner, no real signing credentials."""
from __future__ import annotations

import base64
import os
from pathlib import Path
import shutil
import stat
import subprocess

import pytest

ROOT = Path(__file__).resolve().parents[2]
CERT = "ab" * 32


@pytest.fixture
def signing(tmp_path):
    scripts = tmp_path / "scripts"
    scripts.mkdir()
    script = scripts / "android_ci_signing.sh"
    shutil.copyfile(ROOT / "scripts/android_ci_signing.sh", script)
    dest = tmp_path / "app" / "android" / "app"
    dest.mkdir(parents=True)
    fake_bin = tmp_path / "bin"
    fake_bin.mkdir()
    apksigner = fake_bin / "apksigner"
    apksigner.write_text(
        '#!/bin/sh\nprintf "%s\\n" "$FAKE_SIGNER_REPORT"\nexit "${FAKE_SIGNER_EXIT:-0}"\n'
    )
    apksigner.chmod(0o755)
    apk = tmp_path / "test.apk"
    apk.write_bytes(b"not-a-real-apk")
    env = dict(os.environ, PATH=f"{fake_bin}:{os.environ['PATH']}")
    for key in ("TAPITASK_KEYSTORE_B64", "TAPITASK_KEY_PROPERTIES",
                "TAPITASK_SIGNING_CERT_SHA256", "GITHUB_ACTIONS"):
        env.pop(key, None)
    env.update(TAPITASK_SIGNING_CERT_SHA256=CERT, GITHUB_ACTIONS="true",
               FAKE_SIGNER_REPORT=f"Signer #1 certificate DN: CN=Release\n"
                                  f"Signer #1 certificate SHA-256 digest: {CERT}")
    env.pop("FAKE_SIGNER_EXIT", None)

    def call(*args, **overrides):
        return subprocess.run(["bash", str(script), *map(str, args)],
                              env={**env, **overrides}, text=True,
                              capture_output=True, check=False)

    return call, apk, dest


def test_restore_refuses_missing_or_invalid_inputs(signing):
    call, _, dest = signing
    assert call("restore").returncode != 0
    assert call("restore", TAPITASK_KEYSTORE_B64="not-base64!",
                TAPITASK_KEY_PROPERTIES="keyAlias=test").returncode != 0
    assert not (dest / "tapitask-release.jks").exists()
    assert not list(dest.glob(".signing-*"))


def test_restore_uses_private_files_without_echoing_secrets(signing):
    call, _, dest = signing
    props = "keyAlias=test\nstorePassword=synthetic-password\nkeyPassword=synthetic-password"
    result = call("restore", TAPITASK_KEYSTORE_B64=base64.b64encode(b"dummy-keystore").decode(),
                  TAPITASK_KEY_PROPERTIES=props)
    assert result.returncode == 0, result.stderr
    assert "synthetic-password" not in result.stdout + result.stderr
    assert (dest / "tapitask-release.jks").read_bytes() == b"dummy-keystore"
    assert (dest / "key.properties").read_text().strip() == props
    for name in ("tapitask-release.jks", "key.properties"):
        assert stat.S_IMODE((dest / name).stat().st_mode) == 0o600


def test_verify_requires_pinned_non_debug_certificate(signing):
    call, apk, _ = signing
    assert call("verify", apk).returncode == 0
    assert call("verify", apk, TAPITASK_SIGNING_CERT_SHA256="cd" * 32).returncode != 0
    assert call("verify", apk, TAPITASK_SIGNING_CERT_SHA256="").returncode != 0
    assert call("verify", apk, FAKE_SIGNER_EXIT="1").returncode != 0
    debug = f"Signer #1 certificate DN: CN=Android Debug, O=Android\nSigner #1 certificate SHA-256 digest: {CERT}"
    assert call("verify", apk, FAKE_SIGNER_REPORT=debug).returncode != 0
