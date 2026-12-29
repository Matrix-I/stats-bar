#!/bin/bash
# Reproduces "clicking a menu-bar item opens no popover".
#
# NSStatusBarButton has no title or image of its own here, so once a segment subview brings Auto
# Layout into the status-item window, the button is laid out 0 pt high. The segments still draw, but
# a click hits nothing and the button's action never fires.
#
# A script rather than a Tests/StatsBarCoreTests case: the fault only exists on a live status item in
# a GUI session, and the test target compiles Sources/Core only. It compiles the real
# StatusBarSegmentView and the real status-item/button setup, both cut out of StatsBarApp.swift, so
# removing the fix from the app turns this red. It passes only when the button is exactly as tall as
# the menu bar (a partial height still loses clicks) and a point in the middle of it hits the button.
set -euo pipefail
cd "$(dirname "$0")/../.."

TMP="$(mktemp -d -t statsbar-repro)"
# An unbundled binary's defaults domain is its file name; the status item writes its position there.
NAME="statsbar-repro-$$"
trap 'rm -rf "$TMP"; defaults delete "$NAME" >/dev/null 2>&1 || true' EXIT

{
    echo 'import AppKit'
    echo '@MainActor'
    awk '/^    private final class StatusBarSegmentView/ { on = 1 }
         on { print }
         on && /^    }$/ { exit }' Sources/App/StatsBarApp.swift | sed 's/^    private final/final/'
    cat <<'SWIFT'

@main @MainActor
final class Repro: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!

    static func main() {
        let delegate = Repro()
        NSApplication.shared.delegate = delegate
        NSApplication.shared.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
SWIFT
    awk '/^        statusItem = NSStatusBar\.system\.statusItem/ { on = 1 }
         on { print }
         on && /^        }$/ { exit }' Sources/App/StatsBarApp.swift
    cat <<'SWIFT'
        let button = statusItem.button!
        let segment = StatusBarSegmentView(image: NSImage(systemSymbolName: "cpu", accessibilityDescription: nil)) {}
        button.addSubview(segment)
        let height = button.bounds.height > 0 ? button.bounds.height : NSStatusBar.system.thickness
        segment.frame = NSRect(x: 0, y: 0, width: 30, height: height)
        statusItem.length = 30
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            let bounds = button.bounds
            let center = button.convert(NSPoint(x: bounds.midX, y: NSStatusBar.system.thickness / 2), to: nil)
            let hit = button.window?.contentView?.hitTest(center) === button
            let ok = bounds.height == NSStatusBar.system.thickness && segment.frame.height == bounds.height && hit
            print("\(ok ? "PASS" : "FAIL"): status button bounds \(NSStringFromRect(bounds)), bar thickness \(NSStatusBar.system.thickness), segment height \(segment.frame.height), center hits button: \(hit)")
            exit(ok ? 0 : 1)
        }
    }

    @objc private func handleStatusBarClick() {}
}
SWIFT
} > "$TMP/repro.swift"

grep -q 'class StatusBarSegmentView' "$TMP/repro.swift" || { echo "StatusBarSegmentView not found" >&2; exit 125; }
grep -q 'button.action = ' "$TMP/repro.swift" || { echo "status button setup not found" >&2; exit 125; }
swiftc -parse-as-library -target "$(uname -m)-apple-macos13" "$TMP/repro.swift" -o "$TMP/$NAME" || exit 125
"$TMP/$NAME"
