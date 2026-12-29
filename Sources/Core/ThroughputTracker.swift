// ThroughputTracker.swift — upload and download totals and the live per-second rate, accumulated across
// byte-counter samples.
//
// Unlike MemoryBuckets and CPULoad, this one carries STATE between ticks: the newest counters seen (what
// the totals add from) and the previous measured sample (what the rate is measured against). That state is
// the whole reason it is worth extracting — every condition that decides what happens to a sample exists
// because of something that actually goes wrong on a real machine: an interface bounce restarting the
// counters at zero, a Wi-Fi→Ethernet switch, two samples arriving too close together to divide by, a
// disconnection, a long stretch with nothing reading, and the very first sample having nothing to measure
// against.
//
// The totals are a running sum, as in Stats, seeded with what earlier launches stored. Only a reset sets
// them to zero: an interface change or a restarted counter moves where the next step counts from and adds
// nothing itself.
//
// The clock is a parameter rather than a call to DispatchTime.now() inside, which is what makes the rate
// testable at all: a rate is a quantity per unit time, and there is no asserting on one whose denominator
// the function reads for itself.

import Foundation

struct ThroughputTracker {
    /// One reading of an interface's cumulative byte counters.
    struct Sample: Equatable {
        /// BSD name (en0, en7…). One interface's counters are never diffed against another's.
        var interface: String
        var rxBytes: UInt64
        var txBytes: UInt64
    }

    struct Reading: Equatable {
        var downloadTotal: UInt64 = 0   // bytes since the last reset
        var uploadTotal: UInt64 = 0
        var downloadRate: Double = 0    // bytes per second over the last measured interval
        var uploadRate: Double = 0
    }

    /// Shortest interval a rate is divided by. Below this the quotient is dominated by when the sample
    /// happened to land rather than by the traffic, so the previous rate is held instead — a 20 ms gap
    /// with one 1500-byte frame in it would otherwise read as 75 KB/s.
    static let minimumInterval: Double = 0.2

    /// Longest interval a rate is measured over, as ProcessNetworkRates has it. Past it nothing was
    /// reading: the gap counts in the totals, and its average is not the current rate.
    static let maximumInterval: Double = 10

    private var interface: String?
    /// The newest counters seen, which a too-soon tick moves and lastRx/lastTx deliberately do not.
    /// Kept through a disconnection: an interface that went down is the one likely to have restarted.
    private var latestRx: UInt64 = 0
    private var latestTx: UInt64 = 0
    private var latestNanos: UInt64 = 0
    private var lastRx: UInt64 = 0
    private var lastTx: UInt64 = 0
    private var lastSampleNanos: UInt64?

    /// The last values produced. Held rather than recomputed so a tick that declines to measure (too
    /// soon, or disconnected) leaves the panel showing the last real figures instead of blanking.
    private(set) var reading = Reading()

    init(totalDownload: UInt64 = 0, totalUpload: UInt64 = 0) {
        reading.downloadTotal = totalDownload
        reading.uploadTotal = totalUpload
    }

    /// Count from this sample on: nothing before it goes into the totals or the next rate.
    mutating func prime(with sample: Sample, atNanoseconds now: UInt64) {
        interface = sample.interface
        latestRx = sample.rxBytes
        latestTx = sample.txBytes
        latestNanos = now
        lastRx = sample.rxBytes
        lastTx = sample.txBytes
        lastSampleNanos = now
    }

    /// Fold one sample in and return the current figures. Pass nil when there is no primary interface.
    ///
    /// `now` is when the counters were read, on a monotonic clock (DispatchTime.uptimeNanoseconds). A
    /// sample read before the newest one is ignored: a background read can be applied after one taken on
    /// the spot for a reset or a quit, and taking it would count the bytes between them twice.
    @discardableResult
    mutating func update(with sample: Sample?, atNanoseconds now: UInt64) -> Reading {
        guard now >= latestNanos else { return reading }
        guard let sample else {
            // Fully disconnected. Collapse the live rate so the menu-bar glyph stops drawing a frozen
            // last value while the popover says "No active connection", and forget the sample time so the
            // next connection re-primes from its first sample rather than dividing the whole offline gap.
            // The totals survive.
            reading.downloadRate = 0
            reading.uploadRate = 0
            lastSampleNanos = nil
            latestNanos = now
            return reading
        }

        // Rebaseline when the interface changed, or when a counter ran backwards — an interface bounce
        // restarts them at zero, and the unsigned step below would trap. Backwards means below the newest
        // sample: nothing polls while the rate is hidden, and by the next read a restarted counter may
        // have passed an older one again. The rebaselining tick has nothing to measure from, so its rates
        // are zero rather than the last ones held over from the counters before it.
        if interface != sample.interface || sample.rxBytes < latestRx || sample.txBytes < latestTx {
            prime(with: sample, atNanoseconds: now)
            reading.downloadRate = 0
            reading.uploadRate = 0
            return reading
        }

        reading.downloadTotal = Self.adding(sample.rxBytes - latestRx, to: reading.downloadTotal)
        reading.uploadTotal = Self.adding(sample.txBytes - latestTx, to: reading.uploadTotal)
        latestRx = sample.rxBytes
        latestTx = sample.txBytes
        latestNanos = now

        guard let last = lastSampleNanos else {
            // First sample after a disconnection: nothing to measure against yet.
            lastSampleNanos = now
            lastRx = sample.rxBytes
            lastTx = sample.txBytes
            return reading
        }

        // `now > last` because the clock is monotonic; checked rather than assumed so that a caller
        // passing something else gets no reading instead of a trapping subtraction.
        guard now > last else { return reading }
        let dt = Double(now - last) / 1_000_000_000
        guard dt > Self.minimumInterval else { return reading }

        // Neither difference can be negative, which unsigned `-` would trap on: a counter below any
        // earlier sample rebaselined above.
        let measured = dt <= Self.maximumInterval
        reading.downloadRate = measured ? Double(sample.rxBytes - lastRx) / dt : 0
        reading.uploadRate = measured ? Double(sample.txBytes - lastTx) / dt : 0
        lastRx = sample.rxBytes
        lastTx = sample.txBytes
        lastSampleNanos = now
        return reading
    }

    /// A stored total can be anything up to the top of the range, where plain `+` would trap.
    private static func adding(_ step: UInt64, to total: UInt64) -> UInt64 {
        let (sum, overflow) = total.addingReportingOverflow(step)
        return overflow ? .max : sum
    }

    /// The Network popover's reset button: count the totals from here. The live rate keeps its own
    /// reference, so the rate on screen does not blink to zero.
    mutating func resetTotals() {
        reading.downloadTotal = 0
        reading.uploadTotal = 0
    }
}
