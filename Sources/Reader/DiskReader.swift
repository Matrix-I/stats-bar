// DiskReader.swift — the ObservableObject behind the Disk menu-bar item. Four sources, by what they cost:
//   • the driver's byte counters, about 6 µs, on the main thread every tick;
//   • the capacity, 3 to 35 ms because macOS works out the purgeable space, in the background;
//   • the SSD's health log, about 1 ms but waiting on the drive, in the background, popover only;
//   • the per-process counters, about 1 ms, in the background, popover only.
//
// Only the startup disk is read. See DiskDevice for how it is found.

import Foundation
import Combine

@MainActor
final class DiskReader: ObservableObject {
    @Published var info = DiskInfo()

    private lazy var poll = PollingTimer { [weak self] in self?.tick() }
    // The popover and the Control Center report separately and in no fixed order (see PanelAudience).
    private var audience = PanelAudience()
    private var itemVisible = true

    private static let idleInterval: TimeInterval = 2    // menu-bar % and the chart's history
    private static let activeInterval: TimeInterval = 1  // live readout while the popover or hub is open

    /// Found once: the startup disk cannot change while the system runs from it.
    private let device = DiskDevice()
    private var activity = DiskActivity()
    private var processRates = ProcessNetworkRates()

    // Each throttle is just under a whole number of ticks: it runs from the end of the last read, so a
    // round figure would miss its tick by a few ms and wait for the next one.
    /// Free space moves slowly and the read is the expensive one.
    private lazy var capacityRead = ThrottledBackgroundValue<DiskCapacity?>(label: "DiskReader.capacity", every: 9.5)
    private lazy var healthRead = ThrottledBackgroundValue<NVMeHealthLog?>(label: "DiskReader.health", every: 4.5)
    private lazy var processRead = ThrottledBackgroundValue<ProcessSweep>(label: "DiskReader.top", every: 0.9)
    /// Also the number of rows whose height the popover keeps free.
    static let topCount = 5

    /// Long enough to measure over (ProcessNetworkRates.minimumInterval), short enough that the table
    /// does not appear to be stuck. The same delay as in the Network popover.
    private static let quickSweepDelay: TimeInterval = 0.3
    private var quickSweepPending = false

    /// The time is taken with the counters: by the time they reach the main thread it may have been busy,
    /// and the wait would count as part of the interval.
    private struct ProcessSweep: Sendable {
        let samples: [ProcessNetworkSample]?   // nil: the sweep failed
        let nanoseconds: UInt64
    }

    init() {
        info.fileSystem = device?.fileSystem
        info.connection = device?.connection
        applyCadence()
        refresh()
    }

    func setPanelOpen(_ open: Bool) {
        audience.popover = open
        applyCadence()
        guard open else { return }
        dropStaleProcesses()
        tick()
        scheduleQuickSweep()
    }

    /// Called by the Control Center, which shows the usage figure and nothing else from this reader.
    func setHubOpen(_ open: Bool) {
        audience.hub = open
        applyCadence()
        if open { tick() }
    }

    /// Driven by AppDelegate off the "showDiskItem" toggle.
    func setItemVisible(_ visible: Bool) {
        guard visible != itemVisible else { return }
        itemVisible = visible
        applyCadence()
        if visible && !audience.isWatched { tick() }
    }

    private func applyCadence() {
        if audience.isWatched { poll.schedule(every: Self.activeInterval) }
        else if itemVisible { poll.schedule(every: Self.idleInterval) }
        else { poll.stop() }
    }

    /// For init and the Control Center's Refresh: the capacity is read now instead of waiting out its
    /// throttle. The health log is not, since neither caller has the Disk popover open.
    func refresh() { read(force: true) }

    private func tick() { read(force: false) }

    private func read(force: Bool) {
        // Nothing displays the disk when popover and hub are closed and the item is hidden.
        guard audience.isWatched || itemVisible else { return }

        let counters = device?.counters()
        activity.update(with: counters, atNanoseconds: DispatchTime.now().uptimeNanoseconds)
        var out = info
        out.counters = counters
        out.activity = activity
        info = out

        capacityRead.request(force: force, produce: { Self.readCapacity() }) { [weak self] capacity in
            // A failed read keeps the last figure, which moves slowly enough to stay true meanwhile.
            if let capacity { self?.info.capacity = capacity }
        }
        guard audience.wantsDetail else { return }
        if let device {
            healthRead.request(force: force, produce: { device.healthLog() }) { [weak self] health in
                self?.info.health = health
            }
        }
        readProcesses()
    }

    /// `force` bypasses the throttle for the quick follow-up sweep, which is due sooner than the throttle
    /// allows. A sweep already in flight still wins.
    private func readProcesses(force: Bool = false) {
        processRead.request(force: force, produce: {
            ProcessSweep(samples: ProcessDisk.read(), nanoseconds: DispatchTime.now().uptimeNanoseconds)
        }) { [weak self] in self?.applyProcesses($0) }
    }

    /// Rows from before a long close are not the "now" the table claims to show, and would be on screen
    /// until the first sweep of this opening lands.
    private func dropStaleProcesses() {
        guard processRates.needsBaseline(atNanoseconds: DispatchTime.now().uptimeNanoseconds) else { return }
        var out = info
        out.topProcesses = []
        out.processesMeasured = false
        info = out
    }

    /// The first sweep only sets a baseline, and waiting for the next tick to measure from it leaves
    /// "Measuring…" up for a second. Asks for nothing unless the tracker is primed and unmeasured, so a
    /// failed sweep, which forgets the baseline, waits for the tick instead of retrying every 0.3 s. Asked
    /// again when the delay is over: the popover may have closed, or a measurement landed, meanwhile.
    private func scheduleQuickSweep() {
        guard !quickSweepPending,
              processRates.isPrimedAwaitingMeasurement(atNanoseconds: DispatchTime.now().uptimeNanoseconds)
        else { return }
        quickSweepPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.quickSweepDelay) { [weak self] in
            guard let self else { return }
            self.quickSweepPending = false
            guard self.audience.wantsDetail,
                  self.processRates.isPrimedAwaitingMeasurement(atNanoseconds: DispatchTime.now().uptimeNanoseconds)
            else { return }
            self.readProcesses(force: true)
        }
    }

    /// A new URL each time: a URL caches the resource values it has been asked for.
    nonisolated private static func readCapacity() -> DiskCapacity? {
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityKey,
                                         .volumeAvailableCapacityForImportantUsageKey]
        guard let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys) else { return nil }
        return DiskCapacity(total: values.volumeTotalCapacity.map(Int64.init),
                            available: values.volumeAvailableCapacity.map(Int64.init),
                            importantUsage: values.volumeAvailableCapacityForImportantUsage)
    }

    /// Names and icons are looked up only for the rows that are shown, as in MemoryReader.
    private func applyProcesses(_ sweep: ProcessSweep) {
        if let samples = sweep.samples {
            processRates.update(with: samples, atNanoseconds: sweep.nanoseconds)
        } else {
            processRates.sweepFailed()   // empties the rows and brings "Measuring…" back
        }
        var out = info
        out.processesMeasured = processRates.hasMeasured
        out.topProcesses = processRates.rates.prefix(Self.topCount).map { rate in
            let (name, icon) = ProcessList.identity(pid: rate.pid, fallback: rate.command)
            return DiskProcess(pid: rate.pid, name: name, icon: icon,
                               readRate: rate.bytesInPerSec, writeRate: rate.bytesOutPerSec)
        }
        info = out
        if audience.wantsDetail { scheduleQuickSweep() }
    }
}
