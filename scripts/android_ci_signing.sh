#!/usr/bin/env bash
# Never echo signing material. Run restore only in a disposable CI checkout.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
fail() { printf '%s\n' "$*" >&2; exit 1; }
normalize() { tr -d '[:space:]:' | tr '[:upper:]' '[:lower:]'; }
expected_fingerprint() {
    local expected
    expected=$(printf '%s' "${TAPITASK_SIGNING_CERT_SHA256:-}" | normalize)
    [[ "$expected" =~ ^[0-9a-f]{64}$ ]] ||
        fail "Missing or invalid TAPITASK_SIGNING_CERT_SHA256."
    printf '%s\n' "$expected"
}
apk_fingerprint() {
    local apk="$1" sdk signer report digest count
    [[ -f "$apk" ]] || fail "APK not found."
    if command -v apksigner >/dev/null 2>&1; then
        signer=$(command -v apksigner)
    else
        sdk=${ANDROID_SDK_ROOT:-${ANDROID_HOME:-}}
        [[ -n "$sdk" && -d "$sdk/build-tools" ]] ||
            fail "Set ANDROID_SDK_ROOT or install apksigner on PATH."
        signer=$(find "$sdk/build-tools" -type f -name apksigner | sort -V | tail -n 1)
        [[ -n "$signer" ]] || fail "Android apksigner not found."
    fi
    report=$(LC_ALL=C "$signer" verify --print-certs "$apk") ||
        fail "APK signature verification failed."
    if grep -qiE 'certificate DN:.*CN[[:space:]]*=[[:space:]]*Android Debug' <<< "$report"; then
        fail "Debug certificate is not an acceptable release signing identity."
    fi
    count=$(grep -cE '^Signer #[0-9]+ certificate SHA-256 digest:' <<< "$report" || true)
    [[ "$count" == 1 ]] || fail "Expected exactly one APK signer."
    digest=$(awk -F ': ' '/^Signer #1 certificate SHA-256 digest:/ {print $2}' <<< "$report" | normalize)
    [[ "$digest" =~ ^[0-9a-f]{64}$ ]] || fail "Invalid signer fingerprint."
    printf '%s\n' "$digest"
}
case "${1:-}" in
    restore)
        [[ "${GITHUB_ACTIONS:-}" == true ]] || fail "Restore is CI-only."
        expected_fingerprint >/dev/null
        [[ -n "${TAPITASK_KEYSTORE_B64:-}" && -n "${TAPITASK_KEY_PROPERTIES:-}" ]] ||
            fail "Missing Android release signing secrets."
        umask 077
        dest="$root/app/android/app"
        # Write to temporary files first; a failed decode must not leave
        # a partial keystore behind.
        ks=$(mktemp "$dest/.signing-keystore.XXXXXX")
        props=$(mktemp "$dest/.signing-properties.XXXXXX")
        trap 'rm -f -- "$ks" "$props"' EXIT
        printf '%s' "$TAPITASK_KEYSTORE_B64" | base64 --decode > "$ks"
        [[ -s "$ks" ]] || fail "Empty decoded keystore."
        printf '%s\n' "$TAPITASK_KEY_PROPERTIES" > "$props"
        mv -- "$ks" "$dest/tapitask-release.jks"
        mv -- "$props" "$dest/key.properties"
        ;;
    fingerprint)
        [[ "$#" == 2 ]] || fail "Usage: android_ci_signing.sh fingerprint APK"
        apk_fingerprint "$2"
        ;;
    verify)
        [[ "$#" == 2 ]] || fail "Usage: android_ci_signing.sh verify APK"
        expected=$(expected_fingerprint)
        actual=$(apk_fingerprint "$2")
        [[ "$actual" == "$expected" ]] || fail "APK signing certificate mismatch. Refusing publication."
        printf 'Verified APK signing certificate SHA-256: %s\n' "$actual"
        ;;
    *)
        fail "Usage: android_ci_signing.sh {restore|fingerprint APK|verify APK}"
        ;;
esac
