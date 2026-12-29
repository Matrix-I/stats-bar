// MemorySection.swift — the Memory menu-bar item's popover, laid out like Stats' RAM popup: a ring split
// into App / Wired / Compressed with usage, pressure and swap beside it, the usage history, then Details
// and Top processes. Used and Free are Stats' figures, Free being everything that is not used, cache
// included. What only StatsBar reads is in the ring's tooltip: cached files, the free pages themselves,
// the RAM the firmware keeps, the installed size and Activity Monitor's Used.
//
// Its own menu-bar item and popover (like CPU / Network / Bluetooth), so it never shares space with
// the battery panel. The window-visibility reporter tells MemoryReader when to poll at its faster
// "live" cadence; the lighter sample keeps running while closed so the menu-bar percentage stays
// current.

import SwiftUI
import AppKit

struct MemoryDetailView: View {
    @ObservedObject var reader: MemoryReader
    let actions: PopoverActions

    private var info: MemoryInfo { reader.info }

    // Stats' default colours, shared by the ring, the bar and the rows.
    static let appColor        = Color.blue
    static let wiredColor      = Color.orange
    static let compressedColor = Color.pink
    static let freeColor       = Color.gray.opacity(0.45)

    var body: some View {
        MetricPopover(title: "RAM", activityMonitorTab: 1, actions: actions,
                      onVisibilityChange: { reader.setPanelOpen($0) }) {
            dashboard
            PopoverCaption("Usage history")
            HistoryChart(label: "Memory usage history", history: info.history, color: popoverChartColor)
            details
            topProcesses
        }
    }

    private var dashboard: some View {
        let help = ringHelpLines.joined(separator: "\n")
        return Dashboard(figures: [
            .init(symbol: "memorychip", value: fmtGB(info.used), caption: "Usage"),
            // The kernel's figure, as in Stats. Whether it is a problem is its verdict, in Details.
            .init(symbol: "waveform.path.ecg", value: info.pressurePercent.map { "\($0)%" } ?? "n/a",
                  caption: "Memory pressure"),
            .init(symbol: "arrow.left.arrow.right", value: fmtGB(info.swapUsed), caption: "SWAP"),
        ]) {
            UsageRing(label: "Memory usage", percent: info.usagePercent, segments: [
                (info.appFraction, Self.appColor),
                (info.wiredFraction, Self.wiredColor),
                (info.compressedFraction, Self.compressedColor),
            ])
            .contentShape(Rectangle())
            .help(help)
            // Again for VoiceOver, as for the figures beside it: the ring's element need not
            // inherit `.help`.
            .accessibilityHint(help)
        }
    }

    // MARK: Ring tooltip

    /// What Stats does not show. Cached files, Unused and Reserved make up the Free row.
    private var ringHelpLines: [String] {
        // Resident file-backed and purgeable pages: reclaimable on demand, but holding data.
        var lines = ["Cached files: \(fmtGB(info.cached))",
                     // The pages the kernel reports as free, measured rather than left over.
                     "Unused: \(fmtGB(info.free))"]
        // RAM the VM never accounts for (the firmware carveout). Named so the parts add up to Installed:
        // otherwise a reader who checks the arithmetic finds 0.6 GB missing and no explanation.
        if info.reserved > 0 {
            lines.append("Reserved: \(fmtGB(info.reserved))")
        }
        if info.installed > 0 {
            lines.append("Installed: \(totalText)")
        }
        lines.append("Used in Activity Monitor: \(fmtGB(info.activityMonitorUsed))")
        return lines
    }

    private func pressureColor(_ p: MemoryPressure) -> Color {
        switch p {
        case .normal:   return .green
        case .warning:  return .orange
        case .critical: return .red
        }
    }

    // MARK: Details

    @ViewBuilder
    private var details: some View {
        PopoverCaption("Details")
        StatRow(label: "Used", value: fmtGB(info.used))
        MemoryBar(mem: info)
        StatRow(color: Self.appColor, label: "App", value: fmtGB(info.app))
        StatRow(color: Self.wiredColor, label: "Wired", value: fmtGB(info.wired))
        StatRow(color: Self.compressedColor, label: "Compressed", value: fmtGB(info.compressed))
        StatRow(color: Self.freeColor, label: "Free", value: fmtGB(info.available))
        StatRow(color: pressureColor(info.pressure), label: "Memory pressure", value: info.pressure.label)
    }

    /// Total installed RAM, e.g. "16 GB" — macOS ships exact power-of-two-GiB modules, so the rounded
    /// whole number is accurate.
    ///
    /// `installed`, not `total`: it is the number on the spec sheet and the one a reader can check.
    /// `total` is smaller by the firmware carveout — showing it would announce a 16 GB Mac as a 15 GB one.
    private var totalText: String {
        String(format: "%.0f GB", Double(info.installed) / 1_073_741_824)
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
                StatProcessRow(pid: p.pid, icon: p.icon, name: p.name, figures: [.init(text: fmtProcessMemory(p.bytes))])
            }
        }
    }
}

/// The proportional App | Wired | Compressed | Free bar, as in Stats. The whole track is painted the
/// Free colour, then the other segments overlay from the left — so sub-pixel rounding never leaves
/// a transparent gap at the right edge.
private struct MemoryBar: View {
    let mem: MemoryInfo

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            // Clamp the segments cumulatively so they can never exceed the track: if the fractions
            // ever sum past 1 (a wired page double-counted in App, or a non-atomic read), the last
            // segment would otherwise spill past the edge and get silently clipped.
            let appW  = min(w * mem.appFraction, w)
            let wiredW = min(w * mem.wiredFraction, w - appW)
            let compW  = min(w * mem.compressedFraction, w - appW - wiredW)
            ZStack(alignment: .leading) {
                Rectangle().fill(MemoryDetailView.freeColor)
                HStack(spacing: 0) {
                    Rectangle().fill(MemoryDetailView.appColor).frame(width: appW)
                    Rectangle().fill(MemoryDetailView.wiredColor).frame(width: wiredW)
                    Rectangle().fill(MemoryDetailView.compressedColor).frame(width: compW)
                    Spacer(minLength: 0)
                }
            }
        }
        .frame(height: 10)
        .clipShape(RoundedRectangle(cornerRadius: 3))
    }
}
