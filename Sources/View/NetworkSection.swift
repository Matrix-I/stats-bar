// NetworkSection.swift — the Network menu-bar item's popover, laid out like Stats' Network popup: the live
// rates with connection state, latency and jitter beside them, a two-way usage history, the grid of probe
// results, then Details, Interface, Address and Top processes. All fields come from a single
// NetworkReader; anything not yet read is simply omitted rather than shown blank.
//
// As in the other popovers laid out like Stats, only what Stats shows is visible. What StatsBar alone
// reads goes to a tooltip: the IPv6 address to "Local IP", the state of the public-IP lookup to the
// address refresh button. Whether to look the public IP up at all is set in the Control Center.
//
// Separate from the battery popover — its own menu-bar item, its own window — so the two panels never
// share space. The window-visibility reporter tells NetworkReader when to run its heavier work (reachability probe +
// public-IP lookup); the light throughput read keeps running regardless so the menu-bar rate stays live
// even while this popover is closed.

import SwiftUI
import AppKit

/// Colour key of the rates, the chart, the totals and the process columns. Stats' defaults.
enum NetworkPalette {
    static let upload = Color.red
    static let download = Color.blue
}

struct NetworkDetailView: View {
    @ObservedObject var reader: NetworkReader
    let actions: PopoverActions

    /// Read here, set in the Control Center. The addresses of the last lookup outlive the switch until the
    /// reader's next full read, so the rows are gated on it too.
    @AppStorage("showPublicIP") private var showPublicIP = true
    /// The radio and DNS rows, folded away until asked for, as in Stats.
    @AppStorage("showNetworkInterfaceDetails") private var showInterfaceDetails = false

    private var info: NetworkInfo { reader.info }

    var body: some View {
        MetricPopover(title: "Network", activityMonitorTab: 4, actions: actions,
                      onVisibilityChange: { reader.setPanelOpen($0) }) {
            if info.interfaceName == nil {
                Text("No active network connection.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 12)
            } else {
                dashboard
                PopoverCaption("Usage history")
                RateHistoryChart(history: info.history, uploadColor: NetworkPalette.upload,
                                 downloadColor: NetworkPalette.download)
                PopoverCaption("Connectivity history")
                ConnectivityGrid(history: info.connectivity)
                totals
                interfaceBlock
                addressBlock
                processBlock
            }
        }
    }

    // MARK: Dashboard

    private var dashboard: some View {
        Dashboard(figures: [
            .init(symbol: "globe", value: info.probe.statusText, caption: "Internet connection"),
            .init(symbol: "timer", value: info.probe.latencyText, caption: "Latency"),
            .init(symbol: "waveform.path.ecg", value: info.probe.jitterText, caption: "Jitter"),
        ]) {
            VStack(alignment: .leading, spacing: 10) {
                NetRate(symbol: "arrow.up", label: "Upload", rate: info.uploadRate, color: NetworkPalette.upload)
                NetRate(symbol: "arrow.down", label: "Download", rate: info.downloadRate,
                        color: NetworkPalette.download)
            }
        }
    }

    // MARK: Totals

    @ViewBuilder
    private var totals: some View {
        PopoverCaption("Details") {
            CaptionButton(symbol: "arrow.clockwise", name: "Reset totals") { reader.resetTotals() }
        }
        StatRow(color: NetworkPalette.upload, label: "Total upload", value: fmtBytes(info.uploadTotal),
                help: totalsSince)
        StatRow(color: NetworkPalette.download, label: "Total download", value: fmtBytes(info.downloadTotal),
                help: totalsSince)
    }

    private var totalsSince: String {
        guard let reset = info.totalsLastReset else { return "Never reset" }
        return "Last reset: \(reset.formatted(date: .abbreviated, time: .shortened))"
    }

    // MARK: Interface block

    @ViewBuilder
    private var interfaceBlock: some View {
        PopoverCaption("Interface") {
            CaptionButton(symbol: "slider.horizontal.3", name: "Details", isOn: showInterfaceDetails) {
                showInterfaceDetails.toggle()
            }
        }
        if info.isWiFi { networkNameRow }
        StatRow(label: "Interface",
                value: fmtInterface(service: info.serviceName, bsd: info.interfaceName,
                                    countryCode: info.wifiCountryCode))
        StatRow(label: "Status", value: info.isUp ? "Up" : "Down")
        if let mac = info.macAddress {
            StatRow(label: "Physical address", value: mac)
        }
        if showInterfaceDetails {
            if info.isWiFi {
                if let phy = info.phyMode { StatRow(label: "Wi-Fi standard", value: phy) }
                if let ch = channelValue { StatRow(label: "Channel", value: ch) }
            }
            if let speed = fmtLinkSpeed(info.linkSpeed) { StatRow(label: "Link speed", value: speed) }
            if !info.dnsServers.isEmpty {
                NetDNSRow(servers: info.dnsServers)
            }
        }
    }

    private var channelValue: String? {
        guard let n = info.channelNumber else { return nil }
        let extras = [info.channelBand, info.channelWidth].compactMap { $0 }.joined(separator: ", ")
        return extras.isEmpty ? "\(n)" : "\(n) (\(extras))"
    }

    /// "Lupin (-43)" when the SSID is readable; just the signal when only RSSI is available; and a
    /// tap-to-grant prompt when Location hasn't been authorized (macOS hides the SSID without it).
    @ViewBuilder
    private var networkNameRow: some View {
        if let ssid = info.ssid {
            let rssi = info.rssi.map { " (\($0))" } ?? ""
            StatRow(label: "Network", value: ssid + rssi)
        } else if needsLocationForSSID {
            let decided = reader.locationStatus != .notDetermined  // already asked once
            HStack {
                Text("Network:")
                Spacer()
                Button {
                    if decided {
                        // The OS only prompts once; once the user has decided, re-requesting is a
                        // no-op, so send them to System Settings to flip it on instead.
                        openLocationSettings()
                    } else {
                        reader.requestLocationForSSID()   // the single system prompt
                    }
                } label: {
                    Text(decided ? "Open Location Settings" : "Allow access to Wi-Fi details")
                        .font(.system(size: 11))
                }
                .controlSize(.small)
            }
            .font(.system(size: 13))
            .padding(.horizontal, 3)
            .frame(height: PopoverMetrics.rowHeight)
        } else if let rssi = info.rssi {
            StatRow(label: "Network", value: "signal \(rssi) dBm")
        }
    }

    private var needsLocationForSSID: Bool {
        reader.locationStatus != .authorized && reader.locationStatus != .authorizedAlways
    }

    private func openLocationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Address block

    @ViewBuilder
    private var addressBlock: some View {
        PopoverCaption("Address") {
            CaptionButton(symbol: "arrow.clockwise", name: "Refresh addresses",
                          note: publicIPState) { reader.refresh() }
        }
        if let v4 = info.localIPv4 {
            StatRow(label: "Local IP", value: v4, help: info.localIPv6.map { "Local IPv6: \($0)" })
        } else if let v6 = info.localIPv6 {
            StatRow(label: "Local IP", value: v6)
        }
        if showPublicIP {
            let flag = info.countryCode.map { " " + flagEmoji($0) } ?? ""
            if let p4 = info.publicIPv4 { StatRow(label: "Public IP", value: p4 + flag) }
            if let p6 = info.publicIPv6 { StatRow(label: "Public IP", value: p6 + flag) }
        }
    }

    /// Why there is no public IP row, when the lookup is on and there is none.
    private var publicIPState: String? {
        guard showPublicIP, info.publicIPv4 == nil, info.publicIPv6 == nil else { return nil }
        return info.publicIPError ? "Public IP: unavailable" : "Public IP: looking up…"
    }

    // MARK: Top processes

    /// Who is actually using the link. The other tables' StatProcessRow, with a right-click "Quit"
    /// for rows that resolve to a running application.
    ///
    /// Ranked by the larger of the two rates, then the smaller (see ProcessNetworkRates.rank). A VPN
    /// or proxy daemon carrying other processes' traffic appears as its own row and counts those bytes
    /// a second time — that is what nettop reports and the table does not second-guess it, so on a
    /// tunnelled machine expect the daemon at the top with roughly the sum of everything below it.
    @ViewBuilder
    private var processBlock: some View {
        PopoverCaption("Top processes")
        if let status = info.processStatus {
            ProcessTablePlaceholder(text: status)
        } else if info.topProcesses.isEmpty {
            // Every rate needs two samples, so the first sweep after the popover opens has nothing to
            // show yet; NetworkReader takes the second one ~0.3 s later, so this is brief.
            // Distinguished from the quiet-network case by NetworkReader, which fills in
            // processStatus once a measurement has actually happened.
            ProcessTablePlaceholder(text: "Measuring…")
        } else {
            StatProcessTableHeader(columns: [.color(NetworkPalette.download, name: "Download"),
                                             .color(NetworkPalette.upload, name: "Upload")])
            ForEach(info.topProcesses) { p in
                StatProcessRow(pid: p.pid, icon: p.icon, name: p.name,
                               figures: [.init(text: fmtNetworkRate(p.downloadPerSec), name: "Download"),
                                         .init(text: fmtNetworkRate(p.uploadPerSec), name: "Upload")])
            }
        }
    }
}

// MARK: - Small building blocks

/// One direction's live rate: an arrow tile, the figure and its unit in the direction's colour.
private struct NetRate: View {
    let symbol: String
    let label: String
    let rate: Double
    let color: Color

    var body: some View {
        let parts = fmtNetworkRateParts(rate)
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(color)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 5).fill(color.opacity(0.18)))
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(parts.value).font(.system(size: 20, weight: .semibold)).monospacedDigit()
                    Text(parts.unit).font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(color)
                .lineLimit(1)
                Text(label).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            // A fixed width, so the tile does not move as the figure gains and loses digits.
            .frame(width: 88, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue("\(parts.value) \(parts.unit)")
    }
}

/// The DNS row: label + first server on the top line, any further resolvers stacked right-aligned
/// below (a machine on a VPN or dual-stack link commonly has several).
private struct NetDNSRow: View {
    let servers: [String]
    var body: some View {
        HStack(alignment: .top) {
            Text("DNS Server:")
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                // Index-stable id: ServerAddresses can list the same resolver twice (VPN + base
                // service pushing identical IPs), and id: \.self would collide on the duplicate.
                ForEach(Array(servers.enumerated()), id: \.offset) { _, s in
                    ValueText(value: s)
                }
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 3)
        .padding(.vertical, 3)
    }
}
