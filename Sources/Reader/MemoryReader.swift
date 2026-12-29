// MemoryReader.swift — the ObservableObject behind the Memory menu-bar item. It publishes a live
// MemoryInfo built from the Mach VM statistics (App / Wired / Compressed / Free + swap — see
// MemoryStats) plus the macOS memory-pressure level and percentage (kern.memorystatus_*). All are
// a few cheap syscalls, so the read runs on the main thread at ~1 Hz.
//
// Like the other readers, it polls a touch faster while the popover or the Control Center is open (so
// the figures move smoothly) and drops back to a lazy cadence when closed — the menu-bar percentage
// stays live either way. The top-process list is read for the popover alone.

import Foundation
import Combine

@MainActor
final class MemoryReader: ObservableObject {
    @Published var info = MemoryInfo()

    private lazy var poll = PollingTimer { [weak self] in self?.refresh() }
    // "Is anyone looking?" — the detail popover or the Control Center is open (see PanelAudience), or
    // the RAM menu-bar item is visible. With none of them, nothing shows the data, so the reader stops
    // polling (see applyCadence). itemVisible defaults true to match AppDelegate's lenient "absent
    // key ⇒ shown" default.
    private var audience = PanelAudience()
    private var itemVisible = true

    private static let idleInterval: TimeInterval = 2   // menu-bar % only
    private static let activeInterval: TimeInterval = 1 // live readout while the popover or hub is open

    // Top-processes list: read via `ps` on a background queue (it blocks briefly), at most every two
    // seconds, only while the popover is open. Cached so the 1 Hz path can republish it without
    // re-running ps. cachedTop is touched on the main thread only. Mirrors CPUReader.
    private var cachedTop: [MemoryProcess] = []
    private lazy var topRead = ThrottledBackgroundValue<[MemoryProcess]>(label: "MemoryReader.top", every: 2)
    nonisolated private static let topCount = 8

    private var history = UsageHistory(capacity: UsageHistory.standardCapacity)

    init() {
        refresh()
        applyCadence()   // start the idle poll (item visible by default)
    }

    /// Poll fast while the popover is visible; drop to the lazy menu-bar-only cadence when it closes, or
    /// stop entirely if the menu-bar item is also hidden (see applyCadence).
    func setPanelOpen(_ open: Bool) {
        audience.popover = open
        applyCadence()
        if open { refresh() }
    }

    /// Called by the Control Center, which shows the usage figure and nothing else from this reader.
    func setHubOpen(_ open: Bool) {
        audience.hub = open
        applyCadence()
        if open { refresh() }
    }

    /// Driven by AppDelegate off the "showMemoryItem" toggle. When the item is hidden and the popover
    /// and the Control Center are closed, nothing shows RAM — stop reading; when it's shown again,
    /// repaint now.
    func setItemVisible(_ visible: Bool) {
        guard visible != itemVisible else { return }
        itemVisible = visible
        applyCadence()
        if visible && !audience.isWatched { refresh() }
    }

    /// Poll cadence from the visibility signals: fast in the popover or hub, lazy for the menu-bar glyph
    /// alone, stopped when neither shows the data.
    private func applyCadence() {
        if audience.isWatched { poll.schedule(every: Self.activeInterval) }
        else if itemVisible { poll.schedule(every: Self.idleInterval) }
        else { poll.stop() }
    }

    func refresh() {
        // Nothing displays RAM when popover and hub are closed and the item is hidden — skip the read.
        guard audience.isWatched || itemVisible else { return }
        guard var out = MemoryStats.read() else { return }
        out.pressure = Self.pressureLevel()
        out.pressurePercent = memoryPressurePercent(freeLevel: Sysctl.int("kern.memorystatus_level"))
        history.append(out.usagePercent, atNanoseconds: DispatchTime.now().uptimeNanoseconds)
        out.history = history

        // Top memory consumers — popover-only (a ps spawn); publish the last list we have.
        if audience.wantsDetail { maybeReadTopProcesses() }
        out.topProcesses = cachedTop

        info = out
    }

    /// Refresh the top-processes list at most every two seconds, off the main thread (ps blocks
    /// briefly). Mirrors CPUReader's cached, gated read.
    private func maybeReadTopProcesses() {
        topRead.request(produce: { Self.readTopProcesses(Self.topCount) }) { [weak self] procs in
            guard let self else { return }
            self.cachedTop = procs
            // Republish right away so the list appears promptly on first open, not one tick later.
            var cur = self.info
            cur.topProcesses = procs
            self.info = cur
        }
    }

    /// The `count` heaviest processes, measured the way Activity Monitor's "Memory" column is — by
    /// phys_footprint, not by resident set size. Ranking happens in Sources/Core; see
    /// ProcessMemoryRanking for why that is a ranking problem rather than a unit conversion.
    ///
    /// `ps` is still what enumerates, because it is one spawn for every process and gives us the
    /// accounting name in the same breath. Its `-m` sort is gone: we re-rank on a different quantity,
    /// so asking `ps` to sort would only be work thrown away.
    nonisolated private static func readTopProcesses(_ count: Int) -> [MemoryProcess] {
        guard let data = DeviceTool.run("/bin/ps", ["-A", "-c", "-o", "pid=,rss=,comm="]),
              let out = String(data: data, encoding: .utf8) else { return [] }
        var samples: [ProcessMemorySample] = []
        for line in out.split(separator: "\n") {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count >= 3, let pid = Int(parts[0]), let rssKB = UInt64(parts[1]), pid != 0 else { continue }
            samples.append(ProcessMemorySample(pid: pid,
                                               command: parts[2...].joined(separator: " "),
                                               residentBytes: rssKB * 1024,
                                               footprintBytes: footprintBytes(pid)))
        }
        // Identity is resolved only for the survivors, and that order is load-bearing:
        // NSRunningApplication(processIdentifier:) is a lookup per pid, so hoisting it above the rank
        // would turn eight of them into one for every process on the machine — about 840 here.
        return ProcessMemoryRanking.top(count, from: samples).map { sample in
            let (name, icon) = ProcessList.identity(pid: sample.pid, fallback: sample.command)
            return MemoryProcess(pid: sample.pid, name: name, bytes: sample.effectiveBytes, icon: icon)
        }
    }

    /// A process's phys_footprint, or nil when we may not ask.
    ///
    /// EPERM for another user's processes is the normal case, not a failure — 330 of 840 pids on the
    /// machine this was written on, all root daemons — so the caller falls back to resident size for
    /// those rather than dropping them from the table. Cheap enough to ask about every pid rather than
    /// guessing which ones matter: 2.1 µs a call, 1.77 ms for the whole process list, against the ~30 ms
    /// the `ps` spawn itself costs. Guessing would defeat the point anyway, since the processes worth
    /// finding are exactly the ones whose resident size understates them.
    nonisolated private static func footprintBytes(_ pid: Int) -> UInt64? {
        var info = rusage_info_v4()
        let rc = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rebound in
                proc_pid_rusage(pid_t(pid), RUSAGE_INFO_V4, rebound)
            }
        }
        guard rc == 0 else { return nil }
        return info.ri_phys_footprint
    }

    /// The macOS memory-pressure level. The sysctl returns the dispatch-source constants
    /// (1 = normal, 2 = warning, 4 = critical); a read failure or any unexpected value is treated as
    /// normal so the popover never falsely alarms.
    private static func pressureLevel() -> MemoryPressure {
        switch Sysctl.int("kern.memorystatus_vm_pressure_level") {
        case 4:  return .critical
        case 2:  return .warning
        default: return .normal
        }
    }
}
