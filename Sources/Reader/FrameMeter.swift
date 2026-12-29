// FrameMeter.swift — how many frames per second reach the displays, from the display controllers' own
// swap counters in the private IOReport framework. Fails soft like GPUPowerMeter: no library, symbol or
// channel means `isAvailable` stays false and the popover reads "n/a". It does too while the counter has
// not moved since launch (FrameCounter).
//
// Each controller is its own IOReport group, and which exist depends on the Mac: an M6 with one external
// display has DCP at 0, DCPEXT0 moving, and DCPEXT1 with nothing attached to it. Asking for a group the
// machine lacks yields no subscription, so all are tried and the ones that answer are kept.
// What the counters mean, and why the result is not the refresh rate, is in GPUActivity.

import Foundation

final class FrameMeter {
    private typealias SimpleGetIntegerValue = @convention(c) (CFDictionary, Int32) -> Int64

    private struct Source {
        let subscription: AnyObject
        let channels: CFMutableDictionary
        var previous: CFDictionary?
    }

    private static let groups = ["DCP", "DCP0", "DCPEXT0", "DCPEXT1", "DCPEXT2", "DCPEXT3"]

    private let io: IOReportLibrary?
    private let simpleValue: SimpleGetIntegerValue?
    private var sources: [Source] = []
    private var previousAt: DispatchTime?

    var isAvailable: Bool { !sources.isEmpty }

    init() {
        io = IOReportLibrary()
        simpleValue = io?.symbol("IOReportSimpleGetIntegerValue", as: SimpleGetIntegerValue.self)
        guard let io, simpleValue != nil else { return }
        for group in Self.groups {
            guard let found = io.copyChannels(group as CFString, "swap" as CFString, 0, 0, 0)?.takeRetainedValue()
            else { continue }
            var subscribed: Unmanaged<CFMutableDictionary>?
            guard let subscription = io.createSubscription(nil, found, &subscribed, 0, nil)?.takeRetainedValue()
            else { continue }
            sources.append(Source(subscription: subscription,
                                  channels: subscribed?.takeRetainedValue() ?? found))
        }
    }

    /// Frames per second since the previous call; nil on the first call after a reset.
    func sample() -> Double? {
        guard let io, let simpleValue, isAvailable else { return nil }
        let now = DispatchTime.now()
        var counts: [Int64] = []
        var compared = false
        for i in sources.indices {
            guard let current = io.createSamples(sources[i].subscription, sources[i].channels, nil)?
                .takeRetainedValue() else {
                // Kept, the old sample would put two intervals of frames into the next figure.
                sources[i].previous = nil
                continue
            }
            if let previous = sources[i].previous,
               let delta = io.createDelta(previous, current, nil)?.takeRetainedValue() {
                io.iterate(delta) { channel in
                    counts.append(simpleValue(channel, 0))
                    return 0
                }
                compared = true
            }
            sources[i].previous = current
        }
        defer { previousAt = now }
        guard compared, let previousAt, now.uptimeNanoseconds > previousAt.uptimeNanoseconds else { return nil }
        return GPUActivity.framesPerSecond(
            swaps: GPUActivity.totalSwaps(counts), seconds: Double(now.uptimeNanoseconds - previousAt.uptimeNanoseconds) / 1e9)
    }

    /// Forget the last sample, so the first figure after the popover opens is not an average over the
    /// time it was closed.
    func resetBaseline() {
        for i in sources.indices { sources[i].previous = nil }
        previousAt = nil
    }
}
