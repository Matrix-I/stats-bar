// DiskActivity.swift — cumulative disk counters in, the live read/write rate and its history out.
//
// The same shape as ThroughputTracker, with two differences that keep it from being reused. The totals
// here are the driver's own counters, so there is no session baseline. And every measured rate is also a
// point on the chart, so this has to know which ticks measured something: ThroughputTracker answers a
// tick it declined with the previous rate, and charting that would draw the same reading twice.
//
// The clock is a parameter, so a test can state the interval a rate is divided by.

import Foundation

struct DiskActivity: Equatable {
    /// Shortest interval a rate is divided by, matching ThroughputTracker: opening the popover reads at
    /// once, often milliseconds after a tick.
    static let minimumInterval: Double = 0.2
    /// Longest interval still treated as a measurement, matching ProcessNetworkRates. Nothing polls while
    /// the item is hidden, and an average over that gap is not the current rate.
    static let maximumInterval: Double = 10
    static let historyCapacity = 60

    /// Bytes per second over the last measured interval. nil when there is none: before the second sample,
    /// after a gap, or when the counters could not be read. A 0 there would say the disk is idle.
    private(set) var readRate: Double?
    private(set) var writeRate: Double?
    private(set) var readHistory = UsageHistory(capacity: DiskActivity.historyCapacity)
    private(set) var writeHistory = UsageHistory(capacity: DiskActivity.historyCapacity)

    private struct Sample: Equatable {
        var counters: DiskCounters
        var nanoseconds: UInt64
    }
    private var previous: Sample?

    /// Fold one reading in. `now` must come from a monotonic clock. Pass nil when the read failed: the
    /// rate goes with it, because a frozen last value would read as live traffic.
    mutating func update(with counters: DiskCounters?, atNanoseconds now: UInt64) {
        guard let counters else {
            previous = nil
            readRate = nil
            writeRate = nil
            return
        }
        // Backwards counters would trap in the subtraction below, a clock that did would trap in the
        // one after it.
        guard let last = previous, now >= last.nanoseconds,
              counters.bytesRead >= last.counters.bytesRead,
              counters.bytesWritten >= last.counters.bytesWritten else {
            prime(with: counters, at: now)
            return
        }
        let elapsed = Double(now - last.nanoseconds) / 1_000_000_000
        // Too soon: keep the older sample, so the next tick measures across both.
        guard elapsed >= Self.minimumInterval else { return }
        guard elapsed <= Self.maximumInterval else {
            prime(with: counters, at: now)
            return
        }
        let read = Double(counters.bytesRead - last.counters.bytesRead) / elapsed
        let write = Double(counters.bytesWritten - last.counters.bytesWritten) / elapsed
        readRate = read
        writeRate = write
        readHistory.append(read)
        writeHistory.append(write)
        previous = Sample(counters: counters, nanoseconds: now)
    }

    private mutating func prime(with counters: DiskCounters, at now: UInt64) {
        previous = Sample(counters: counters, nanoseconds: now)
        readRate = nil
        writeRate = nil
    }

    // MARK: Chart

    /// The least a chart axis spans, in bytes per second. An idle disk still moves a few KB/s; scaled to
    /// its own peak, that noise would fill the panel like a real load.
    static let minimumAxis: Double = 1_000_000

    /// Top of each half of the chart. Separate, because reads and writes often differ by an order of
    /// magnitude and one shared axis would flatten the smaller to a line.
    var readAxis: Double { Self.axis(readHistory) }
    var writeAxis: Double { Self.axis(writeHistory) }

    private static func axis(_ history: UsageHistory) -> Double {
        max(minimumAxis, history.samples.max() ?? 0)
    }

    /// The chart in one sentence, for VoiceOver. UsageHistory's own summary speaks percentages.
    var spokenSummary: String {
        guard let read = readHistory.samples.max(), let write = writeHistory.samples.max() else {
            return "no readings yet"
        }
        func now(_ rate: Double?) -> String { rate.map(fmtRate) ?? "not measured" }
        return "read \(now(readRate)), highest \(fmtRate(read)); "
            + "write \(now(writeRate)), highest \(fmtRate(write))"
    }
}
