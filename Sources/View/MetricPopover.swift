// MetricPopover.swift — the frame and the parts shared by the CPU, RAM, Network and GPU popovers. Their
// layout follows Stats (github.com/exelban/stats), at the user's request: its sizes, order and default
// colours, written from scratch here. None of its code is used.
//
// Battery, Bluetooth and Disk keep their own look and the older parts in Components.swift; Disk takes only
// the header from here.

import SwiftUI
import AppKit

enum PopoverMetrics {
    static let contentWidth: CGFloat = 280
    static let margin: CGFloat = 8
    static let headerHeight: CGFloat = 42
    static let dashboardHeight: CGFloat = 120
    static let rowHeight: CGFloat = 22
    /// Room for the popover's arrow, the inset of its window and a gap. A fixed margin, not a share of the
    /// screen: a share scrolls content that would still fit.
    static let screenMargin: CGFloat = 40
}

/// The colour of a series that stands for no category, as in Stats: the system accent.
let popoverChartColor = Color.accentColor

// MARK: - Frame

private struct PopoverContentHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// What a popover's header can ask of the app shell.
struct PopoverActions {
    let openHub: () -> Void
    let close: () -> Void
}

/// Header, then the sections, scrolling only when they are taller than the screen allows, as the CPU
/// popover can be on a small one.
///
/// The un-scrolled layout comes first and the ScrollView, with a fixed height, only once the content has
/// been measured as too tall. BatteryDetailView does the same and says what went wrong otherwise: a
/// ScrollView's own ideal height made the popover vanish.
struct MetricPopover<Content: View>: View {
    let title: String
    /// Activity Monitor's tab for this metric, or nil when it has none.
    let activityMonitorTab: Int?
    let actions: PopoverActions
    let onVisibilityChange: (Bool) -> Void
    @ViewBuilder let content: Content

    @State private var contentHeight: CGFloat = 0
    /// Of the screen the popover is on; a guess until it has a window (see BatteryDetailView).
    @State private var screenHeight = BatteryDetailView.initialScreenHeight

    private var maxContentHeight: CGFloat {
        max(200, screenHeight - PopoverMetrics.screenMargin - PopoverMetrics.headerHeight)
    }

    var body: some View {
        VStack(spacing: 0) {
            PopoverHeader(title: title, activityMonitorTab: activityMonitorTab, actions: actions)
            if contentHeight > maxContentHeight {
                // No indicator: the content has exactly this width, and a legacy scroller ("always show
                // scroll bars") takes 16 pt of it. Switching to overlay scrollers after the fact, with
                // OverlayScrollerConfigurator as in Battery and Disk, whose content can give way, left
                // it shifted by 8 pt.
                ScrollView { sections }
                    .scrollIndicators(.never)
                    .frame(height: maxContentHeight)
            } else {
                sections
            }
        }
        .frame(width: PopoverMetrics.contentWidth + 2 * PopoverMetrics.margin)
        .onPreferenceChange(PopoverContentHeight.self) { contentHeight = $0 }
        .background(WindowVisibilityReporter(onChange: onVisibilityChange,
                                             onScreenHeight: { if $0 > 0 { screenHeight = $0 } }))
    }

    private var sections: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(width: PopoverMetrics.contentWidth)
            .padding(.horizontal, PopoverMetrics.margin)
            .padding(.bottom, PopoverMetrics.margin)
            .fixedSize(horizontal: false, vertical: true)
            .background(GeometryReader {
                Color.clear.preference(key: PopoverContentHeight.self, value: $0.size.height)
            })
    }
}

/// The title between the Activity Monitor and Control Center buttons. On its own, not part of
/// MetricPopover, because the Disk popover has its own frame and the same header.
struct PopoverHeader: View {
    let title: String
    /// Activity Monitor's tab for this metric, or nil when it has none.
    let activityMonitorTab: Int?
    let actions: PopoverActions

    var body: some View {
        HStack {
            iconButton("chart.bar.fill", "Open Activity Monitor") {
                // Nothing else would: the popovers close on a click elsewhere, not when another app comes
                // forward, and an open one keeps reading every second.
                actions.close()
                openActivityMonitor(tab: activityMonitorTab)
            }
            Spacer()
            Text(title).font(.system(size: 16, weight: .medium))
                .accessibilityAddTraits(.isHeader)
            Spacer()
            // Stats opens this module's settings here. StatsBar's are in the Control Center, as is Quit.
            iconButton("command", "Open Control Center", action: actions.openHub)
        }
        .padding(.horizontal, PopoverMetrics.margin + 2)
        .frame(height: PopoverMetrics.headerHeight)
    }

    private func iconButton(_ symbol: String, _ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14)).foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
    }
}

/// Opens Activity Monitor on a tab. The tab is Activity Monitor's own remembered selection, written the
/// way Stats does it; an Activity Monitor that is already running does not re-read it and just comes
/// forward.
@MainActor
private func openActivityMonitor(tab: Int?) {
    guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor")
    else { return }
    if let tab { UserDefaults(suiteName: "com.apple.ActivityMonitor")?.set(tab, forKey: "SelectedTab") }
    NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
}

// MARK: - Sections and rows

/// A section title between two hairlines, with an optional button at the right end.
struct PopoverCaption<Trailing: View>: View {
    private let text: String
    private let trailing: Trailing

    init(_ text: String, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.text = text
        self.trailing = trailing()
    }

    var body: some View {
        ZStack {
            HStack(spacing: 10) {
                hairline
                Text(text).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).fixedSize()
                    .accessibilityAddTraits(.isHeader)
                hairline
            }
            HStack { Spacer(); trailing }
        }
        .frame(height: 30)
    }

    private var hairline: some View {
        Rectangle().fill(Color.secondary.opacity(0.3)).frame(height: 1)
    }
}

/// The small button a PopoverCaption can carry.
struct CaptionButton: View {
    let symbol: String
    let name: String
    /// What else the tooltip has to say, such as why a figure the button reloads is not there.
    var note: String? = nil
    /// For a button that folds something open: filled with the accent colour while it is.
    var isOn: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .medium))
                .foregroundStyle(isOn ? AnyShapeStyle(Color.white) : AnyShapeStyle(.secondary))
                .frame(width: 22, height: 22)
                .background(isOn ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 5))
                // Covers the hairline behind it, which would otherwise run through the symbol.
                .background(.regularMaterial, in: Rectangle())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(note.map { "\(name)\n\($0)" } ?? name)
        .accessibilityLabel(name)
        .accessibilityHint(note ?? "")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// One "Label:   value" row, with a colour key when the row belongs to a chart.
struct StatRow: View {
    var color: Color? = nil
    let label: String
    let value: String
    /// Said in the tooltip and to VoiceOver: a further figure that has no row of its own.
    var help: String? = nil

    var body: some View {
        HStack(spacing: 7) {
            if let color { RoundedRectangle(cornerRadius: 2.5).fill(color).frame(width: 10, height: 10) }
            Text(label + ":").lineLimit(1)
            Spacer(minLength: 8)
            // The value in its own tooltip: an IPv6 address does not always fit.
            ValueText(value: value)
                .help(help.map { "\(value)\n\($0)" } ?? value)
                .accessibilityHint(help ?? "")
        }
        .font(.system(size: 13))
        .padding(.horizontal, 3)
        .frame(height: PopoverMetrics.rowHeight)
        // Or the tooltip shows only over the text, not the space between label and value.
        .contentShape(Rectangle())
        .help(help ?? "")
    }
}

// MARK: - Dashboard

/// The top of a popover: something large on the left, up to three figures on the right.
struct Dashboard<Leading: View>: View {
    struct Figure: Identifiable {
        let symbol: String
        let value: String
        let caption: String
        var help: String? = nil
        var id: String { caption }
    }

    let figures: [Figure]
    @ViewBuilder let leading: Leading

    var body: some View {
        HStack(spacing: 0) {
            leading.frame(width: PopoverMetrics.contentWidth / 2)
            VStack(alignment: .leading, spacing: 3) {
                ForEach(figures) { figure in
                    HStack(spacing: 9) {
                        Image(systemName: figure.symbol).font(.system(size: 13)).foregroundStyle(.secondary)
                            .frame(width: 16)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(figure.value).font(.system(size: 12, weight: .semibold)).monospacedDigit()
                                .lineLimit(1).minimumScaleFactor(0.8)
                            Text(figure.caption).font(.system(size: 9)).foregroundStyle(.secondary)
                        }
                    }
                    // Or the tooltip shows only over the glyphs and text, not the space between them.
                    .contentShape(Rectangle())
                    .help(figure.help ?? "")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(figure.caption)
                    .accessibilityValue(figure.value)
                    // Again for VoiceOver: the element made above need not inherit `.help`.
                    .accessibilityHint(figure.help ?? "")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: PopoverMetrics.dashboardHeight)
    }
}

/// The dashboard ring of the CPU, RAM and GPU popovers: a percentage inside its breakdown.
struct UsageRing: View {
    let label: String
    /// Nil when the machine publishes no figure: a dash, never 0 %.
    let percent: Double?
    let segments: [(value: Double, color: Color)]

    private var text: String { percent.map { "\(roundedInt($0))%" } ?? "—" }

    var body: some View {
        RingGauge(label: label, value: text,
                  segments: segments.map { .init(value: $0.value, color: $0.color) }, lineWidth: 10) {
            Text(text).font(.system(size: 18, weight: .medium)).monospacedDigit()
        }
        .frame(width: 94, height: 94)
    }
}

// MARK: - Top processes

/// One row of a process table: the icon, the (truncating) name, and one or two right-aligned figures: a
/// share, a size, or a download and an upload rate. The Disk popover has its own, ProcessRow.
struct StatProcessRow: View {
    struct Figure {
        let text: String
        /// Spoken before the figure. Needed with two of them: the header tells them apart by colour only.
        var name: String? = nil
    }

    let pid: Int
    let icon: NSImage?
    let name: String
    let figures: [Figure]

    static let iconSize: CGFloat = 13
    /// Wide enough for any reading of fmtNetworkRate. Used only with two figures, which must line up under
    /// their heads.
    static let columnWidth: CGFloat = 66

    var body: some View {
        HStack(spacing: 8) {
            ProcessIcon(icon: icon).frame(width: Self.iconSize, height: Self.iconSize)
            Text(name).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 4)
            ForEach(Array(figures.enumerated()), id: \.offset) { _, figure in
                if let name = figure.name {
                    cell(figure.text).accessibilityLabel(name).accessibilityValue(figure.text)
                } else {
                    cell(figure.text)
                }
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 3)
        .frame(height: PopoverMetrics.rowHeight)
        .contextMenu {
            // ProcessRow's offer, on the same terms: only for a running app, and never a force quit.
            if let app = NSRunningApplication(processIdentifier: pid_t(pid)) {
                Button("Quit \(name)") { app.terminate() }
            }
        }
    }

    private func cell(_ text: String) -> some View {
        Text(text).font(.system(size: figures.count > 1 ? 11 : 13, weight: .semibold)).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.8)
            .frame(width: figures.count > 1 ? Self.columnWidth : nil, alignment: .trailing)
    }
}

/// What a process table says while it has no rows.
struct ProcessTablePlaceholder: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11)).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 3)
    }
}

/// The head of a process table, indented so "Process" lines up with the names, past the icons.
/// The columns are named, or keyed by colour when they are the two directions of the network chart.
struct StatProcessTableHeader: View {
    enum Column {
        case text(String)
        case color(Color, name: String)
    }

    let columns: [Column]

    var body: some View {
        HStack(spacing: 8) {
            Text("Process")
            Spacer()
            ForEach(Array(columns.enumerated()), id: \.offset) { _, column in
                Group {
                    switch column {
                    case .text(let text):
                        Text(text)
                    case .color(let color, let name):
                        RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 12, height: 12)
                            .help(name)
                            .accessibilityLabel(name)
                    }
                }
                .frame(width: columns.count > 1 ? StatProcessRow.columnWidth : nil, alignment: .trailing)
            }
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.secondary)
        .padding(.leading, StatProcessRow.iconSize + 11)
        .padding(.trailing, 3)
        .frame(height: PopoverMetrics.rowHeight)
    }
}

// MARK: - Charts

/// Upload above the centre line, download below it, each against its own peak (see RateHistory).
struct RateHistoryChart: View {
    let history: RateHistory
    let uploadColor: Color
    let downloadColor: Color

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                half(history.uploadPoints(width: size.width, height: size.height), uploadColor, size)
                half(history.downloadPoints(width: size.width, height: size.height), downloadColor, size)
                Rectangle().fill(downloadColor).frame(height: 1)
                VStack {
                    peakLabel(history.upload.peak)
                    Spacer()
                    peakLabel(history.download.peak)
                }
            }
        }
        .frame(height: 90)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Network usage history")
        .accessibilityValue(history.spokenSummary)
    }

    private func peakLabel(_ rate: Double) -> some View {
        Text(fmtNetworkRate(rate)).font(.system(size: 9)).frame(maxWidth: .infinity, alignment: .leading).padding(2)
    }

    @ViewBuilder
    private func half(_ points: [CGPoint], _ color: Color, _ size: CGSize) -> some View {
        if points.count > 1 {
            chartArea(points, baseline: size.height / 2).fill(color.opacity(0.6))
            chartLine(points).stroke(color, style: StrokeStyle(lineWidth: 1, lineJoin: .round))
        }
    }
}

/// The last probes, one square each: answered, unanswered, or not sent yet.
struct ConnectivityGrid: View {
    let history: ConnectivityHistory

    var body: some View {
        let cells = history.cells
        VStack(spacing: 2) {
            ForEach(0..<ConnectivityHistory.rows, id: \.self) { row in
                HStack(spacing: 2) {
                    ForEach(0..<ConnectivityHistory.columns, id: \.self) { column in
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(color(cells[row * ConnectivityHistory.columns + column]))
                    }
                }
            }
        }
        .frame(height: 30)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Connectivity history")
        .accessibilityValue(history.spokenSummary)
    }

    private func color(_ answered: Bool?) -> Color {
        switch answered {
        case true?:  return .green
        case false?: return .red
        case nil:    return .primary.opacity(0.1)
        }
    }
}
