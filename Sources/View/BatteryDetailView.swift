// BatteryDetailView.swift — the popover shown when the menu-bar item is clicked: live fans,
// the Mac battery + health + power readout, the iPhone/Android sections, settings toggles, and
// the height-management machinery that lets the popover scroll instead of overflowing the screen.

import SwiftUI
import AppKit

/// Reports the true (unclipped) height of the ScrollView's content, so the popover can be sized
/// to `min(content height, cap)` instead of relying on ScrollView's own ideal size — which SwiftUI
/// reports as ~0 in an auto-sizing container like MenuBarExtra(.window), making the window vanish.
private struct PanelHeightPreferenceKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        // Take the max, not the last value: the background GeometryReader emits a spurious 0 during
        // an early layout pass alongside the real content height, and `value = nextValue()` let that
        // 0 clobber the real measurement — leaving measuredContentHeight stuck at 0 so the popover
        // never switched to the scrolling branch. max() keeps the real height; each layout pass
        // recomputes from scratch, so it still tracks the content shrinking.
        value = max(value, nextValue())
    }
}

/// Height of the pinned footer (menu-bar settings + Refresh/Quit), measured the same way as the
/// scroll content so it can be subtracted from the cap. Same max()-not-last reasoning as above.
private struct FooterHeightPreferenceKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Height of the pinned header (the live fan rows). Measured and subtracted from the cap for the same
/// reason as the footer: the scroll area gets what is left over, not the whole cap.
private struct HeaderHeightPreferenceKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct BatteryDetailView: View {
    @ObservedObject var reader: BatteryReader
    @ObservedObject var iosReader: IOSDeviceReader
    @ObservedObject var androidReader: AndroidDeviceReader
    @ObservedObject var fanController: FanController
    @AppStorage("showMenuBarPercent") private var showMenuBarPercent = true
    @AppStorage("showIPhoneMenuBar") private var showIPhoneMenuBar = false
    @AppStorage("showAndroidMenuBar") private var showAndroidMenuBar = false

    @AppStorage("showMacFullDetails") private var showMacFullDetails = false
    @AppStorage("showMacPowerLiveDetails") private var showMacPowerLiveDetails = false

    // Show-more state for the iPhone / Android sections. Owned HERE — the same view that renders those
    // sections (see iPhoneSection / androidSection) and measures the popover height — exactly like the
    // Mac toggles above.
    //
    // Both use @AppStorage, NOT @State, and that is the whole fix for the expand "giật": an @AppStorage
    // write propagates back through UserDefaults on its own publish cycle, OUTSIDE the withAnimation
    // transaction, so SwiftUI resizes the popover in a single instant step (frame-analysis: 0 ramp frames,
    // identical to the Mac "Battery" toggle). A @State toggle animates the height over ~9 frames, and the
    // self-measuring height machinery (GeometryReader → PanelHeightPreferenceKey → measuredContentHeight)
    // stutters during that ramp — overshooting and reversing for a frame. So the clean-looking Mac toggle
    // is clean precisely BECAUSE @AppStorage skips the animation; matching it here removes the jitter.
    @AppStorage("showIPhoneFullDetails") private var showIPhoneFullDetails = false
    @AppStorage("showAndroidFullDetails") private var showAndroidFullDetails = false

    // Read by TemperatureAlerter (same key, same default) to decide whether to warn on a hot iPhone.
    @AppStorage("alertHotIPhone") private var alertHotIPhone = true
    // Governs the alert's sound, on the notification and the HUD fallback alike. Read by
    // TemperatureAlerter.soundEnabled.
    @AppStorage("alertSound") private var alertSound = true

    // visibleFrame height of the screen the popover is *actually* shown on. MenuBarExtra can open
    // the popover on any display (in a multi-monitor setup it follows the active menu bar, not
    // necessarily the primary screen), so WindowVisibilityReporter feeds us the real one via
    // `window.screen`. Seeded with a sensible menu-bar-screen guess for the very first layout pass.
    @State private var panelScreenHeight: CGFloat = BatteryDetailView.initialScreenHeight

    // Fraction of the shown-on screen's height the popover may occupy before it starts scrolling.
    // screeninfo.swift holds a copy of this factor: change the two together.
    // Shared with the Disk popover.
    static let panelHeightFraction: CGFloat = 0.9

    // Caps the popover so it never grows past `panelHeightFraction` of the screen it's shown on —
    // beyond that, the content scrolls instead of pushing the window further down.
    private var maxPanelHeight: CGFloat { panelScreenHeight * Self.panelHeightFraction }

    // Best guess before the popover window exists: the menu-bar screen (frame origin (0,0) in
    // AppKit's global space — rock-solid, unlike screens[] order or focus-following NSScreen.main).
    static var initialScreenHeight: CGFloat {
        let menuBarScreen = NSScreen.screens.first(where: { $0.frame.origin == .zero })
            ?? NSScreen.screens.first
            ?? NSScreen.main
        return menuBarScreen?.visibleFrame.height ?? 800
    }

    // Starts pinned to the cap so the very first layout pass is never 0pt tall (which made the
    // popover invisible) — GeometryReader below then corrects it down to the content's real size.
    @State private var measuredContentHeight: CGFloat = BatteryDetailView.initialScreenHeight * BatteryDetailView.panelHeightFraction

    // Measured height of the pinned footer (settings toggles + Refresh/Quit). Subtracted from the
    // cap so the scroll area never grows over it. Starts at 0 so the first pass isn't scrolled.
    @State private var footerHeight: CGFloat = 0

    // Measured height of the pinned header (the live fan rows), 0 on a fanless Mac where it renders
    // nothing. Subtracted from the cap for the same reason as footerHeight.
    @State private var headerHeight: CGFloat = 0

    // The scroll area may fill up to the cap minus whatever the two pinned bands need. Measured, not
    // estimated, so it tracks their real heights across control sizes / font settings / fan counts.
    private var maxScrollHeight: CGFloat { max(120, maxPanelHeight - headerHeight - footerHeight) }

    var body: some View {
        // Render un-scrolled by default (identical to the plain auto-sizing VStack this used to
        // be) so the very first layout pass always has a well-defined size and the popover shows.
        // Only once we've measured the scrollable content taller than the room left by the footer
        // do we switch to a ScrollView with a concrete fixed height — never an ambiguous/ideal-only
        // constraint, which is what made the window vanish before. Two bands sit OUTSIDE the ScrollView
        // so they stay pinned: the live fan rows above it (see pinnedFans) and the footer (menu-bar
        // settings + Refresh/Quit) below it, which stays reachable however tall the content gets.
        Group {
            if measuredContentHeight > maxScrollHeight {
                VStack(spacing: 0) {
                    pinnedFans
                    ScrollView { scrollableContent.background(OverlayScrollerConfigurator()) }
                        .frame(height: maxScrollHeight)
                    footer
                }
            } else {
                VStack(spacing: 0) {
                    pinnedFans
                    scrollableContent
                    footer
                }
            }
        }
        .frame(width: 300)
        .background(WindowVisibilityReporter(
            onChange: { open in
                reader.setPanelOpen(open)
                // Tell the phone readers this popover (their only consumer) is open, so they poll at ~1 Hz
                // while it's visible. Closed with its menu-bar glyph off, the iPhone reader drops to a
                // slower cadence and the Android one stops. The iPhone reader also starts a read on the
                // opening edge; the note that used to sit here said it deliberately did not, to keep a slow
                // read from landing mid-animation, but what that bought was a popover that opened on a row
                // missing Temperature / Voltage / Charging with and grew ~1.1 s later. See
                // IOSDeviceReader.setPanelOpen.
                iosReader.setPanelOpen(open)
                androidReader.setPanelOpen(open)
                // Whether the fan helper is installed, current and answering can change while the
                // popover is closed (an update, an uninstall in Terminal), so it is re-checked on open.
                if open { fanController.refresh() } else { fanController.popoverClosed() }
            },
            onScreenHeight: { h in if h > 0 { panelScreenHeight = h } }
        ))
    }

    // 🌀 Fan speeds from the SMC (live, ~1 Hz), pinned ABOVE the scroll area rather than scrolling with
    // it. The fans are a property of the Mac, not of its battery, so they have no reason to slide away
    // when the battery/iPhone/Android sections below are scrolled — and being the one band that moves
    // every second, they are the band worth keeping in view while reading the rest.
    //
    // Skipped entirely on fanless Macs (e.g. MacBook Air; FanSection decides), where this contributes no
    // rows, no divider and no padding, so the battery header is flush with the top edge exactly as it was
    // before.
    @ViewBuilder
    private var pinnedFans: some View {
        let fans = reader.info.fans
        // The Group carries the measurement, not the inner VStack: on a fanless Mac the VStack does not
        // exist, so a GeometryReader attached to it would never emit and headerHeight would keep a stale
        // non-zero value if fans ever disappeared mid-session (an SMC read that starts failing). Measured
        // out here, "no fans" reports 0 and the cap arithmetic gets the truth either way.
        Group {
            if FanSection.isShown(listed: fans.count, fanCount: reader.info.fanCount, mode: fanController.mode,
                                  message: fanController.message) {
                VStack(alignment: .leading, spacing: 12) {
                    SectionCaption("🌀 Fans (live)") { FanHelperMenu(controller: fanController) }
                    FanModeControl(controller: fanController, fans: fans, fanCount: reader.info.fanCount)
                    if let note = FanSection.note(listed: fans.count, message: fanController.message) {
                        Text(note).font(.caption2).foregroundStyle(.secondary)
                    }
                    // Not built without rows: an empty stack would still take the spacing around it.
                    if !fans.isEmpty {
                        VStack(spacing: 8) {
                            ForEach(fans) { fan in
                                FanRow(fan: fan, showIndex: fans.count > 1,
                                       manualTarget: fanController.mode == .manual
                                           ? fanController.manualTargets[fan.index] ?? fan.actual : nil,
                                       onCommit: { fanController.setTarget(fan: fan.index, rpm: $0) })
                            }
                        }
                    }
                    // Marks the pinned/scrolling boundary, mirroring the one the footer opens with.
                    // Skipped when the scroll area opens with its own ruled caption (no battery
                    // block above "⚡ Power (live)"), which would otherwise stack a second line.
                    if reader.info.hasBattery || reader.info.smcSystemTotalW == nil && reader.info.smcDCInW == nil {
                        Divider()
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 14)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .background(
            GeometryReader { proxy in
                Color.clear.preference(key: HeaderHeightPreferenceKey.self, value: proxy.size.height)
            }
        )
        .onPreferenceChange(HeaderHeightPreferenceKey.self) { headerHeight = $0 }
    }

    @ViewBuilder
    private var scrollableContent: some View {
        let i = reader.info
        VStack(alignment: .leading, spacing: 12) {

            // No battery (Mac mini / Studio / Pro): hide every gauge row; only live power remains.
            if i.hasBattery {
            // Header — the "🔋 Battery" title is centred on the line; the device name and the
            // show-more toggle are anchored to the trailing edge, overlaid on the same row (same
            // centred-title / right-aligned-control layout SectionCaption uses).
            ZStack {
                Text("🔋 Battery").font(.headline)
                HStack {
                    Spacer()
                    Text(i.deviceName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    ShowMoreButton(isOn: $showMacFullDetails)
                }
            }

            // Current charge
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Current charge")
                        .font(.system(size: 14)).foregroundStyle(.primary)
                    Spacer()
                    Text(String(format: "%.1f%%", i.chargePercent))
                        .font(.system(size: 16, weight: .semibold))
                        .monospacedDigit()
                }
                BarView(label: "Current charge", pct: i.chargePercent, color: .blue)
                Text("\(i.currentCapacity) / \(i.maxCapacity) mAh")
                    .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
            }

            // Maximum Capacity — macOS's own battery-health figure (System Information / Battery
            // Health), read via system_profiler in BatteryReader. Falls back to the raw
            // full-charge-vs-design fraction only until the first read lands.
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Maximum Capacity")
                        .font(.system(size: 14)).foregroundStyle(.primary)
                    Spacer()
                    Text(String(format: "%.0f%%", i.displayMaximumCapacity))
                        .font(.system(size: 16, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(healthColor(i.displayMaximumCapacity))
                }
                BarView(label: "Maximum Capacity", pct: i.displayMaximumCapacity, color: healthColor(i.displayMaximumCapacity))
                // The mAh pair is always worth printing; the "· raw" tail only when it is a SECOND
                // figure. Before the first system_profiler read lands — every launch — the headline
                // above already is this ratio, and printing it again read as corroboration.
                Text("\(i.maxCapacity) / \(i.designCapacity) mAh"
                     + (i.rawHealthPercent.map { String(format: " · raw %.1f%%", $0) } ?? ""))
                    .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
            }

            VStack(spacing: 6) {
                InfoRow(label: "Full charge capacity", value: "\(i.maxCapacity) mAh")
                InfoRow(label: "Design capacity", value: "\(i.designCapacity) mAh")
                if let used = i.cycleLifeFraction {
                    // The count on its own says nothing; against the pack's rated life it does.
                    InfoRow(label: "Cycle count",
                            value: "\(i.cycleCount) / \(i.designCycleCount) (\(roundedInt(used * 100))%)")
                } else {
                    InfoRow(label: "Cycle count", value: "\(i.cycleCount)")
                }
                if showMacFullDetails {
                    // Hidden rather than zeroed when absent: macOS 27 dropped the registry key and
                    // some Macs publish no SMC pack sensor either, and an invented 0.0 °C reads as a
                    // measurement.
                    if let t = i.temperatureC {
                        InfoRow(label: "Temperature", value: String(format: "%.1f °C", t))
                    }
                    InfoRow(label: "Voltage",
                            value: String(format: "%.2f V", i.voltageV))
                    InfoRow(label: "Power", value: powerText(i))
                    if i.externalConnected && i.adapterWatts > 0 {
                        InfoRow(label: "Adapter",
                                value: "\(i.adapterWatts) W \(i.adapterName)")
                    }
                    InfoRow(label: "Status", value: statusText(i))
                    if !i.serial.isEmpty {
                        InfoRow(label: "Serial", value: i.serial)
                    }
                }
            }
            }

            // ⚡ Live power rails from the SMC — these tick every second, unlike the
            // battery-gauge values above (which the OS only refreshes every ~30–60 s).
            if i.smcSystemTotalW != nil || i.smcDCInW != nil {
                SectionCaption("⚡ Power (live)") {
                    ShowMoreButton(isOn: $showMacPowerLiveDetails)
                }
                VStack(alignment: .leading, spacing: 6) {
                    if let v = i.smcSystemTotalW { InfoRow(label: "System Total", value: String(format: "%.2f W", v)) }
                    if showMacPowerLiveDetails {
                        if let v = i.smcDCInW, v > 0.05 { InfoRow(label: "DC In", value: String(format: "%.2f W", v)) }
                        if let v = i.smcBrightnessW, v > 0.05 { InfoRow(label: "Display", value: String(format: "%.2f W", v)) }
                        if let v = i.smcThunderboltLW { InfoRow(label: "Thunderbolt L", value: String(format: "%.2f W", v)) }
                        if let v = i.smcThunderboltRW { InfoRow(label: "Thunderbolt R", value: String(format: "%.2f W", v)) }
                        if let v = i.smcPPBRW { InfoRow(label: "PPBR", value: String(format: "%.2f W", v)) }
                    }
                }
            }

            // iPhone / Android built EXACTLY like the Mac "Battery" block above: a single value read
            // inline, no ForEach, no separate row View. The old ForEach over the 1 Hz-replaced
            // `iosReader.devices` array rebuilt its rows on every reader tick, and a tick landing during
            // the 0.15 s expand snapped the animation — that was the stutter. Reading one device inline
            // (like the Mac block reads `reader.info`) can't be interrupted that way.
            iPhoneSection
            androidSection
        }
        .padding(14)
        .fixedSize(horizontal: false, vertical: true)
        .background(
            GeometryReader { proxy in
                Color.clear.preference(key: PanelHeightPreferenceKey.self, value: proxy.size.height)
            }
        )
        .onPreferenceChange(PanelHeightPreferenceKey.self) { measuredContentHeight = $0 }
    }

    // Time-only for a reading captured today; date + time once it's from an earlier day, so a health
    // figure that is actually days old isn't misread as a same-day reading. (Ported from the old
    // IOSDeviceRow when the iPhone block was inlined to match the Mac battery block.)
    private static func readingStamp(_ at: Date) -> String {
        Calendar.current.isDateInToday(at)
            ? at.formatted(date: .omitted, time: .shortened)
            : at.formatted(date: .abbreviated, time: .shortened)
    }

    // 📱 iPhone / iPad — built to mirror the Mac "Battery" block EXACTLY: one value read inline
    // (`iosReader.devices.first`, the primary connected iPhone), its rows written straight into this
    // VStack with `if showIPhoneFullDetails` toggling the detail rows — no ForEach, no separate row
    // View. The previous ForEach over the 1 Hz-replaced `iosReader.devices` array rebuilt its row
    // views on every reader tick; a tick landing mid-expand snapped the 0.15 s animation. An inline
    // single-value read (exactly how the Mac block reads `reader.info`) can't be interrupted that way.
    // Only the primary device is shown now — same single-battery shape as the Mac block.
    @ViewBuilder
    private var iPhoneSection: some View {
        let device = iosReader.devices.first
        VStack(alignment: .leading, spacing: 8) {
            SectionCaption("📱 iPhone / iPad (USB / Wi-Fi)") {
                if device != nil {
                    ShowMoreButton(isOn: $showIPhoneFullDetails)
                }
            }

            if iosReader.toolsMissing {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Missing libimobiledevice.").font(.caption2).foregroundStyle(.orange)
                    Text("brew install libimobiledevice")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            } else if let status = iosReader.statusMessage {
                Text(status).font(.caption2).foregroundStyle(.secondary)
            } else if let device {
                // The single device's rows, written inline — mirrors the Mac battery block's inline rows.
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(device.name).font(.caption).fontWeight(.semibold).lineLimit(1)
                        Spacer()
                        let sub = [device.model.isEmpty ? nil : device.model,
                                   device.iosVersion.isEmpty ? nil : "iOS \(device.iosVersion)"]
                            .compactMap { $0 }.joined(separator: " · ")
                        if !sub.isEmpty {
                            Text(sub).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }

                    if device.isNetwork {
                        Text("📶 Connected over Wi-Fi (no USB data connection)")
                            .font(.caption2).foregroundStyle(.secondary)
                    }

                    if device.isStale {
                        Text("⟳ last known data — connection reconnecting")
                            .font(.caption2).foregroundStyle(.secondary)
                    }

                    if device.isLocked {
                        if device.maxCapacity != nil, let at = device.capturedAt {
                            Text("🔒 Battery health from last reading (\(Self.readingStamp(at))) — unlock the iPhone to refresh.")
                                .font(.caption2).foregroundStyle(.secondary)
                        } else {
                            Text("🔒 Unlock the iPhone to read battery health.")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }

                    if let err = device.errorMessage {
                        Text(err).font(.caption2).foregroundStyle(.red)
                    } else if device.chargePercent == nil && device.maximumCapacityPercent == nil {
                        if !device.isLocked {
                            Text("⚠ Couldn't read health data — unlock the device + Trust, then tap Refresh.")
                                .font(.caption2).foregroundStyle(.orange)
                        }
                    } else {
                        // Same block layout, fonts, mAh subline, and 12 pt group spacing as the Mac
                        // battery card above, so the two cards read identically.
                        VStack(alignment: .leading, spacing: 12) {
                            if let cp = device.chargePercent {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(alignment: .firstTextBaseline) {
                                        Text("Current charge").font(.system(size: 14)).foregroundStyle(.primary)
                                        Spacer()
                                        Text(String(format: "%.1f%%", cp))
                                            .font(.system(size: 16, weight: .semibold)).monospacedDigit()
                                    }
                                    BarView(label: "Current charge", pct: cp, color: .blue)
                                    if let cur = device.currentCapacity, let max = device.maxCapacity {
                                        Text("\(cur) / \(max) mAh")
                                            .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                                    }
                                }
                            }
                            if let mc = device.maximumCapacityPercent {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(alignment: .firstTextBaseline) {
                                        Text("Maximum Capacity").font(.system(size: 14)).foregroundStyle(.primary)
                                        Spacer()
                                        Text(String(format: "%.0f%%", mc))
                                            .font(.system(size: 16, weight: .semibold)).monospacedDigit()
                                            .foregroundStyle(healthColor(mc))
                                    }
                                    BarView(label: "Maximum Capacity", pct: mc, color: healthColor(mc))
                                    // rawHealthPercent is nil exactly when it would restate the figure
                                    // above; the old `nominalChargeCapacity != nil` test asked whether
                                    // the key was PRESENT while the headline asked whether it was
                                    // usable, so a device publishing zero there printed both.
                                    if let raw = device.rawHealthPercent {
                                        Text(String(format: "raw %.1f%% (vs design)", raw))
                                            .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                                    }
                                }
                            }
                            VStack(spacing: 6) {
                                if let max = device.maxCapacity {
                                    InfoRow(label: "Full charge capacity", value: "\(max) mAh")
                                }
                                if let design = device.designCapacity {
                                    InfoRow(label: "Design capacity", value: "\(design) mAh")
                                }
                                if let cc = device.cycleCount {
                                    InfoRow(label: "Cycle count", value: "\(cc)")
                                }
                                if showIPhoneFullDetails {
                                    if let t = device.temperatureC {
                                        InfoRow(label: "Temperature", value: String(format: "%.1f °C", t))
                                    }
                                    if let v = device.voltageV {
                                        InfoRow(label: "Voltage", value: String(format: "%.2f V", v))
                                    }
                                    if device.isCharging, let w = device.watts, w > 0.05 {
                                        InfoRow(label: "Charging with", value: String(format: "%.1f W", w))
                                    }
                                    if device.externalConnected {
                                        InfoRow(label: "Status",
                                                value: device.isCharging ? "Charging"
                                                    : (device.fullyCharged ? "Fully charged" : "Plugged in, not charging"))
                                    }
                                    if !device.serial.isEmpty {
                                        InfoRow(label: "Serial", value: device.serial)
                                    }
                                }
                            }
                        }
                        .padding(.top, 8)
                    }
                }
            } else {
                Text("No devices connected.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        // No .onAppear refresh: the read on open is driven off the window's visibility instead — see the
        // WindowVisibilityReporter note above — and the warm cache renders the same row shape meanwhile.
    }

    // 🤖 Android — inline for the same reason as iPhoneSection (was an AndroidDevicesSection child that
    // observed androidReader on its own transaction).
    @ViewBuilder
    private var androidSection: some View {
        let hasDevices = !androidReader.toolsMissing && androidReader.statusMessage == nil && !androidReader.devices.isEmpty
        VStack(alignment: .leading, spacing: 8) {
            SectionCaption("🤖 Android (USB)") {
                if hasDevices {
                    ShowMoreButton(isOn: $showAndroidFullDetails)
                }
            }

            if androidReader.toolsMissing {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Missing adb.").font(.caption2).foregroundStyle(.orange)
                    Text("brew install --cask android-platform-tools")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            } else if let status = androidReader.statusMessage {
                Text(status).font(.caption2).foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(androidReader.devices) { device in
                        AndroidDeviceRow(device: device, showFullDetails: showAndroidFullDetails)
                        if device.id != androidReader.devices.last?.id { Divider() }
                    }
                }
            }
        }
        // No .onAppear refresh — the read on open is driven off the window's visibility; see setPanelOpen.
    }

    // Pinned below the scroll area — never scrolls away, so the menu-bar toggles and Refresh/Quit
    // are always reachable no matter how many devices/sections push the content past the cap.
    @ViewBuilder
    private var footer: some View {
        VStack(alignment: .leading, spacing: 12) {
            Divider()

            VStack(alignment: .leading, spacing: 4) {
                Toggle("Show % in menu bar", isOn: $showMenuBarPercent)
                Toggle("Show iPhone in menu bar", isOn: $showIPhoneMenuBar)
                Toggle("Show Android in menu bar", isOn: $showAndroidMenuBar)
                // Threshold text comes from the alerter itself — see TemperatureAlerter.hotThresholdC.
                Toggle("Alert when iPhone battery is hot (\(TemperatureAlerter.hotThresholdText))",
                       isOn: $alertHotIPhone)
                if alertHotIPhone {
                    Toggle("Play a sound with alerts", isOn: $alertSound)
                }
            }
            .font(.caption)
            .toggleStyle(.switch)
            .controlSize(.small)

            Divider()

            HStack {
                Button("Refresh") {
                    reader.refresh()
                    iosReader.refresh()
                    androidReader.refresh()
                }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
        .fixedSize(horizontal: false, vertical: true)
        .background(
            GeometryReader { proxy in
                Color.clear.preference(key: FooterHeightPreferenceKey.self, value: proxy.size.height)
            }
        )
        .onPreferenceChange(FooterHeightPreferenceKey.self) { footerHeight = $0 }
    }

    private func powerText(_ i: BatteryInfo) -> String {
        // Plugged in: show DC in (power drawn from the charger). On battery: show discharge power.
        // Prefer the SMC rails — they refresh ~1 Hz, so this row actually moves; the AdapterPower /
        // voltage×amperage fallbacks come from the battery gauge and only update every ~30–60 s.
        if i.externalConnected {
            if let dc = i.smcDCInW, dc > 0.05 {
                return String(format: "%.2f W (DC in)", dc)
            }
            if i.adapterPower > 0.05 {
                return String(format: "%.1f W (DC in)", i.adapterPower)
            }
            // Fallback for machines that don't expose AdapterPower (e.g. Intel): power flowing into the battery
            let charge = i.watts
            return charge > 0.05 ? String(format: "%.1f W (charging battery)", charge) : "—"
        }
        if let sys = i.smcSystemTotalW, sys > 0.05 {
            return String(format: "%.2f W (system)", sys)
        }
        let w = abs(i.watts)
        return w < 0.05 ? "0 W" : String(format: "%.1f W (discharging)", w)
    }

    private func statusText(_ i: BatteryInfo) -> String {
        switch PowerState.of(isCharging: i.isCharging, externalConnected: i.externalConnected,
                             fullyCharged: i.fullyCharged) {
        case .full:
            return "Fully charged"
        case .charging:
            return (1..<65535).contains(i.timeToFull)
                ? "Full in ~\(fmtMinutes(i.timeToFull))" : "Charging"
        case .notCharging:
            return "Plugged in, not charging"
        case .onBattery:
            return (1..<65535).contains(i.timeToEmpty)
                ? "~\(fmtMinutes(i.timeToEmpty)) remaining" : "On battery"
        }
    }
}

/// The compact "slider.horizontal.3" pill that expands/collapses a section's detail rows. One shared
/// definition for the Mac / Power / iPhone / Android sections so they stay visually identical — before
/// this it was copy-pasted verbatim four times, differing only in the bound flag. `isOn` binds to the
/// section's show-more @AppStorage flag; the withAnimation is kept here so every site animates the same
/// way (the @AppStorage write still propagates on its own publish cycle, outside this transaction — see
/// the note on showIPhoneFullDetails for why that matters to the resize animation).
private struct ShowMoreButton: View {
    @Binding var isOn: Bool

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                isOn.toggle()
            }
        } label: {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(isOn ? Color.white : Color.secondary)
                .padding(4)
                .background(
                    Circle().fill(isOn ? Color.accentColor : Color.secondary.opacity(0.15))
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isOn ? "Show less" : "Show more")
        .help(isOn ? "Show less" : "Show more")
    }
}

/// One fan: speed on the top line, then a bar placing it within that fan's own min–max range and a
/// caption spelling the range out. A bare RPM is unreadable — 2334 means nothing until you know the
/// fan idles at 1200 and tops out at 5779 — and the target line makes a spin-up visible before it
/// becomes audible. Degrades cleanly to just the RPM on a machine that publishes no limits.
private struct FanRow: View {
    let fan: FanInfo
    let showIndex: Bool
    /// The speed this fan was asked for, in Manual only; nil hides the slider.
    var manualTarget: Double? = nil
    var onCommit: (Double) -> Void = { _ in }

    private var label: String { showIndex ? "Fan \(fan.index + 1)" : "Fan" }
    private func rpm(_ v: Double) -> String { "\(roundedInt(v)) rpm" }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            InfoRow(label: label, value: rpm(fan.actual))

            if let frac = fan.rangeFraction, let lo = fan.minimum, let hi = fan.maximum {
                BarView(label: "\(label) speed within its range", pct: frac * 100, color: barColor(frac))
                HStack(spacing: 4) {
                    Text("\(roundedInt(lo))–\(roundedInt(hi)) rpm · \(roundedInt(frac * 100))%")
                    if fan.isRamping, let t = fan.target {
                        // Only worth the pixels while the controller and the fan disagree.
                        Text("· → \(rpm(t))").foregroundStyle(fan.actual < t ? .orange : .secondary)
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .monospacedDigit()

                if let target = manualTarget, hi > lo {
                    FanSpeedSlider(fanName: label, range: lo...hi, committed: target, onCommit: onCommit)
                }
            }
        }
    }

    /// Green while the fan is loafing, amber once it is working, red near its ceiling — the same
    /// read-at-a-glance ramp the temperature and capacity bars use.
    private func barColor(_ frac: Double) -> Color {
        frac < 0.4 ? .green : (frac < 0.75 ? .orange : .red)
    }
}

/// Auto · Max · Manual, or — until the helper is in place — the button that installs it. Lives under
/// the Fans caption, above the rows it acts on.
private struct FanModeControl: View {
    @ObservedObject var controller: FanController
    let fans: [FanInfo]
    let fanCount: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            switch controller.helper {
            case .ready:
                Picker("Fan mode", selection: Binding(
                    get: { controller.mode },
                    set: { controller.setMode($0, fans: fans, fanCount: fanCount) }
                )) {
                    Text("Auto").tag(FanController.Mode.auto)
                    Text("Max").tag(FanController.Mode.max)
                    Text("Manual").tag(FanController.Mode.manual)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            case .notInstalled:
                installButton("Enable fan control…")
            case .needsUpdate:
                installButton("Update fan helper…")
            case let .unavailable(reason):
                Text(reason).font(.caption2).foregroundStyle(.secondary)
                if FanHelperInstaller.bundledHelper != nil { installButton("Reinstall fan helper…") }
            case .unknown:
                EmptyView()
            }
            if let message = controller.message {
                Text(message).font(.caption2).foregroundStyle(.orange)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func installButton(_ title: String) -> some View {
        Button(title) { controller.installHelper() }
            .controlSize(.small)
            .disabled(controller.isInstalling)
            .help("Installs a small helper that runs as root, which the SMC requires before it accepts fan speeds. Asks for an administrator password.")
    }
}

/// The caption's trailing "…" menu: the only way to remove the helper from inside the app. Hidden
/// while nothing is installed, since there is nothing to remove.
private struct FanHelperMenu: View {
    @ObservedObject var controller: FanController

    var body: some View {
        if controller.helper != .notInstalled, controller.helper != .unknown {
            Menu {
                Button("Remove fan helper…") { controller.uninstallHelper() }
                    .disabled(controller.isInstalling)
            } label: {
                Image(systemName: "ellipsis.circle")
                    .accessibilityLabel("Fan helper options")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }
}

/// A slider over one fan's own range. The drag is held locally and committed on release, so moving the
/// slider is one command to the helper rather than one per frame — and the value shown while dragging
/// is the one under the user's finger, not whatever the last reply said.
private struct FanSpeedSlider: View {
    let fanName: String
    let range: ClosedRange<Double>
    let committed: Double
    let onCommit: (Double) -> Void
    @State private var dragging: Double?

    /// A String on purpose: a literal at the modifier is localised, which groups the digits
    /// ("2.400 rpm") unlike the fan row's figures.
    private var spokenSpeed: String { "\(roundedInt(dragging ?? committed)) rpm" }

    var body: some View {
        HStack(spacing: 6) {
            Slider(value: Binding(get: { dragging ?? committed }, set: { dragging = $0 }),
                   in: range,
                   onEditingChanged: { editing in
                       guard !editing, let value = dragging else { return }
                       onCommit(value)
                       dragging = nil
                   })
                .controlSize(.small)
                .accessibilityLabel("\(fanName) speed")
                .accessibilityValue(spokenSpeed)
            Text("\(roundedInt(dragging ?? committed)) rpm")
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 64, alignment: .trailing)
                .accessibilityHidden(true)   // the slider speaks it
        }
    }
}
