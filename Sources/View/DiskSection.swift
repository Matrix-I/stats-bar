// DiskSection.swift — the Disk menu-bar item's popover: how full the startup disk is beside its live
// read and write rates, their recent history, the disk's details, the SSD's SMART record, and the
// processes behind the traffic. DETAILS and SMART carry the rows Stats shows, in its order. Reads are
// blue and writes red throughout, as download and upload are in the Network popover.

import SwiftUI
import AppKit

struct DiskDetailView: View {
    @ObservedObject var reader: DiskReader

    /// Of the screen the popover is on; a guess until it has a window (see BatteryDetailView).
    @State var screenHeight = BatteryDetailView.initialScreenHeight

    private var info: DiskInfo { reader.info }

    static let readColor = Color.blue
    static let writeColor = Color.red

    /// Every row at once is about 900 pt tall, more than a 13-inch screen has, so past the cap the rows
    /// scroll and the buttons stay in reach. ViewThatFits rather than BatteryDetailView's measuring: this
    /// popover has one scrolling part and nothing in it expands.
    var body: some View {
        VStack(spacing: 14) {
            ViewThatFits(in: .vertical) {
                content
                ScrollView { content.background(OverlayScrollerConfigurator()) }
            }
            footer
        }
        .padding(.vertical, 14)
        .frame(width: 300)
        .frame(maxHeight: screenHeight * BatteryDetailView.panelHeightFraction)
        .fixedSize(horizontal: false, vertical: true)
        .background(WindowVisibilityReporter(onChange: { reader.setPanelOpen($0) },
                                             onScreenHeight: { if $0 > 0 { screenHeight = $0 } }))
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Disk")
                .font(.system(size: 19.5, weight: .semibold))
                .frame(maxWidth: .infinity, alignment: .center)

            summary

            SectionCaption("USAGE HISTORY")
            DiskHistoryChart(activity: info.activity)

            if hasDetails { details }
            if let health = info.health { smart(health) }

            topProcesses
        }
        .padding(.horizontal, 14)
    }

    private var footer: some View {
        VStack(spacing: 14) {
            Divider()
            HStack {
                Button("Refresh") { reader.refresh() }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
    }

    // MARK: Summary

    private var summary: some View {
        HStack(spacing: 24) {
            usageRing
            VStack(alignment: .leading, spacing: 8) {
                DiskFigure(symbol: "circle", color: .secondary, label: "Free",
                           value: info.capacity.map { fmtBytes($0.free) } ?? "…")
                DiskFigure(symbol: "circle.fill", color: .secondary, label: "Used",
                           value: info.capacity.map { fmtBytes($0.used) } ?? "…")
                DiskFigure(symbol: "arrow.up", color: Self.writeColor, label: "Write",
                           value: info.activity.writeRate.map(fmtRate) ?? "…")
                DiskFigure(symbol: "arrow.down", color: Self.readColor, label: "Read",
                           value: info.activity.readRate.map(fmtRate) ?? "…")
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }

    private var usageRing: some View {
        let text = info.capacity.map { "\(roundedInt($0.usagePercent))%" } ?? "…"
        return RingGauge(label: "Disk usage", value: text, segments: [
            .init(value: info.capacity?.usedFraction ?? 0, color: usageColor(info.capacity?.usagePercent ?? 0)),
        ]) {
            Text(text)
                .font(.system(size: 22, weight: .semibold))
                .monospacedDigit()
        }
        .frame(width: 100, height: 100)
    }

    private func usageColor(_ pct: Double) -> Color {
        pct < 70 ? .green : (pct < 85 ? .orange : .red)
    }

    // MARK: Details

    private var hasDetails: Bool {
        info.counters != nil || info.health != nil || info.fileSystem != nil || info.connection != nil
    }

    /// A row with no reading is left out: a SATA or external startup disk keeps no NVMe health log.
    private var details: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionCaption("DETAILS")
            VStack(spacing: 6) {
                if let counters = info.counters {
                    InfoRow(label: "Read since startup", value: fmtBytes(counters.bytesRead))
                    InfoRow(label: "Written since startup", value: fmtBytes(counters.bytesWritten))
                }
                if let health = info.health {
                    if let celsius = health.temperatureC {
                        InfoRow(label: "Temperature", value: "\(roundedInt(celsius))°C")
                    }
                    InfoRow(label: "Health", value: "\(health.healthPercent)%")
                }
                if let fileSystem = info.fileSystem { InfoRow(label: "File system", value: fileSystem) }
                if let connection = info.connection { InfoRow(label: "Connection type", value: connection) }
            }
        }
    }

    // MARK: SMART

    private func smart(_ health: NVMeHealthLog) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionCaption("SMART")
            VStack(spacing: 6) {
                InfoRow(label: "Lifetime read", value: fmtBytes(health.lifetimeBytesRead))
                InfoRow(label: "Lifetime written", value: fmtBytes(health.lifetimeBytesWritten))
                InfoRow(label: "Power cycles", value: "\(health.powerCycles)")
                InfoRow(label: "Power on hours", value: "\(health.powerOnHours)")
                DiskAlertRow(label: "Critical warning",
                             values: health.criticalWarnings.isEmpty ? ["None"] : health.criticalWarnings,
                             isAlert: !health.criticalWarnings.isEmpty)
                DiskAlertRow(label: "Available spare", values: ["\(health.availableSparePercent)%"],
                             isAlert: health.isSpareLow)
            }
        }
    }

    // MARK: Top processes

    /// The section always takes the height of the full table, whatever it has to show. A popover that
    /// grows and shrinks with its rows can cross the height cap from one second to the next, which flips
    /// it in and out of scrolling: it jumps and loses the scroll position. The space is held by the full
    /// table itself, drawn hidden, so that it follows the fonts instead of repeating them as a number.
    @ViewBuilder
    private var topProcesses: some View {
        SectionCaption("TOP PROCESSES")
        processTable(Self.placeholderRows)
            .hidden()
            .accessibilityHidden(true)
            .allowsHitTesting(false)
            .overlay(alignment: .topLeading) {
                if info.topProcesses.isEmpty {
                    Text(info.processesMeasured ? "None of your processes is using the disk." : "Measuring…")
                        .font(.caption2).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    processTable(info.topProcesses)
                }
            }
    }

    /// As many rows as the table can hold, never seen. A negative pid belongs to no process.
    private static let placeholderRows = (1...DiskReader.topCount).map {
        DiskProcess(pid: -$0, name: " ", icon: nil, readRate: 0, writeRate: 0)
    }

    private func processTable(_ rows: [DiskProcess]) -> some View {
        VStack(spacing: 6) {
            DiskProcessHeader()
            ForEach(rows) { p in
                ProcessRow(pid: p.pid, icon: p.icon, name: p.name, value: fmtRate(p.writeRate),
                           leadingValue: fmtRate(p.readRate))
            }
            // Without this a disk kept busy by a system daemon looks like a broken table: the rate
            // above is high and no row accounts for it (see ProcessDisk).
            Text("Your processes only. macOS hides the system’s.")
                .font(.caption2).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// One figure beside the ring: a glyph, the value, and what it is underneath.
private struct DiskFigure: View {
    let symbol: String
    let color: Color
    let label: String
    let value: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 12)).foregroundStyle(color).frame(width: 14)
            VStack(alignment: .leading, spacing: 0) {
                Text(value).font(.system(size: 13, weight: .semibold)).monospacedDigit().lineLimit(1)
                Text(label).font(.system(size: 10)).foregroundStyle(.secondary)
            }
        }
        // Wide enough for "999.9 MB/s", so the ring does not slide as the rates change.
        .frame(width: 110, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }
}

/// An InfoRow that turns red when the drive is reporting trouble. Each value has its own line: a drive can
/// raise several warnings at once, and ValueText cuts a longer line off.
private struct DiskAlertRow: View {
    let label: String
    let values: [String]
    let isAlert: Bool

    var body: some View {
        HStack(alignment: .top) {
            Text(label)
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                ForEach(values, id: \.self) { ValueText(value: $0) }
            }
            .foregroundStyle(isAlert ? Color.red : Color.primary)
        }
        .font(.system(size: 12))
    }
}

/// Header of the two rate columns, coloured like the chart.
private struct DiskProcessHeader: View {
    var body: some View {
        HStack(spacing: 8) {
            Text("Process").foregroundStyle(.secondary)
            Spacer()
            Text("Read").foregroundStyle(DiskDetailView.readColor)
                .frame(width: ProcessRow.valueColumnWidth, alignment: .trailing)
            Text("Write").foregroundStyle(DiskDetailView.writeColor)
                .frame(width: ProcessRow.valueColumnWidth, alignment: .trailing)
        }
        .font(.system(size: 10, weight: .semibold))
        .tracking(0.5)
        .padding(.leading, ProcessRow.iconSize + 8)
    }
}

/// Writes above the midline, reads mirrored below it, newest at the right. The points come from
/// UsageHistory.plotPoints and the axes from DiskActivity; the lower half is the same shape flipped.
private struct DiskHistoryChart: View {
    let activity: DiskActivity

    var body: some View {
        VStack(spacing: 1) {
            half(activity.writeHistory, maximum: activity.writeAxis, color: DiskDetailView.writeColor)
            half(activity.readHistory, maximum: activity.readAxis, color: DiskDetailView.readColor)
                .scaleEffect(x: 1, y: -1)
        }
        .frame(height: 80)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.07)))
        .overlay(alignment: .topLeading) { axisLabel(activity.writeAxis) }
        .overlay(alignment: .bottomLeading) { axisLabel(activity.readAxis) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Disk activity history")
        .accessibilityValue(activity.spokenSummary)
    }

    private func axisLabel(_ bytesPerSec: Double) -> some View {
        Text(fmtRate(bytesPerSec)).font(.system(size: 9)).foregroundStyle(.secondary).padding(4)
    }

    private func half(_ history: UsageHistory, maximum: Double, color: Color) -> some View {
        GeometryReader { geo in
            let points = history.plotPoints(width: geo.size.width, height: geo.size.height, maximum: maximum)
            if let first = points.first, let last = points.last, points.count > 1 {
                Path { path in
                    path.addLines(points)
                    path.addLine(to: CGPoint(x: last.x, y: geo.size.height))
                    path.addLine(to: CGPoint(x: first.x, y: geo.size.height))
                    path.closeSubpath()
                }
                .fill(color.opacity(0.35))
                Path { $0.addLines(points) }
                    .stroke(color, style: StrokeStyle(lineWidth: 1.4, lineJoin: .round))
            }
        }
    }
}
