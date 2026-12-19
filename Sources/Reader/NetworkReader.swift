// NetworkReader.swift — the ObservableObject behind the Network tab. It owns one NetworkInfo and
// keeps it fresh from three cadences. It polls only while the rate is shown — the popover is open, or
// the Network menu-bar item is visible — and stops entirely otherwise; the ping and public-IP lookup
// additionally only run while the popover is open:
//   • ~1 Hz  local reads   — interface, addresses, DNS, Wi-Fi radio, byte counters → totals + rates
//   • ~3 s   latency ping   — a short ICMP burst to a public host → latency / jitter / reachability
//   • ~5 min public IP      — only if the user leaves "Show public IP" on; the sole outbound call
//
// It also owns the CLLocationManager whose authorization unlocks the Wi-Fi SSID (macOS redacts the
// network name without Location permission), re-reading Wi-Fi the instant permission is granted.
//
// Threading mirrors the other readers: gathers on a background queue, mutates `info` and all the
// bookkeeping only on the main thread. The session throughput baseline is primed at launch so
// "total" means "since the app started", even if the panel is first opened much later.

import Foundation
import Combine
import CoreLocation

@MainActor
final class NetworkReader: NSObject, ObservableObject {
    @Published var info = NetworkInfo()
    @Published var locationStatus: CLAuthorizationStatus = .notDetermined

    private let locationManager = CLLocationManager()

    // All of the following are touched on the main thread only.
    private var isBusy = false
    // Set when a forced full refresh arrives while a light read is in flight; the completing read then
    // re-fires as a full read so the popover's detail rows aren't left blank until the next tick.
    private var pendingFull = false
    private var isPinging = false
    private var isFetchingPublicIP = false
    // "Is anyone looking?" — the detail popover is open, or the Network menu-bar item is visible (its
    // glyph shows the live rate). With neither, nothing shows the rate, so the reader stops polling
    // (see applyCadence). itemVisible defaults true to match AppDelegate's lenient "absent ⇒ shown".
    private var panelOpen = false
    private var itemVisible = true
    private lazy var poll = PollingTimer { [weak self] in self?.tick() }

    // Session totals and the live rate. All of the baseline / previous-sample bookkeeping lives in
    // ThroughputTracker (Sources/Core), where it is unit-tested; this reader only feeds it samples.
    private var throughput = ThroughputTracker()

    // TOP PROCESSES. The nettop spawn happens on a background queue and hands back raw cumulative
    // counters; the delta arithmetic that turns those into rates lives in ProcessNetworkRates
    // (Sources/Core), where it is unit-tested. All three of these are main-thread only.
    private var cachedTopProcesses: [NetworkProcess] = []
    private var cachedProcessStatus: String?
    private var processRates = ProcessNetworkRates()
    // Throttled to the poll interval rather than something slower: this is a rate, and stretching the
    // window between samples would not save work so much as change what the number means.
    private lazy var processRead = ThrottledBackgroundValue<ProcessNetwork.Reading>(
        label: "NetworkReader.processes", every: 1)
    nonisolated private static let processCount = 5
    // Delay before the quick second sweep taken when the popover opens without a usable baseline. It
    // must clear ProcessNetworkRates.minimumInterval (0.2 s), below which update() declines to measure,
    // and a sweep itself takes up to ~90 ms, so 0.3 s keeps the window at or above ~0.3 s while the
    // table still fills in well under half a second. The price is a noisier first figure: a true
    // bytes/elapsed rate over a short window, corrected by the next 1 Hz sweep.
    nonisolated private static let quickSweepDelay: TimeInterval = 0.3
    // True from scheduling the quick follow-up until it fires, so a close/reopen inside the delay
    // cannot queue a second one.
    private var quickSweepPending = false

    private var lastPingAt: DispatchTime?
    private var lastPublicIPAt: DispatchTime?

    private static let pingInterval: TimeInterval = 3
    private static let publicIPInterval: TimeInterval = 300
    nonisolated private static let pingHost = "1.1.1.1"
    nonisolated private static let pingHostV6 = "2606:4700:4700::1111"   // Cloudflare — fallback on IPv6-only links

    override init() {
        super.init()
        // Keep the reader's view of the toggle aligned with the view's @AppStorage default (on).
        UserDefaults.standard.register(defaults: ["showPublicIP": true])

        locationManager.delegate = self
        locationStatus = locationManager.authorizationStatus

        primeBaseline()

        // Same rationale as the other readers: MenuBarExtra(.window) builds the view once and just
        // shows/hides it, so .onAppear won't refire — a timer is how we keep the tab live. It runs at
        // 1 Hz while the rate is shown and is stopped otherwise (see applyCadence).
        applyCadence()
    }

    /// Called by the popover's visibility reporter. Opening kicks an immediate full refresh so the
    /// tab isn't blank on first paint (and, while TOP PROCESSES is primed but unmeasured or has no
    /// usable baseline, a second quick sweep so it fills in within ~0.4 s rather than on the next
    /// tick); closing parks the timer (unless the menu-bar item keeps it live).
    func setPanelOpen(_ open: Bool) {
        panelOpen = open
        applyCadence()
        if open { refresh() }
    }

    /// Driven by AppDelegate off the "showNetworkItem" toggle. When the item is hidden and the popover
    /// is closed, nobody sees the rate — stop polling; when it's shown again, the resumed 1 Hz tick
    /// repaints the rate within a second (no forced read here, which would also fire the popover-only
    /// ping / public-IP lookup).
    func setItemVisible(_ visible: Bool) {
        guard visible != itemVisible else { return }
        itemVisible = visible
        applyCadence()
    }

    /// Poll at 1 Hz whenever the rate is shown (popover open, or the menu-bar item visible); stop
    /// entirely when neither holds.
    private func applyCadence() {
        if panelOpen || itemVisible { poll.schedule(every: 1) } else { poll.stop() }
    }

    /// A full, forced refresh across all three cadences — used on open and by the Refresh button.
    func refresh() {
        fastRefresh(full: true)
        if panelOpen {
            maybeReadTopProcesses()
            // A baseline already primed but never measured usually comes from a close-and-reopen
            // inside a second: the earlier open's quick sweep bailed on the closed popover, and this
            // open's own sweep is dropped by the 1 s throttle, so no completion handler will schedule
            // the follow-up and "Measuring…" would wait for the next tick. Whether the reopen's own
            // sweep was throttled is not known here (outside that second it runs and measures), so
            // this only schedules; scheduleQuickSweep re-checks the tracker when it fires and skips
            // if a measurement has landed meanwhile, which makes the schedule harmless either way. A
            // no-baseline state is left to the sweep just requested, whose completion handler
            // schedules it (also covering a priming sweep still in flight from before the close).
            // The Refresh button lands here too; the condition is the same and the sweep is the one
            // it would want, so it is not special-cased. scheduleQuickSweep is idempotent while one
            // is pending.
            if processRates.isPrimedAwaitingMeasurement(atNanoseconds: DispatchTime.now().uptimeNanoseconds) {
                scheduleQuickSweep()
            }
        }
        maybePing(force: true)
        maybePublicIP(force: true)
    }

    /// Ask for the Location permission that unlocks the Wi-Fi SSID. Only triggers the system prompt
    /// while the status is undetermined — once the user has decided, macOS won't prompt again, so
    /// we don't try (the UI routes to System Settings instead).
    func requestLocationForSSID() {
        guard locationManager.authorizationStatus == .notDetermined else { return }
        locationManager.requestWhenInUseAuthorization()
    }

    // MARK: Cadences

    private func tick() {
        // The timer only runs while the rate is shown (see applyCadence), so no visibility check here.
        // The local counter read drives the menu-bar rate — light (counters only) while the popover is
        // closed, the full interface/Wi-Fi/DNS read when it's open. The ping and the outbound public-IP
        // lookup only matter inside the popover, so they stay gated on panelOpen.
        fastRefresh(full: panelOpen)
        guard panelOpen else { return }
        maybeReadTopProcesses()
        maybePing(force: false)
        maybePublicIP(force: false)
    }

    private func primeBaseline() {
        guard let bsd = NetworkInterface.primaryInterface(),
              let c = NetworkInterface.counters(for: bsd) else { return }
        throughput.prime(with: .init(interface: bsd, rxBytes: c.rxBytes, txBytes: c.txBytes),
                         atNanoseconds: DispatchTime.now().uptimeNanoseconds)
    }

    private struct LocalRead {
        var full: Bool
        var bsd: String?
        var counters: NetworkInterface.Counters?
        // Populated only on a full read (popover open):
        var serviceName: String?
        var addr = NetworkInterface.Addresses()
        var dns: [String] = []
        var wifi: WiFiStatus.Reading?
        var isWiFiPrimary = false
    }

    private func fastRefresh(full: Bool) {
        guard !isBusy else {
            // A read is already in flight. If this is a forced full read (the popover just opened or
            // Location was granted) landing on top of an in-flight LIGHT read, remember it — otherwise
            // the full interface/DNS/Wi-Fi detail wouldn't populate until the next 1 Hz tick, leaving
            // those rows blank on the first-ever open. The completing read re-fires it as a full read.
            if full { pendingFull = true }
            return
        }
        isBusy = true
        let full = full || pendingFull
        pendingFull = false
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let r = self.gatherLocal(full: full)
            DispatchQueue.main.async {
                self.applyLocal(r)
                self.isBusy = false
                if self.pendingFull { self.fastRefresh(full: true) }
            }
        }
    }

    nonisolated private func gatherLocal(full: Bool) -> LocalRead {
        var r = LocalRead(full: full)
        // Always needed: the primary interface and its byte counters drive the menu-bar rate.
        r.bsd = NetworkInterface.primaryInterface()
        if let bsd = r.bsd { r.counters = NetworkInterface.counters(for: bsd) }
        // The rest is only shown in the popover, so skip it on the light (closed) path.
        if full {
            if let bsd = r.bsd {
                r.addr = NetworkInterface.addresses(for: bsd)
                r.serviceName = NetworkInterface.serviceName(forBSD: bsd)
            }
            r.dns = NetworkInterface.dnsServers()
            r.wifi = WiFiStatus.read()
            r.isWiFiPrimary = (r.bsd != nil && r.wifi?.interfaceName == r.bsd)
        }
        return r
    }

    private func applyLocal(_ r: LocalRead) {
        var info = self.info      // preserve latency / public-IP / detail fields already populated
        info.interfaceName = r.bsd

        // Totals and rate: the tracker owns the baseline / previous-sample bookkeeping and every decision
        // about it (interface switch, counter reset, too-short interval, disconnection). nil means no
        // primary interface, which collapses the live rate while keeping the session totals.
        var sample: ThroughputTracker.Sample?
        if let bsd = r.bsd, let c = r.counters {
            sample = .init(interface: bsd, rxBytes: c.rxBytes, txBytes: c.txBytes)
        }
        let t = throughput.update(with: sample, atNanoseconds: DispatchTime.now().uptimeNanoseconds)
        info.downloadTotal = t.downloadTotal
        info.uploadTotal = t.uploadTotal
        info.downloadRate = t.downloadRate
        info.uploadRate = t.uploadRate

        // Interface / DNS / Wi-Fi detail only comes in on a full read; on the light (menu-bar-only)
        // path leave the previously-read values untouched rather than blanking them.
        if r.full {
            info.serviceName = r.serviceName
            info.isUp = r.addr.isUp
            info.macAddress = r.addr.mac
            info.localIPv4 = r.addr.ipv4
            info.localIPv6 = r.addr.ipv6
            info.dnsServers = r.dns

            if r.isWiFiPrimary, let w = r.wifi {
                info.isWiFi = true
                info.ssid = w.ssid
                info.rssi = w.rssi
                info.phyMode = w.phyMode
                info.channelNumber = w.channelNumber
                info.channelBand = w.channelBand
                info.channelWidth = w.channelWidth
                info.txRate = w.txRate
            } else {
                info.isWiFi = false
                info.ssid = nil; info.rssi = nil; info.phyMode = nil
                info.channelNumber = nil; info.channelBand = nil; info.channelWidth = nil; info.txRate = nil
            }
        }

        info.topProcesses = cachedTopProcesses
        info.processStatus = cachedProcessStatus

        self.info = info
    }

    /// Sample per-process traffic and re-rank. Popover-only: it costs a subprocess, and nothing
    /// outside the popover shows the table.
    ///
    /// Identity is resolved AFTER ranking and only for the survivors, the same ordering MemoryReader
    /// calls load-bearing there — NSRunningApplication(processIdentifier:) is a lookup per pid, so
    /// hoisting it above the rank would turn five of them into one for every process with a socket.
    /// It runs on the main thread here rather than in `produce`, because it is an AppKit call and
    /// five of them a second is nothing.
    ///
    /// `force` bypasses the 1 s throttle for the quick follow-up sweep, which by design lands ~0.3 s
    /// after the priming one; the in-flight guard still applies.
    private func maybeReadTopProcesses(force: Bool = false) {
        processRead.request(force: force, produce: { ProcessNetwork.read() }) { [weak self] reading in
            guard let self else { return }
            let now = DispatchTime.now().uptimeNanoseconds
            // Asked before update(), which re-primes: this sweep is a primer when there was no usable
            // baseline, and then the table is empty until a second sweep — scheduled below.
            let wasPriming = self.processRates.needsBaseline(atNanoseconds: now)
            let ranked = self.processRates.update(with: reading.samples, atNanoseconds: now)
            if wasPriming && self.panelOpen { self.scheduleQuickSweep() }
            // A read error wins; otherwise an empty table means "nothing is moving" once a measurement
            // has actually completed, and "still measuring" before that. The first sweep only ever
            // primes the baseline, so that second state is real; on open it lasts ~0.4 s (the quick
            // follow-up sweep), otherwise until the next 1 Hz tick.
            if let status = reading.status {
                self.cachedProcessStatus = status
            } else if ranked.isEmpty && self.processRates.hasMeasured {
                self.cachedProcessStatus = "No process is moving data right now."
            } else {
                self.cachedProcessStatus = nil
            }
            self.cachedTopProcesses = ranked.prefix(Self.processCount).map { rate in
                let (name, icon) = ProcessList.identity(pid: rate.pid, fallback: rate.command)
                return NetworkProcess(pid: rate.pid, name: name, bytesPerSec: rate.totalPerSec, icon: icon)
            }
            // Republish right away so the table appears on the tick that measured it, rather than one
            // tick later — the first sweep only primes, so the table is empty until the second, and
            // waiting for the next tick after that would add a third.
            var cur = self.info
            cur.topProcesses = self.cachedTopProcesses
            cur.processStatus = self.cachedProcessStatus
            self.info = cur
        }
    }

    /// Second sweep for a popover that opened with no usable baseline, or with one primed and never
    /// measured. Popover-only like the rest: it is skipped if the popover closed during the delay, so
    /// nothing samples in the background. It is also skipped if a measurement landed during the delay
    /// (a normal sweep that passed the throttle on a reopen), so the schedule is safe to request
    /// whether or not the sweep that prompted it was itself throttled: the predicate is re-evaluated
    /// at fire time and stays true after a priming completion and after a throttled reopen.
    private func scheduleQuickSweep() {
        guard !quickSweepPending else { return }
        quickSweepPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.quickSweepDelay) { [weak self] in
            guard let self else { return }
            self.quickSweepPending = false
            guard self.panelOpen,
                  self.processRates.isPrimedAwaitingMeasurement(atNanoseconds: DispatchTime.now().uptimeNanoseconds)
            else { return }
            self.maybeReadTopProcesses(force: true)
        }
    }

    private func maybePing(force: Bool) {
        guard !isPinging else { return }
        if !force, !elapsed(since: lastPingAt, exceeds: Self.pingInterval) { return }
        isPinging = true
        lastPingAt = DispatchTime.now()
        DispatchQueue.global(qos: .utility).async { [weak self] in
            // IPv4 first (the common case). Only if it gets zero replies — offline, or an IPv6-only
            // link where the v4 host has no route — fall back to an IPv6 ping, so latency/reachability
            // still reflect a working IPv6 connection instead of reading dead (primaryInterface()
            // already falls back to the IPv6 global for exactly these links).
            var result = Pinger.ping(host: Self.pingHost)
            if !result.reachable {
                let v6 = Pinger.ping(host: Self.pingHostV6)
                if v6.reachable { result = v6 }
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.info.latencyMs = result.latencyMs
                self.info.jitterMs = result.jitterMs
                self.info.internetReachable = result.reachable
                self.isPinging = false
            }
        }
    }

    private func maybePublicIP(force: Bool) {
        guard UserDefaults.standard.bool(forKey: "showPublicIP") else {
            // Toggle is off: drop any previously-fetched values so the rows disappear.
            if info.publicIPv4 != nil || info.publicIPv6 != nil || info.countryCode != nil || info.publicIPError {
                info.publicIPv4 = nil; info.publicIPv6 = nil; info.countryCode = nil; info.publicIPError = false
            }
            lastPublicIPAt = nil
            return
        }
        guard !isFetchingPublicIP else { return }
        if !force, !elapsed(since: lastPublicIPAt, exceeds: Self.publicIPInterval) { return }
        isFetchingPublicIP = true
        lastPublicIPAt = DispatchTime.now()
        PublicIP.fetch { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.info.publicIPv4 = result.ipv4
                self.info.publicIPv6 = result.ipv6
                self.info.countryCode = result.countryCode
                self.info.publicIPError = result.failed
                self.isFetchingPublicIP = false
            }
        }
    }

    /// True when `mark` is nil or more than `seconds` in the past — the min-interval gate for the
    /// ping / public-IP cadences.
    private func elapsed(since mark: DispatchTime?, exceeds seconds: TimeInterval) -> Bool {
        guard let mark else { return true }
        return Double(DispatchTime.now().uptimeNanoseconds - mark.uptimeNanoseconds) / 1_000_000_000 >= seconds
    }
}

extension NetworkReader: @preconcurrency CLLocationManagerDelegate {
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        locationStatus = manager.authorizationStatus
        // Re-read Wi-Fi right away so the SSID shows the moment permission is granted.
        if panelOpen { fastRefresh(full: true) }
    }
}
