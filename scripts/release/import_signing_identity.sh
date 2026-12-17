#!/bin/bash
# import_signing_identity.sh — put the StatsBar Local signing identity into a throwaway keychain on a CI
# runner, so build_app.sh finds it exactly as it does on a developer machine.
#
#   CI=true P12_BASE64=... P12_PASSWORD=... scripts/release/import_signing_identity.sh <keychain-path>
#
# build_app.sh looks the identity up by name with `security find-identity -p codesigning` and signs with
# whatever it finds, falling back to ad-hoc when nothing matches; build_dmg.sh then refuses an ad-hoc
# bundle. So the job of this script is only to make that lookup succeed: create a keychain, import the
# .p12 (certificate AND private key — a bare certificate is not an identity), let codesign use the key
# without a UI prompt (set-key-partition-list; a runner has nobody to click "Allow"), and put the keychain
# on the search list.
#
# It refuses to run unless CI=true because it rewrites the user's keychain search list, which on a
# developer machine would hide their login keychain from every tool until repaired by hand. Every refusal
# happens before anything is created. The .p12 is written with umask 077 and removed on exit; neither
# secret is ever echoed.
set -euo pipefail

fail() { echo "❌ $1" >&2; exit 1; }

KC="${1:?usage: import_signing_identity.sh <keychain-path>}"
[ "${CI:-}" = "true" ] || fail "refusing to run outside CI (CI=true): this rewrites the keychain search list"
[ -n "${P12_BASE64:-}" ] || fail "P12_BASE64 is empty — is the SIGN_CERT_P12_BASE64 secret set on the release environment?"
[ -n "${P12_PASSWORD:-}" ] || fail "P12_PASSWORD is empty — is the SIGN_CERT_PASSWORD secret set on the release environment?"
IDENTITY="${STATSBAR_SIGN_IDENTITY:-StatsBar Local}"

umask 077
P12="$(mktemp)"
trap 'rm -f "$P12"' EXIT
printf '%s' "$P12_BASE64" | base64 --decode > "$P12" || fail "P12_BASE64 is not valid base64"
[ -s "$P12" ] || fail "P12_BASE64 decoded to nothing"

# A random password for a keychain that lives for one job; it only has to be consistent within this run.
KC_PASSWORD="$(openssl rand -hex 24)"
security create-keychain -p "$KC_PASSWORD" "$KC"
security set-keychain-settings -lut 21600 "$KC"
security unlock-keychain -p "$KC_PASSWORD" "$KC"
# -f pkcs12 is required: mktemp gives the file no extension, so `security` cannot infer the format and
# fails with "Unknown format in import", which would read as a wrong password.
security import "$P12" -f pkcs12 -k "$KC" -P "$P12_PASSWORD" -T /usr/bin/codesign >/dev/null \
    || fail "security import rejected the .p12 (wrong password, or not a PKCS#12 file)"
security set-key-partition-list -S apple-tool:,apple: -s -k "$KC_PASSWORD" "$KC" >/dev/null
# Prepend, keeping the existing list: build tools may still need the runner's own keychains. Paths on a
# runner contain no spaces, so word splitting of the list is safe here.
EXISTING="$(security list-keychains -d user | sed 's/^[[:space:]]*"\(.*\)"$/\1/')"
# shellcheck disable=SC2086
security list-keychains -d user -s "$KC" $EXISTING

# The same match build_app.sh makes (it deliberately does not use -v: a self-signed cert is not trusted
# as a root, and codesign does not need it to be). Failing here names the problem; failing later would
# surface as build_dmg.sh's ad-hoc refusal, which points at the wrong fix.
security find-identity -p codesigning "$KC" | grep -qF "\"$IDENTITY\"" \
    || fail "the .p12 holds no code-signing identity named \"$IDENTITY\""
echo "🔏 Imported signing identity \"$IDENTITY\" into $KC"
