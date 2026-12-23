#!/bin/bash
# build_app.sh — compiles the Sources/ tree and packages it into StatsBar.app
# Requires: Xcode Command Line Tools (xcode-select --install)

set -euo pipefail
cd "$(dirname "$0")"

APP=StatsBar

# By default, relaunch the app once it's built so "build finished" actually means "the new
# version is running". Pass --no-launch to only produce the bundle (used by build_dmg.sh).
RELAUNCH=1
for arg in "$@"; do
    case "$arg" in
        --no-launch) RELAUNCH=0 ;;
    esac
done

# Sparkle (auto-update) is linked in. Fetch the pinned framework if it's not vendored yet — this is a
# no-op on subsequent builds, so normal rebuilds don't touch the network.
./fetch_sparkle.sh

# Compile every source file in Sources/ as one module. The other top-level *.swift files
# (icon_gen.swift, screeninfo.swift) are standalone tools and are deliberately excluded.
# -F/-framework link Sparkle; the added @rpath resolves it from Contents/Frameworks at runtime.
SOURCES=$(find Sources -name '*.swift')
# -target pins the deployment target. WITHOUT it swiftc defaults to the build machine's OS, which
# (a) produces a binary that won't load on anything older, contradicting the LSMinimumSystemVersion
# declared below, and (b) silently disables availability checking — a macOS 14+ API then compiles
# without a warning and crashes at runtime. 13.0 is the lowest this tree builds at as-is: macOS 12
# is blocked by NSHostingView.sizingOptions, macOS 11 additionally by kIOMainPortDefault. Keep this
# in step with LSMinimumSystemVersion. The arch comes from uname so that building on an Intel Mac
# still produces a native x86_64 binary rather than cross-compiling to arm64.
TARGET="$(uname -m)-apple-macos13.0"

# Which SDK, and why this is not always the default one.
#
# The macOS 27 SDK declares @State, @Binding and the rest of SwiftUI's property wrappers as MACROS,
# which the compiler can only expand by loading a plugin — SwiftUIMacros. That plugin ships with full
# Xcode and NOT with the Command Line Tools, and this tree has only ever needed the CLT. So on a
# machine with CLT 27 every SwiftUI file in Sources/View fails with "plugin for module 'SwiftUIMacros'
# not found", including files nobody has touched, and a two-line SwiftUI probe fails the same way.
# Nothing in this repo can fix that: the plugin is simply not on the machine.
#
# What is on the machine is the previous SDK, which CLT 27 installs beside the new one and which
# declares those wrappers the old way. Building against it costs nothing here — the deployment target
# is macOS 13 and this app calls no macOS 27 API — so the fallback is to the newest SDK that can
# actually compile the tree, preferring the default whenever it works.
#
# Probing rather than version-matching: the question is "does this SDK need a plugin I do not have",
# and the honest way to ask it is to compile something that would need one. A version check would
# also have to guess which future CLT starts shipping the plugin.
PROBE="$(mktemp -t statsbar-sdk-probe)".swift
BUILD_TMP="$(mktemp -d -t statsbar-build)"
trap 'rm -rf "$PROBE" "$BUILD_TMP"' EXIT
printf 'import SwiftUI\nstruct P: View { @State var n = 0; var body: some View { Text("\\(n)") } }\n' > "$PROBE"
sdk_compiles() { swiftc -parse-as-library -target "$TARGET" -sdk "$1" -typecheck "$PROBE" >/dev/null 2>&1; }

SDKROOT_FLAGS=()
DEFAULT_SDK="$(xcrun --show-sdk-path)"
if ! sdk_compiles "$DEFAULT_SDK"; then
    FALLBACK=""
    # Newest first, so a machine carrying several older SDKs picks the closest one that works.
    for candidate in $(ls -d "$(dirname "$DEFAULT_SDK")"/MacOSX*.sdk 2>/dev/null | sort -Vr); do
        [ "$candidate" = "$DEFAULT_SDK" ] && continue
        if sdk_compiles "$candidate"; then FALLBACK="$candidate"; break; fi
    done
    if [ -z "$FALLBACK" ]; then
        echo "❌ No SDK on this machine can compile SwiftUI: $(basename "$DEFAULT_SDK") needs the" >&2
        echo "   SwiftUIMacros plugin, which ships only with full Xcode, and no older SDK is installed." >&2
        echo "   Install Xcode, or an older Command Line Tools package, and try again." >&2
        exit 1
    fi
    echo "⚠️  $(basename "$DEFAULT_SDK") needs the SwiftUIMacros plugin (full Xcode only) — building against $(basename "$FALLBACK")."
    SDKROOT_FLAGS=(-sdk "$FALLBACK")
fi

# Code signing.
#
# macOS ties granted permissions (TCC: Location — used for the Wi-Fi network name — Screen
# Recording, etc.) to the code-signing "designated requirement". An *ad-hoc* signature's requirement
# is the binary's cdhash, which changes on every build, so an ad-hoc-signed app is treated as brand
# new after each rebuild/version bump and re-prompts for permission. Signing with a *stable* identity
# keeps the requirement constant (identifier + certificate), so permissions persist across upgrades.
#
# Set STATSBAR_SIGN_IDENTITY to a code-signing certificate name to use it; a free self-signed one
# works fine for local use. To create one: Keychain Access ▸ Certificate Assistant ▸ Create a
# Certificate… → Name "StatsBar Local", Identity Type "Self Signed Root", Certificate Type
# "Code Signing". Then either `export STATSBAR_SIGN_IDENTITY="StatsBar Local"` or just name it
# that (the default below). Without a matching identity we fall back to ad-hoc (re-prompts remain).
#
# NOTE: we look the identity up WITHOUT `find-identity -v`. A self-signed cert isn't trusted as a
# root, so the `-v` (valid) filter hides it — but codesign signs with it fine anyway (signing needs
# the private key, not a trusted chain), and TCC keys permissions to the cert hash regardless of
# trust. So requiring `-v` here would needlessly fall back to ad-hoc for exactly the self-signed
# local cert this is meant to use. We still confirm a private key exists (an identity, not a bare
# cert) by matching the numbered "N) <hash> "<name>"" identity line.
SIGN_IDENTITY="${STATSBAR_SIGN_IDENTITY:-StatsBar Local}"
if security find-identity -p codesigning 2>/dev/null | grep -qF "\"$SIGN_IDENTITY\""; then
    echo "🔏 Signing with stable identity: $SIGN_IDENTITY (permissions persist across upgrades)"
    SIGN_TO="$SIGN_IDENTITY"
else
    echo "🔏 No stable signing identity ('$SIGN_IDENTITY') — ad-hoc signing."
    echo "   Permissions (e.g. Location) will re-prompt after each rebuild. See build_app.sh header."
    SIGN_TO="-"
fi

# The fan helper: a separate root LaunchDaemon, so a separate binary. Helper/ sits outside Sources/
# precisely so the `find Sources` above never pulls it into the app module. It takes two files
# from Core: FanControl.swift, the wire protocol and the RPM clamp, which the app uses too, so the two
# cannot disagree about what a command means; and Fans.swift, the helper's own state, which is there
# for the tests to reach. No -parse-as-library: Helper/main.swift is top-level code.
# FanHelperInstaller copies it from Resources into /Library/PrivilegedHelperTools on the user's say-so.
#
# Built and signed BEFORE the app, because the app carries its code directory hash: the installer runs
# as root and must refuse a helper swapped inside the bundle, so the hash has to live somewhere the
# swapper cannot write, which is the app's own signed code (see FanHelperInstaller). Signing the helper
# again afterwards with another identity changes that hash, and the app then refuses to install it. It
# is signed with an explicit identifier because codesign would otherwise derive one from the file name.
HELPER="$BUILD_TMP/local.statsbar.fanhelper"
echo "🔨 Compiling the fan helper (Helper/*.swift) ..."
# shellcheck disable=SC2086
swiftc -O -target "$TARGET" ${SDKROOT_FLAGS[@]+"${SDKROOT_FLAGS[@]}"} Helper/*.swift \
    Sources/Core/FanControl.swift Sources/Core/Fans.swift -o "$HELPER"
if [ "$SIGN_TO" = "-" ]; then
    codesign --force -s - -i local.statsbar.fanhelper "$HELPER" || echo "⚠️  ad-hoc codesign of the fan helper failed"
else
    codesign --force -s "$SIGN_TO" -i local.statsbar.fanhelper "$HELPER"
fi
HELPER_HASH="$(codesign -dvvv "$HELPER" 2>&1 | sed -n 's/^CDHash=//p' || true)"
[ -n "$HELPER_HASH" ] || { echo "❌ The fan helper has no code directory hash — is it signed?" >&2; exit 1; }
printf '%s' "$HELPER_HASH" > "$BUILD_TMP/helper.cdhash"

echo "🔨 Compiling $APP (Sources/*.swift) ..."
# shellcheck disable=SC2086
swiftc -O -parse-as-library -target "$TARGET" ${SDKROOT_FLAGS[@]+"${SDKROOT_FLAGS[@]}"} $SOURCES \
    -F "$PWD/Frameworks" -framework Sparkle \
    -Xlinker -rpath -Xlinker "@executable_path/../Frameworks" \
    -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __fanhelper -Xlinker "$BUILD_TMP/helper.cdhash" \
    -o "$APP"

echo "📦 Building the app bundle ..."
rm -rf "$APP.app"
mkdir -p "$APP.app/Contents/MacOS" "$APP.app/Contents/Resources"
mv "$APP" "$APP.app/Contents/MacOS/$APP"

# Embed Sparkle so the linked @rpath (@executable_path/../Frameworks) resolves at runtime. -R keeps
# the framework's version symlinks intact (codesign requires the canonical Versions/Current layout).
mkdir -p "$APP.app/Contents/Frameworks"
cp -R Frameworks/Sparkle.framework "$APP.app/Contents/Frameworks/"

if [ -f "AppIcon.icns" ]; then
    cp "AppIcon.icns" "$APP.app/Contents/Resources/AppIcon.icns"
fi

cp "$HELPER" "$APP.app/Contents/Resources/"

cat > "$APP.app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
 "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>       <string>StatsBar</string>
    <key>CFBundleIdentifier</key>       <string>local.statsbar</string>
    <key>CFBundleName</key>             <string>StatsBar</string>
    <key>CFBundleIconFile</key>         <string>AppIcon</string>
    <key>CFBundlePackageType</key>      <string>APPL</string>
    <!-- Version. Between releases the marketing version carries a -SNAPSHOT suffix, so a locally built
         app is never mistaken for a shipped one. Cutting release X.Y.Z means: drop the suffix here,
         release, then bump to the next X.(Y+1).0-SNAPSHOT in the following commit.
         CFBundleVersion deliberately carries NO suffix — Apple requires one to three period-separated
         integers there, and Sparkle compares it against the appcast to decide whether an update is
         newer, so it is bumped (without the suffix) at the same time. -->
    <key>CFBundleShortVersionString</key><string>2.16.0-SNAPSHOT</string>
    <key>CFBundleVersion</key>          <string>2.16.0</string>
    <key>LSMinimumSystemVersion</key>   <string>13.0</string>
    <key>LSUIElement</key>              <true/>
    <!-- Sparkle auto-update. SUFeedURL is the appcast (kept in the repo, served raw from GitHub);
         SUPublicEDKey is the EdDSA public key whose private half (in the release machine's keychain)
         signs each update — Sparkle refuses any download that doesn't verify against it. -->
    <key>SUFeedURL</key>
    <string>https://raw.githubusercontent.com/Matrix-I/stats-bar/main/appcast.xml</string>
    <key>SUPublicEDKey</key>
    <string>T9m2CL18FlN4xB3BR8rb6XNk7kFTCk4IWMIXlcp7WGE=</string>
    <!-- How often Sparkle's background scheduler checks the appcast, in seconds: 6 hours. Sparkle's
         built-in default is 1 day; this key sets the initial value (Sparkle enforces a 1-hour floor).
         We never set updater.updateCheckInterval in code, so this Info.plist value governs on every
         install — no user default shadows it. -->
    <key>SUScheduledCheckInterval</key>
    <integer>21600</integer>
    <!-- The Network item reads the Wi-Fi network name (SSID), which macOS 14+ only reveals to apps
         holding Location Services authorization. Both keys are provided so the prompt shows on old
         and new systems; nothing else in the app uses location. -->
    <key>NSLocationUsageDescription</key>
    <string>StatsBar shows the name of the Wi-Fi network you're connected to.</string>
    <key>NSLocationWhenInUseUsageDescription</key>
    <string>StatsBar shows the name of the Wi-Fi network you're connected to.</string>
    <!-- The Bluetooth item reads per-device battery levels via IOBluetoothDevice for accessories
         (e.g. BLE mice) whose levels system_profiler doesn't report. macOS aborts the process on
         first Bluetooth access unless this key is present, so it is mandatory. -->
    <key>NSBluetoothAlwaysUsageDescription</key>
    <string>StatsBar shows the battery level of your connected Bluetooth devices.</string>
</dict>
</plist>
PLIST

# Sign inside-out: the embedded Sparkle framework first (it nests Updater.app + XPC services, which
# codesign --deep signs with our identity so Sparkle's runtime sees a matching signature), then seal the
# app bundle around it and the fan helper, which was signed when it was built. Ad-hoc ('-') signing is
# tolerated on failure; a real identity must succeed.
SPARKLE_FW="$APP.app/Contents/Frameworks/Sparkle.framework"
if [ "$SIGN_TO" = "-" ]; then
    # `|| ...` alone is what tolerates the failure; the 2>/dev/null this used to carry additionally
    # threw away the reason. That matters because ad-hoc is the branch CI takes — a runner keychain has
    # no "StatsBar Local" — so a signing failure there showed up only afterwards as a bare
    # `codesign --verify` error with its diagnostic already discarded, and would not reproduce locally,
    # where the other branch is fatal and loud.
    codesign --force --deep -s - "$SPARKLE_FW" || echo "⚠️  ad-hoc codesign of Sparkle.framework failed"
    codesign --force -s - "$APP.app" || echo "⚠️  ad-hoc codesign of $APP.app failed"
else
    codesign --force --deep -s "$SIGN_TO" "$SPARKLE_FW"
    codesign --force -s "$SIGN_TO" "$APP.app"
fi

# The app must carry the hash of the helper it ships with. Nothing else notices when it does not: the
# app builds, signs and runs, and only "Enable fan control…" fails, on the user's machine. Both sides are
# read back from the finished bundle, so a lost linker flag and a helper signed again both end here.
segedit "$APP.app/Contents/MacOS/$APP" -extract __TEXT __fanhelper "$BUILD_TMP/linked.cdhash" || true
LINKED_HASH="$(cat "$BUILD_TMP/linked.cdhash" 2>/dev/null || true)"
SHIPPED_HASH="$(codesign -dvvv "$APP.app/Contents/Resources/local.statsbar.fanhelper" 2>&1 | sed -n 's/^CDHash=//p' || true)"
if [ -z "$SHIPPED_HASH" ] || [ "$LINKED_HASH" != "$SHIPPED_HASH" ]; then
    echo "❌ The app carries the fan helper hash '$LINKED_HASH', but the bundled helper has '$SHIPPED_HASH'." >&2
    exit 1
fi

# Force LaunchServices to re-register this exact bundle and drop any cached icon render, so the
# freshly built AppIcon appears immediately (in Finder and in notifications posted by the app)
# instead of a stale/generic placeholder. lsregister is the private LaunchServices support tool;
# touch bumps mtime so IconServices re-rasterizes. Best-effort — never fail the build over it.
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Versions/A/Frameworks/LaunchServices.framework/Versions/A/Support/lsregister
[ -x "$LSREGISTER" ] && "$LSREGISTER" -f "$PWD/$APP.app" 2>/dev/null || true
touch "$APP.app"

echo ""
echo "✅ Done: $APP.app"

if [ "$RELAUNCH" -eq 1 ]; then
    echo "🔄 Relaunching $APP ..."
    # Quit any running copy first — a menu-bar (LSUIElement) app has no window for `open` to
    # activate, so without this it would just no-op against the old instance and the new build
    # would never come up.
    pkill -x "$APP" 2>/dev/null || true
    # LaunchServices can briefly return -600 (procNotFound) right after the old instance dies,
    # so a single `open` here fails and the app looks like it "won't start". Retry until it takes.
    launched=0
    for _ in 1 2 3 4 5; do
        sleep 0.6
        if open "$APP.app" 2>/dev/null; then launched=1; break; fi
    done
    if [ "$launched" -eq 1 ]; then
        echo "✅ $APP is running — look for the battery glyph in the menu bar."
    else
        echo "⚠️  Auto-launch didn't take — run it manually: open $APP.app"
    fi
else
    echo "   Run it         : open $APP.app"
    echo "   Launch at login: System Settings → General → Login Items → add $APP.app"
fi
