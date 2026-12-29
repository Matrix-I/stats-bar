// CPUSection.swift — the CPU menu-bar item's popover, laid out like Stats' CPU popup: the usage ring with
// temperature, frequency and uptime beside it, the usage history over one column per core, then Details,
// Frequency, Average load and Top processes. What only StatsBar reads is not visible, so that the popover
// looks like Stats', but is in a tooltip and spoken by VoiceOver: each core's die temperature and share on
// its column, the chip on the usage ring, the load per core on the raw figure, and the nominal thermal
// state and the die zones without a column on the dashboard's temperature. A thermal state other than
// nominal gets a row in Details.
//
// Its own menu-bar item and popover (like Network), so it never shares space with the battery
// panel. The window-visibility reporter tells CPUReader when to switch to its 1 Hz "live" cadence
// and read temperature; the lighter load sample keeps running while closed so the menu-bar
// percentage stays current.

import SwiftUI
import AppKit

/// Colour key shared by the ring, the core columns and the detail rows. Stats' defaults.
enum CPUPalette {
    static let system = Color.red
    static let user = Color.blue
    static let idle = Color.gray.opacity(0.5)
    static let efficiency = Color.teal
    static let performance = Color.indigo
    static let superCore = Color.orange
}

struct CPUDetailView: View {
    @ObservedObject var reader: CPUReader
    let actions: PopoverActions

    private var info: CPUInfo { reader.info }

    var body: some View {
        MetricPopover(title: "CPU", activityMonitorTab: 0, actions: actions,
                      onVisibilityChange: { reader.setPanelOpen($0) }) {
            dashboard
            PopoverCaption("Usage history")
            HistoryChart(label: "CPU usage history", history: info.history, color: popoverChartColor, height: 70)
            cores
            details
            frequency
            averageLoad
            topProcesses
        }
    }

    // MARK: Dashboard

    private var dashboard: some View {
        Dashboard(figures: [
            .init(symbol: "thermometer.medium", value: info.temperatureC.map { "\(roundedInt($0))°C" } ?? "—",
                  caption: "Temperature", help: temperatureHelp),
            .init(symbol: "waveform.path.ecg", value: info.allFrequencyMHz.map(fmtGHz) ?? "—", caption: "Frequency"),
            .init(symbol: "clock", value: fmtUptime(info.uptimeSeconds), caption: "Uptime"),
        ]) {
            UsageRing(label: "CPU usage", percent: info.usagePercent, segments: [
                (info.systemPercent / 100, CPUPalette.system),
                (info.userPercent / 100, CPUPalette.user),
            ])
            .contentShape(Rectangle())
            .help(chipText ?? "")
        }
    }

    /// The nominal thermal state, which has no row in Details, and the die zones with no column. Those are
    /// counted rather than quietly dropped: the hottest zone on the die may be one of them, and that is
    /// the number a throttling machine is throttling on.
    private var temperatureHelp: String? {
        var lines: [String] = []
        if info.thermalState == .nominal {
            lines.append("Thermal state: \(thermalText(info.thermalState))")
        }
        let temps = info.coreTemperaturesC
        if !info.perCoreBusy.isEmpty, temps.count > info.perCoreBusy.count {
            lines.append("\(temps.count) die zones · hottest \(roundedInt(temps.max() ?? 0))°")
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    // MARK: Cores

    /// One column per logical core: two cluster averages can't tell a single pegged core apart from every
    /// core at a third. Colour carries the cluster (matching the detail rows). At most sixteen to a line,
    /// so that a column stays wide enough to point at; an Ultra gets a second line.
    ///
    /// A column's tooltip gives its die temperature, pairing zone i with core i. That pairing is a
    /// CONVENTION, not something the SMC states, and on this chip it is provably imperfect: the die
    /// has ten thermal zones and eight live cores (max_cpus=10 with cpu-ids 5 and 9 absent from the
    /// device tree — two fused-off sites), and loading the six performance cores heated zones 0, 1, 3,
    /// 5, 6 and 8, which is neither the contiguous run that core order predicts nor the one that
    /// physical cpu-id order predicts. So a given column may be giving a sibling core's zone. What
    /// bounds the damage is that the whole signal is small: the six live performance zones sat within
    /// 2.6 °C of each other at idle and 3.1 °C under load, so a mis-paired figure is off by about as
    /// much as the feature's entire range. Leaving it out would cost more than that.
    @ViewBuilder
    private var cores: some View {
        if !info.perCoreBusy.isEmpty {
            let temps = info.coreTemperaturesC
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2),
                                     count: min(info.perCoreBusy.count, 16)), spacing: 4) {
                ForEach(Array(info.perCoreBusy.enumerated()), id: \.offset) { idx, busy in
                    let temp = idx < temps.count ? roundedInt(temps[idx]) : nil
                    CoreColumn(percent: busy, color: coreColor(idx))
                        .help("\(coreName(idx)): \(roundedInt(busy))%" + (temp.map { ", \($0)°" } ?? ""))
                        // One element per core, or VoiceOver reads a grid of unnamed figures.
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(coreName(idx))
                        .accessibilityValue("\(roundedInt(busy))%" + (temp.map { ", \($0) degrees" } ?? ""))
                }
            }
            .padding(.top, 4)
        }
    }

    /// The core's number and cluster: the grid shows the cluster by colour alone.
    private func coreName(_ idx: Int) -> String {
        let name = "Core \(idx + 1)"
        switch info.clusters.tier(ofCore: idx) {
        case .efficiency:  return "\(name), efficiency"
        case .performance: return "\(name), performance"
        case .superCore:   return "\(name), super"
        case nil:          return name
        }
    }

    /// Which indices belong to which cluster is CPUClusters' to say, since that order is not the
    /// speed order. A chip that reports no cluster split (Intel) gets one flat colour
    /// rather than a misleading teal/purple division.
    private func coreColor(_ idx: Int) -> Color {
        switch info.clusters.tier(ofCore: idx) {
        case .efficiency:  return CPUPalette.efficiency
        case .performance: return CPUPalette.performance
        case .superCore:   return CPUPalette.superCore
        case nil:          return CPUPalette.user
        }
    }

    // MARK: Details

    @ViewBuilder
    private var details: some View {
        PopoverCaption("Details")
        StatRow(color: CPUPalette.system, label: "System", value: pct(info.systemPercent))
        StatRow(color: CPUPalette.user, label: "User", value: pct(info.userPercent))
        StatRow(color: CPUPalette.idle, label: "Idle", value: pct(info.idlePercent))
        if let eff = info.efficiencyPercent {
            StatRow(color: CPUPalette.efficiency, label: "Efficiency cores", value: pct(eff))
        }
        if let perf = info.performancePercent {
            StatRow(color: CPUPalette.performance, label: "Performance cores", value: pct(perf))
        }
        if let sup = info.superPercent {
            StatRow(color: CPUPalette.superCore, label: "Super cores", value: pct(sup))
        }
        // Only when there is something to say; nominal is in the temperature's tooltip.
        if info.thermalState != .nominal {
            StatRow(color: thermalColor(info.thermalState), label: "Thermal",
                    value: thermalText(info.thermalState))
        }
        if info.lowPowerMode {
            StatRow(label: "Low Power Mode", value: "On")
        }
    }

    /// The marketing name plus the core split, e.g. "Apple M1 Pro (2E/6P)". The split only appears on
    /// chips that report more than one cluster (Apple Silicon). Shown as the usage ring's tooltip.
    private var chipText: String? {
        guard let name = info.chipName, !name.isEmpty else { return nil }
        return info.clusters.splitLabel.map { "\(name) (\($0))" } ?? name
    }

    private func pct(_ v: Double) -> String { "\(roundedInt(v))%" }

    private func thermalText(_ s: ProcessInfo.ThermalState) -> String {
        switch s {
        case .nominal:    return "Nominal"
        case .fair:       return "Fair"
        case .serious:    return "Serious"
        case .critical:   return "Critical"
        @unknown default: return "Unknown"
        }
    }

    /// Deliberately a popover row rather than a menu-bar tint: the CPU glyph is rendered as a
    /// template image (see MenuBar.symbolPercentMenuBarImage), which macOS recolours monochrome, so
    /// "turn the glyph orange" would mean abandoning template rendering and folding appearance into
    /// the glyph cache key — a rewrite far out of proportion to the signal.
    private func thermalColor(_ s: ProcessInfo.ThermalState) -> Color {
        switch s {
        case .nominal:    return .green
        case .fair:       return .yellow
        case .serious:    return .orange
        case .critical:   return .red
        @unknown default: return CPUPalette.idle
        }
    }

    // MARK: Frequency

    @ViewBuilder
    private var frequency: some View {
        // Only render when IOReport gave us a reading (nil on Intel / unsupported macOS).
        if let all = info.allFrequencyMHz {
            PopoverCaption("Frequency")
            StatRow(label: "All cores", value: mhz(all))
            if let eff = info.efficiencyFrequencyMHz {
                StatRow(color: CPUPalette.efficiency, label: "Efficiency cores", value: mhz(eff))
            }
            if let perf = info.performanceFrequencyMHz {
                StatRow(color: CPUPalette.performance, label: "Performance cores", value: mhz(perf))
            }
            if let sup = info.superFrequencyMHz {
                StatRow(color: CPUPalette.superCore, label: "Super cores", value: mhz(sup))
            }
        }
    }

    private func mhz(_ v: Double) -> String { "\(roundedInt(v)) MHz" }

    // MARK: Average load

    @ViewBuilder
    private var averageLoad: some View {
        if let load = info.loadAverages {
            PopoverCaption("Average load")
            HStack(spacing: 0) {
                ForEach(Array(zip(["1 minute", "5 minutes", "15 minutes"],
                                  zip(load.raw, load.perCore)).enumerated()), id: \.offset) { _, item in
                    let raw = String(format: "%.2f", item.1.0)
                    // "per core" is load-bearing: unlabelled, this figure would disagree with
                    // `uptime` and Activity Monitor by a factor of the core count.
                    let perCore = String(format: "%.2f per core", item.1.1)
                    VStack(spacing: 1) {
                        Text(item.0).font(.system(size: 10)).foregroundStyle(.secondary)
                        Text(raw).font(.system(size: 15, weight: .semibold)).monospacedDigit()
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                    .help(perCore)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(item.0)
                    .accessibilityValue("\(raw), \(perCore)")
                }
            }
        }
    }

    // MARK: Top processes

    @ViewBuilder
    private var topProcesses: some View {
        PopoverCaption("Top processes")
        if info.topProcesses.isEmpty {
            ProcessTablePlaceholder(text: "Reading…")
        } else {
            StatProcessTableHeader(columns: [.text("Usage")])
            ForEach(info.topProcesses) { p in
                StatProcessRow(pid: p.pid, icon: p.icon, name: p.name,
                               figures: [.init(text: String(format: "%.1f%%", p.cpuPercent))])
            }
        }
    }
}

/// One core's share as a column filled from the bottom.
private struct CoreColumn: View {
    let percent: Double
    let color: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                Rectangle().fill(Color.primary.opacity(0.12))
                Rectangle().fill(color.gradient)
                    .frame(height: geo.size.height * min(max(percent, 0), 100) / 100)
            }
        }
        .frame(height: 46)
        .clipShape(RoundedRectangle(cornerRadius: 3))
    }
}
