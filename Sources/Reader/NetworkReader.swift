// NetworkReader.swift — the ObservableObject behind the Network tab. It owns one NetworkInfo and
// keeps it fresh from three cadences. It polls only while the rate is shown — the popover or the
// Control Center is open, or the Network menu-bar item is visible — and stops entirely otherwise. The
// Control Center counts for the rate alone: interface detail and top processes are read, and the
// reachability probe and public-IP lookup run, only while the Network popover itself is open (NetworkProbePolicy, in
// Sources/Core, decides the last two):
//   • ~1 Hz  local reads   — interface, addresses, DNS, Wi-Fi radio, byte counters → totals + rates
//   • ~1 s   reachability   — an HTTPS HEAD to captive.apple.com → reachability / latency / jitter
//   • ~5 min public IP      — only if the user leaves "Show public IP" on; sooner on another network
//                             (10 s apart at least), 30 s after a failure or a dropped link, or on the
//                             popover's Refresh button. Like the probe, it leaves the Mac
//
// It also owns the CLLocationManager whose authorization unlocks the Wi-Fi SSID (macOS redacts the
// network name without Location permission), re-reading Wi-Fi the instant permission is granted.
//
// Threading mirrors the other readers: gathers on a background queue, mutates `info` and all the
// bookkeeping only on the main thread. The totals go on from what earlier launches stored, and the
// counters are primed at launch so that they count from then, even if the panel is first opened much
// later. They mean "since the last reset", less whatever moved while StatsBar was not running.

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
    private var isProbing = false
    // "Is anyone looking?" — this reader's popover or the Control Center, which shows the rates, is
    // open (see PanelAudience), or the Network menu-bar item is visible (its glyph shows the live
    // rate). With none of them, nothing shows the rate, so the reader stops polling (see
    // applyCadence). itemVisible defaults true to match AppDelegate's lenient "absent ⇒ shown".
    private var audience = PanelAudience()
    private var itemVisible = true
    private lazy var poll = PollingTimer { [weak self] in self?.tick() }

    // The totals and the live rate. All of the previous-sample bookkeeping lives in ThroughputTracker
    // (Sources/Core), where it is unit-tested; this reader only feeds it samples. init seeds both of
    // these from the defaults.
    private var throughput: ThroughputTracker
    private var totalsThrottle: TotalsWriteThrottle
    private let defaults = UserDefaults.standard
    nonisolated private static let totalDownloadKey = "networkTotalDownload"
    nonisolated private static let totalUploadKey = "networkTotalUpload"
    nonisolated private static let totalsResetKey = "networkTotalsResetDate"
    private var history = RateHistory()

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
    nonisolated private static let processCount = 8
    // Delay before the quick second sweep taken when the popover opens without a usable baseline. It
    // must clear ProcessNetworkRates.minimumInterval (0.2 s), below which update() declines to measure,
    // and a sweep itself takes up to ~90 ms, so 0.3 s keeps the window at or above ~0.3 s while the
    // table still fills in well under half a second. The price is a noisier first figure: a true
    // bytes/elapsed rate over a short window, corrected by the next 1 Hz sweep.
    nonisolated private static let quickSweepDelay: TimeInterval = 0.3
    // True from scheduling the quick follow-up until it fires, so a close/reopen inside the delay
    // cannot queue a second one.
    private var quickSweepPending = false

    // ContinuousClock, which counts the time asleep: a cached address must not look five minutes old
    // after a night with the lid closed, possibly on another network.
    private var lastProbeAt: ContinuousClock.Instant?
    private var lastPublicIPAt: ContinuousClock.Instant?
    private let probePolicy = NetworkProbePolicy()
    private var publicIPLookup = PublicIPLookup()
    // The lookup is decided only on a full read that started after the latest open or Refresh: what
    // was read before may describe the network the Mac was on before it slept.
    private var readEpoch = 0
    private var forcePublicIP = false

    override init() {
        let stored = NetworkTotals(
            download: StoredTotals.bytes(UserDefaults.standard.object(forKey: Self.totalDownloadKey)),
            upload: StoredTotals.bytes(UserDefaults.standard.object(forKey: Self.totalUploadKey)))
        throughput = ThroughputTracker(totalDownload: stored.download, totalUpload: stored.upload)
        totalsThrottle = TotalsWriteThrottle(stored: stored)
        super.init()
        info.downloadTotal = stored.download
        info.uploadTotal = stored.upload
        info.totalsLastReset = StoredTotals.date(defaults.object(forKey: Self.totalsResetKey))
        // Keep the reader's view of the toggle aligned with the views' @AppStorage default (on).
        UserDefaults.standard.register(defaults: ["showPublicIP": true])

        locationManager.delegate = self
        locationStatus = locationManager.authorizationStatus

        primeBaseline()

        // Same rationale as the other readers: the popover's view is built once and nothing in it asks
        // for reads — a timer is how we keep the tab live. It runs at 1 Hz while the rate is shown and
        // is stopped otherwise (see applyCadence).
        applyCadence()
    }

    /// Called by the Network popover's visibility reporter.
    func setPanelOpen(_ open: Bool) {
        audience.popover = open
        if open { info.probe.dropIfStale(at: .now) }
        // A forced lookup belongs to the popover that asked for it. Only a full read clears it, and
        // once this popover is closed none may come before the next open.
        if !open { forcePublicIP = false }
        visibilityChanged(opened: open)
    }

    /// Called by the Control Center, which shows the two rates and nothing else from this reader.
    func setHubOpen(_ open: Bool) {
        audience.hub = open
        visibilityChanged(opened: open)
    }

    /// Opening kicks an immediate read so nothing is blank on first paint — a full one for the popover
    /// (and, while TOP PROCESSES is primed but unmeasured or has no usable baseline, a second quick
    /// sweep so it fills in within ~0.4 s rather than on the next tick); closing parks the timer (unless
    /// the popover, the Control Center or the menu-bar item keeps it live). Nothing is forced: what was
    /// sent recently is not sent again just because something opened. The public-IP lookup is decided
    /// when that read lands.
    private func visibilityChanged(opened: Bool) {
        applyCadence()
        guard opened else { return }
        reread()
        maybeProbe(force: false)
    }

    /// Driven by AppDelegate off the "showNetworkItem" toggle. When the item is hidden and the popover
    /// and the Control Center are closed, nobody sees the rate — stop polling; when it's shown again,
    /// the resumed 1 Hz tick repaints the rate within a second.
    func setItemVisible(_ visible: Bool) {
        guard visible != itemVisible else { return }
        itemVisible = visible
        applyCadence()
    }

    /// Poll at 1 Hz whenever the rate is shown (the popover or the Control Center open, or the menu-bar
    /// item visible); stop entirely when none of them holds.
    private func applyCadence() {
        if audience.isWatched || itemVisible { poll.schedule(every: 1) } else { poll.stop() }
    }

    /// The Refresh button, of the Network popover or of the Control Center. The probe and the public-IP
    /// lookup are forced past their age limits, which only takes effect with the Network popover open.
    func refresh() {
        // The lookup is decided when the read lands, by which time the popover may have opened: the
        // Control Center's Refresh must not be carried over to it.
        if audience.popover { forcePublicIP = true }
        reread()
        maybeProbe(force: true)
    }

    /// The popover's button beside the totals: count them from here.
    func resetTotals() {
        countNow()   // or the bytes since the last tick would be counted after the reset
        throughput.resetTotals()
        info.downloadTotal = 0
        info.uploadTotal = 0
        let now = Date()
        info.totalsLastReset = now
        defaults.set(now, forKey: Self.totalsResetKey)
        storeTotals(force: true)
    }

    /// Called as the app quits: what was counted since the last write, and since the last read.
    func flushTotals() {
        countNow()
        storeTotals(force: true)
    }

    /// One counter read on the spot, for the two moments the next tick is too late for: with everything
    /// hidden it may be hours since the last one.
    private func countNow() {
        let sample = NetworkInterface.primaryInterface().flatMap { bsd in
            NetworkInterface.counters(for: bsd).map {
                ThroughputTracker.Sample(interface: bsd, rxBytes: $0.rxBytes, txBytes: $0.txBytes)
            }
        }
        throughput.update(with: sample, atNanoseconds: DispatchTime.now().uptimeNanoseconds)
    }

    private func storeTotals(force: Bool = false) {
        let totals = NetworkTotals(download: throughput.reading.downloadTotal,
                                   upload: throughput.reading.uploadTotal)
        guard totalsThrottle.shouldWrite(totals, at: .now, force: force) else { return }
        defaults.set(NSNumber(value: totals.download), forKey: Self.totalDownloadKey)
        defaults.set(NSNumber(value: totals.upload), forKey: Self.totalUploadKey)
    }

    /// Everything read on this machine that somebody can currently see.
    private func reread() {
        readEpoch += 1
        fastRefresh(full: audience.wantsDetail)
        if audience.wantsDetail {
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
            // The Refresh buttons land here too; the condition is the same and the sweep is the one
            // it would want, so it is not special-cased. scheduleQuickSweep is idempotent while one
            // is pending.
            if processRates.isPrimedAwaitingMeasurement(atNanoseconds: DispatchTime.now().uptimeNanoseconds) {
                scheduleQuickSweep()
            }
        }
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
        // The local counter read drives the displayed rate — light (counters only) unless the popover is
        // open, which gets the full interface/Wi-Fi/DNS read. The probe and the outbound public-IP
        // lookup are further limited to the Network popover by NetworkProbePolicy.
        fastRefresh(full: audience.wantsDetail)
        guard audience.wantsDetail else { return }
        maybeReadTopProcesses()
        maybeProbe(force: false)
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
        /// When the counters were read, which can be well before the result is applied.
        var countedAt: UInt64 = 0
        // Populated only on a full read (Network popover open):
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
        let epoch = readEpoch
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let r = self.gatherLocal(full: full)
            DispatchQueue.main.async {
                self.applyLocal(r)
                if r.full && epoch == self.readEpoch {
                    self.maybePublicIP(force: self.forcePublicIP)
                    self.forcePublicIP = false
                }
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
        r.countedAt = DispatchTime.now().uptimeNanoseconds
        // The rest is only shown in the Network popover, so skip it on the light (popover closed) path.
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
        info.probe.observe(interface: r.bsd)

        // Totals and rate: the tracker owns the previous-sample bookkeeping and every decision about it
        // (interface switch, counter reset, too-short or too-long interval, disconnection). nil means no
        // primary interface, which collapses the live rate while keeping the totals.
        var sample: ThroughputTracker.Sample?
        if let bsd = r.bsd, let c = r.counters {
            sample = .init(interface: bsd, rxBytes: c.rxBytes, txBytes: c.txBytes)
        }
        let now = DispatchTime.now().uptimeNanoseconds
        let t = throughput.update(with: sample, atNanoseconds: r.countedAt)
        storeTotals()
        info.downloadTotal = t.downloadTotal
        info.uploadTotal = t.uploadTotal
        info.downloadRate = t.downloadRate
        info.uploadRate = t.uploadRate
        history.append(upload: t.uploadRate, download: t.downloadRate, atNanoseconds: now)
        info.history = history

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
                info.linkSpeed = w.txRate
                info.wifiCountryCode = w.countryCode
            } else {
                info.isWiFi = false
                info.ssid = nil; info.rssi = nil; info.phyMode = nil
                info.channelNumber = nil; info.channelBand = nil; info.channelWidth = nil
                info.wifiCountryCode = nil
                info.linkSpeed = r.counters.map { Double($0.bitsPerSecond) / 1_000_000 }
            }
        }

        info.topProcesses = cachedTopProcesses
        info.processStatus = cachedProcessStatus

        // A light read carries no address or resolvers, only the interface.
        if r.full {
            publicIPLookup.observe(NetworkIdentity(interface: r.bsd, localIPv4: r.addr.ipv4, dns: r.dns))
        } else {
            publicIPLookup.observeLink(interface: r.bsd)
        }
        showPublicIP(in: &info)

        self.info = info
    }

    /// Sample per-process traffic and re-rank. Popover-only: it costs a subprocess, and nothing
    /// outside the popover shows the table.
    ///
    /// Identity is resolved AFTER ranking and only for the survivors, the same ordering MemoryReader
    /// calls load-bearing there — NSRunningApplication(processIdentifier:) is a lookup per pid, so
    /// hoisting it above the rank would turn eight of them into one for every process with a socket.
    /// It runs on the main thread here rather than in `produce`, because it is an AppKit call and
    /// eight of them a second is nothing.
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
            let ranked = self.processRates.update(with: reading.samples, atNanoseconds: now,
                                                  includingIdle: true, rankingByLargerRate: true)
            if wasPriming && self.audience.wantsDetail { self.scheduleQuickSweep() }
            // A read error wins; otherwise an empty table means "nobody is on the network" once a measurement
            // has actually completed, and "still measuring" before that. The first sweep only ever
            // primes the baseline, so that second state is real; on open it lasts ~0.4 s (the quick
            // follow-up sweep), otherwise until the next 1 Hz tick.
            if let status = reading.status {
                self.cachedProcessStatus = status
            } else if ranked.isEmpty && self.processRates.hasMeasured {
                self.cachedProcessStatus = "No process is using the network."
            } else {
                self.cachedProcessStatus = nil
            }
            self.cachedTopProcesses = ranked.prefix(Self.processCount).map { rate in
                let (name, icon) = ProcessList.identity(pid: rate.pid, fallback: rate.command)
                return NetworkProcess(pid: rate.pid, name: name, downloadPerSec: rate.bytesInPerSec,
                                      uploadPerSec: rate.bytesOutPerSec, icon: icon)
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
            guard self.audience.wantsDetail,
                  self.processRates.isPrimedAwaitingMeasurement(atNanoseconds: DispatchTime.now().uptimeNanoseconds)
            else { return }
            self.maybeReadTopProcesses(force: true)
        }
    }

    private func maybeProbe(force: Bool) {
        guard !isProbing,
              probePolicy.probeDue(popoverOpen: audience.popover, sinceLast: seconds(since: lastProbeAt), force: force)
        else { return }
        isProbing = true
        lastProbeAt = .now
        let generation = info.probe.generation
        ReachabilityProbe.run { [weak self] outcome in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.info.probe.record(outcome, generation: generation, at: .now)
                self.info.connectivity.append(outcome != .failed)
                self.isProbing = false
            }
        }
    }

    private func maybePublicIP(force: Bool) {
        let action = probePolicy.publicIP(popoverOpen: audience.popover,
                                          enabled: UserDefaults.standard.bool(forKey: "showPublicIP"),
                                          lookup: publicIPLookup,
                                          sinceLast: seconds(since: lastPublicIPAt), force: force)
        switch action {
        case .keep:
            return
        case .clear:
            publicIPLookup.forget()
        case .fetch:
            publicIPLookup.markSent()
            lastPublicIPAt = .now
            PublicIP.fetch { [weak self] result in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let reply = PublicAddresses(ipv4: result.ipv4, ipv6: result.ipv6,
                                                countryCode: result.countryCode)
                    if self.publicIPLookup.receive(reply) { self.publishPublicIP() }
                }
            }
        }
        publishPublicIP()
    }

    /// Publishes only a change: with the lookup switched off this runs on every full read.
    private func publishPublicIP() {
        var next = info
        showPublicIP(in: &next)
        guard (next.publicIPv4, next.publicIPv6, next.countryCode, next.publicIPError)
                != (info.publicIPv4, info.publicIPv6, info.countryCode, info.publicIPError) else { return }
        info = next
    }

    /// The answer only while it still describes this network; without one, the view reads
    /// `publicIPError` to choose between "unavailable" and "looking up…".
    private func showPublicIP(in info: inout NetworkInfo) {
        var shown: PublicAddresses?
        if case .answered(let addresses) = publicIPLookup.status { shown = addresses }
        info.publicIPv4 = shown?.ipv4
        info.publicIPv6 = shown?.ipv6
        info.countryCode = shown?.countryCode
        info.publicIPError = publicIPLookup.status == .unavailable
    }

    private func seconds(since mark: ContinuousClock.Instant?) -> TimeInterval? {
        guard let mark else { return nil }
        let (seconds, attoseconds) = mark.duration(to: .now).components
        return Double(seconds) + Double(attoseconds) / 1e18
    }
}

extension NetworkReader: @preconcurrency CLLocationManagerDelegate {
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        locationStatus = manager.authorizationStatus
        // Re-read Wi-Fi right away so the SSID shows the moment permission is granted.
        if audience.wantsDetail { fastRefresh(full: true) }
    }
}
