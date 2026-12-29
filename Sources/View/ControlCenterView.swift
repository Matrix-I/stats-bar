// ControlCenterView.swift — the Control Center popover: a single "StatsBar" hub that both shows a
// compact at-a-glance overview of every metric AND manages the app. It's driven by its own always-
// visible menu-bar item (see controlCenterMenuBarImage / AppDelegate), so it's the one item that
// can never be hidden — the place you go to turn the others back on.
//
// Three sections:
//   • Overview      — one tappable row per metric (Battery / CPU / GPU / RAM / Disk / Network / Bluetooth);
//                     a tap
//                     closes this popover and opens that metric's own detail popover (openDetail).
//   • Menu bar items — a switch per metric, backed by "show<Item>Item" UserDefaults keys that
//                     AppDelegate.refreshLabels() reads ~1 Hz to drive each NSStatusItem.isVisible.
//   • General       — Launch at login, backed by SMAppService via LoginItem.
//
// It observes every metric reader so the overview stays live, and forwards the popover's open/closed
// state to every reader's setHubOpen so they poll at their faster cadence while it's showing
// (Bluetooth in particular only polls while a panel is open).

import SwiftUI
import AppKit

/// The metrics the overview can open. AppDelegate maps each to its popover + anchor button, and
/// iterates `allCases` (declaration order = menu-bar order) to build and refresh the items.
enum StatMetric: CaseIterable { case battery, cpu, gpu, memory, disk, network, bluetooth }

struct ControlCenterView: View {
    @ObservedObject var battery: BatteryReader
    @ObservedObject var cpu: CPUReader
    @ObservedObject var gpu: GPUReader
    @ObservedObject var memory: MemoryReader
    @ObservedObject var disk: DiskReader
    @ObservedObject var network: NetworkReader
    @ObservedObject var bluetooth: BluetoothReader
    /// Not a metric: event-driven, no polling, and no menu-bar item of its own — see DisplaySection.
    @ObservedObject var displays: DisplayReader

    /// Sparkle updater — backs the "Check for updates" button and the automatic-check toggle.
    @ObservedObject var updater: Updater

    /// Opens a metric's own detail popover; supplied by AppDelegate.
    let openDetail: (StatMetric) -> Void

    /// Closes this popover and starts a user-initiated Sparkle check; supplied by AppDelegate.
    let checkForUpdates: () -> Void

    /// The app's marketing version (CFBundleShortVersionString), shown top-right in the header — e.g.
    /// "v2.2.0", or "dev" for a -SNAPSHOT build (see displayVersion). Read from the bundle so it tracks
    /// build_app.sh's version bump with no code change. A `static let` (computed once for the process)
    /// rather than a computed property: the version is constant at runtime, and the hub observes every
    /// reader so its body re-evaluates often — no need to redo the Bundle lookup on every eval.
    private static let appVersion: String = {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        return v.map(displayVersion) ?? ""
    }()

    // Per-item menu-bar visibility. Defaults match AppDelegate's `object(forKey:) as? Bool ?? true`
    // reads, so a fresh install shows every item until the user turns one off here.
    @AppStorage("showBatteryItem")   private var showBattery = true
    @AppStorage("showCPUItem")       private var showCPU = true
    @AppStorage("showGPUItem")       private var showGPU = true
    @AppStorage("showMemoryItem")    private var showMemory = true
    @AppStorage("showDiskItem")      private var showDisk = true
    @AppStorage("showNetworkItem")   private var showNetwork = true
    @AppStorage("showBluetoothItem") private var showBluetooth = true
    /// Whether the Network popover looks the public IP up. NetworkReader registers the same default.
    @AppStorage("showPublicIP") private var showPublicIP = true

    /// What the login switch was last asked for, to tell a request that failed from a switch that is
    /// simply off. The status itself is not held here: every redraw reads it afresh, so a change made
    /// in System Settings shows without anything to keep in step.
    @State private var loginRequest: Bool?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("StatsBar")
                .font(.system(size: 19.5, weight: .semibold))
                .frame(maxWidth: .infinity, alignment: .center)
                .overlay(alignment: .trailing) {
                    Text(Self.appVersion)
                        .font(.system(size: 11, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }

            if let update = updater.announced {
                updateRow(update)
            }

            overview

            DisplaySection(displays: displays.displays)

            SectionCaption("MENU BAR ITEMS")
            menuBarToggles

            SectionCaption("GENERAL")
            launchAtLogin

            switchRow("Automatically check for updates", isOn: Binding(
                get: { updater.automaticallyChecks },
                set: { updater.automaticallyChecks = $0 }
            ))

            // Here and not in the Network popover, which shows only what Stats' does.
            switchRow("Show public IP (uses an online lookup)", isOn: $showPublicIP)

            Button(action: checkForUpdates) {
                Text("Check for updates…").font(.system(size: 13))
            }
            .buttonStyle(.link)
            .disabled(!updater.canCheckForUpdates)

            Divider()

            HStack {
                Button("Refresh") { refreshAll() }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
            .controlSize(.small)
        }
        .padding(14)
        .frame(width: 300)
        .fixedSize(horizontal: false, vertical: true)
        .background(WindowVisibilityReporter(onChange: setPanelOpen))
    }

    // MARK: Update

    /// The only sign a scheduled check leaves besides the dot on the hub's glyph. Clicking runs a
    /// user check, which is what opens the update window.
    private func updateRow(_ update: AnnouncedUpdate) -> some View {
        Button(action: checkForUpdates) {
            HStack(spacing: 10) {
                Image(systemName: "arrow.down.circle.fill").font(.system(size: 14)).frame(width: 20)
                    .accessibilityHidden(true)
                Text(update.isCritical ? "Critical update \(update.version)" : "Update \(update.version) available")
                    .fontWeight(.semibold)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .font(.system(size: 13))
        .foregroundStyle(update.isCritical ? Color.red : Color.accentColor)
        .disabled(!updater.canCheckForUpdates)
    }

    // MARK: Overview

    /// The Bluetooth overview glyph is a fixed, state-independent rune (SF Symbols ships none), so
    /// bake the template NSImage once instead of re-allocating it on every `overview` re-evaluation —
    /// which happens several times per second while the popover is open, as all seven observed readers
    /// publish at ~1 Hz.
    private static let bluetoothGlyph = bluetoothMenuBarImage()

    @ViewBuilder
    private var overview: some View {
        VStack(spacing: 6) {
            if battery.info.hasBattery {
                OverviewRow(icon: .symbol(batterySymbol, batteryTint(batteryPercent)),
                            label: "Battery", value: "\(pct(batteryPercent))%",
                            valueColor: batteryTint(batteryPercent),
                            charging: battery.info.isPluggedIn,
                            spokenState: PowerState.of(isCharging: battery.info.isCharging,
                                                       externalConnected: battery.info.externalConnected,
                                                       fullyCharged: battery.info.fullyCharged).spoken) {
                    openDetail(.battery)
                }
            } else {
                OverviewRow(icon: .symbol("bolt.fill", .secondary),
                            label: "Power", value: "AC",
                            valueColor: .secondary) { openDetail(.battery) }
            }

            OverviewRow(icon: .symbol("cpu", .secondary),
                        label: "CPU", value: "\(pct(cpu.info.usagePercent))%",
                        valueColor: usageTint(cpu.info.usagePercent)) { openDetail(.cpu) }

            OverviewRow(icon: .symbol(gpuSymbol, .secondary),
                        label: "GPU", value: "\(pct(gpu.info.usagePercent))%",
                        valueColor: usageTint(gpu.info.usagePercent)) { openDetail(.gpu) }

            OverviewRow(icon: .symbol("memorychip", .secondary),
                        label: "RAM", value: "\(pct(memory.info.usagePercent))%",
                        valueColor: usageTint(memory.info.usagePercent)) { openDetail(.memory) }

            OverviewRow(icon: .symbol(diskMenuBarSymbol, .secondary),
                        label: "Disk", value: disk.info.capacity.map { "\(pct($0.usagePercent))%" } ?? "…",
                        valueColor: disk.info.capacity.map { usageTint($0.usagePercent) } ?? .secondary) {
                openDetail(.disk)
            }

            OverviewRow(icon: .symbol("arrow.up.arrow.down", .secondary),
                        label: "Network", value: networkValue,
                        valueColor: .primary) { openDetail(.network) }

            OverviewRow(icon: .image(Self.bluetoothGlyph),
                        label: "Bluetooth", value: bluetoothValue,
                        valueColor: bluetoothReady ? .primary : .secondary) { openDetail(.bluetooth) }
        }
    }

    // MARK: Menu-bar toggles

    private var menuBarToggles: some View {
        VStack(spacing: 4) {
            switchRow("Battery", isOn: $showBattery)
            switchRow("CPU", isOn: $showCPU)
            switchRow("GPU", isOn: $showGPU)
            switchRow("RAM", isOn: $showMemory)
            switchRow("Disk", isOn: $showDisk)
            switchRow("Network", isOn: $showNetwork)
            switchRow("Bluetooth", isOn: $showBluetooth)
        }
    }

    /// The login switch and, when it has one to give, the reason it is not doing what it was asked.
    private var launchAtLogin: some View {
        let state = LoginItem.state
        // Tighter than the section's spacing, so the line reads as this switch's and not the next one's.
        return VStack(alignment: .leading, spacing: 4) {
            switchRow("Launch at login", isOn: Binding(
                get: { state.isEnabled },
                set: {
                    loginRequest = $0
                    LoginItem.setEnabled($0)
                }
            ))
            switch LoginItemNotice(requested: loginRequest, isEnabled: state.isEnabled,
                                   needsApproval: state.needsApproval) {
            case .needsApproval:
                Text("Needs your approval in Login Items.").font(.caption2).foregroundStyle(.orange)
                Button("Open Login Items…") { LoginItem.openSystemSettings() }.controlSize(.small)
            case .failed:
                Text("Couldn’t change Launch at login.").font(.caption2).foregroundStyle(.orange)
            case nil:
                EmptyView()
            }
        }
    }

    /// A settings row: label on the left, switch pushed to the right edge (Spacer between), so a
    /// column of switches aligns down the right regardless of label width — matching the overview
    /// rows, whose values are right-aligned the same way. Used for both settings sections.
    private func switchRow(_ label: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(label).font(.system(size: 13))
            Spacer(minLength: 12)
            Toggle(label, isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(.green)
        }
    }

    // MARK: Derived overview values

    private var batteryPercent: Double { battery.info.chargePercent }

    /// A level-matched battery glyph. SF Symbols only ships a `.bolt` variant for the full battery,
    /// so we never swap the whole glyph for it while charging (that would show a "full" battery at
    /// any level) — the charging bolt is drawn as a small overlay by OverviewRow instead.
    private var batterySymbol: String {
        switch pct(batteryPercent) {
        case ..<13:  return "battery.0"
        case ..<38:  return "battery.25"
        case ..<63:  return "battery.50"
        case ..<88:  return "battery.75"
        default:     return "battery.100"
        }
    }

    /// SF Symbols ships no "gpu" mark — verified by asking for one — so the stacked-layers glyph
    /// stands in. Named once here and reused by the menu-bar item so the two never drift apart.
    private var gpuSymbol: String { gpuMenuBarSymbol }

    private var networkValue: String {
        "↓\(fmtRate(network.info.downloadRate))  ↑\(fmtRate(network.info.uploadRate))"
    }

    /// Whether the Bluetooth readout is a real, powered-on state (vs still loading or off) — drives
    /// the value colour so a pending/off state reads muted rather than as an assertion.
    private var bluetoothReady: Bool { bluetooth.info.hasLoaded && bluetooth.info.poweredOn }

    private var bluetoothValue: String {
        // Mirror the Bluetooth tab: the default poweredOn=false is indistinguishable from a genuine
        // "off", so show a neutral placeholder until the first read lands rather than asserting "Off".
        guard bluetooth.info.hasLoaded else { return "…" }
        guard bluetooth.info.poweredOn else { return "Off" }
        let n = bluetooth.info.connected.count
        return n == 0 ? "None" : "\(n) device\(n == 1 ? "" : "s")"
    }

    private func pct(_ v: Double) -> Int { roundedInt(v) }

    /// Usage ramp shared with the Disk popover: green under 70%, orange under 85%, red above.
    private func usageTint(_ p: Double) -> Color { p < 70 ? .green : (p < 85 ? .orange : .red) }

    /// Battery ramp: red at/under 20%, orange at/under 40%, green above.
    private func batteryTint(_ p: Double) -> Color { p <= 20 ? .red : (p <= 40 ? .orange : .green) }

    // MARK: Actions

    /// The overview readers seen through their shared control surface, so Refresh and the
    /// hub-open forwarding below drive them in one loop instead of naming each by hand. (Reading
    /// each reader's typed `.info` still goes through the @ObservedObject properties above.)
    private var readers: [any MetricReader] { [battery, cpu, gpu, memory, disk, network, bluetooth] }

    /// DisplayReader isn't a MetricReader (no cadence to manage, nothing to gate on panel visibility),
    /// but Refresh should still re-read it — a display woken from sleep can change mode without
    /// posting a parameters notification.
    private func refreshAll() {
        readers.forEach { $0.refresh() }
        displays.refresh()
    }

    /// Forward the popover's visibility to every reader so they poll live while it's open (and drop
    /// back to their idle cadence when it closes). Bluetooth only polls while a panel is open, so
    /// this is what keeps its device count current in the overview.
    private func setPanelOpen(_ open: Bool) {
        readers.forEach { $0.setHubOpen(open) }
        // A failure belongs to the visit it happened in; this view outlives the popover closing.
        if !open { loginRequest = nil }
    }
}

/// One tappable overview row: an icon, the metric name, its live value (colour-coded), and a
/// chevron cueing that tapping opens the full tab.
private struct OverviewRow: View {
    enum Icon {
        case symbol(String, Color)   // SF Symbol name + tint
        case image(NSImage)          // a baked template glyph (e.g. the Bluetooth rune)
    }

    let icon: Icon
    let label: String
    let value: String
    let valueColor: Color
    var charging: Bool = false   // overlays a small bolt on the icon (battery while plugged in)
    var spokenState: String? = nil   // what the icon and its bolt say to the eye, for VoiceOver
    let action: () -> Void

    var body: some View {
        // Not an empty value on the other rows: VoiceOver is given '' there, which is not "no value".
        if let spokenState {
            row.accessibilityValue(spokenState)
        } else {
            row
        }
    }

    private var row: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                iconView.frame(width: 20, alignment: .center)
                    .accessibilityHidden(true)
                Text(label).foregroundStyle(.primary)
                Spacer(minLength: 8)
                Text(value)
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .foregroundStyle(valueColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .font(.system(size: 13))
    }

    @ViewBuilder
    private var iconView: some View {
        baseIcon
            .overlay(alignment: .bottomTrailing) {
                if charging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.yellow)
                        .offset(x: 3, y: 1)
                }
            }
    }

    @ViewBuilder
    private var baseIcon: some View {
        switch icon {
        case let .symbol(name, color):
            Image(systemName: name)
                .font(.system(size: 14))
                .foregroundStyle(color)
        case let .image(img):
            Image(nsImage: img)
                .renderingMode(.template)
                .foregroundStyle(.secondary)
        }
    }
}
