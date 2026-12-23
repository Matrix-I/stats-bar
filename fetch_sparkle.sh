#!/bin/bash
# fetch_sparkle.sh — downloads the pinned Sparkle release and vendors it into the repo:
#   Frameworks/Sparkle.framework   — embedded into StatsBar.app and linked at build time
#   .sparkle-tools/                — generate_keys / sign_update / generate_appcast (release-time)
#
# Both paths are .gitignored: the ~15 MB framework/tools are reproducibly re-fetched here instead of
# committed. build_app.sh calls this so a fresh checkout builds without any manual setup. Idempotent —
# it no-ops when the pinned release is already present, so normal rebuilds don't hit the network.
#
# The archive is checked against SPARKLE_SHA256 before anything is unpacked, because what is in it reaches
# every user (the framework ships inside the app) and runs with the Sparkle private key (sign_update, in
# appcast.yml). A release asset can be replaced under the same URL; the version alone would not notice.
#
# To move to another Sparkle release, change SPARKLE_VERSION and SPARKLE_SHA256 together:
#   1. Read the hash GitHub recorded when the asset was uploaded, from the API and not from a download:
#        gh api repos/sparkle-project/Sparkle/releases/tags/<version> \
#          --jq '.assets[] | select(.name == "Sparkle-<version>.tar.xz") | .digest'
#      The release page shows the same value beside the asset. Drop the "sha256:" prefix.
#   2. Set both lines below and run this script. It downloads the archive and refuses it unless it has
#      that hash.
# Both the digest and the download come from GitHub's copy of the asset. So the pin catches an asset
# replaced later, or a download tampered with on the way; it does not catch an asset that was already bad
# when the hash was taken.
# On a mismatch, never paste the hash the error prints into the pin: that approves whatever was served.
# Find out why the two differ first.

set -euo pipefail
cd "$(dirname "$0")"

SPARKLE_VERSION="2.9.4"
SPARKLE_SHA256="ce89daf967db1e1893ed3ebd67575ed82d3902563e3191ca92aaec9164fbdef9"
FRAMEWORK="Frameworks/Sparkle.framework"
# Names the release both directories came from. Inside an ignored directory, so git never sees it and
# ci.yml's cache of the two directories carries it along. It records what this script did, for the skip
# below; it is not proof of the contents, since whoever can change those can write this file as well.
STAMP=".sparkle-tools/.vendored"
PINNED="$SPARKLE_VERSION $SPARKLE_SHA256"

if [ "$(cat "$STAMP" 2>/dev/null)" = "$PINNED" ] && [ -d "$FRAMEWORK" ] && [ -x ".sparkle-tools/sign_update" ] \
    && [ -x ".sparkle-tools/generate_keys" ] && [ -x ".sparkle-tools/generate_appcast" ]; then
    exit 0   # the pinned release is already vendored
fi

echo "⬇️  Fetching Sparkle $SPARKLE_VERSION (one-time; ~15 MB) ..."
URL="https://github.com/sparkle-project/Sparkle/releases/download/${SPARKLE_VERSION}/Sparkle-${SPARKLE_VERSION}.tar.xz"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

if ! curl -fsSL --connect-timeout 30 --max-time 600 -o "$TMP/sparkle.tar.xz" "$URL"; then
    echo "❌ could not download $URL — nothing was changed" >&2
    exit 1
fi
ACTUAL="$(shasum -a 256 "$TMP/sparkle.tar.xz" | cut -d ' ' -f 1)"
if [ "$ACTUAL" != "$SPARKLE_SHA256" ]; then
    echo "❌ SHA-256 mismatch for $URL — not unpacked, nothing was changed" >&2
    echo "   pinned:     $SPARKLE_SHA256" >&2
    echo "   downloaded: $ACTUAL" >&2
    exit 1
fi
tar -xJf "$TMP/sparkle.tar.xz" -C "$TMP"

# The stamp goes first and comes back last, so a run interrupted in between is fetched again instead of
# being taken for complete. The old tools are removed rather than overwritten: macOS caches a signed
# binary's signature by file, and can kill one that was rewritten in place.
mkdir -p Frameworks .sparkle-tools
rm -f "$STAMP" .sparkle-tools/generate_keys .sparkle-tools/sign_update .sparkle-tools/generate_appcast
rm -rf "$FRAMEWORK"
cp -R "$TMP/Sparkle.framework" "$FRAMEWORK"
cp "$TMP/bin/generate_keys" "$TMP/bin/sign_update" "$TMP/bin/generate_appcast" .sparkle-tools/
echo "$PINNED" > "$STAMP"

echo "✅ Sparkle $SPARKLE_VERSION vendored into $FRAMEWORK and .sparkle-tools/"
