#!/bin/bash
# open_appcast_pr.sh — put the appcast.xml that update_appcast.sh just spliced on a branch, and open a PR.
#
#   GH_TOKEN=... GITHUB_REPOSITORY=owner/repo scripts/release/open_appcast_pr.sh <tag>
#
# Run from a checkout of main (APPCAST_REPO_ROOT overrides the location, for tests). A PR and never a push:
# changes reach main only by a merged PR (main's ruleset requires one, and so does the maintainer). That
# makes the merge the last human gate — SUFeedURL serves appcast.xml raw from main, so the merge IS the
# moment every installed copy is offered the update.
#
# The commit is made through the contents API rather than git push so that GitHub signs it, which the
# ruleset's required_signatures needs. Whether GitHub counts it as verified is reported, not assumed.
# stdout carries only "verified=<true|false>"; everything else goes to stderr.
set -euo pipefail

fail() { echo "❌ $1" >&2; exit 1; }

ROOT="${APPCAST_REPO_ROOT:-$(cd "$(dirname "$0")/../.." && pwd)}"
cd "$ROOT"
TAG="${1:?usage: open_appcast_pr.sh <tag>}"
REPO="${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is not set}"
BRANCH="release/appcast-$TAG"
MSG="chore(release): add $TAG to the Sparkle appcast"

if git diff --quiet -- appcast.xml; then fail "appcast.xml is unchanged — update_appcast.sh has not run"; fi
BASE="$(git rev-parse HEAD)"
BLOB="$(git rev-parse HEAD:appcast.xml)"

gh api -X POST "repos/$REPO/git/refs" -f ref="refs/heads/$BRANCH" -f sha="$BASE" >/dev/null \
    || fail "could not create branch $BRANCH — left over from an earlier run? Delete it and re-run the job"

CONTENT="$(mktemp)"
trap 'rm -f "$CONTENT"' EXIT
base64 < appcast.xml | tr -d '\n' > "$CONTENT"
COMMIT="$(gh api -X PUT "repos/$REPO/contents/appcast.xml" \
    -f message="$MSG" -f branch="$BRANCH" -f sha="$BLOB" -F content=@"$CONTENT" --jq .commit.sha)" \
    || fail "could not commit appcast.xml to $BRANCH"
VERIFIED="$(gh api "repos/$REPO/commits/$COMMIT" --jq .commit.verification.verified)" \
    || fail "committed $COMMIT to $BRANCH but could not read its verification status"

gh pr create --repo "$REPO" --base main --head "$BRANCH" --title "$MSG" --body "Adds $TAG to \`appcast.xml\`, signed in CI by the Appcast workflow.

**Merging publishes $TAG to every installed copy**: SUFeedURL serves this file raw from \`main\`. Check the item's version, length and notes before merging." >&2 \
    || fail "could not open the PR from $BRANCH — is \"Allow GitHub Actions to create and approve pull requests\" on? The branch exists; open the PR from it by hand"

if [ "$VERIFIED" != "true" ]; then
    echo "::warning::commit $COMMIT is not verified; main's ruleset requires signed commits, so the PR may need an admin decision" >&2
fi
echo "verified=$VERIFIED"
