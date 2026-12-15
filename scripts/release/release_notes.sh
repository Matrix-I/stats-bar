#!/bin/bash
# release_notes.sh — write a published release's body to a file, refusing a blank one.
#
#   GH_TOKEN=... GITHUB_REPOSITORY=owner/repo scripts/release/release_notes.sh <tag> <out-file>
#
# The body becomes the appcast item's <description> and is the page its Changelog button opens
# (CLAUDE.md, Cutting a release: "the notes body is not optional"). Judged by content, not size: gh's
# --jq prints a newline for an empty or null body, so the file is never empty even when the notes are.
set -euo pipefail

fail() { echo "❌ $1" >&2; exit 1; }

TAG="${1:?usage: release_notes.sh <tag> <out-file>}"
OUT="${2:?usage: release_notes.sh <tag> <out-file>}"
REPO="${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is not set}"

gh release view "$TAG" --repo "$REPO" --json body --jq .body > "$OUT" \
    || fail "could not read the body of release $TAG"
grep -q '[^[:space:]]' "$OUT" || fail "release $TAG has an empty body — write its notes, then re-run the Appcast workflow"
