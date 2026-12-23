// screeninfo.swift — prints the screen figures behind the height cap of StatsBar's popover.
// Run it in your own Terminal (a GUI session), not through automation:
//     swiftc screeninfo.swift -o /tmp/screeninfo && /tmp/screeninfo
import AppKit

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

// Fraction of the shown-on screen's height the popover may occupy before it starts scrolling. A copy of
// BatteryDetailView.panelHeightFraction: this file is compiled on its own, so change the two together.
let panelHeightFraction: CGFloat = 0.9

print("NSScreen.screens.count = \(NSScreen.screens.count)")
for (i, s) in NSScreen.screens.enumerated() {
    let f = s.frame
    let v = s.visibleFrame
    let isMain = (s == NSScreen.main) ? "  <- NSScreen.main" : ""
    let atOrigin = (f.origin == .zero) ? "  (origin 0,0 = menu-bar screen)" : ""
    print(String(format: "  [%d] frame=%.0fx%.0f @(%.0f,%.0f)  visibleFrame=%.0fx%.0f%@%@",
                 i, f.width, f.height, f.origin.x, f.origin.y,
                 v.width, v.height, atOrigin, isMain))
    // The popover is capped by the screen it is shown on, so every screen has its own cap.
    print(String(format: "      maxPanelHeight (cap) = visibleFrame.height * %.1f = %.0f",
                 panelHeightFraction, v.height * panelHeightFraction))
}
