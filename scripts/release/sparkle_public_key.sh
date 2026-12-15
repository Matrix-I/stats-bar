#!/bin/bash
# sparkle_public_key.sh — print the Sparkle EdDSA public key that belongs to an exported private key file.
#
#   scripts/release/sparkle_public_key.sh <private-key-file>      (OPENSSL=/path/to/openssl to choose one)
#
# update_appcast.sh needs this on its SPARKLE_ED_KEY_FILE path. There, sign_update --verify derives the
# public key from the same private key it signed with, so it only proves the signature matches the file —
# never that the shipped app can check it. The app checks against the SUPublicEDKey baked into its
# Info.plist, so a key file from the wrong machine or an old key pair signs "successfully" and every
# installed copy then rejects the update as improperly signed. The keychain path compares against
# `generate_keys -p`; a key file has no such tool, so the public half is derived here instead.
#
# Formats, by decoded length:
#   32 bytes  the Ed25519 seed (what Sparkle 2's generate_keys -x exports for keys it created). The public
#             key is derived by wrapping the seed in a PKCS#8 DER header and letting OpenSSL compute it.
#   64 bytes  seed followed by public key (libsodium's layout): the public key is the trailing 32 bytes.
#   96 bytes  Sparkle's legacy layout, 64-byte private key followed by the 32-byte public key: trailing 32.
#             From memory and not verified against a real legacy export — a wrong guess cannot ship
#             anything, because the result is only ever compared with SUPublicEDKey and a mismatch stops
#             the release.
#
# OpenSSL 3 or later is required. macOS ships LibreSSL 3.3.6 as /usr/bin/openssl, which cannot derive an
# Ed25519 public key; the runner has Homebrew's `openssl` formula (3.x or later), and the workflow passes it in.
set -euo pipefail

fail() { echo "❌ $1" >&2; exit 1; }

KEY_FILE="${1:?usage: sparkle_public_key.sh <private-key-file>}"
OPENSSL="${OPENSSL:-openssl}"
[ -f "$KEY_FILE" ] || fail "key file not found: $KEY_FILE"
case "$("$OPENSSL" version 2>/dev/null || true)" in
    "OpenSSL "[3-9]*|"OpenSSL "[1-9][0-9]*) ;;
    *) fail "$OPENSSL is not OpenSSL 3 or later, which Ed25519 key derivation needs — set OPENSSL" ;;
esac

# The 32-byte case writes the private seed into $TMP as DER; umask keeps it readable by this user only.
umask 077
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
tr -d '[:space:]' < "$KEY_FILE" | base64 --decode > "$TMP/raw" 2>/dev/null \
    || fail "$KEY_FILE is not base64"
LEN="$(wc -c < "$TMP/raw" | tr -d '[:space:]')"

case "$LEN" in
    32)
        # PKCS#8 PrivateKeyInfo for Ed25519 (RFC 8410): 30 2e 02 01 00 30 05 06 03 2b 65 70 04 22 04 20,
        # written in octal because bash 3.2's printf has no portable \x escape.
        printf '\060\056\002\001\000\060\005\006\003\053\145\160\004\042\004\040' > "$TMP/der"
        cat "$TMP/raw" >> "$TMP/der"
        "$OPENSSL" pkey -inform DER -in "$TMP/der" -pubout -outform DER -out "$TMP/pub.der" 2>/dev/null \
            || fail "OpenSSL rejected the key in $KEY_FILE"
        tail -c 32 "$TMP/pub.der" > "$TMP/pub"
        ;;
    64|96) tail -c 32 "$TMP/raw" > "$TMP/pub" ;;
    *) fail "unexpected key length $LEN bytes in $KEY_FILE (want 32, 64 or 96)" ;;
esac

base64 < "$TMP/pub" | tr -d '\n'
echo
