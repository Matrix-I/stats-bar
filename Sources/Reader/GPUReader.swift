// GPUReader.swift — the ObservableObject behind the GPU menu-bar item. Its sources, all cheap:
//   • The IOAccelerator registry entries — one IORegistryEntryCreateCFProperties per GPU, giving the
//     driver's live "PerformanceStatistics" dictionary plus the fixed model name and core count.
//     This is an instantaneous snapshot the driver maintains, NOT a delta the app has to compute, so
//     unlike the CPU's tick counters there is no baseline to keep and no first-tick blind spot.
//   • IOReport's cumulative energy counters, for the power figure and the Neural Engine estimate (see
//     GPUPowerMeter), and its frame counters, for FPS (see FrameMeter).
//   • The accelerator's user clients, for the time each process has used (see GPUClients).
//
// Matching on "IOAccelerator" rather than on the concrete driver class is what makes this portable:
// the entry on this machine is an AGXAcceleratorG13X and on the next Apple GPU it will be something
// else, but every one of them — Apple, Intel and AMD alike — is an IOAccelerator subclass, which is
// why `ioreg -rc IOAccelerator` finds the AGX node here.
//
// Like the other readers, the expensive half is gated on someone looking: the registry snapshot runs
// whenever the menu-bar glyph is visible (it is the glyph's only input), the energy counters are
// sampled only while the popover or the Control Center is open, and the frame counters and processes
// only while the popover is.

import Foundation
import Combine
import IOKit

@MainActor
final class GPUReader: ObservableObject {
    @Published var info = GPUInfo()

    private lazy var poll = PollingTimer { [weak self] in self?.refresh() }
    // The popover and the Control Center report separately and in no fixed order (see PanelAudience).
    private var audience = PanelAudience()
    private var itemVisible = true
    private let power = GPUPowerMeter()
    private let smc = SMC.shared
    /// Enumerating every SMC key is slow, so the GPU temperature keys are found once, on first use.
    private lazy var gpuTempKeys = SMCKeyName.gpuThermalKeys(from: smc.allKeyNames())

    /// Held across ticks rather than rebuilt from `info`, so a tick that fails to read the registry
    /// leaves the chart showing what it had instead of dropping a notch to zero.
    private var history = UsageHistory(capacity: UsageHistory.standardCapacity)
    private var memoryHistory = UsageHistory(capacity: UsageHistory.standardCapacity)

    private let frames = FrameMeter()
    private var neuralEngine = NeuralEngineLoad()
    private var frameCounter = FrameCounter()
    private let chipName = Sysctl.string("machdep.cpu.brand_string")

    private var processShares = ProcessGPUShares()
    private var cachedTop: [GPUProcess]?
    // Half the poll interval: the throttle counts from when the last sweep finished, so one of a full
    // second would skip every other tick.
    private lazy var clientRead = ThrottledBackgroundValue<GPUClients.Reading>(label: "GPUReader.clients", every: 0.5)
    private static let topCount = 8

    private static let idleInterval: TimeInterval = 2    // menu-bar % only
    private static let activeInterval: TimeInterval = 1  // live readout while the popover or hub is open
    /// Low Power Mode: back off the menu-bar-only poll, matching CPUReader — the user has asked macOS
    /// to trade responsiveness for battery and a background sampler should take the hint.
    private static let lowPowerIdleInterval: TimeInterval = 5

    private var powerObserver: NSObjectProtocol?

    init() {
        applyCadence()
        refresh()
        powerObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name.NSProcessInfoPowerStateDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyCadence(); self?.refresh() }
        }
    }

    func setPanelOpen(_ open: Bool) {
        audience.popover = open
        if open {
            frames.resetBaseline()
            info.framesPerSecond = nil   // the figure on screen is from the last time it was open
            dropStaleProcesses()
        }
        audienceChanged(opened: open)
    }

    func setHubOpen(_ open: Bool) {
        audience.hub = open
        audienceChanged(opened: open)
    }

    private func audienceChanged(opened: Bool) {
        applyCadence()
        guard opened else { return }
        // The energy counter only accumulates into a delta while it is being sampled, so the
        // baseline is stale when nobody was watching. It is reset with a panel already open too: the
        // refresh below would otherwise diff over the few milliseconds since the last tick, and the
        // counter is too coarse for that — 5 to 20 ms read anywhere from 0.000 to 0.770 W on an idle
        // GPU drawing about 0.12 W. A reset makes this sample nil, so the last good value stays up.
        power.resetBaseline()
        refresh()
    }

    func setItemVisible(_ visible: Bool) {
        guard visible != itemVisible else { return }
        itemVisible = visible
        applyCadence()
        if visible && !audience.isWatched { refresh() }
    }

    private func applyCadence() {
        if audience.isWatched { poll.schedule(every: Self.activeInterval) }
        else if itemVisible {
            poll.schedule(every: ProcessInfo.processInfo.isLowPowerModeEnabled
                          ? Self.lowPowerIdleInterval : Self.idleInterval)
        }
        else { poll.stop() }
    }

    func refresh() {
        // Nothing displays the GPU when popover and hub are closed and the item is hidden — skip the read.
        guard audience.isWatched || itemVisible else { return }

        var out = GPUInfo()
        out.devices = Self.readDevices()

        // Only a real reading advances the chart. A tick that found no accelerator appends nothing,
        // so an unreadable moment leaves a flat gap in the series rather than a dive to zero that
        // would read as an idle GPU.
        let now = DispatchTime.now().uptimeNanoseconds
        if let util = out.devices.first?.stats.deviceUtilization { history.append(util, atNanoseconds: now) }
        if let used = out.devices.first?.stats.inUseMemory { memoryHistory.append(Double(used), atNanoseconds: now) }
        out.history = history
        out.memoryHistory = memoryHistory

        // Only while a panel is open, like the watts below: the glyph doesn't show it, so don't pay the
        // SMC reads.
        // Only the first device gets it — the Tg.. family is the Apple Silicon GPU, and labelling a
        // second (Intel dual-GPU) accelerator with it would be a guess.
        if audience.isWatched, !out.devices.isEmpty {
            out.devices[0].temperatureC = SMCKeyName.hottestPlausible(gpuTempKeys.compactMap { smc.readFloat($0) })
        }

        // Watts are for an open panel only: the glyph doesn't show them, and the subscription is the one
        // part of this reader that costs more than a single registry read.
        if audience.isWatched, power.isAvailable {
            let reading = power.sample()
            out.powerWatts = reading?.gpuWatts ?? info.powerWatts
            out.neuralEnginePercent = neuralEngine.percent(watts: reading?.neuralEngineWatts, chipName: chipName)
                ?? info.neuralEnginePercent
        }

        if audience.wantsDetail {
            let fps = frames.sample()
            frameCounter.record(framesPerSecond: fps)
            out.framesPerSecond = fps ?? info.framesPerSecond
            maybeReadProcesses()
        }
        out.hasFrameCounter = frameCounter.hasMoved
        out.topProcesses = cachedTop

        info = out
    }

    /// Rows from before a long close are not the "now" the table claims to show, and would be on screen
    /// until the first sweep of this opening lands.
    private func dropStaleProcesses() {
        guard processShares.needsBaseline(atNanoseconds: DispatchTime.now().uptimeNanoseconds) else { return }
        cachedTop = nil
        info.topProcesses = nil
    }

    /// Off the main thread: it walks every open GPU connection, a few dozen registry lookups. Names and
    /// icons are resolved after ranking, for the rows that are shown, as in MemoryReader.
    private func maybeReadProcesses() {
        clientRead.request(produce: { GPUClients.read() }) { [weak self] reading in
            guard let self else { return }
            self.processShares.update(with: reading.samples, atNanoseconds: reading.atNanoseconds)
            self.cachedTop = self.processShares.hasMeasured
                ? self.processShares.shares.prefix(Self.topCount).map { share in
                    let (name, icon) = ProcessList.identity(pid: share.pid, fallback: share.command)
                    return GPUProcess(pid: share.pid, name: name, percent: share.percent, icon: icon)
                }
                : nil
            self.info.topProcesses = self.cachedTop
        }
    }

    // MARK: - Registry

    /// Every accelerator the registry lists, in enumeration order.
    private static func readDevices() -> [GPUDevice] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault,
                                           IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS
        else { return [] }
        defer { IOObjectRelease(iterator) }

        var out: [GPUDevice] = []
        while case let service = IOIteratorNext(iterator), service != IO_OBJECT_NULL {
            defer { IOObjectRelease(service) }
            var entryID: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(service, &entryID) == KERN_SUCCESS else { continue }
            var ref: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(service, &ref, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let props = ref?.takeRetainedValue() as? [String: Any] else { continue }

            let stats = props["PerformanceStatistics"] as? [String: Any] ?? [:]
            out.append(GPUDevice(id: entryID,
                                 name: name(props, service: service),
                                 coreCount: (props["gpu-core-count"] as? NSNumber)?.intValue,
                                 stats: GPUStatistics.parse(stats)))
        }
        return out
    }

    /// The driver's marketing `model`, falling back to the registry entry's own name ("AGXAcceleratorG13X").
    /// The fallback is ugly but it is the truth; inventing "Graphics" would make two different GPUs on
    /// a dual-GPU machine indistinguishable in the list.
    private static func name(_ props: [String: Any], service: io_object_t) -> String {
        if let model = props["model"] as? String, !model.isEmpty { return model }
        // Some drivers publish `model` as raw bytes (a device-tree string, NUL-terminated) rather
        // than as a CFString.
        if let data = props["model"] as? Data,
           let s = String(data: data, encoding: .utf8)?.trimmingCharacters(in: CharacterSet(charactersIn: "\0")),
           !s.isEmpty { return s }
        var raw = [CChar](repeating: 0, count: 128)
        guard IORegistryEntryGetName(service, &raw) == KERN_SUCCESS else { return "GPU" }
        let n = String(cString: raw)
        return n.isEmpty ? "GPU" : n
    }
}
