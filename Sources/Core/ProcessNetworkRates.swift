// ProcessNetworkRates.swift — cumulative per-process byte counters in, a ranked live rate out.
//
// The counters nettop reports are lifetime totals, and the table wants "who is using the network
// right now", so every figure on screen is a difference between two samples divided by the time
// between them. That is the same shape as ThroughputTracker, and it is here for the same reason:
// state carried between ticks, with several conditions deciding what happens to a sample, each of
// them something that actually occurs on a running machine rather than a hypothetical.
//
//   • The first sample has nothing to measure against. Treating "no previous value" as "previous was
//     zero" would divide a process's whole lifetime of traffic by one tick — a browser that has moved
//     4 GB since login would enter the table at several gigabytes a second and own it forever.
//   • So would a process that appears mid-session, which is the same bug arriving one tick later.
//   • A pid is reused after its process exits, and the new occupant's counters start at zero. The
//     subtraction then goes negative — and on unsigned counters in a binary this repo ships at -O,
//     that is a crash, not a wrap. CLAUDE.md says so in as many words.
//   • The machine sleeps with the popover open. On wake, a real delta divided by a real interval is
//     arithmetically fine and completely misleading: eight hours of traffic averaged into a number
//     labelled as the current rate.
//   • Two samples land close enough together that the quotient measures scheduling jitter rather than
//     traffic — ThroughputTracker's problem exactly, solved the same way.
//
// The clock is a parameter, not a call to DispatchTime.now() inside. A rate is a quantity per unit
// time and there is no asserting on one whose denominator the function reads for itself.

import Foundation

/// One process's measured throughput over the last interval.
struct ProcessNetworkRate: Equatable, Identifiable {
    var pid: Int
    var command: String
    var bytesInPerSec: Double
    var bytesOutPerSec: Double

    var id: Int { pid }
    /// What the Disk table ranks on: reads and writes are one figure there, because the question it
    /// answers is "which process is using the disk". The Network table ranks as Stats does (see `rank`).
    var totalPerSec: Double { bytesInPerSec + bytesOutPerSec }
}

struct ProcessNetworkRates {
    /// Shortest interval a rate is divided by, matching ThroughputTracker. Below this the quotient is
    /// dominated by when the sample happened to land rather than by the traffic.
    static let minimumInterval: Double = 0.2

    /// Longest interval still treated as a measurement. Past it the samples are re-primed and no rate
    /// is reported, because the average over a gap that long is not the "now" the column claims to
    /// show. Ten seconds is comfortably above the one-second poll and well below any gap that means
    /// something stopped — a slept machine, a stalled timer, a popover reopened after lunch.
    static let maximumInterval: Double = 10

    /// Previous counters per pid. Keyed by pid and re-primed whenever the counters move backwards or
    /// the accounting name changes, which is how pid reuse is caught.
    private var previous: [Int: ProcessNetworkSample] = [:]
    private var lastSampleNanos: UInt64?

    /// The last rates produced. Held rather than recomputed so a tick that declines to measure leaves
    /// the table showing real figures instead of blanking — the same choice ThroughputTracker makes.
    private(set) var rates: [ProcessNetworkRate] = []

    /// Whether the rates in force came from a measurement since the last (re-)prime. An empty `rates`
    /// is ambiguous on its own — unless asked for, processes that moved nothing are not rows, so a quiet
    /// machine and a tracker that has only just (re-)primed both come out empty — and the view says
    /// different things about the two. Without this the idle case reads "Measuring…" forever.
    private(set) var hasMeasured = false

    init() {}

    /// Whether a sweep taken at `now` could only prime the baseline: nothing has been sampled yet, or
    /// the last sample is older than `maximumInterval`, so `update` would clear and re-prime instead
    /// of measuring. The reader asks this when the popover opens, because the first measured table
    /// otherwise waits for the next 1 Hz tick and the popover sits on "Measuring…" for over a second;
    /// knowing the sweep in hand is only a primer is what lets it take the follow-up straight away.
    /// The boundary is `update`'s own (`elapsed <= maximumInterval` still measures), via the shared
    /// `elapsedSeconds`, so the two cannot drift apart.
    func needsBaseline(atNanoseconds now: UInt64) -> Bool {
        guard let last = lastSampleNanos else { return true }
        return Self.elapsedSeconds(from: last, to: now) > Self.maximumInterval
    }

    /// Whether a usable baseline exists but no measurement has been taken from it: primed, and not
    /// yet measured. This is the state a popover that closes and reopens within a second finds the
    /// tracker in — the earlier open's priming sweep set the baseline, the quick follow-up bailed
    /// because the popover had closed, and the reopen's own sweep is dropped by the 1 s throttle — so
    /// `needsBaseline` is false and nothing else would schedule the follow-up. The reader asks this
    /// on open to take that sweep itself instead of leaving "Measuring…" up until the next tick.
    /// Defined from the two existing queries so it inherits `update`'s boundary rather than restating it.
    func isPrimedAwaitingMeasurement(atNanoseconds now: UInt64) -> Bool {
        !hasMeasured && !needsBaseline(atNanoseconds: now)
    }

    /// Seconds between two monotonic readings, 0 if they are somehow reversed — the alternative on
    /// UInt64 is a trap rather than a negative number.
    private static func elapsedSeconds(from last: UInt64, to now: UInt64) -> Double {
        now >= last ? Double(now - last) / 1_000_000_000 : 0
    }

    /// Feed one sweep of counters. Returns the rates now in force, ranked, highest first.
    ///
    /// `now` is a monotonic clock reading (DispatchTime.uptimeNanoseconds), so it cannot go backwards
    /// across a clock adjustment the way a wall clock can.
    ///
    /// `includingIdle` keeps a process that moved nothing as a row at zero, as Stats does for the network:
    /// the ranking puts it below every one that did, and the table keeps its height instead of changing it
    /// every second. Off for the Disk table, which lists only who is using the disk.
    ///
    /// `rankingByLargerRate` is the Network table's order, off for the same reason: see `rank`.
    @discardableResult
    mutating func update(with samples: [ProcessNetworkSample], atNanoseconds now: UInt64,
                         includingIdle: Bool = false,
                         rankingByLargerRate: Bool = false) -> [ProcessNetworkRate] {
        defer { prime(with: samples, at: now) }

        guard let last = lastSampleNanos else { return [] }   // first sweep: nothing to measure against
        // Monotonic readings, so `now` should never precede `last`; elapsedSeconds guards it anyway.
        let elapsed = Self.elapsedSeconds(from: last, to: now)
        guard elapsed >= Self.minimumInterval else { return rates }
        guard elapsed <= Self.maximumInterval else {
            rates = []
            // Re-priming throws the measurement away, so the empty table that follows means "not
            // measured yet" again, not "measured and quiet". Left true from an earlier session, it
            // showed the empty-table message for the second the new baseline takes.
            hasMeasured = false
            return rates
        }

        hasMeasured = true
        var measured: [ProcessNetworkRate] = []
        for sample in samples {
            // No previous reading means this process is new to us — either the first time we have
            // seen the machine at all, or a process that started since the last sweep. Its lifetime
            // total is not a rate, so it is primed now and measured from the next sweep.
            guard let before = previous[sample.pid] else { continue }
            // A pid whose counters fell, or whose accounting name changed under it, is a different
            // process wearing the same number. Skip it this round and let the prime below re-baseline.
            guard before.command == sample.command,
                  sample.bytesIn >= before.bytesIn,
                  sample.bytesOut >= before.bytesOut else { continue }
            let deltaIn = Double(sample.bytesIn - before.bytesIn)
            let deltaOut = Double(sample.bytesOut - before.bytesOut)
            guard includingIdle || deltaIn > 0 || deltaOut > 0 else { continue }
            measured.append(ProcessNetworkRate(pid: sample.pid, command: sample.command,
                                               bytesInPerSec: deltaIn / elapsed,
                                               bytesOutPerSec: deltaOut / elapsed))
        }
        rates = Self.rank(measured, byLargerRate: rankingByLargerRate)
        return rates
    }

    /// Forget everything after a sweep that could not be taken. An empty sample list is not a substitute:
    /// `update` would read it as a measurement in which nothing moved, so the view would call an unread
    /// machine idle, and would make the empty list the baseline, so the next good sweep would say the
    /// same again. A baseline from before the failure goes too, so no rate is measured across it.
    mutating func sweepFailed() {
        self = ProcessNetworkRates()
    }

    /// Highest first, with the pid breaking ties so the order is total rather than merely sorted — two
    /// idle-but-equal rows must not swap places between ticks and make the table flicker, and a test
    /// cannot pin an order that depends on the input's arrangement.
    ///
    /// By the combined rate, or with `byLargerRate` as Stats orders the network: the larger of the two
    /// rates, then the smaller. A process saturating the link in one direction then stands above one
    /// moving less each way, however the sums compare.
    static func rank(_ rates: [ProcessNetworkRate], byLargerRate: Bool) -> [ProcessNetworkRate] {
        func key(_ rate: ProcessNetworkRate) -> (Double, Double) {
            guard byLargerRate else { return (rate.totalPerSec, 0) }
            return (max(rate.bytesInPerSec, rate.bytesOutPerSec), min(rate.bytesInPerSec, rate.bytesOutPerSec))
        }
        return rates.sorted {
            let (first, second) = (key($0), key($1))
            return first != second ? first > second : $0.pid < $1.pid
        }
    }

    /// Replace the baseline wholesale. Processes absent from this sweep are dropped rather than kept,
    /// so the map tracks the machine instead of growing for as long as the app runs.
    private mutating func prime(with samples: [ProcessNetworkSample], at now: UInt64) {
        previous = Dictionary(samples.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        lastSampleNanos = now
    }
}
