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
# Checked by hand, as there is no set -e here: an empty WORK would put every fixture path directly under /.
WORK="$(mktemp -d)" || { echo "test.sh: mktemp -d failed, so there is nowhere to put the fixtures" >&2; exit 2; }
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
    # With GH_STUB_DMG set, a granted download writes that fixture where gh would have put the asset
    # (-D dir, -p name), so the caller goes on to mount and judge a real signed bundle.
    "release download")
        [ "${GH_STUB_DOWNLOAD:-fail}" = ok ] || { echo "stub: download refused" >&2; exit 1; }
        if [ -n "${GH_STUB_DMG:-}" ]; then
            dir=. name=
            while [ "$#" -gt 0 ]; do
                case "$1" in -D) dir="$2"; shift ;; -p) name="$2"; shift ;; esac
                shift
            done
            cp "$GH_STUB_DMG" "$dir/$name"
        fi ;;
    # One "<headRefName>\t<url>" line per open PR, the shape the caller's --jq template asks gh for.
    "pr list") [ "${GH_STUB_PRLIST:-ok}" = ok ] || { echo "stub: HTTP 502" >&2; exit 1; }
               printf '%s\n' "${GH_STUB_PRS-}" ;;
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
# A DMG holding what update_appcast.sh reads before it signs: the bundle's Info.plist, plus an executable
# signed so that the identity check has a designated requirement to compare. Version 99.0.0 so it clears
# the duplicate and newest-version checks against the real appcast.xml. The matching-key case runs the real
# sign_update with the seed-format key file (proving Sparkle accepts that format) and then stops at the
# live-asset check, which is past the point under test; the script never reaches the splice, so
# appcast.xml is not touched.
#
# The signatures are ad-hoc but carry an EXPLICIT designated requirement (codesign -r=), so codesign -d -r-
# prints that requirement rather than a cdhash. That stands in for the StatsBar Local certificate without a
# certificate, a keychain or a network: two bundles signed with the same -r= have "the same identity", two
# with different ones have not, which is exactly the comparison check_signing_continuity.sh makes.
#
# APPCAST_ASSET_BASE_URL points the live-asset check at port 9 (discard) on loopback, which nothing listens
# on: curl fails at once and identically on every machine, so the case pins the script's behaviour without
# the network deciding the result — the default would ask github.com, and a test must not. ASSET_BASE
# replaces it for the one case that needs the check to pass, and is never anything but a local URL.
[ -x "$ROOT/.sparkle-tools/sign_update" ] && [ -f "$ROOT/.sparkle-tools/.vendored" ] \
    || bad "appcast: .sparkle-tools missing or without its stamp — run ./fetch_sparkle.sh first"
NO_NET="http://127.0.0.1:9"
signed_app() {   # <app-dir> <version> <SUPublicEDKey> <requirement> [executable]
    local plist="$1/Contents/Info.plist"
    mkdir -p "$1/Contents/MacOS"
    cp "${5:-/usr/bin/true}" "$1/Contents/MacOS/StatsBar"
    /usr/libexec/PlistBuddy -c "Add :CFBundleExecutable string StatsBar" \
        -c "Add :CFBundleIdentifier string local.statsbar" \
        -c "Add :CFBundleShortVersionString string $2" -c "Add :CFBundleVersion string $2" \
        -c "Add :LSMinimumSystemVersion string 13.0" -c "Add :SUPublicEDKey string $3" "$plist" >/dev/null
    codesign --force -s - -r="designated => $4" "$1" 2>/dev/null || bad "appcast: could not sign $1"
}
appcast_dmg() {   # <version> <SUPublicEDKey> <requirement> <out.dmg> [executable]
    local stage="$WORK/stage-$$-$RANDOM"
    signed_app "$stage/StatsBar.app" "$1" "$2" "$3" "${5:-}"
    # stderr is held back and shown only on failure: this hdiutil prints a deprecation warning on every
    # successful create, which would otherwise read as a problem in a passing run.
    hdiutil create -volname StatsBar -srcfolder "$stage" -ov -format UDZO "$4" >/dev/null 2>"$WORK/hdiutil.err" \
        || { cat "$WORK/hdiutil.err" >&2; bad "appcast: hdiutil could not build $4"; }
}
OTHER_PUB="$(head -c 32 /dev/zero | tr '\0' '\1' | base64 | tr -d '\n')"
ID_OK='identifier "local.statsbar"'
ID_NEW='identifier "local.statsbar.recreated"'
# The refusal fixtures sit in their own directories under the real name: update_appcast.sh now requires the
# file name to be StatsBar-v<bundle version>.dmg, so a suffixed name would be refused for that reason
# instead of the one each case means to pin.
mkdir -p "$WORK/other" "$WORK/newid"
appcast_dmg 99.0.0 "$OTHER_PUB" "$ID_OK" "$WORK/other/StatsBar-v99.0.0.dmg"
appcast_dmg 99.0.0 "$WANT_PUB" "$ID_OK" "$WORK/StatsBar-v99.0.0.dmg"
appcast_dmg 99.0.0 "$WANT_PUB" "$ID_NEW" "$WORK/newid/StatsBar-v99.0.0.dmg"
appcast_dmg 98.0.0 "$WANT_PUB" "$ID_OK" "$WORK/prev-98.dmg"
cp "$ROOT/appcast.xml" "$WORK/appcast.before"
# The published list names the release under test first, as it does when appcast.yml runs after publish:
# the identity check must skip it and compare with v98.0.0, the fixture the stub hands out.
# update_appcast.sh runs fetch_sparkle.sh, which would download in a checkout whose stamp does not fit. The
# https proxy points at the same dead port, so that attempt fails at once instead of reaching github.com;
# the asset check is plain http or file:// here and does not go through it.
appcast_env() {
    with_stub env https_proxy="$NO_NET" no_proxy= NO_PROXY= GH_STUB_RELEASES="$(printf 'v99.0.0\nv98.0.0')" GH_STUB_DOWNLOAD=ok GH_STUB_DMG="$WORK/prev-98.dmg" \
        APPCAST_ASSET_BASE_URL="${ASSET_BASE:-$NO_NET}" SPARKLE_ED_KEY_FILE="$WORK/seed.key" "$@"
}
expect_fail "appcast: mismatched key file refused" "!= SUPublicEDKey in the packaged app" \
    appcast_env "$ROOT/update_appcast.sh" "$WORK/other/StatsBar-v99.0.0.dmg"
expect_fail "appcast: matching key file passes the key check" "did not resolve" \
    appcast_env "$ROOT/update_appcast.sh" "$WORK/StatsBar-v99.0.0.dmg"
# The asset check asks the overridden host, never github.com: a test that could reach the network would
# pass or fail on the state of a live release rather than on the script.
appcast_env "$ROOT/update_appcast.sh" "$WORK/StatsBar-v99.0.0.dmg" >"$WORK/appcast.out" 2>/dev/null
if grep -qF "Checking the published asset at $NO_NET/" "$WORK/appcast.out" && ! grep -q 'github\.com' "$WORK/appcast.out"
then ok "appcast: the asset check never leaves loopback"
else bad "appcast: asset check did not use $NO_NET: $(grep -F 'Checking' "$WORK/appcast.out")"; fi
# A DMG signed by a re-created identity (new requirement) must be refused BEFORE sign_update runs — the
# key file matches, so the only thing that can stop the 🔏 line is the identity check.
if appcast_env "$ROOT/update_appcast.sh" "$WORK/newid/StatsBar-v99.0.0.dmg" >"$WORK/appcast.out" 2>"$WORK/err"; then
    bad "appcast: a changed signing identity was accepted"
elif ! grep -qF "designated requirement changed" "$WORK/err"; then
    bad "appcast: changed identity refused for the wrong reason: $(cat "$WORK/err")"
elif grep -qF "🔏" "$WORK/appcast.out"; then
    bad "appcast: changed identity refused only after the DMG was signed"
else ok "appcast: changed signing identity refused before signing"; fi
# The DMG's file name must agree with its bundle version. appcast.yml downloads the DMG of the PUBLISHED
# tag, and the identity check excludes v$VERSION: if the tag and the bundle disagree (release v99.0.1
# carrying a 99.0.0 bundle) the "previous release" it picks can be the one being published, so the DMG is
# compared with itself. Here the fixture is a valid 99.0.0 bundle under a 99.0.1 name; the key matches,
# so only the name check can stop it, and it must do so before anything is signed.
cp "$WORK/StatsBar-v99.0.0.dmg" "$WORK/StatsBar-v99.0.1.dmg"
if appcast_env "$ROOT/update_appcast.sh" "$WORK/StatsBar-v99.0.1.dmg" >"$WORK/appcast.out" 2>"$WORK/err"; then
    bad "appcast: a DMG named for another version was accepted"
elif ! grep -qF "StatsBar-v99.0.1.dmg does not match its bundle version 99.0.0" "$WORK/err"; then
    bad "appcast: mis-named DMG refused for the wrong reason: $(cat "$WORK/err")"
elif grep -qF "🔏" "$WORK/appcast.out"; then
    bad "appcast: mis-named DMG refused only after it was signed"
else ok "appcast: DMG name that disagrees with its bundle version refused before signing"; fi
# The whole path to a written item, offline. A throwaway root holds a copy of the script and of
# appcast.xml (the script writes the appcast beside itself), so the real feed is never the one spliced.
# curl -I on a file:// URL reports the file's Content-Length, so pointing APPCAST_ASSET_BASE_URL at a
# local tree laid out like GitHub's download path lets the size check pass with no network. What this
# pins: the override reaches only that check — the enclosure URL written for every installed copy is
# always github.com, whatever the environment of the run said.
FEED_REPO="$(sed -n 's/^REPO="\(.*\)"$/\1/p' "$ROOT/update_appcast.sh")"
SPLICE="$WORK/splice-root"
ASSETS="$WORK/assets/$FEED_REPO/releases/download/v99.0.0"
mkdir -p "$SPLICE" "$ASSETS"
cp "$ROOT/update_appcast.sh" "$ROOT/fetch_sparkle.sh" "$ROOT/appcast.xml" "$SPLICE/"
ln -s "$ROOT/scripts" "$SPLICE/scripts"
# Both vendored directories, stamp included, so the script's own fetch finds the pinned release and is a no-op.
ln -s "$ROOT/.sparkle-tools" "$SPLICE/.sparkle-tools"
ln -s "$ROOT/Frameworks" "$SPLICE/Frameworks"
cp "$WORK/StatsBar-v99.0.0.dmg" "$ASSETS/"
if ASSET_BASE="file://$WORK/assets" appcast_env "$SPLICE/update_appcast.sh" "$WORK/StatsBar-v99.0.0.dmg" \
       >/dev/null 2>"$WORK/err"; then
    ENCLOSURE="$(sed -n 's/.*<enclosure url="\([^"]*\)".*/\1/p' "$SPLICE/appcast.xml" | head -1)"
    if [ "$ENCLOSURE" = "https://github.com/$FEED_REPO/releases/download/v99.0.0/StatsBar-v99.0.0.dmg" ]
    then ok "appcast: written enclosure URL is github.com even with the asset-check override"
    else bad "appcast: written enclosure URL is '$ENCLOSURE'"; fi
else
    bad "appcast: offline splice failed: $(cat "$WORK/err")"
fi
# The hardware requirement. Released builds are arm64 only, and an item that does not say so is offered to
# an Intel Mac, which then installs an app that cannot start. The requirement has to follow the executable
# in the DMG, so both directions are pinned, read back with an XML parser: release notes and comments may
# contain look-alike text.
cat > "$WORK/hardware.py" <<'PY'
import sys, xml.etree.ElementTree as ET
NS = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
items = ET.parse(sys.argv[2]).getroot().findall("./channel/item")
def version(item):
    return item.findtext(NS + "shortVersionString", "")
def requirements(item):
    return [(e.text or "").strip() for e in item.findall(NS + "hardwareRequirements")]
if sys.argv[1] == "item":   # item <feed> <version>: what that one item requires
    found = [requirements(i) for i in items if version(i) == sys.argv[3]]
    if len(found) != 1:
        sys.exit(f"{len(found)} items for version {sys.argv[3]}")
    print(",".join(found[0]) or "none")
else:                       # released <feed> <last>: every item up to <last> requires arm64
    def key(v):
        return tuple(int(n) for n in v.split("."))
    old = [i for i in items if key(version(i)) <= key(sys.argv[3])]
    if not old:
        sys.exit(f"no item up to {sys.argv[3]}, so nothing was checked")
    bare = [version(i) for i in old if requirements(i) != ["arm64"]]
    if bare:
        sys.exit(f"{len(bare)} of {len(old)} items lack the arm64 requirement: {' '.join(bare)}")
PY
# /usr/bin/true, the executable behind the splice above, has an x86_64 slice. An item for it must carry no
# requirement, or Intel users are locked out of a build that runs there.
expect_ok   "appcast: an item for a universal executable requires no hardware" "none" \
    python3 -I "$WORK/hardware.py" item "$SPLICE/appcast.xml" 99.0.0
# Compiled rather than thinned from /usr/bin/true, whose ARM slices are arm64e and not what swiftc emits.
printf 'int main(void) { return 0; }\n' | xcrun clang -arch arm64 -x c - -o "$WORK/arm64-only" \
    || bad "appcast: could not compile the arm64-only fixture"
mkdir -p "$WORK/arm64"
appcast_dmg 99.0.0 "$WANT_PUB" "$ID_OK" "$WORK/arm64/StatsBar-v99.0.0.dmg" "$WORK/arm64-only"
# A second throwaway root: the first one already lists 99.0.0, and a duplicate version is refused.
SPLICE_ARM="$WORK/splice-arm64-root"
mkdir -p "$SPLICE_ARM"
cp "$ROOT/update_appcast.sh" "$ROOT/fetch_sparkle.sh" "$ROOT/appcast.xml" "$SPLICE_ARM/"
for dir in scripts .sparkle-tools Frameworks; do ln -s "$ROOT/$dir" "$SPLICE_ARM/$dir"; done
cp "$WORK/arm64/StatsBar-v99.0.0.dmg" "$ASSETS/"
if ASSET_BASE="file://$WORK/assets" appcast_env "$SPLICE_ARM/update_appcast.sh" "$WORK/arm64/StatsBar-v99.0.0.dmg" \
       >/dev/null 2>"$WORK/err"; then
    expect_ok "appcast: an item for an arm64-only executable requires arm64" "arm64" \
        python3 -I "$WORK/hardware.py" item "$SPLICE_ARM/appcast.xml" 99.0.0
else
    bad "appcast: offline splice of the arm64-only build failed: $(cat "$WORK/err")"
fi
# An executable whose architecture cannot be read must stop the release: guessing either way ships a wrong
# feed. A shell script signs and passes the identity check like any bundle, so only the architecture read
# can refuse it, and it must do so before anything is signed.
printf '#!/bin/sh\n' > "$WORK/not-macho"
chmod +x "$WORK/not-macho"
mkdir -p "$WORK/noarch"
appcast_dmg 99.0.0 "$WANT_PUB" "$ID_OK" "$WORK/noarch/StatsBar-v99.0.0.dmg" "$WORK/not-macho"
if appcast_env "$ROOT/update_appcast.sh" "$WORK/noarch/StatsBar-v99.0.0.dmg" >"$WORK/appcast.out" 2>"$WORK/err"; then
    bad "appcast: an executable with no readable architecture was accepted"
elif grep -qF "🔏" "$WORK/appcast.out"; then
    bad "appcast: unreadable architecture not refused before signing: $(cat "$WORK/err")"
elif ! grep -qF "cannot read the architecture" "$WORK/err"; then
    bad "appcast: unreadable architecture refused for the wrong reason: $(cat "$WORK/err")"
else ok "appcast: unreadable architecture refused before signing"; fi
# The items already published count as much as new ones: Sparkle offers the highest item that passes, so
# one unmarked old release is what an Intel Mac gets once every newer item is ruled out. Every release up
# to 2.15.0 is arm64 only; later ones are not forced to be, as a universal release may come.
expect_ok   "appcast: every published release up to 2.15.0 requires arm64" "" \
    python3 -I "$WORK/hardware.py" released "$ROOT/appcast.xml" 2.15.0
# A checkout vendored before the stamp existed: executable tools that nothing ever checked. The key file
# matches, so only the fetch can stop them from being handed the key. They record being run at all, since
# a refusal after the signing step would be too late.
UNSTAMPED="$WORK/unstamped-root"
mkdir -p "$UNSTAMPED/.sparkle-tools" "$UNSTAMPED/Frameworks/Sparkle.framework"
cp "$ROOT/update_appcast.sh" "$ROOT/fetch_sparkle.sh" "$ROOT/appcast.xml" "$UNSTAMPED/"
ln -s "$ROOT/scripts" "$UNSTAMPED/scripts"
for tool in generate_keys sign_update generate_appcast; do
    printf '#!/bin/bash\necho "$0" >> "%s"\n' "$WORK/unchecked-ran" > "$UNSTAMPED/.sparkle-tools/$tool"
    chmod +x "$UNSTAMPED/.sparkle-tools/$tool"
done
if appcast_env "$UNSTAMPED/update_appcast.sh" "$WORK/StatsBar-v99.0.0.dmg" >/dev/null 2>"$WORK/err"; then
    bad "appcast: tools without a stamp were accepted"
elif [ -e "$WORK/unchecked-ran" ]; then bad "appcast: tools without a stamp were run: $(cat "$WORK/unchecked-ran")"
elif ! grep -qF "the pinned Sparkle tools are not available" "$WORK/err"; then
    bad "appcast: tools without a stamp refused for the wrong reason: $(cat "$WORK/err")"
else ok "appcast: tools without a stamp never reach the signing step"; fi
if cmp -s "$ROOT/appcast.xml" "$WORK/appcast.before"; then ok "appcast: appcast.xml untouched by refused runs"
else bad "appcast: appcast.xml changed — restore it with git checkout -- appcast.xml"; fi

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
# The seal. codesign -d -r- reads the requirement without checking that the code still matches what was
# signed, so a bundle edited after signing prints the same requirement as the original and would pass the
# comparison above. A file added inside a signed bundle is the simplest such edit: --verify --strict
# reports "a sealed resource is missing or invalid" while -d -r- is unchanged. The intact copy passing
# first is what makes the refusal mean the seal and not the fixture.
signed_app "$WORK/sealed.app" 99.0.0 "$WANT_PUB" "$ID_OK"
cp -R "$WORK/sealed.app" "$WORK/tampered.app"
mkdir -p "$WORK/tampered.app/Contents/Resources"
echo planted > "$WORK/tampered.app/Contents/Resources/planted"
expect_ok   "identity: intact signed bundle passes" "✅ designated requirement unchanged: $ID_OK" \
    "$CONT" "$WORK/sealed.app" "$WORK/sealed.app"
expect_fail "identity: bundle modified after signing is refused" "seal" \
    "$CONT" "$WORK/tampered.app" "$WORK/sealed.app"
# Spoofing. The requirement TEXT is chosen by whoever signs: codesign -s - -r="designated => <the previous
# release's requirement>" makes an ad-hoc bundle print exactly that line, no cdhash, intact seal — so text
# equality alone passes it. REQ_A names a certificate leaf hash no fixture here can be signed by, so the
# only thing that can refuse this case is asking whether the new code actually SATISFIES that requirement.
signed_app "$WORK/spoof-old.app" 98.0.0 "$WANT_PUB" "$REQ_A"
signed_app "$WORK/spoof-new.app" 99.0.0 "$WANT_PUB" "$REQ_A"
expect_fail "identity: copied requirement text without the certificate is refused" "does not satisfy" \
    "$CONT" "$WORK/spoof-new.app" "$WORK/spoof-old.app"

# An unreadable PREVIOUS requirement. The previous release is the one input this script never verifies, so
# it can be unsigned (an asset uploaded by hand). `codesign -d -r-` then fails, and as a bare assignment
# that used to kill the script under set -e with empty stderr, before judge could say anything. The new
# build is a signed fixture, so only the previous side can be the cause.
printf '#!/bin/sh\n' > "$WORK/unsigned-bin"
expect_fail "identity: unsigned previous code is refused with a message naming it" \
    "could not read the previous code's designated requirement ($WORK/unsigned-bin)" \
    "$CONT" "$WORK/sealed.app" "$WORK/unsigned-bin"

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

# The script decodes the secret into an extensionless mktemp file, and `security import` cannot infer the
# format from such a name: without `-f pkcs12` a perfectly good .p12 fails with "Unknown format in
# import", which the script then misreports as a wrong password (this broke the first real release run).
# A WRONG password on a valid .p12 pins both halves: the format was detected, and the password is what
# got judged. The script's create-keychain adds the keychain to the user's search list, so it is deleted
# again here; a leftover entry would hide nothing today but would rot into a dangling search-list path.
"$OPENSSL" req -x509 -newkey rsa:2048 -nodes -subj "/CN=StatsBar Test" -days 1 \
    -keyout "$WORK/id.key" -out "$WORK/id.crt" 2>/dev/null
"$OPENSSL" pkcs12 -export -inkey "$WORK/id.key" -in "$WORK/id.crt" -passout pass:right-password \
    -out "$WORK/id.p12" 2>/dev/null
expect_fail "import: valid .p12 is format-detected (wrong password is judged as such)" \
    "passphrase you entered is not correct" \
    env CI=true P12_BASE64="$(base64 < "$WORK/id.p12" | tr -d '\n')" P12_PASSWORD=wrong-password \
    "$IMPORT" "$WORK/format.keychain-db"
security delete-keychain "$WORK/format.keychain-db" >/dev/null 2>&1 || true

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

# ── check_no_open_appcast_pr.sh (gh stubbed) ──────────────────────────────────────────────────────────
# Every appcast run starts from main, where an earlier appcast PR that is still open is invisible; a second
# run would splice at the same marker line and the two PRs would conflict, leaving appcast.xml to be fixed
# by hand, past every check update_appcast.sh makes. Matched as a branch PREFIX: a branch that merely
# contains the string is someone else's work and must not block a release.
PENDING="$HERE/check_no_open_appcast_pr.sh"
expect_fail "pending: an open appcast PR is refused and named" "https://example.invalid/pull/7" \
    with_stub env GITHUB_REPOSITORY=o/r \
    GH_STUB_PRS="$(printf 'feature/x\thttps://example.invalid/pull/6\nrelease/appcast-v2.15.0\thttps://example.invalid/pull/7')" \
    "$PENDING"
expect_fail "pending: the refusal names the branch" "release/appcast-v2.15.0" \
    with_stub env GITHUB_REPOSITORY=o/r GH_STUB_PRS="$(printf 'release/appcast-v2.15.0\thttps://example.invalid/pull/7')" \
    "$PENDING"
expect_ok   "pending: open PRs on other branches pass" "✅ no open release/appcast-* pull request" \
    with_stub env GITHUB_REPOSITORY=o/r \
    GH_STUB_PRS="$(printf 'feature/x\thttps://example.invalid/pull/6\ndocs/release/appcast-notes\thttps://example.invalid/pull/8')" \
    "$PENDING"
expect_ok   "pending: no open PRs pass" "✅ no open release/appcast-* pull request" \
    with_stub env GITHUB_REPOSITORY=o/r GH_STUB_PRS="" "$PENDING"
# A failed query is not "no PRs": treating it so would reopen exactly the race this guard closes.
expect_fail "pending: a failed PR query is refused" "could not list open pull requests" \
    with_stub env GITHUB_REPOSITORY=o/r GH_STUB_PRLIST=fail "$PENDING"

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

# ── fetch_sparkle.sh (curl stubbed, throwaway root) ───────────────────────────────────────────────────
# What this script unpacks is linked into the shipped app and signs with the Sparkle key, so both answers
# are pinned here: what it refuses to unpack, and when it may skip the download. A copy runs in its own
# root (the script works beside itself), so the real Frameworks/ is never the one replaced. The copy's
# pinned hash is rewritten to the fixture's by sed rather than through an environment override: a script
# whose check the environment can redirect would be a weaker check in the workflow that holds the key.
FETCH_ROOT="$WORK/fetch-root"
FETCH="$FETCH_ROOT/fetch_sparkle.sh"
CURL_LOG="$WORK/curl.log"
mkdir -p "$FETCH_ROOT" "$WORK/curl-bin" "$WORK/sparkle-src/Sparkle.framework/Versions/B" "$WORK/sparkle-src/bin"
# FETCH_ARCHIVE is what the "server" returns. FETCH_CURL=fail leaves a partial file and exits as curl does
# on an HTTP error, so a script that ignored the status would go on with that file.
cat > "$WORK/curl-bin/curl" <<'STUB'
#!/bin/bash
echo "curl $*" >> "$CURL_LOG"
out=
while [ "$#" -gt 0 ]; do case "$1" in -o) out="$2"; shift ;; esac; shift; done
if [ "${FETCH_CURL:-ok}" = fail ]; then
    echo partial > "$out"; echo "curl: (22) The requested URL returned error: 503" >&2; exit 22
fi
cp "$FETCH_ARCHIVE" "$out"
STUB
chmod +x "$WORK/curl-bin/curl"
echo new > "$WORK/sparkle-src/Sparkle.framework/Versions/B/Sparkle"
ln -s B "$WORK/sparkle-src/Sparkle.framework/Versions/Current"
for tool in generate_keys sign_update generate_appcast; do
    printf '#!/bin/bash\necho new\n' > "$WORK/sparkle-src/bin/$tool"
    chmod +x "$WORK/sparkle-src/bin/$tool"
done
tar -cJf "$WORK/sparkle-good.tar.xz" -C "$WORK/sparkle-src" Sparkle.framework bin
# Same layout, one changed file: it unpacks perfectly, so only the hash can tell it from the good one.
echo evil > "$WORK/sparkle-src/Sparkle.framework/Versions/B/Sparkle"
tar -cJf "$WORK/sparkle-evil.tar.xz" -C "$WORK/sparkle-src" Sparkle.framework bin
head -c 100 "$WORK/sparkle-good.tar.xz" > "$WORK/sparkle-short.tar.xz"
GOOD_SHA="$(shasum -a 256 "$WORK/sparkle-good.tar.xz" | cut -d ' ' -f 1)"
sed "s/^SPARKLE_SHA256=.*/SPARKLE_SHA256=\"$GOOD_SHA\"/" "$ROOT/fetch_sparkle.sh" > "$FETCH"
chmod +x "$FETCH"

# fetch_case <archive> [VAR=value...] — one run; output in fetch.out / err, downloads counted in CURL_LOG.
fetch_case() {
    local archive="$1"
    shift
    : > "$CURL_LOG"
    env PATH="$WORK/curl-bin:$PATH" CURL_LOG="$CURL_LOG" FETCH_ARCHIVE="$archive" "$@" \
        "$FETCH" >"$WORK/fetch.out" 2>"$WORK/err"
}
# vendor_old — an older Sparkle, as every checkout made before the stamp existed has it: no stamp.
vendor_old() {
    rm -rf "$FETCH_ROOT/Frameworks" "$FETCH_ROOT/.sparkle-tools"
    mkdir -p "$FETCH_ROOT/Frameworks/Sparkle.framework/Versions/B" "$FETCH_ROOT/.sparkle-tools"
    echo old > "$FETCH_ROOT/Frameworks/Sparkle.framework/Versions/B/Sparkle"
    local tool
    for tool in generate_keys sign_update generate_appcast; do
        printf '#!/bin/bash\necho old\n' > "$FETCH_ROOT/.sparkle-tools/$tool"
        chmod +x "$FETCH_ROOT/.sparkle-tools/$tool"
    done
}
# vendored — "<framework> <sign_update>", each old, new or evil: which release each half came from.
vendored() {
    echo "$(cat "$FETCH_ROOT/Frameworks/Sparkle.framework/Versions/B/Sparkle" 2>/dev/null)" \
         "$("$FETCH_ROOT/.sparkle-tools/sign_update" 2>/dev/null)"
}
# fetch_replaces <name> / fetch_skips <name> — a run against the good archive that must download and
# vendor it, or must succeed without asking the network at all.
fetch_replaces() {
    if ! fetch_case "$WORK/sparkle-good.tar.xz"; then bad "$1: exited non-zero: $(cat "$WORK/err")"
    elif [ ! -s "$CURL_LOG" ]; then bad "$1: nothing was downloaded, vendored is '$(vendored)'"
    elif [ "$(vendored)" != "new new" ]; then bad "$1: vendored is '$(vendored)', want 'new new'"
    else ok "$1"; fi
}
fetch_skips() {
    if ! fetch_case "$WORK/sparkle-good.tar.xz"; then bad "$1: exited non-zero: $(cat "$WORK/err")"
    elif [ -s "$CURL_LOG" ]; then bad "$1: downloaded again"
    else ok "$1"; fi
}
# fetch_refuses <name> <stderr-substring> <archive> [VAR=value...] — over an older vendored copy: the run
# fails, says why, and leaves both halves of that copy as they were.
fetch_refuses() {
    local name="$1" want="$2"
    shift 2
    vendor_old
    if fetch_case "$@"; then bad "$name: exited 0, vendored is '$(vendored)'"
    elif ! grep -qF -- "$want" "$WORK/err"; then bad "$name: stderr '$(cat "$WORK/err")' does not mention '$want'"
    elif [ "$(vendored)" != "old old" ]; then bad "$name: the existing copy became '$(vendored)'"
    else ok "$name"; fi
}
if grep -qE '^SPARKLE_SHA256="[0-9a-f]{64}"$' "$ROOT/fetch_sparkle.sh"; then ok "sparkle: a SHA-256 is pinned"
else bad "sparkle: fetch_sparkle.sh pins no SHA-256"; fi
# From an empty checkout, which is what every runner without a cache has: the archive below unpacks without
# an error, so before the hash was pinned this run vendored it and exited 0.
if fetch_case "$WORK/sparkle-evil.tar.xz"; then
    bad "sparkle: an altered archive was vendored into an empty checkout: '$(vendored)'"
elif [ -e "$FETCH_ROOT/Frameworks" ] || [ -e "$FETCH_ROOT/.sparkle-tools" ]; then
    bad "sparkle: a refused archive left files behind"
else ok "sparkle: an altered archive leaves an empty checkout empty"; fi
fetch_replaces "sparkle: right hash is vendored into an empty checkout"
if [ -L "$FETCH_ROOT/Frameworks/Sparkle.framework/Versions/Current" ]; then ok "sparkle: framework symlinks survive"
else bad "sparkle: Versions/Current is not a symlink, which breaks the framework's signature"; fi
fetch_skips    "sparkle: a second run stays off the network"
fetch_refuses  "sparkle: wrong hash is refused before unpacking" "SHA-256 mismatch" "$WORK/sparkle-evil.tar.xz"
fetch_refuses  "sparkle: truncated file is refused before unpacking" "SHA-256 mismatch" "$WORK/sparkle-short.tar.xz"
fetch_refuses  "sparkle: failed download is reported" "could not download" "$WORK/sparkle-good.tar.xz" FETCH_CURL=fail
vendor_old
fetch_replaces "sparkle: a copy without a stamp is replaced"
fetch_skips    "sparkle: the replaced copy is stamped"
# Bumping either half of the pin alone must fetch again. The hash case is the one a version-only stamp
# would miss: a version whose pin was corrected keeps its number.
vendor_old
echo "2.0.0 $GOOD_SHA" > "$FETCH_ROOT/.sparkle-tools/.vendored"
fetch_replaces "sparkle: a stamp for another version is stale"
PINNED_VERSION="$(sed -n 's/^SPARKLE_VERSION="\(.*\)"$/\1/p' "$ROOT/fetch_sparkle.sh")"
vendor_old
echo "$PINNED_VERSION 0000000000000000000000000000000000000000000000000000000000000000" \
    > "$FETCH_ROOT/.sparkle-tools/.vendored"
fetch_replaces "sparkle: a stamp for another hash is stale"
rm -rf "$FETCH_ROOT/Frameworks"
fetch_replaces "sparkle: a stamp without the framework is not trusted"
rm -f "$FETCH_ROOT/.sparkle-tools/generate_keys"
fetch_replaces "sparkle: a stamp without every tool is not trusted"
# A run that dies while copying (disk full, Ctrl-C). It starts from a fitting stamp with the framework
# gone, and fails only after the tools have landed: everything the skip looks at is then in place, so a
# stamp that was kept, or written too early, would make the next run take the half-done copy for complete.
mkdir -p "$WORK/cp-bin"
cat > "$WORK/cp-bin/cp" <<'STUB'
#!/bin/bash
/bin/cp "$@" || exit
case "${@: -1}" in .sparkle-tools/) echo "cp: No space left on device" >&2; exit 1 ;; esac
STUB
chmod +x "$WORK/cp-bin/cp"
rm -rf "$FETCH_ROOT/Frameworks"
if fetch_case "$WORK/sparkle-good.tar.xz" PATH="$WORK/cp-bin:$WORK/curl-bin:$PATH"; then
    bad "sparkle: an interrupted copy exited 0"
elif ! grep -qF "No space left on device" "$WORK/err"; then
    bad "sparkle: interrupted copy failed for another reason: $(cat "$WORK/err")"
elif [ -e "$FETCH_ROOT/.sparkle-tools/.vendored" ]; then bad "sparkle: an interrupted copy is stamped"
else ok "sparkle: an interrupted copy is not stamped"; fi
fetch_replaces "sparkle: the run after an interrupted one downloads again"

# ── summary ───────────────────────────────────────────────────────────────────────────────────────────
echo "$PASS passed, $FAILED failed"
[ "$FAILED" -eq 0 ] && [ "$PASS" -gt 0 ]
