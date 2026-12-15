#!/bin/bash
# check_release_tag.sh — refuse a release tag that the bundle it builds will not carry.
#
#   scripts/release/check_release_tag.sh <tag> [path/to/build_app.sh]
#
# Prints the version on success. The release workflow runs this first, before a runner minute or a
# signature is spent, because every name downstream derives from the bundle — the DMG, the GitHub asset,
# the appcast enclosure URL — while the tag is the one name a human types. A tag that disagrees with the
# bundle produces a release page for one version carrying a DMG named for another, and update_appcast.sh
# then builds its enclosure URL from the bundle and finds no such asset.
#
# Read with sed rather than PlistBuddy because the version lives in build_app.sh's heredoc, not in a plist
# file, and that file is the only place a version is typed (CLAUDE.md, Conventions). build_dmg.sh and
# update_appcast.sh keep their own copies of the SNAPSHOT and CFBundleVersion checks: they guard paths
# that do not go through a tag.
set -euo pipefail

fail() { echo "❌ $1" >&2; exit 1; }

TAG="${1:?usage: check_release_tag.sh <tag> [build_app.sh]}"
SRC="${2:-$(cd "$(dirname "$0")/../.." && pwd)/build_app.sh}"
[ -f "$SRC" ] || fail "not found: $SRC"

key() { sed -n "s:.*<key>$1</key>[[:space:]]*<string>\([^<]*\)</string>.*:\1:p" "$SRC" | head -1; }
SHORT="$(key CFBundleShortVersionString)"
BUNDLE="$(key CFBundleVersion)"
[ -n "$SHORT" ] && [ -n "$BUNDLE" ] || fail "could not read both version keys from $SRC"

case "$SHORT" in
    *-SNAPSHOT) fail "$SRC is at $SHORT — a SNAPSHOT cannot be released; set both keys to the release number" ;;
esac
# Sparkle compares CFBundleVersion, so the two disagreeing burns the number the next release wants.
[ "$SHORT" = "$BUNDLE" ] || fail "CFBundleShortVersionString ($SHORT) != CFBundleVersion ($BUNDLE)"
[ "$TAG" = "v$SHORT" ] || fail "tag $TAG does not match the version in $SRC (v$SHORT)"

echo "$SHORT"
