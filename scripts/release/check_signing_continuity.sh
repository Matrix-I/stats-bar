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
#
# Path mode verifies the new code's seal before reading its requirement, because the reading alone proves
# nothing about the code. codesign -d -r- prints the designated requirement stored in the signature and
# never checks that the files still match it: a bundle whose Info.plist was edited, or with a file added
# or a nested component swapped after signing, prints the very same "designated =>" line and would pass
# the comparison. appcast.yml Sparkle-signs whatever DMG the published release carries, which may have
# been uploaded by hand, so this is the one place that bundle's integrity gets checked before every
# installed copy is offered it. --deep reaches nested code (Sparkle.framework); --strict refuses the
# structural oddities a plain --verify tolerates. The previous release is not re-verified: it is what
# users already run, and the question asked of it is only which requirement they trust.
#
# Path mode then asks whether the new code SATISFIES that requirement, because equal text proves nothing
# either. The requirement is written by whoever signs: `codesign -s - -r="designated => <the previous
# release's requirement>"` gives an ad-hoc bundle exactly the previous line — no cdhash for --judge to
# catch, an intact seal — and the text comparison passes it. `codesign --verify -R=<requirement>` has the
# Security framework evaluate the requirement against the code's actual signature, certificate chain
# included, which a signer cannot fake without the StatsBar Local private key. The text comparison stays
# in front of it for its clearer message in the common case (a re-created certificate), and because a
# requirement the old code merely shares with the new one is still worth refusing when the text differs.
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
}

# codesign prints the line as "designated => ..." for an explicit requirement and "# designated => ..."
# for an implicit one (ad-hoc code, for one); both forms are accepted.
requirement() {
    codesign -d -r- "$1" 2>/dev/null | sed -n 's/^#* *designated => //p' | head -1
}

if [ "${1:-}" = "--judge" ]; then
    judge "${2-}" "${3-}"
    echo "✅ designated requirement unchanged: $2"
    exit 0
fi

NEW="${1:?usage: check_signing_continuity.sh <new-code> <previous-code> | --judge <new-req> <old-req>}"
OLD="${2:?usage: check_signing_continuity.sh <new-code> <previous-code> | --judge <new-req> <old-req>}"
[ -e "$NEW" ] || fail "not found: $NEW"
[ -e "$OLD" ] || fail "not found: $OLD"
# codesign's own diagnostic is kept: it names the file that broke the seal.
SEAL="$(codesign --verify --deep --strict "$NEW" 2>&1)" \
    || fail "the new build's code signature seal is broken — modified after signing, refusing to compare:
   $SEAL"
# requirement() is read into a variable in its own statement and failed explicitly. As a bare assignment
# its non-zero exit (codesign -d -r- on unsigned code, e.g. a previous release asset uploaded by hand)
# would end the script under set -e with empty stderr, before judge could explain anything. The previous
# release is never seal-verified, so this is where an unsigned one first shows up.
OLD_REQ="$(requirement "$OLD")" \
    || fail "could not read the previous code's designated requirement ($OLD) — is it signed?"
NEW_REQ="$(requirement "$NEW")" \
    || fail "could not read the new code's designated requirement ($NEW) — is it signed?"
judge "$NEW_REQ" "$OLD_REQ"
# Exit 3 is codesign's "failed to satisfy"; any other failure is reported the same way, since either way
# the new code has not been shown to meet the requirement users' grants are keyed to.
SATISFY="$(codesign --verify --deep --strict -R="$OLD_REQ" "$NEW" 2>&1)" \
    || fail "the new build does not satisfy the previous release's designated requirement — its requirement text matches, but its signature does not meet it (copied text, wrong certificate):
   requirement: $OLD_REQ
   codesign:    $SATISFY"
echo "✅ designated requirement unchanged: $OLD_REQ"
