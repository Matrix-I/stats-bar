# Release Pipeline Implementation Plan
> **For agentic workers:** REQUIRED SUB-SKILL: subagent-driven-strict or executing-plans-strict. Tasks are `### Task N: <name>`; steps use `- [ ]`.

**Goal:** Pushing a `vX.Y.Z` tag builds, signs (with the existing `StatsBar Local` identity), checks and drafts a GitHub release with `StatsBar-vX.Y.Z.dmg` on a CI runner. Publishing that draft signs the DMG with the Sparkle EdDSA key and opens a PR that adds the item to `appcast.xml`. Neither key has to live on a developer machine, and nothing is committed to `main` except by merging a PR.
**Architecture:** Modeled on litty-terminal's `.github/workflows/release.yml`: tag trigger, signing secrets only in jobs bound to the `release` GitHub environment (required reviewer, `v*` tags + `main` only), a draft release that a human publishes. Two workflows: `release.yml` (tag → draft) and `appcast.yml` (`release: published` → PR). Decisions live in small bash scripts under `scripts/release/` so the workflows stay thin and the decisions can be tested.
**Tech Stack:** GitHub Actions (`macos-latest` for anything that touches codesign/hdiutil/PlistBuddy, `ubuntu-latest` for the release upload), bash 3.2-compatible scripts, `security`/`codesign`/`hdiutil`, OpenSSL 3 (Homebrew `openssl@3`, present on the macOS runner image), Sparkle 2.9.4 tools fetched by `fetch_sparkle.sh`, `gh`.
**Branch:** `feature/release-pipeline` (created; the pending `2.15.0` version bump is stashed as "v2.15.0 version bump (pending release)" and is NOT part of this branch).
**Plan review:** user-decided: round 2 fixes accepted by the user (2026-12-14); amendment (secret names, Task 6 checklist) Approved in amendment round 2; rejected: none

## Confirmed Requirements
1. Release is created as a **draft**; the user publishes it by hand.
2. Release notes come from the **draft's body**, which the user edits before publishing; the appcast job reads the published body with `gh release view` and uses it as `<description>`.
3. The appcast reaches `main` only through a **PR opened by the workflow** (`release/appcast-v<ver>`), which the user merges. User rule: always open a PR and merge it; never commit to `main` unless the user explicitly allows it. Ruleset "main" (id 19630699: PR + signed commits, Admin bypass only) stays unchanged.
4. The `release` environment has a **required reviewer** (the user) and deployment refs limited to tags `v*` and branch `main`.
5. Version bump and SNAPSHOT reopen stay manual.
6. The repository setting "Allow GitHub Actions to create and approve pull requests" is **turned on** by the user so `appcast.yml` can open the PR (off today: `gh api repos/Matrix-I/stats-bar/actions/permissions/workflow` → `can_approve_pull_request_reviews:false`). The user chose this (option B) knowing it also lets workflows approve PRs.

## Decision Log
- Draft + manual publish; notes from draft body; appcast via a workflow-opened PR, never a direct commit; env with required reviewer; Actions allowed to create PRs → decided by the user in this session (2026-12-13). Not posted: there is no ticket for this work. PR description line: "Release flow per user decision: draft release, notes from its body, appcast via PR, env-gated secrets; Actions may create PRs (user-accepted trade-off)."
- Secret names follow the secrets already created on the `release` environment (`SIGN_CERT_P12_BASE64`, `SIGN_CERT_PASSWORD`, `SPARKLE_ED_KEY`) rather than the names first planned; the environment exists but has no required reviewer or ref policy yet, which stays a user setup step (Task 6 checklist) → user approved executing the plan on 2026-12-14.

**Deviations after execution (whole-branch review rounds 1-2; the task snippets below show the first design and are superseded by the code):**
- `check_signing_continuity.sh` path mode verifies the new build's seal (`codesign --verify --deep --strict`) and that it satisfies the previous requirement (`-R=<req>`), not only text equality, because a requirement's text can be copied by any signer.
- The identity check runs inside `update_appcast.sh` (via `check_previous_identity.sh`, while the DMG is mounted), so the separate "Same identity" step in `appcast.yml` was removed; `appcast.yml` also refuses to run while another `release/appcast-*` PR is open (`check_no_open_appcast_pr.sh`).
- `release.yml` refuses a `workflow_dispatch` from any ref but `main` and uploads the DMG artifact only on a tag push.
- `APPCAST_ASSET_BASE_URL` (test-only) moves only the size check; the enclosure URL is always `https://github.com/...`.
- `update_appcast.sh` refuses a DMG whose file name is not `StatsBar-v<bundle version>.dmg` (a tag/bundle mismatch would let the identity check compare the DMG with itself); `check_signing_continuity.sh` fails with a message when a designated requirement cannot be read. Both added in a user-requested fix round after the review.
- `scripts/release/test.sh` has 54 tests, not 41, and covers the `check_previous_identity.sh` success path with ad-hoc fixtures and a `gh` stub.

## Scope Map
Invariant: **a release that reaches users is signed with the same designated requirement as the previous release, carries the version its tag names, and its appcast item is signed with the key whose public half is the shipped `SUPublicEDKey`.**
- Tag ↔ `build_app.sh` version keys → in (Task 1, `check_release_tag.sh`).
- Tagged commit not on `origin/main` (a local tag pushed from an unmerged branch; old CLAUDE.md step 3 guaranteed this by pushing main first) → in (Task 4, "Tagged commit is on main" step).
- Release published outside the tag workflow (local `build_dmg.sh` + `gh release create`) → in: `appcast.yml` runs on every published release and runs the continuity check against the previous published release before signing (Task 5). The local `update_appcast.sh` step is retired from the documented flow (Task 6), so the two cannot both splice the same release.
- Empty or whitespace-only release body reaching `<description>` → in (Task 5, `release_notes.sh`, tested).
- SNAPSHOT / mismatched `CFBundleVersion` reaching a tag → in (Task 1; `build_dmg.sh` and `update_appcast.sh` keep their own checks).
- Signing identity on the runner (ad-hoc fallback or a fresh same-name cert) → in (Task 3 continuity check; `build_dmg.sh`'s existing ad-hoc refusal stays).
- Sparkle key file path in `update_appcast.sh` skipping the `SUPublicEDKey` cross-check → in (Task 2). Also fixes the same gap for any local run with `SPARKLE_ED_KEY_FILE`.
- Keychain path of `update_appcast.sh` (local, interactive) → unchanged; still works as before.
- Draft release asset name ↔ tag → in (Task 4 release job check).
- Appcast item built from a release that is not the published one → in (Task 5 downloads the published asset; `update_appcast.sh` already compares the live asset size to the signed file).
- Pre-release / RC tags → out (follow-up: the tag pattern accepts only `vX.Y.Z`; StatsBar has never shipped an RC).
- Notarization → out (follow-up; there is no Developer ID, same as today).
- Version bump / SNAPSHOT reopen automation → out (user excluded, requirement 5).
- The `release` environment and its three secrets already exist (created by the user, 2026-12-14). Its required reviewer and ref policy, and turning on Actions PR creation → out of code; done by the user (or by Claude on the user's explicit yes) per Task 6's "Repository setup checklist" step, because they are repository settings. Secret values cannot be read back, so their format is confirmed by the user, not by code.
- Draft asset swapped by hand between draft and publish → out (follow-up: compare the published asset's sha256 with the build artifact's; the appcast continuity check still catches a different identity).

## Impact Map
- `update_appcast.sh`, `SPARKLE_ED_KEY_FILE` branch → callers: the new `appcast.yml`; any local operator using a key file → before: signs without checking the key against `SUPublicEDKey`, prints a warning / after: derives the public key and refuses a mismatch, and now needs OpenSSL 3 (`OPENSSL`) → intended (Task 2, tests `appcast: mismatched key file refused` and `appcast: matching key file passes the key check`).
- `update_appcast.sh` live-asset `curl` → gains `--max-time 30` → intended (Task 2; global rule "every external call has a timeout"; the new tests reach that curl).
- `update_appcast.sh`, keychain branch → unchanged (code not touched).
- `.github/workflows/ci.yml` build job → gains one step running `scripts/release/test.sh` → intended (Task 1).
- `build_app.sh`, `build_dmg.sh`, `fetch_sparkle.sh` → unchanged (called as-is by the workflow).

## Existing Data & States
- `appcast.xml` items up to v2.14.1 → untouched; the splice inserts below the marker as today → covered by `update_appcast.sh`'s existing logic; checked in the Task 6 end-to-end run (PR diff adds exactly one `<item>`).
- Releases v2.11.1+ signed `StatsBar Local` → the continuity check compares against the newest published release (v2.14.1 at first run) → Task 3 tests + Task 6 dry run.
- A rerun after a partial failure: branch `release/appcast-vX` left over → `open_appcast_pr.sh` refuses with a message naming the branch (tested, Task 5); a PR already merged → `update_appcast.sh` refuses the duplicate version.
- Draft release already exists for the tag on a workflow rerun → `gh release create` fails loudly ("already exists"); the operator deletes the draft and reruns. Documented in Task 6.

## Global Constraints
- Project rules: `CLAUDE.md` (comment density: why, at length; commit format `type(scope): summary` with prose bodies at 94 columns; the version lives only in `build_app.sh`; never `cd` into `Frameworks/`). Global rules: `~/.claude/CLAUDE.md`.
- Scripts run under macOS `/bin/bash` 3.2: no `mapfile`, no `${var,,}`, guard empty-array expansion under `set -u`.
- No secret value is ever echoed; key files are written with `umask 077` and removed by `trap`.
- No third-party actions in jobs that hold secrets: only `actions/checkout@v7`, `actions/cache@v6`, `actions/upload-artifact@v7`, `actions/download-artifact@v8` (all already used in this repo or in litty-terminal).
- Verification commands: `bash scripts/release/test.sh`; `./run_tests.sh`; `ruby -ryaml -e 'ARGV.each { |f| YAML.load_file(f) }' .github/workflows/*.yml`.
- Commit policy: commits only when the user asks. Each task ends with `Ready to commit:`; the executor does not run `git commit`.

## Technical Defaults
- Script directory `scripts/release/` — keeps release logic out of the repo root, which holds user-facing build scripts.
- Tests as a plain bash file `scripts/release/test.sh` run in CI's existing `build` job (it already has Sparkle cached, which the `update_appcast.sh` wiring tests need) — the repo has no shell test harness, and swift-testing cannot reach shell scripts.
- Ed25519 public key derived with OpenSSL 3 by wrapping the 32-byte seed in a PKCS#8 DER prefix; 64- and 96-byte key files take the trailing 32 bytes. LibreSSL (`/usr/bin/openssl`) is refused because it cannot derive Ed25519 keys at the version macOS ships (3.3.6). The 96-byte layout (legacy Sparkle) is from memory and **unverified**; a wrong guess fails loudly at the `SUPublicEDKey` comparison and publishes nothing.
- Continuity is judged on `codesign -d -r-`'s `designated =>` line (with or without the leading `# `), compared as text against the newest published release's app.
- The appcast commit is made through the contents API (not `git push`) so GitHub signs it and it can satisfy `required_signatures`. **Unverified** for this repo; the script reports `commit.verification.verified` and Task 6 checks it.
- Secret names: `SIGN_CERT_P12_BASE64`, `SIGN_CERT_PASSWORD`, `SPARKLE_ED_KEY` — environment secrets on `release`, not repository secrets.
- `workflow_dispatch` on `release.yml` runs build + sign + continuity only (no release), so the secrets can be proven before any tag exists.
- `gh` is stubbed in tests by a script on `PATH` (`$WORK/bin/gh`) whose behavior is chosen by `GH_STUB_*` env vars — the scripts' refusal branches are decided before any real API call, and the network paths stay e2e.
- The release job's DMG-name comparison stays inline in YAML: it is one string equality against `$GITHUB_REF_NAME`, and the same name is already derived and checked by `build_dmg.sh` and `check_release_tag.sh`; covered by the e2e run.
- Signed DMG artifact kept 7 days (`retention-days: 7`); it is public on a public repo and only needed between the two jobs.

## Risks & Rollback
- Self-signed identity fails to sign on the runner → `build_dmg.sh` refuses ad-hoc, the continuity check refuses anything else; nothing is published. Found by the Task 6 dry run. Revert: delete the workflows; the local flow is unchanged.
- Wrong Sparkle key in the secret → Task 2's check refuses before signing; nothing is published.
- Contents-API commit not counted as signed → the PR cannot merge under the ruleset; the admin decides (bypass merge, or re-commit locally and update the PR). Reported by `open_appcast_pr.sh` as `verified=false` plus a warning.
- Actions PR creation turned on (requirement 6) also lets any workflow approve PRs → accepted by the user; no workflow in this repo calls a review API; recorded in CLAUDE.md (Task 6). Revert: turn the setting off; `open_appcast_pr.sh` then fails at `gh pr create` after pushing the branch, and the user opens the PR from that branch by hand.
- Secrets exposure on a public repo → secrets only in the `release` environment with a required reviewer; jobs holding them run only on `v*` tags or `main`; no third-party actions there.
- Rollback of the whole change: revert the branch's commits; published releases are never modified by this code, and `appcast.xml` changes only through a PR the user merges.

### Task 1: Tag/version gate and the test harness
**Type:** feature · **Test level:** unit (bash)
**Files:** create `scripts/release/check_release_tag.sh`, create `scripts/release/test.sh`, modify `.github/workflows/ci.yml` (append a step to the `build` job after "Verify the bundle", currently ending at line 90).
**Interfaces:** Produces `scripts/release/check_release_tag.sh <tag> [build_app.sh]` → stdout: the version (e.g. `2.15.0`), exit 0; or a `❌` message on stderr, exit 1. Produces `scripts/release/test.sh` with helpers `expect_ok <name> <want-stdout> <cmd...>` and `expect_fail <name> <stderr-substring> <cmd...>`, later tasks insert sections above the `# ── summary` line.

- [x] Write the failing test: create `scripts/release/test.sh` (mode 755):

```bash
#!/bin/bash
# test.sh — tests for scripts/release/*, run by CI's build job and by hand:
#
#   bash scripts/release/test.sh
#
# These scripts decide whether a release may go out: the tag has to name the version the bundle carries,
# the signing identity has to be the one every installed copy's TCC grants are keyed to, and the Sparkle
# key has to be the one the shipped app trusts. Each of those failing ships something that installs fine
# and breaks only on users' machines, so each decision is pinned here rather than left to the workflow,
# where nothing could exercise it short of cutting a release.
#
# Plain bash rather than a framework: the repo has no shell test harness, and swift-testing cannot reach
# a shell script. The run fails when any case fails AND when no case ran at all, for the same reason
# ci.yml refuses a zero-test swift run.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
export OPENSSL="${OPENSSL:-openssl}"
# Checked up front: with LibreSSL every Ed25519 case below would fail with messages about the keys, not
# about the tool, and send the reader after the wrong problem.
case "$("$OPENSSL" version 2>/dev/null || true)" in
    "OpenSSL "[3-9]*|"OpenSSL "[1-9][0-9]*) ;;
    *) echo "test.sh needs OpenSSL 3+: set OPENSSL (e.g. \$(brew --prefix openssl)/bin/openssl)" >&2; exit 2 ;;
esac
# A stand-in for gh on PATH. Each script under test decides its refusals before any real API call, so the
# stub only has to answer the few calls that come first; GH_STUB_* variables choose each answer.
mkdir -p "$WORK/bin"
cat > "$WORK/bin/gh" <<'STUB'
#!/bin/bash
case "$1 $2" in
    "release list") printf '%s\n' "${GH_STUB_RELEASES-}" ;;
    "release view") printf '%s\n' "${GH_STUB_BODY-}" ;;
    "release download") [ "${GH_STUB_DOWNLOAD:-fail}" = ok ] || { echo "stub: download refused" >&2; exit 1; } ;;
    "api -X")
        case "$4" in
            */git/refs) [ "${GH_STUB_REF:-ok}" = ok ] || { echo "stub: Reference already exists" >&2; exit 1; } ;;
            */contents/*) [ "${GH_STUB_PUT:-ok}" = ok ] || { echo "stub: 409 sha does not match" >&2; exit 1; }
                          echo "c0ffee" ;;
            *) echo "stub: unexpected gh $*" >&2; exit 1 ;;
        esac ;;
    "api repos/"*) echo "${GH_STUB_VERIFIED:-true}" ;;
    "pr create") [ "${GH_STUB_PR:-ok}" = ok ] || { echo "stub: GitHub Actions is not permitted to create or approve pull requests" >&2; exit 1; }
                 echo "https://example.invalid/pull/1" ;;
    *) echo "stub: unexpected gh $*" >&2; exit 1 ;;
esac
STUB
chmod +x "$WORK/bin/gh"
with_stub() { env PATH="$WORK/bin:$PATH" "$@"; }
PASS=0
FAILED=0
ok()  { PASS=$((PASS + 1)); echo "ok   - $1"; }
bad() { FAILED=$((FAILED + 1)); echo "FAIL - $1"; }

# expect_ok <name> <want-stdout> <cmd...> — the command exits 0 and prints exactly <want-stdout>.
expect_ok() {
    local name="$1" want="$2" out
    shift 2
    if out="$("$@" 2>"$WORK/err")"; then
        if [ "$out" = "$want" ]; then ok "$name"; else bad "$name: stdout '$out', want '$want'"; fi
    else
        bad "$name: exited non-zero: $(cat "$WORK/err")"
    fi
}

# expect_fail <name> <stderr-substring> <cmd...> — the command exits non-zero and says why. Matching the
# reason, not just the status, is what keeps a test from passing on an unrelated failure (a missing file,
# a typo in the script) that happens to exit 1 too.
expect_fail() {
    local name="$1" want="$2"
    shift 2
    if "$@" >/dev/null 2>"$WORK/err"; then
        bad "$name: exited 0, want a failure mentioning '$want'"
    elif grep -qF -- "$want" "$WORK/err"; then
        ok "$name"
    else
        bad "$name: stderr '$(cat "$WORK/err")' does not mention '$want'"
    fi
}

# ── check_release_tag.sh ──────────────────────────────────────────────────────────────────────────────
# A build_app.sh stand-in holding just the two lines the script reads, in the real file's layout
# (build_app.sh:126-127, padding included).
version_fixture() {
    local f="$WORK/build_app_${1}_${2}.sh"
    printf '    <key>CFBundleShortVersionString</key><string>%s</string>\n' "$1" > "$f"
    printf '    <key>CFBundleVersion</key>          <string>%s</string>\n' "$2" >> "$f"
    echo "$f"
}
TAG_CHECK="$HERE/check_release_tag.sh"
expect_ok   "tag: matching tag prints the version" "2.15.0" \
    "$TAG_CHECK" v2.15.0 "$(version_fixture 2.15.0 2.15.0)"
expect_fail "tag: SNAPSHOT is refused" "SNAPSHOT cannot be released" \
    "$TAG_CHECK" v2.15.0 "$(version_fixture 2.15.0-SNAPSHOT 2.15.0)"
# Both keys carrying the suffix: the equality guard below cannot catch this, only the SNAPSHOT guard can.
expect_fail "tag: SNAPSHOT in both keys is refused" "SNAPSHOT cannot be released" \
    "$TAG_CHECK" v2.15.0-SNAPSHOT "$(version_fixture 2.15.0-SNAPSHOT 2.15.0-SNAPSHOT)"
expect_fail "tag: CFBundleVersion drift is refused" "!= CFBundleVersion" \
    "$TAG_CHECK" v2.15.0 "$(version_fixture 2.15.0 2.15.1)"
expect_fail "tag: tag naming another version is refused" "does not match" \
    "$TAG_CHECK" v2.15.1 "$(version_fixture 2.15.0 2.15.0)"
expect_fail "tag: tag without the v prefix is refused" "does not match" \
    "$TAG_CHECK" 2.15.0 "$(version_fixture 2.15.0 2.15.0)"
: > "$WORK/empty.sh"
expect_fail "tag: file without the keys is refused" "could not read both version keys" \
    "$TAG_CHECK" v2.15.0 "$WORK/empty.sh"

# ── summary ───────────────────────────────────────────────────────────────────────────────────────────
echo "$PASS passed, $FAILED failed"
[ "$FAILED" -eq 0 ] && [ "$PASS" -gt 0 ]
```

- [x] Run `bash scripts/release/test.sh` (with OpenSSL 3+ as `openssl` on PATH, or `OPENSSL=...`). Expect FAIL: every `tag:` case fails with "No such file or directory" for `check_release_tag.sh`, last line `0 passed, 7 failed`, exit 1.
- [x] Implement: create `scripts/release/check_release_tag.sh` (mode 755):

```bash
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
```

- [x] Wire into CI: append to the `build` job in `.github/workflows/ci.yml`, after the "Verify the bundle" step:

```yaml
      # The release scripts decide whether a tag may ship; their tests need the Sparkle tools this job
      # already restored, and OpenSSL 3 for Ed25519 (the system /usr/bin/openssl is LibreSSL 3.3.6,
      # which cannot derive an Ed25519 public key). The script fails on zero cases run, as the tests job
      # above refuses a zero-test swift run.
      - name: Release script tests
        run: OPENSSL="$(brew --prefix openssl)/bin/openssl" bash scripts/release/test.sh
```

- [x] Run `bash scripts/release/test.sh`. Expect PASS: `7 passed, 0 failed`, exit 0. Run `ruby -ryaml -e 'YAML.load_file(".github/workflows/ci.yml")'`: exit 0.
- [x] Mutant check (CLAUDE.md, "Two guards deserve a mutant"): temporarily delete the `case "$SHORT" in *-SNAPSHOT)` block, run the tests, confirm both `tag: SNAPSHOT is refused` and `tag: SNAPSHOT in both keys is refused` FAIL, restore the block, confirm green again. Record the result in the task report.
- [x] Ready to commit: `scripts/release/check_release_tag.sh scripts/release/test.sh .github/workflows/ci.yml` — "ci(release): gate release tags on the version build_app.sh carries"

### Task 2: Check the Sparkle key file against SUPublicEDKey
**Type:** feature · **Test level:** unit (key derivation) + integration (`update_appcast.sh` against a real DMG built with `hdiutil`, real Sparkle `sign_update`)
**Files:** create `scripts/release/sparkle_public_key.sh`; modify `update_appcast.sh` lines 132-150 (header comment 132-136, the paragraph above the `SPARKLE_ED_KEY_FILE` branch, that branch's first lines) and the live-asset `curl` (currently `HEADERS="$(curl -sfIL "$URL" 2>/dev/null)"`); modify `scripts/release/test.sh` (insert a section above `# ── summary`).
**Interfaces:** Consumes `OPENSSL` env (default `openssl`). Produces `scripts/release/sparkle_public_key.sh <private-key-file>` → stdout: base64 public key (no trailing whitespace beyond one newline), exit 0; or `❌` on stderr, exit 1.

- [x] Write the failing tests: insert above `# ── summary` in `scripts/release/test.sh`:

```bash
# ── sparkle_public_key.sh ─────────────────────────────────────────────────────────────────────────────
# A real Ed25519 pair from OpenSSL. The private DER ends with the 32-byte seed and the public DER with the
# 32-byte public key, so both can be cut out with tail and compared against what the script derives.
PUBKEY="$HERE/sparkle_public_key.sh"
"$OPENSSL" genpkey -algorithm ed25519 -outform DER -out "$WORK/ed.der" 2>/dev/null
"$OPENSSL" pkey -inform DER -in "$WORK/ed.der" -pubout -outform DER -out "$WORK/ed.pub.der" 2>/dev/null
tail -c 32 "$WORK/ed.der" > "$WORK/seed.bin"
tail -c 32 "$WORK/ed.pub.der" > "$WORK/pub.bin"
WANT_PUB="$(base64 < "$WORK/pub.bin" | tr -d '\n')"
base64 < "$WORK/seed.bin" > "$WORK/seed.key"
cat "$WORK/seed.bin" "$WORK/pub.bin" | base64 > "$WORK/seedpub.key"
head -c 64 /dev/zero | cat - "$WORK/pub.bin" | base64 > "$WORK/legacy96.key"
head -c 16 /dev/zero | base64 > "$WORK/short.key"
expect_ok   "pubkey: 32-byte seed derives the public key" "$WANT_PUB" "$PUBKEY" "$WORK/seed.key"
expect_ok   "pubkey: 64-byte seed+public yields the public key" "$WANT_PUB" "$PUBKEY" "$WORK/seedpub.key"
expect_ok   "pubkey: 96-byte legacy layout yields the trailing public key" "$WANT_PUB" "$PUBKEY" "$WORK/legacy96.key"
expect_fail "pubkey: other lengths are refused" "unexpected key length 16" "$PUBKEY" "$WORK/short.key"
expect_fail "pubkey: missing file is refused" "key file not found" "$PUBKEY" "$WORK/nope.key"
printf '!!!\n' > "$WORK/garbage.key"
expect_fail "pubkey: non-base64 file is refused" "is not base64" "$PUBKEY" "$WORK/garbage.key"
expect_fail "pubkey: LibreSSL is refused" "is not OpenSSL 3" env OPENSSL=/usr/bin/openssl "$PUBKEY" "$WORK/seed.key"

# ── update_appcast.sh with SPARKLE_ED_KEY_FILE ────────────────────────────────────────────────────────
# A DMG holding only what update_appcast.sh reads before it signs: the bundle's Info.plist. Version 99.0.0
# so it clears the duplicate and newest-version checks against the real appcast.xml. The matching-key case
# runs the real sign_update with the seed-format key file (proving Sparkle accepts that format) and then
# stops at the live-asset check — no release 99.0.0 exists — which is past the point under test; the
# script never reaches the splice, so appcast.xml is not touched.
[ -x "$ROOT/.sparkle-tools/sign_update" ] || bad "appcast: .sparkle-tools missing — run ./fetch_sparkle.sh first"
appcast_dmg() {   # <SUPublicEDKey> <out.dmg>
    local stage="$WORK/stage-$$-$RANDOM" plist
    plist="$stage/StatsBar.app/Contents/Info.plist"
    mkdir -p "$(dirname "$plist")"
    /usr/libexec/PlistBuddy -c "Add :CFBundleShortVersionString string 99.0.0" \
        -c "Add :CFBundleVersion string 99.0.0" -c "Add :LSMinimumSystemVersion string 13.0" \
        -c "Add :SUPublicEDKey string $1" "$plist" >/dev/null
    hdiutil create -volname StatsBar -srcfolder "$stage" -ov -format UDZO "$2" >/dev/null
}
OTHER_PUB="$(head -c 32 /dev/zero | tr '\0' '\1' | base64 | tr -d '\n')"
appcast_dmg "$OTHER_PUB" "$WORK/StatsBar-v99.0.0-other.dmg"
appcast_dmg "$WANT_PUB" "$WORK/StatsBar-v99.0.0.dmg"
cp "$ROOT/appcast.xml" "$WORK/appcast.before"
expect_fail "appcast: mismatched key file refused" "!= SUPublicEDKey in the packaged app" \
    env SPARKLE_ED_KEY_FILE="$WORK/seed.key" "$ROOT/update_appcast.sh" "$WORK/StatsBar-v99.0.0-other.dmg"
expect_fail "appcast: matching key file passes the key check" "did not resolve" \
    env SPARKLE_ED_KEY_FILE="$WORK/seed.key" "$ROOT/update_appcast.sh" "$WORK/StatsBar-v99.0.0.dmg"
if cmp -s "$ROOT/appcast.xml" "$WORK/appcast.before"; then ok "appcast: appcast.xml untouched by refused runs"
else bad "appcast: appcast.xml changed — restore it with git checkout -- appcast.xml"; fi
```

- [x] Run `bash scripts/release/test.sh`. Expect FAIL: the seven `pubkey:` cases fail ("No such file or directory"), and `appcast: mismatched key file refused` fails because today's script does not check (its stderr reads "did not resolve" instead). `appcast: matching key file passes the key check` may already pass; that is expected, since it pins that the new check does not reject the right key.
- [x] Implement: create `scripts/release/sparkle_public_key.sh` (mode 755):

```bash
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
```

- [x] Implement: in `update_appcast.sh`, replace the second paragraph of the comment above the branch (the one starting "The key check has to live INSIDE this branch" through "...validated a key that did not sign anything.") with:

```bash
# The key check lives INSIDE each branch, because each branch can only answer for its own key. sign_update
# --verify derives the public key from whatever private key it signed with, so it proves the signature
# matches the file — never that the shipped app can check it. The app checks against the SUPublicEDKey
# baked into its Info.plist, so that is what the signing key has to match. The keychain branch asks
# `generate_keys -p`; the key-file branch derives the public half with scripts/release/sparkle_public_key.sh
# (the release workflow signs this way, from a secret, on a runner with no keychain key). Running either
# comparison unconditionally would gate one source on the other: a machine with no keychain key would die
# on a check that is not its problem, and one with both would validate a key that did not sign anything.
```

  and replace the first three lines inside `if [ -n "${SPARKLE_ED_KEY_FILE:-}" ] && [ -f "$SPARKLE_ED_KEY_FILE" ]; then` (the two `echo` lines about the cross-check not being possible, and the `SIG_ATTRS=` line) with:

```bash
    PUB_FILE="$(scripts/release/sparkle_public_key.sh "$SPARKLE_ED_KEY_FILE")" \
        || fail "could not derive a public key from SPARKLE_ED_KEY_FILE ($SPARKLE_ED_KEY_FILE)"
    [ "$PUB_FILE" = "$PUB_SHIPPED" ] \
        || fail "SPARKLE_ED_KEY_FILE's public key ($PUB_FILE) != SUPublicEDKey in the packaged app ($PUB_SHIPPED)"
    SIG_ATTRS="$(.sparkle-tools/sign_update --ed-key-file "$SPARKLE_ED_KEY_FILE" "$DMG")"
```

  Also reword the two places that tell the operator to push main, which now contradict the PR-only rule and would print in the appcast job's log: lines 9-10 ("Commit + push appcast.xml afterwards") become "Land appcast.xml on main through a PR (the Appcast workflow opens one)", and the final `echo "   Next: commit $APPCAST and push main so the feed goes live."` becomes `echo "   Next: land $APPCAST on main through a PR; merging it is what makes the feed go live."`.
  Also update the header paragraph at lines 132-136 that says "point SPARKLE_ED_KEY_FILE at it to skip the keychain entirely" to add: "the key is still checked against SUPublicEDKey (needs OpenSSL 3: set OPENSSL)". And change the live-asset request to `HEADERS="$(curl -sfIL --max-time 30 "$URL" 2>/dev/null)"`, adding to the comment above it: "--max-time because an unanswered request would otherwise hang the release job (and the tests that reach this line) until the runner's own timeout."
- [x] Run `bash scripts/release/test.sh`. Expect PASS: all cases (7 from Task 1 + 10 here) pass, `17 passed, 0 failed`. If `appcast: matching key file passes the key check` fails inside `sign_update` (stderr mentions the key, not "did not resolve"), Sparkle does not accept a 32-byte seed file: STOP and report, do not change the test. The real exported key's format then has to be established first.
- [x] Mutant check: temporarily change `[ "$PUB_FILE" = "$PUB_SHIPPED" ]` to `true`, run the tests, confirm `appcast: mismatched key file refused` FAILS, restore, confirm green.
- [x] Ready to commit: `scripts/release/sparkle_public_key.sh update_appcast.sh scripts/release/test.sh` — "fix(release): check an exported Sparkle key against SUPublicEDKey"

### Task 3: Signing-identity continuity check
**Type:** feature · **Test level:** unit (`--judge`) + integration (real `codesign` on an ad-hoc-signed copy of `/usr/bin/true`)
**Files:** create `scripts/release/check_signing_continuity.sh`, create `scripts/release/check_previous_identity.sh`; modify `scripts/release/test.sh` (insert above `# ── summary`).
**Interfaces:** Produces `check_signing_continuity.sh <new-code> <previous-code>` and `check_signing_continuity.sh --judge <new-requirement> <previous-requirement>` → stdout `✅ designated requirement unchanged: <req>`, exit 0; or `❌` on stderr, exit 1. Produces `check_previous_identity.sh <new.app> [exclude-tag]` (needs `GH_TOKEN`, `GITHUB_REPOSITORY`): downloads the DMG of the newest published, non-pre-release release whose tag is not `exclude-tag`, mounts it read-only, runs the continuity check against its `StatsBar.app`. `appcast.yml` passes the tag being published, which `gh release list` would otherwise return as "newest".

- [x] Write the failing tests: insert above `# ── summary`:

```bash
# ── check_signing_continuity.sh ───────────────────────────────────────────────────────────────────────
CONT="$HERE/check_signing_continuity.sh"
REQ_A='identifier "local.statsbar" and certificate leaf = H"1111111111111111111111111111111111111111"'
REQ_B='identifier "local.statsbar" and certificate leaf = H"2222222222222222222222222222222222222222"'
expect_ok   "identity: same requirement passes" "✅ designated requirement unchanged: $REQ_A" \
    "$CONT" --judge "$REQ_A" "$REQ_A"
expect_fail "identity: changed certificate is refused" "designated requirement changed" \
    "$CONT" --judge "$REQ_B" "$REQ_A"
expect_fail "identity: ad-hoc new build is refused" "ad-hoc signed" \
    "$CONT" --judge 'cdhash H"abc"' 'cdhash H"abc"'
expect_fail "identity: missing new requirement is refused" "new build has no designated requirement" \
    "$CONT" --judge "" "$REQ_A"
expect_fail "identity: missing previous requirement is refused" "previous release has no designated requirement" \
    "$CONT" --judge "$REQ_A" ""
# The extraction path, through the real codesign: an ad-hoc copy of a system binary has a cdhash
# requirement, printed as "# designated => cdhash ...", which must be parsed and then refused.
cp /usr/bin/true "$WORK/adhoc-bin"
codesign --force -s - "$WORK/adhoc-bin" 2>/dev/null
expect_fail "identity: real ad-hoc binary is parsed and refused" "ad-hoc signed" \
    "$CONT" "$WORK/adhoc-bin" "$WORK/adhoc-bin"
expect_fail "identity: missing path is refused" "not found" "$CONT" "$WORK/nope.app" "$WORK/adhoc-bin"

# ── check_previous_identity.sh (gh stubbed) ───────────────────────────────────────────────────────────
PREV="$HERE/check_previous_identity.sh"
expect_fail "previous: no published release is refused" "no published release" \
    with_stub env GITHUB_REPOSITORY=o/r GH_STUB_RELEASES="" "$PREV" "$WORK/adhoc-bin"
# The only release listed is the one being published: excluding it must leave nothing, not compare the
# new build with itself (which would pass vacuously).
expect_fail "previous: the excluded tag is never the comparison" "no published release" \
    with_stub env GITHUB_REPOSITORY=o/r GH_STUB_RELEASES="v2.15.0" "$PREV" "$WORK/adhoc-bin" v2.15.0
expect_fail "previous: failed download names the asset" "StatsBar-v2.14.1.dmg" \
    with_stub env GITHUB_REPOSITORY=o/r GH_STUB_RELEASES="$(printf 'v2.15.0\nv2.14.1')" GH_STUB_DOWNLOAD=fail \
    "$PREV" "$WORK/adhoc-bin" v2.15.0
```

- [x] Run `bash scripts/release/test.sh`. Expect FAIL: all seven `identity:` and three `previous:` cases fail ("No such file or directory"), and the earlier cases still pass.
- [x] Implement: create `scripts/release/check_signing_continuity.sh` (mode 755):

```bash
#!/bin/bash
# check_signing_continuity.sh — refuse a release signed by anything but the identity the last one used.
#
#   scripts/release/check_signing_continuity.sh <new-code> <previous-code>
#   scripts/release/check_signing_continuity.sh --judge <new-requirement> <previous-requirement>
#
# macOS keys TCC grants (Location, Bluetooth) to the code's designated requirement. For StatsBar that is
# "identifier ... and certificate ... = H<hash of the StatsBar Local cert>", so the requirement — not the
# certificate's NAME — is what has to survive a release. build_dmg.sh already refuses an ad-hoc build, but
# a certificate re-created in Keychain Access under the same name passes that check, signs cleanly, and
# still resets every user's grants: new key pair, new hash, new requirement. Moving signing onto a CI
# runner makes that exact mistake easy (someone generates a fresh "StatsBar Local" to fill the secret), so
# the release workflow compares against the previous published release instead of trusting the name.
#
# --judge takes the two requirement strings directly; it is the decision, split out so it can be tested
# without a real signing certificate.
set -euo pipefail

fail() { echo "❌ $1" >&2; exit 1; }

judge() {
    local new="$1" old="$2"
    [ -n "$new" ] || fail "the new build has no designated requirement"
    [ -n "$old" ] || fail "the previous release has no designated requirement"
    case "$new" in
        *cdhash*) fail "the new build is ad-hoc signed (its requirement is a cdhash): $new" ;;
    esac
    [ "$new" = "$old" ] || fail "designated requirement changed — every installed copy would lose its Location and Bluetooth grants:
   previous: $old
   new:      $new"
    echo "✅ designated requirement unchanged: $new"
}

# codesign prints the line as "designated => ..." for an explicit requirement and "# designated => ..."
# for an implicit one (ad-hoc code, for one); both forms are accepted.
requirement() {
    codesign -d -r- "$1" 2>/dev/null | sed -n 's/^#* *designated => //p' | head -1
}

if [ "${1:-}" = "--judge" ]; then
    judge "${2-}" "${3-}"
    exit 0
fi

NEW="${1:?usage: check_signing_continuity.sh <new-code> <previous-code> | --judge <new-req> <old-req>}"
OLD="${2:?usage: check_signing_continuity.sh <new-code> <previous-code> | --judge <new-req> <old-req>}"
[ -e "$NEW" ] || fail "not found: $NEW"
[ -e "$OLD" ] || fail "not found: $OLD"
judge "$(requirement "$NEW")" "$(requirement "$OLD")"
```

- [x] Implement: create `scripts/release/check_previous_identity.sh` (mode 755):

```bash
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
```

- [x] Run `bash scripts/release/test.sh`. Expect PASS: `27 passed, 0 failed`.
- [x] Run once locally against the real previous release, to see the success shape: `GH_TOKEN="$(gh auth token)" GITHUB_REPOSITORY=Matrix-I/stats-bar scripts/release/check_previous_identity.sh /Applications/StatsBar.app`. The installed copy is a local ad-hoc build, so expect `❌ the new build is ad-hoc signed`. That proves download, mount and parsing work end to end. Also run `codesign -d -r- <mounted v2.14.1 StatsBar.app>` by hand and record its `designated =>` line in the task report (expected: contains `certificate`, no `cdhash`). If v2.14.1's line contains `cdhash`, STOP and report: CLAUDE.md's identity record would be wrong.
- [x] Mutant check: temporarily delete the `*cdhash*` case from `judge`, run the tests, confirm `identity: ad-hoc new build is refused` FAILS, restore, confirm green.
- [x] Ready to commit: `scripts/release/check_signing_continuity.sh scripts/release/check_previous_identity.sh scripts/release/test.sh` — "feat(release): refuse a release whose designated requirement changed"


### Task 4: Release workflow (tag → signed draft)
**Type:** feature · **Test level:** unit (bash, refusal branches of the import script) + e2e (GitHub Actions run)
**Files:** create `scripts/release/import_signing_identity.sh`, create `.github/workflows/release.yml`; modify `scripts/release/test.sh` (insert above `# ── summary`).
**Interfaces:** Consumes `check_release_tag.sh`, `check_previous_identity.sh`, `build_dmg.sh`, env secrets `SIGN_CERT_P12_BASE64`, `SIGN_CERT_PASSWORD`. Produces `import_signing_identity.sh <keychain-path>` (env `P12_BASE64`, `P12_PASSWORD`; refuses unless `CI=true`), a draft release `v<ver>` with asset `StatsBar-v<ver>.dmg`.

- [x] Write the failing tests: insert above `# ── summary`. Every case is refused before the script creates a keychain, so they are safe on a developer machine; the success path rewrites the keychain search list and runs only on the runner (e2e, Task 6):

```bash
# ── import_signing_identity.sh (refusals only; the success path is CI-only) ──────────────────────────
IMPORT="$HERE/import_signing_identity.sh"
expect_fail "import: refuses outside CI" "refusing to run outside CI" \
    env -u CI P12_BASE64=x P12_PASSWORD=y "$IMPORT" "$WORK/never.keychain-db"
expect_fail "import: empty .p12 secret is refused" "P12_BASE64 is empty" \
    env CI=true P12_BASE64= P12_PASSWORD=y "$IMPORT" "$WORK/never.keychain-db"
expect_fail "import: empty password secret is refused" "P12_PASSWORD is empty" \
    env CI=true P12_BASE64=eA== P12_PASSWORD= "$IMPORT" "$WORK/never.keychain-db"
# "x" is not a complete base64 quantum: macOS base64 --decode yields 0 bytes and exits 0, so only the
# size check stops it — before any keychain exists.
expect_fail "import: secret decoding to nothing is refused" "decoded to nothing" \
    env CI=true P12_BASE64=x P12_PASSWORD=y "$IMPORT" "$WORK/never.keychain-db"
[ ! -e "$WORK/never.keychain-db" ] && ok "import: no keychain created by refused runs" \
    || bad "import: a refused run created $WORK/never.keychain-db"
```

- [x] Run `bash scripts/release/test.sh`. Expect FAIL: the four refusal cases fail ("No such file or directory"); `import: no keychain created by refused runs` passes; all earlier cases pass.
- [x] Implement: create `scripts/release/import_signing_identity.sh` (mode 755):

```bash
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
security import "$P12" -k "$KC" -P "$P12_PASSWORD" -T /usr/bin/codesign >/dev/null \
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
```

- [x] Implement: create `.github/workflows/release.yml`:

```yaml
# Release — pushing a vX.Y.Z tag builds StatsBar on a runner, signs it with the StatsBar Local identity,
# proves the signature is the one the last release used, and creates a DRAFT GitHub release with the DMG.
# Publishing the draft is a human step; publishing also triggers appcast.yml, which opens the PR that puts
# the release in front of users once merged. Modeled on litty-terminal's release.yml.
#
# Why signing moved here: the identity and the Sparkle key used to live only in one machine's keychain,
# so a release could only be cut from that machine, and any other machine silently produced ad-hoc or
# freshly-certified builds that reset every user's Location and Bluetooth grants (CLAUDE.md, "Keep
# signing with the stable identity"). The keys now live as secrets on the `release` environment, which has
# a required reviewer and accepts only v* tags and main — so on this public repository no pull request
# and no other branch can reach them.
#
# workflow_dispatch is a dry run from main: build, sign and check the identity, with no release. It exists
# to prove the secrets before a tag is pushed.

name: Release

on:
  push:
    tags: ['v[0-9]+.[0-9]+.[0-9]+']
  workflow_dispatch:

concurrency:
  group: release-${{ github.ref }}
  cancel-in-progress: false

# Read-only by default; only the job that creates the release may write, and it holds no signing secret.
permissions:
  contents: read

jobs:
  build:
    name: Build and sign the DMG
    runs-on: macos-latest
    timeout-minutes: 30
    environment: release
    outputs:
      dmg: ${{ steps.dmg.outputs.name }}
    # No third-party actions in this job: it holds the signing identity.
    steps:
      # Full history: the next step asks whether the tagged commit is reachable from main.
      - uses: actions/checkout@v7
        with:
          fetch-depth: 0

      # The old manual flow pushed main before creating the release, so a release always came from main.
      # A tag can be pushed from any local branch; refusing one that main does not contain keeps a
      # release from shipping code that never went through a merged PR.
      - name: Tagged commit is on main
        if: github.event_name == 'push'
        run: |
          git fetch --no-tags origin main
          if ! git merge-base --is-ancestor "$GITHUB_SHA" FETCH_HEAD; then
            echo "::error::$GITHUB_REF_NAME ($GITHUB_SHA) is not on main — merge first, then tag a commit on main"; exit 1
          fi

      - name: Tag matches build_app.sh
        if: github.event_name == 'push'
        run: scripts/release/check_release_tag.sh "$GITHUB_REF_NAME"

      # Same key as ci.yml, so a cache CI already filled is reused.
      - name: Cache Sparkle
        uses: actions/cache@v6
        with:
          path: |
            Frameworks
            .sparkle-tools
          key: sparkle-${{ hashFiles('fetch_sparkle.sh') }}

      - name: Import the signing identity
        env:
          P12_BASE64: ${{ secrets.SIGN_CERT_P12_BASE64 }}
          P12_PASSWORD: ${{ secrets.SIGN_CERT_PASSWORD }}
        run: scripts/release/import_signing_identity.sh "$RUNNER_TEMP/signing.keychain-db"

      # Runs the unit tests (refusing a zero-test run), builds, signs, verifies the seal, refuses an ad-hoc
      # bundle, and names the DMG from the bundle's own version.
      - name: Build the DMG
        run: ./build_dmg.sh

      - id: dmg
        name: Locate the DMG
        run: |
          set -- StatsBar-v*.dmg
          if [ "$#" -ne 1 ] || [ ! -f "$1" ]; then echo "::error::expected exactly one DMG, found: $*"; exit 1; fi
          echo "name=$1" >> "$GITHUB_OUTPUT"

      - name: Same identity as the last release
        env:
          GH_TOKEN: ${{ github.token }}
        run: scripts/release/check_previous_identity.sh StatsBar.app

      - name: Remove the signing keychain
        if: always()
        run: security delete-keychain "$RUNNER_TEMP/signing.keychain-db" 2>/dev/null || true

      # Public on a public repository and needed only by the next job.
      - uses: actions/upload-artifact@v7
        with:
          name: dmg
          path: ${{ steps.dmg.outputs.name }}
          if-no-files-found: error
          retention-days: 7

  release:
    name: Draft the GitHub release
    needs: build
    if: github.event_name == 'push'
    runs-on: ubuntu-latest
    timeout-minutes: 10
    permissions:
      contents: write
    steps:
      - uses: actions/download-artifact@v8
        with:
          name: dmg
          path: dist/

      # --generate-notes seeds the body from merged PRs. Edit it before publishing: that body is both the
      # release page the appcast's Changelog button opens and the <description> appcast.yml copies.
      - name: Create the draft release
        env:
          GH_TOKEN: ${{ github.token }}
          DMG: ${{ needs.build.outputs.dmg }}
        run: |
          if [ "$DMG" != "StatsBar-$GITHUB_REF_NAME.dmg" ]; then
            echo "::error::built $DMG but the tag is $GITHUB_REF_NAME"; exit 1
          fi
          gh release create "$GITHUB_REF_NAME" --repo "$GITHUB_REPOSITORY" --draft --verify-tag \
            --title "$GITHUB_REF_NAME" --generate-notes "dist/$DMG"
```

- [x] Run `bash scripts/release/test.sh`: expect `32 passed, 0 failed`. Run `ruby -ryaml -e 'YAML.load_file(".github/workflows/release.yml")'`: exit 0.
- [x] Mutant check: temporarily move the `CI=true` guard below `umask 077`, so it no longer comes first. Run the tests and confirm `import: refuses outside CI` still passes. Then delete the guard entirely and confirm that case FAILS. Restore the guard and confirm the suite is green. This proves the test pins the guard, not the order.
- [x] Ready to commit: `scripts/release/import_signing_identity.sh .github/workflows/release.yml scripts/release/test.sh` — "ci(release): build, sign and draft releases from a tag"

### Task 5: Appcast workflow (published release → PR)
**Type:** feature · **Test level:** unit (bash with `gh` stubbed) + e2e (GitHub Actions run)
**Files:** create `scripts/release/release_notes.sh`, create `scripts/release/open_appcast_pr.sh`, create `.github/workflows/appcast.yml`; modify `scripts/release/test.sh` (insert above `# ── summary`).
**Interfaces:** Consumes `update_appcast.sh` (with Task 2's key check), `check_previous_identity.sh <app> <exclude-tag>`, env secret `SPARKLE_ED_KEY`. Produces `release_notes.sh <tag> <out-file>` (env `GITHUB_REPOSITORY`): writes the release body, refuses a blank one. Produces `open_appcast_pr.sh <tag>` (env `GH_TOKEN`, `GITHUB_REPOSITORY`, optional `APPCAST_REPO_ROOT` for tests): creates branch `release/appcast-<tag>`, makes one commit via the contents API, opens a PR to `main`; stdout is exactly `verified=<true|false>`, and warnings go to stderr.

- [x] Write the failing tests: insert above `# ── summary`:

```bash
# ── release_notes.sh (gh stubbed) ─────────────────────────────────────────────────────────────────────
# gh --jq prints "\n" for an empty or null body, so a size test (-s) can never fire; the script must judge
# content, and these cases pin that.
NOTES="$HERE/release_notes.sh"
expect_fail "notes: empty body is refused" "has an empty body" \
    with_stub env GITHUB_REPOSITORY=o/r GH_STUB_BODY="" "$NOTES" v9.9.9 "$WORK/notes.md"
expect_fail "notes: whitespace-only body is refused" "has an empty body" \
    with_stub env GITHUB_REPOSITORY=o/r GH_STUB_BODY="$(printf '  \n\t')" "$NOTES" v9.9.9 "$WORK/notes.md"
with_stub env GITHUB_REPOSITORY=o/r GH_STUB_BODY="# Notes" "$NOTES" v9.9.9 "$WORK/notes.md" 2>/dev/null
if [ "$(cat "$WORK/notes.md" 2>/dev/null)" = "# Notes" ]; then ok "notes: body is written"
else bad "notes: body not written (got '$(cat "$WORK/notes.md" 2>/dev/null)')"; fi

# ── open_appcast_pr.sh (gh stubbed, throwaway git repo) ───────────────────────────────────────────────
PRS="$HERE/open_appcast_pr.sh"
REPO_FIX="$WORK/repo"
mkdir -p "$REPO_FIX"
git -C "$REPO_FIX" init -q
printf '<rss/>\n' > "$REPO_FIX/appcast.xml"
git -C "$REPO_FIX" add appcast.xml
git -C "$REPO_FIX" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -qm init
expect_fail "pr: unchanged appcast is refused" "appcast.xml is unchanged" \
    with_stub env GITHUB_REPOSITORY=o/r APPCAST_REPO_ROOT="$REPO_FIX" "$PRS" v9.9.9
printf '<rss><item/></rss>\n' > "$REPO_FIX/appcast.xml"
expect_fail "pr: leftover branch is named" "release/appcast-v9.9.9" \
    with_stub env GITHUB_REPOSITORY=o/r APPCAST_REPO_ROOT="$REPO_FIX" GH_STUB_REF=fail "$PRS" v9.9.9
expect_fail "pr: failed commit is reported" "could not commit appcast.xml" \
    with_stub env GITHUB_REPOSITORY=o/r APPCAST_REPO_ROOT="$REPO_FIX" GH_STUB_PUT=fail "$PRS" v9.9.9
expect_fail "pr: refused PR creation names the setting" "Allow GitHub Actions to create" \
    with_stub env GITHUB_REPOSITORY=o/r APPCAST_REPO_ROOT="$REPO_FIX" GH_STUB_PR=fail "$PRS" v9.9.9
expect_ok   "pr: verified commit reported" "verified=true" \
    with_stub env GITHUB_REPOSITORY=o/r APPCAST_REPO_ROOT="$REPO_FIX" GH_STUB_VERIFIED=true "$PRS" v9.9.9
expect_ok   "pr: unverified commit reported" "verified=false" \
    with_stub env GITHUB_REPOSITORY=o/r APPCAST_REPO_ROOT="$REPO_FIX" GH_STUB_VERIFIED=false "$PRS" v9.9.9
```

- [x] Run `bash scripts/release/test.sh`. Expect FAIL: the three `notes:` and six `pr:` cases fail ("No such file or directory"); all earlier cases pass.
- [x] Implement: create `scripts/release/release_notes.sh` (mode 755):

```bash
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
```

- [x] Implement: create `scripts/release/open_appcast_pr.sh` (mode 755):

```bash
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
```

- [x] Implement: create `.github/workflows/appcast.yml`:

```yaml
# Appcast — publishing a release signs its DMG with the Sparkle EdDSA key and opens a PR that adds it to
# appcast.xml. Merging that PR is what puts the release in front of users (SUFeedURL serves the file raw
# from main), so nothing reaches them without a person approving the environment AND merging the PR.
#
# It runs on `published`, not on the draft, because update_appcast.sh checks the enclosure URL against the
# live asset and a draft's asset URL does not resolve. It runs for EVERY published release, including one
# created by hand outside release.yml, so it repeats the identity check against the previous release
# before anything is signed. The notes are the published release body, the same page the item's
# Changelog button opens, so the two cannot disagree.

name: Appcast

on:
  release:
    types: [published]

concurrency:
  group: appcast
  cancel-in-progress: false

permissions:
  contents: read

jobs:
  appcast:
    name: Sign and open the appcast PR
    if: ${{ !github.event.release.prerelease }}
    runs-on: macos-latest
    timeout-minutes: 15
    environment: release
    permissions:
      contents: write
      pull-requests: write
    env:
      TAG: ${{ github.event.release.tag_name }}
      GH_TOKEN: ${{ github.token }}
    # No third-party actions in this job: it holds the Sparkle private key.
    steps:
      - uses: actions/checkout@v7
        with:
          ref: main

      - name: Cache Sparkle
        uses: actions/cache@v6
        with:
          path: |
            Frameworks
            .sparkle-tools
          key: sparkle-${{ hashFiles('fetch_sparkle.sh') }}

      - name: Fetch Sparkle tools
        run: ./fetch_sparkle.sh

      - name: Download the published DMG and its notes
        run: |
          mkdir -p "$RUNNER_TEMP/rel"
          gh release download "$TAG" --repo "$GITHUB_REPOSITORY" -p "StatsBar-$TAG.dmg" -D "$RUNNER_TEMP/rel"
          scripts/release/release_notes.sh "$TAG" "$RUNNER_TEMP/rel/notes.md"

      - name: Same identity as the previous release
        run: |
          mnt="$RUNNER_TEMP/new-mnt"
          mkdir -p "$mnt"
          hdiutil attach "$RUNNER_TEMP/rel/StatsBar-$TAG.dmg" -mountpoint "$mnt" -nobrowse -readonly -quiet
          trap 'hdiutil detach "$mnt" -quiet || true' EXIT
          scripts/release/check_previous_identity.sh "$mnt/StatsBar.app" "$TAG"

      - name: Sign and splice the appcast item
        env:
          SPARKLE_ED_KEY: ${{ secrets.SPARKLE_ED_KEY }}
        run: |
          if [ -z "$SPARKLE_ED_KEY" ]; then echo "::error::SPARKLE_ED_KEY is not set on the release environment"; exit 1; fi
          umask 077
          key="$RUNNER_TEMP/sparkle.key"
          trap 'rm -f "$key"' EXIT
          printf '%s\n' "$SPARKLE_ED_KEY" > "$key"
          OPENSSL="$(brew --prefix openssl)/bin/openssl" SPARKLE_ED_KEY_FILE="$key" \
            ./update_appcast.sh "$RUNNER_TEMP/rel/StatsBar-$TAG.dmg" "$RUNNER_TEMP/rel/notes.md"

      - name: Open the pull request
        run: scripts/release/open_appcast_pr.sh "$TAG"
```

- [x] Run `bash scripts/release/test.sh`: expect `41 passed, 0 failed`. Run `ruby -ryaml -e 'YAML.load_file(".github/workflows/appcast.yml")'`: exit 0.
- [x] Mutant check: in `release_notes.sh`, temporarily replace the `grep -q '[^[:space:]]'` line with `[ -s "$OUT" ] || fail "release $TAG has an empty body"`. That is the weaker check the review found. Confirm `notes: empty body is refused` FAILS, restore the line, and confirm the suite is green.
- [x] Ready to commit: `scripts/release/release_notes.sh scripts/release/open_appcast_pr.sh .github/workflows/appcast.yml scripts/release/test.sh` — "ci(release): sign published releases into an appcast PR"

### Task 6: Verification & Docs
**Type:** docs + verification · **Test level:** e2e
**Files:** modify `CLAUDE.md` section `## Cutting a release` (lines 102-136). Keep the two closing paragraphs ("Keep signing with the stable identity" and "The version number is a judgement call"), with the one sentence noted below added.

- [x] RED: n/a. This task changes prose only. It is checked by a stated diff review: every script, workflow and secret name it mentions exists under that exact name in Tasks 1-5.
- [x] Rewrite the numbered list in `## Cutting a release`. Keep its opening paragraph about `appcast.xml`, and add one sentence saying the checks now live in `scripts/release/` and in the two workflows. Every change to `main` goes through a merged PR:
  1. Open a PR that sets both version keys in `build_app.sh` to the release number, and nothing else, then merge it.
  2. Tag the merged commit on `main`: `git tag v<version> <sha> && git push origin v<version>`. The **Release** workflow (`.github/workflows/release.yml`) runs once you approve the `release` environment. It refuses a tag that `main` does not contain or that `build_app.sh` disagrees with. It then imports the identity, runs `build_dmg.sh`, compares the designated requirement with the last published release, and creates a **draft** release with the DMG.
  3. Edit the draft's body, then Publish. The body is both the page the appcast's Changelog button opens and the item's `<description>`. It must not be empty and must not contain `]]>`.
  4. The **Appcast** workflow (`.github/workflows/appcast.yml`) runs once you approve the environment. It repeats the identity check, signs with the Sparkle key (checked against `SUPublicEDKey`), and opens PR `release/appcast-v<version>`. Merging that PR is what reaches users.
  5. Open a PR that reopens the next `-SNAPSHOT`, and merge it.

  Add a "Secrets and environment" paragraph. It covers:
  - The three environment secrets on `release`: `SIGN_CERT_P12_BASE64` (the `.p12`, exported with its private key from the machine holding `StatsBar Local`, then base64-encoded), `SIGN_CERT_PASSWORD`, and `SPARKLE_ED_KEY` (the contents of `.sparkle-tools/generate_keys -x <file>`).
  - The environment's settings: a required reviewer, and deployment refs limited to tags `v*` and branch `main`.
  - The repository setting "Allow GitHub Actions to create and approve pull requests": it is on, why it is on, and that it also lets workflows approve PRs.
  - `gh workflow run release.yml --ref main` as the dry run that proves the two code-signing secrets (`SIGN_CERT_P12_BASE64`, `SIGN_CERT_PASSWORD`). It does not read `SPARKLE_ED_KEY`: that secret is first used by `appcast.yml` after a release is published, so its format must be confirmed before the first real cut (setup checklist step 2).
  - Rerunning after a failure: first delete the draft release, or the `release/appcast-v<version>` branch.
  - The local `./build_dmg.sh` still works for building and testing a DMG. Releases go through the workflows, so the appcast is never spliced by hand.

  To "Keep signing with the stable identity", add this sentence: "Both workflows now enforce this: `check_signing_continuity.sh` refuses any build whose designated requirement differs from the last published release, which also catches a re-created certificate with the same name."
- [ ] Repository setup checklist. These are user-performed settings, needed before the e2e run; the executor lists them in its report and does not change any setting:
  1. Environment `release` exists (`gh api repos/Matrix-I/stats-bar/environments/release`) but has no protection yet: add a required reviewer (the maintainer) and set deployment branches and tags to selected rules: tag `v*` and branch `main`. Also add a tag ruleset restricting who may create `v*` tags (the workflow's own guards live in the file at the tag being run). Do this before the branch with the workflows is pushed, since until then any branch's workflow can read the secrets.
  2. The three secrets exist (`gh secret list -R Matrix-I/stats-bar -e release`). Confirm with the user how each was produced: `SIGN_CERT_P12_BASE64` is base64 of a `.p12` holding the `StatsBar Local` certificate and its private key; `SIGN_CERT_PASSWORD` is that `.p12`'s password; `SPARKLE_ED_KEY` is the single base64 line printed into the file by `.sparkle-tools/generate_keys -x <file>` (a 32-, 64- or 96-byte key once decoded — `sparkle_public_key.sh` refuses anything else, such as PEM). If `SPARKLE_ED_KEY` cannot be confirmed, expect the first published release to wait on a re-run of `appcast.yml` after the secret is fixed; nothing is spliced before the key check passes.
  3. Turn on Settings ▸ Actions ▸ General ▸ "Allow GitHub Actions to create and approve pull requests".
  4. Leave ruleset 19630699 unchanged.
- [x] Final gate (global `CLAUDE.md`, "Before reporting done"). Quote the results of each:
  - `git diff main --stat`, then the full diff including untracked files.
  - `bash scripts/release/test.sh`: expect `41 passed, 0 failed`.
  - `./run_tests.sh`: expect its passing line.
  - `ruby -ryaml -e 'ARGV.each { |f| YAML.load_file(f) }' .github/workflows/*.yml`.
  - `bash -n` on every `scripts/release/*.sh`.
- [ ] End-to-end check. It needs the user, the merge of this branch's PR, and the setup checklist done.
  - **Dry run:** `gh workflow run release.yml --ref main`, approve the environment, then `gh run watch`. Expected evidence in the log:
    - `🔏 Imported signing identity "StatsBar Local"`;
    - `build_dmg.sh` reporting `Signed  : StatsBar Local`;
    - `✅ designated requirement unchanged: ...`.

    `gh release list` must be unchanged afterwards.
  - **Real cut of `v2.15.0`**, following the new CLAUDE.md steps. Expected evidence:
    - the draft carries `StatsBar-v2.15.0.dmg`;
    - after Publish, the Appcast run prints `verified=true` and opens a PR;
    - that PR's diff adds exactly one `<item>`, with `<sparkle:version>2.15.0</sparkle:version>`.
- [x] Report these verification gaps:
  - The success paths of `import_signing_identity.sh`, `check_previous_identity.sh` and `open_appcast_pr.sh` run for the first time in the e2e check.
  - The 96-byte legacy key layout is unverified.
  - Whether a contents-API commit counts as signed under the ruleset is unverified until the first appcast PR.
  - Whether Homebrew's `openssl` (3+) is present on `macos-latest` is unverified until the first CI run. `$(brew --prefix openssl)` is used rather than `openssl@3`, because on a machine where the formula moved to `openssl@4` (this one: 4.1.1) `brew --prefix openssl@3` still prints a path that does not exist.
- [x] Ready to commit: `CLAUDE.md docs/plans/2026-12-13-release-pipeline.md` — "docs(release): describe the tag-driven release pipeline"
