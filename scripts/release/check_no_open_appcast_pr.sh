#!/bin/bash
# check_no_open_appcast_pr.sh — refuse to build an appcast PR while an earlier one is still open.
#
#   GH_TOKEN=... GITHUB_REPOSITORY=owner/repo scripts/release/check_no_open_appcast_pr.sh
#
# appcast.yml checks out main, splices one item directly under the APPCAST_ITEMS marker, and opens
# release/appcast-<tag>. An appcast PR that is open but not yet merged is invisible from main, so a second
# published release would splice at the very same line and open a second PR. Whichever merges second then
# conflicts, and the conflict is resolved by hand-editing appcast.xml — the one file served raw to every
# installed copy — outside update_appcast.sh, so none of its checks (duplicate version, newest version,
# well-formed XML) run on the result. One appcast PR at a time keeps every item on the scripted path: merge
# or close the open one, then re-run the Appcast workflow for the next release.
#
# A separate script rather than a mode of open_appcast_pr.sh because it has to run BEFORE anything is
# signed or the Sparkle key is written, while open_appcast_pr.sh runs last and starts by demanding a
# spliced appcast.xml. stdout carries only the success line; refusals go to stderr.
set -euo pipefail

fail() { echo "❌ $1" >&2; exit 1; }

REPO="${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is not set}"
PREFIX="release/appcast-"

# Fetched and filtered as separate statements: as one pipeline, a failed gh call would look exactly like
# an empty list, and "could not ask" must never read as "nothing is open". The limit is far above any
# realistic number of open PRs; gh's default of 30 could hide an appcast PR behind other open work.
LIST="$(gh pr list --repo "$REPO" --state open --limit 1000 --json headRefName,url \
    --jq '.[] | "\(.headRefName)\t\(.url)"')" \
    || fail "could not list open pull requests in $REPO — refusing rather than risk a second appcast PR"

# A prefix match on the branch name: a branch that merely contains the string elsewhere is not ours.
PENDING="$(printf '%s\n' "$LIST" | awk -F '\t' -v p="$PREFIX" 'index($1, p) == 1 { print "   " $1 "  " $2 }')"
if [ -n "$PENDING" ]; then
    fail "an appcast PR is still open — merge or close it, then re-run this workflow:
$PENDING"
fi
echo "✅ no open ${PREFIX}* pull request"
