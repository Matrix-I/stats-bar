// Components.swift — small reusable views shared across the detail panel sections.

import SwiftUI
import AppKit

struct BarView: View {
    /// What the bar measures. Spoken only: the visible name is the caller's own text beside it.
    let label: String
    let pct: Double
    let color: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.12))
                Capsule()
                    .fill(color.gradient)
                    .frame(width: max(4, geo.size.width * min(max(pct, 0), 100) / 100))
            }
        }
        .frame(height: 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue("\(roundedInt(pct))%")   // unclamped, as the visible text is
    }
}

/// A centred small-caps caption sitting *on* a hairline separator (the "INTERFACE" / "ADDRESS"
/// look), used to title a section. An optional trailing control (e.g. a show-more toggle) is
/// overlaid at the right end of the same line. Shared by the Battery and Network popovers so their
/// section headers match.
struct SectionCaption<Trailing: View>: View {
    private let text: String
    private let trailing: Trailing

    init(_ text: String, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.text = text
        self.trailing = trailing()
    }

    var body: some View {
        ZStack {
            HStack(spacing: 8) {
                hairline
                Text(text)
                    .font(.system(size: 12, weight: .semibold))
                    .tracking(1.5)
                    .foregroundStyle(.primary)
                    .fixedSize()
                hairline
            }
            HStack { Spacer(); trailing }
        }
    }

    private var hairline: some View {
        Rectangle().fill(Color.secondary.opacity(0.3)).frame(height: 1)
    }
}

/// A circular gauge: a faint full-circle track with one or more coloured arcs starting at 12
/// o'clock and running clockwise, plus arbitrary centre content. The CPU panel uses it for the
/// temperature ring (one arc) and the usage ring (a red System arc followed by a blue User arc,
/// tying the ring to the coloured DETAIL rows below). Segment values are fractions of the full
/// circle (0…1) and are laid down cumulatively.
struct RingGauge<Center: View>: View {
    struct Segment { let value: Double; let color: Color }

    /// The gauge's name and reading, spoken only. The arcs and the centre content are one element.
    let label: String
    let value: String
    let segments: [Segment]
    let lineWidth: CGFloat
    private let center: Center

    init(label: String, value: String, segments: [Segment], lineWidth: CGFloat = 8,
         @ViewBuilder center: () -> Center) {
        self.label = label
        self.value = value
        self.segments = segments
        self.lineWidth = lineWidth
        self.center = center()
    }

    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.12), lineWidth: lineWidth)

            // Cumulative start offset per segment; the last arc gets a round cap so the leading
            // edge reads as a clean tip (interior joins stay butt so stacked arcs meet flush).
            let clamped = segments.map { max(0, $0.value) }
            let starts = clamped.reduce(into: [0.0]) { acc, v in acc.append((acc.last ?? 0) + v) }
            ForEach(Array(segments.enumerated()), id: \.offset) { idx, seg in
                let start = min(1, starts[idx])
                let end = min(1, starts[idx] + max(0, seg.value))
                if end > start {
                    Circle()
                        .trim(from: start, to: end)
                        .stroke(seg.color,
                                style: StrokeStyle(lineWidth: lineWidth,
                                                   lineCap: idx == segments.count - 1 ? .round : .butt))
                        .rotationEffect(.degrees(-90))
                }
            }

            center
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }
}

/// The right-aligned value half of a detail row: medium weight, monospaced digits, one line — plus
/// text selection and a right-click "Copy". Battery and device serials, MAC and IP addresses and DNS
/// resolvers are exactly the values people open a hardware inspector in order to paste somewhere
/// else, and every one of them used to be a dead pixel. Factored out so all ~50 value rows across
/// the panels behave the same way instead of each re-styling its own Text.
struct ValueText: View {
    let value: String

    var body: some View {
        Text(value)
            .fontWeight(.medium)
            .monospacedDigit()
            .lineLimit(1)
            .textSelection(.enabled)
            .contextMenu {
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(value, forType: .string)
                }
            }
    }
}

struct InfoRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label)
            Spacer()
            ValueText(value: value)
        }
        .font(.system(size: 12))
    }
}

/// A colour-keyed legend row: a small rounded square tying the row to its chart segment, the label in
/// white, and a right-aligned value. Shared by the CPU DETAIL rows and the Memory legend so the two
/// popovers read identically — it was copy-pasted as CPUStatRow / MemoryLegendRow before.
struct LegendRow: View {
    let color: Color
    let label: String
    let value: String

    var body: some View {
        HStack {
            RoundedRectangle(cornerRadius: 2).fill(color)
                .frame(width: 9, height: 9)
            Text(label).foregroundStyle(.primary)
            Spacer()
            ValueText(value: value)
        }
        .font(.system(size: 12))
    }
}

// MARK: - TOP PROCESSES table (shared by the CPU and RAM popovers)

/// A process's app icon, or a generic placeholder glyph for the daemons/helpers that own none.
struct ProcessIcon: View {
    let icon: NSImage?

    var body: some View {
        image.accessibilityHidden(true)   // decoration: the process name is beside it
    }

    @ViewBuilder
    private var image: some View {
        if let icon {
            Image(nsImage: icon).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
        } else {
            Image(systemName: "gearshape.fill")
                .resizable().aspectRatio(contentMode: .fit)
                .foregroundStyle(.secondary)
                .padding(1)
        }
    }
}

/// One row of a TOP PROCESSES table: the app icon, the (truncating) process name, and a
/// right-aligned value — a CPU % on the CPU tab, a memory size on the RAM tab. The Disk tab has two,
/// read and write, in columns of a fixed width so they line up. Right-clicking a row
/// that belongs to a GUI app offers to quit it, which is usually what you came to the list to do.
struct ProcessRow: View {
    let pid: Int
    let icon: NSImage?
    let name: String
    let value: String
    var leadingValue: String? = nil

    static let iconSize: CGFloat = 16
    /// Fits "999.9 MB/s" and "999 bytes/s" at the row's size.
    static let valueColumnWidth: CGFloat = 70

    var body: some View {
        HStack(spacing: 8) {
            ProcessIcon(icon: icon).frame(width: Self.iconSize, height: Self.iconSize)
            Text(name).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 8)
            if let leadingValue {
                // Only the Disk table has two columns. Sighted readers have its coloured header; VoiceOver
                // would otherwise hear two rates and no way to tell them apart.
                column(leadingValue).accessibilityLabel("Read").accessibilityValue(leadingValue)
                column(value).accessibilityLabel("Write").accessibilityValue(value)
            } else {
                Text(value).fontWeight(.medium).monospacedDigit()
            }
        }
        .font(.system(size: 12))
        .contextMenu {
            // Only rows that resolve to an NSRunningApplication get the affordance — the same call
            // ProcessList.identity uses, so it lines up with which rows have a real icon. terminate()
            // posts a Quit Apple event, which needs an event loop to honour; offering it for a daemon
            // would be a menu item that silently does nothing. No forceTerminate() on purpose: a
            // SIGKILL one mis-click away from a 1 Hz-updating list would cost someone unsaved work.
            if let app = NSRunningApplication(processIdentifier: pid_t(pid)) {
                Button("Quit \(name)") { app.terminate() }
            }
        }
    }

    private func column(_ text: String) -> some View {
        Text(text).fontWeight(.medium).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
            .frame(width: Self.valueColumnWidth, alignment: .trailing)
    }
}

/// The "Process / Usage" header above a TOP PROCESSES table, indented so the labels line up past
/// the icon column.
struct ProcessTableHeader: View {
    var valueLabel: String = "Usage"

    var body: some View {
        HStack {
            Text("Process")
            Spacer()
            Text(valueLabel)
        }
        .font(.system(size: 10, weight: .semibold))
        .tracking(0.5)
        .foregroundStyle(.secondary)
        .padding(.leading, ProcessRow.iconSize + 8)   // align the header with the names, past the icons
    }
}

/// The USAGE HISTORY panel: a filled area chart of recent readings on a faint rounded plate, newest
/// at the right edge. The geometry is not computed here — UsageHistory.plotPoints owns it, and the
/// header of that file argues why (a chart drawn wrong looks like a design choice, so its arithmetic
/// has to be somewhere a test can reach it).
///
/// A series shorter than two points draws the plate alone. That is not an edge case to tolerate but
/// the normal first second after launch, and a single point has no line to stroke and no area to
/// close; drawing the empty plate says "collecting" without the chart lurching as the second sample
/// lands.
struct HistoryChart: View {
    /// The chart's name, spoken only. VoiceOver hears one summary, not the individual samples.
    let label: String
    let history: UsageHistory
    let color: Color
    /// Top of the y axis, in the samples' own units. Percentages are the only current caller, hence
    /// the default, but the axis is a parameter so a future byte-rate series doesn't have to
    /// pre-scale itself into one.
    var maximum: Double = 100
    var height: CGFloat = 52

    var body: some View {
        GeometryReader { geo in
            let points = history.plotPoints(width: geo.size.width, height: geo.size.height,
                                            maximum: maximum)
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.07))
                if points.count > 1 {
                    area(points, in: geo.size).fill(color.opacity(0.35))
                    line(points).stroke(color, style: StrokeStyle(lineWidth: 1.4, lineJoin: .round))
                }
            }
        }
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(history.spokenSummary)
    }

    private func line(_ points: [CGPoint]) -> Path {
        var path = Path()
        path.move(to: points[0])
        for p in points.dropFirst() { path.addLine(to: p) }
        return path
    }

    /// The same polyline closed down to the baseline, so the fill sits under the curve. Closing via
    /// the two bottom corners of the *plotted span* rather than of the whole plate is what keeps a
    /// half-full window from painting a block across the empty left half.
    private func area(_ points: [CGPoint], in size: CGSize) -> Path {
        var path = line(points)
        path.addLine(to: CGPoint(x: points[points.count - 1].x, y: size.height))
        path.addLine(to: CGPoint(x: points[0].x, y: size.height))
        path.closeSubpath()
        return path
    }
}
