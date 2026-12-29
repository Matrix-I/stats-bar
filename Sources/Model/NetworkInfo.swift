// NetworkInfo.swift — snapshot of the machine's network state shown in the Network tab. Filled by
// NetworkReader from a handful of independent sources (getifaddrs / sysctl route table for the
// interface + byte counters, SCDynamicStore for the primary service + DNS, CoreWLAN for the Wi-Fi
// radio, an HTTPS probe for reachability and latency, and an optional outbound lookup for the public IP), so
// every field is optional and simply hidden by the view when it wasn't (yet) read.

import Foundation
import AppKit

/// One row of the Network tab's TOP PROCESSES table: who is moving bytes, and how fast.
///
/// The rows are ranked by the larger of the two rates, then the smaller (see ProcessNetworkRates.rank).
struct NetworkProcess: Identifiable {
    let pid: Int
    let name: String
    let downloadPerSec: Double
    let uploadPerSec: Double
    let icon: NSImage?
    var id: Int { pid }
}

/// One end-to-end reading of the primary network interface. All fields are optional/defaulted so a
/// partially-completed read (e.g. Wi-Fi details in, probe still out, public IP disabled) still
/// renders cleanly instead of blocking the whole panel on the slowest source.
struct NetworkInfo {
    // MARK: Interface identity
    /// BSD name of the primary interface — the one the default route points at (e.g. "en0").
    var interfaceName: String?
    /// Friendly service name from the network config ("Wi-Fi", "Ethernet", "USB 10/100/1000 LAN").
    var serviceName: String?
    /// Interface is administratively up and running (IFF_UP && IFF_RUNNING).
    var isUp = false
    /// Hardware (MAC) address of the primary interface, colon-separated.
    var macAddress: String?
    var localIPv4: String?
    var localIPv6: String?
    var dnsServers: [String] = []

    // MARK: Throughput (totals since the last reset — see ThroughputTracker)
    var uploadTotal: UInt64 = 0
    var downloadTotal: UInt64 = 0
    /// When the totals were last reset, nil if they never were.
    var totalsLastReset: Date?
    /// Live per-second rates, derived from the delta between two counter reads.
    var uploadRate: Double = 0     // bytes/sec
    var downloadRate: Double = 0   // bytes/sec

    /// Recent rates, for the two-way chart.
    var history = RateHistory()

    // MARK: Wi-Fi radio (nil on wired links)
    var isWiFi = false
    /// nil until Location Services is granted — CoreWLAN redacts the SSID otherwise (macOS 14+).
    var ssid: String?
    var rssi: Int?                 // dBm, negative; closer to 0 is stronger
    var phyMode: String?           // "802.11ax"
    var channelNumber: Int?
    var channelBand: String?       // "2.4 GHz" / "5 GHz" / "6 GHz"
    var channelWidth: String?      // "20 MHz" / "40 MHz" / "80 MHz" / "160 MHz"

    /// The radio's regulatory country. Not `countryCode` below, which is the public address's.
    var wifiCountryCode: String?

    // MARK: Link
    /// Mbps: the radio's negotiated transmit rate on Wi-Fi, the interface's own figure on a wired link.
    var linkSpeed: Double?

    // MARK: Internet
    /// Whether each recent probe came back: a real reachability probe, not just a link-up flag.
    var connectivity = ConnectivityHistory()
    var probe = ReachabilitySamples()   // the status, latency and jitter figures

    // MARK: Top processes (popover-only — a nettop spawn; see NetworkReader)
    /// The busiest processes right now, in the order of ProcessNetworkRates.rank.
    var topProcesses: [NetworkProcess] = []
    /// Why that table is empty, when it is empty for a reason worth telling the user about — nettop
    /// missing, or output this build cannot read. nil covers both "fine" and "still measuring", which
    /// the view tells apart by whether topProcesses is empty; the distinction that matters here is
    /// between a table that will fill in a second and one that never will.
    var processStatus: String?

    // MARK: Public IP (only populated when the "Show public IP" toggle is on)
    var publicIPv4: String?
    var publicIPv6: String?
    var countryCode: String?       // ISO-3166 alpha-2, e.g. "VN" — rendered as a flag by the view
    /// Set when there is no address to expect for now (offline, or the last lookup failed) so the view
    /// can say so instead of silently showing nothing.
    var publicIPError = false
}
