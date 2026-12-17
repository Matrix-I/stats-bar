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
[ -x "$ROOT/.sparkle-tools/sign_update" ] || bad "appcast: .sparkle-tools missing — run ./fetch_sparkle.sh first"
NO_NET="http://127.0.0.1:9"
signed_app() {   # <app-dir> <version> <SUPublicEDKey> <requirement>
    local plist="$1/Contents/Info.plist"
    mkdir -p "$1/Contents/MacOS"
    cp /usr/bin/true "$1/Contents/MacOS/StatsBar"
    /usr/libexec/PlistBuddy -c "Add :CFBundleExecutable string StatsBar" \
        -c "Add :CFBundleIdentifier string local.statsbar" \
        -c "Add :CFBundleShortVersionString string $2" -c "Add :CFBundleVersion string $2" \
        -c "Add :LSMinimumSystemVersion string 13.0" -c "Add :SUPublicEDKey string $3" "$plist" >/dev/null
    codesign --force -s - -r="designated => $4" "$1" 2>/dev/null || bad "appcast: could not sign $1"
}
appcast_dmg() {   # <version> <SUPublicEDKey> <requirement> <out.dmg>
    local stage="$WORK/stage-$$-$RANDOM"
    signed_app "$stage/StatsBar.app" "$1" "$2" "$3"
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
appcast_env() {
    with_stub env GH_STUB_RELEASES="$(printf 'v99.0.0\nv98.0.0')" GH_STUB_DOWNLOAD=ok GH_STUB_DMG="$WORK/prev-98.dmg" \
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
cp "$ROOT/update_appcast.sh" "$ROOT/appcast.xml" "$SPLICE/"
ln -s "$ROOT/scripts" "$SPLICE/scripts"
ln -s "$ROOT/.sparkle-tools" "$SPLICE/.sparkle-tools"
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

# ── summary ───────────────────────────────────────────────────────────────────────────────────────────
echo "$PASS passed, $FAILED failed"
[ "$FAILED" -eq 0 ] && [ "$PASS" -gt 0 ]
