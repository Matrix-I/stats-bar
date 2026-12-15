#!/bin/bash
# check_previous_identity.sh — compare a freshly built StatsBar.app with the newest published release.
#
#   GH_TOKEN=... GITHUB_REPOSITORY=owner/repo scripts/release/check_previous_identity.sh <new StatsBar.app> [exclude-tag]
#
# The comparison itself, and why it matters, is in check_signing_continuity.sh. This wrapper only fetches
# the other side: the DMG users actually installed last, read straight off its GitHub release, not a local
# build that may never have shipped. Drafts and pre-releases are skipped because nobody installed them.
#
# exclude-tag exists for appcast.yml, which runs AFTER the new release is published: there the newest
# published release is the one under test, and comparing it with itself would pass every time.
set -euo pipefail

fail() { echo "❌ $1" >&2; exit 1; }

NEW_APP="${1:?usage: check_previous_identity.sh <new StatsBar.app> [exclude-tag]}"
EXCLUDE="${2:-}"
REPO="${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is not set}"
HERE="$(cd "$(dirname "$0")" && pwd)"

# Newest first; the first tag that is not the excluded one. grep -v exits 1 on no output, hence || true —
# the emptiness is judged on the next line, with a message.
PREV_TAG="$(gh release list --repo "$REPO" --exclude-drafts --exclude-pre-releases --limit 5 \
    --json tagName --jq '.[].tagName' | { grep -vxF -- "${EXCLUDE:-/no-tag/}" || true; } | head -1)"
[ -n "$PREV_TAG" ] || fail "no published release found in $REPO to compare against (excluding '${EXCLUDE}')"

WORK="$(mktemp -d)"
MOUNT="$WORK/mnt"
cleanup() { hdiutil detach "$MOUNT" -quiet 2>/dev/null || true; rm -rf "$WORK"; }
trap cleanup EXIT
mkdir -p "$MOUNT"

gh release download "$PREV_TAG" --repo "$REPO" -p "StatsBar-$PREV_TAG.dmg" -D "$WORK" \
    || fail "could not download StatsBar-$PREV_TAG.dmg from release $PREV_TAG"
hdiutil attach "$WORK/StatsBar-$PREV_TAG.dmg" -mountpoint "$MOUNT" -nobrowse -readonly -quiet \
    || fail "could not mount StatsBar-$PREV_TAG.dmg"

echo "🔍 Comparing $NEW_APP with the app shipped in $PREV_TAG ..."
"$HERE/check_signing_continuity.sh" "$NEW_APP" "$MOUNT/StatsBar.app"
