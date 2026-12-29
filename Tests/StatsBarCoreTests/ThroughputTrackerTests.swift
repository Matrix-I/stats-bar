// ThroughputTrackerTests.swift — the totals and the live rate.
//
// This is the most branch-heavy piece of arithmetic in the app, and every branch is there because of a
// real event: an interface bounce restarting the counters at zero, a Wi-Fi→Ethernet switch, a sample
// arriving too soon to divide by, a disconnection, the first sample after launch. Each one gets a test
// below, driven by an explicit clock — which is the only reason a rate can be asserted at all.

import Testing
@testable import StatsBarCore

@Suite("Throughput tracker")
struct ThroughputTrackerTests {

    /// DispatchTime.uptimeNanoseconds is nanoseconds, so a second is 1e9. Named because a wrong power of
    /// ten here is exactly the sort of mistake these tests exist to catch.
    static let second: UInt64 = 1_000_000_000

    static func sample(_ interface: String = "en0", rx: UInt64, tx: UInt64) -> ThroughputTracker.Sample {
        .init(interface: interface, rxBytes: rx, txBytes: tx)
    }

    // MARK: The ordinary case

    @Test("rate is the byte delta divided by the elapsed interval")
    func rateOverOneSecond() {
        var t = ThroughputTracker()
        t.prime(with: Self.sample(rx: 1_000, tx: 500), atNanoseconds: 0)
        let r = t.update(with: Self.sample(rx: 1_000 + 2_000_000, tx: 500 + 300_000),
                         atNanoseconds: Self.second)
        #expect(r.downloadRate == 2_000_000)   // 2 MB in one second
        #expect(r.uploadRate == 300_000)
        #expect(r.downloadTotal == 2_000_000)  // the total counts from the priming sample
        #expect(r.uploadTotal == 300_000)
    }

    @Test("a half-second interval doubles the per-second figure")
    func rateScalesWithInterval() {
        // The division is by seconds, not by ticks: the same bytes over half the time is twice the rate.
        var t = ThroughputTracker()
        t.prime(with: Self.sample(rx: 0, tx: 0), atNanoseconds: 0)
        let r = t.update(with: Self.sample(rx: 500_000, tx: 0), atNanoseconds: Self.second / 2)
        #expect(r.downloadRate == 1_000_000)
    }

    @Test("totals accumulate across ticks while the rate reflects only the last interval")
    func totalsAccumulateAndRateDoesNot() {
        var t = ThroughputTracker()
        t.prime(with: Self.sample(rx: 0, tx: 0), atNanoseconds: 0)
        t.update(with: Self.sample(rx: 1_000_000, tx: 0), atNanoseconds: Self.second)
        let r = t.update(with: Self.sample(rx: 1_500_000, tx: 0), atNanoseconds: 2 * Self.second)
        #expect(r.downloadTotal == 1_500_000)   // since the baseline
        #expect(r.downloadRate == 500_000)      // only the second interval
    }

    // MARK: Samples too close together

    @Test("an interval below the floor holds the previous rate instead of dividing by it")
    func tooSoonHoldsTheLastRate() {
        // A 20 ms gap with one frame in it would read as tens of KB/s. Holding the last real figure is
        // what keeps the menu-bar rate from flickering when a tick lands early.
        var t = ThroughputTracker()
        t.prime(with: Self.sample(rx: 0, tx: 0), atNanoseconds: 0)
        t.update(with: Self.sample(rx: 1_000_000, tx: 0), atNanoseconds: Self.second)
        let r = t.update(with: Self.sample(rx: 1_001_500, tx: 0),
                         atNanoseconds: Self.second + 20_000_000)   // +20 ms
        #expect(r.downloadRate == 1_000_000)    // unchanged from the previous interval
        #expect(r.downloadTotal == 1_001_500)   // the total still takes the bytes

        // The half of that guard nothing else exercises: declining to measure must also decline to move
        // lastRx/lastTx/lastSampleNanos, so the skipped tick's 1500 bytes roll into the NEXT interval
        // instead of vanishing. Hoisting those three assignments above the guard looks like a tidy-up
        // ("always remember the newest sample") and reads correct in isolation — it would just quietly
        // divide 500 bytes by 0.98 s here instead of 2000 by 1 s, a 4x under-report on every tick that
        // follows an early one.
        let after = t.update(with: Self.sample(rx: 1_002_000, tx: 0), atNanoseconds: 2 * Self.second)
        #expect(after.downloadRate == 2_000)
        #expect(after.downloadTotal == 1_002_000)
    }

    @Test("the interval floor is 0.2 s exclusive")
    func intervalFloorBoundary() {
        // Pinned because it is the one magic number in here: exactly 0.2 s must NOT measure, just past it
        // must. `dt > minimumInterval`, not >=.
        var atFloor = ThroughputTracker()
        atFloor.prime(with: Self.sample(rx: 0, tx: 0), atNanoseconds: 0)
        #expect(atFloor.update(with: Self.sample(rx: 1_000, tx: 0),
                               atNanoseconds: 200_000_000).downloadRate == 0)

        var pastFloor = ThroughputTracker()
        pastFloor.prime(with: Self.sample(rx: 0, tx: 0), atNanoseconds: 0)
        #expect(pastFloor.update(with: Self.sample(rx: 1_000, tx: 0),
                                 atNanoseconds: 200_000_001).downloadRate > 0)
    }

    // MARK: Counter resets and interface switches

    @Test("an interface bounce that restarts the counters does not underflow the total")
    func counterResetRebaselines() {
        // The counters restart at 0 when an interface bounces. Without the rebaseline, `rxBytes -
        // baselineRx` underflows — and unsigned `-` traps in Swift, so that is a crash, not a total
        // reading 16 exabytes.
        var t = ThroughputTracker()
        t.prime(with: Self.sample(rx: 5_000_000, tx: 1_000_000), atNanoseconds: 0)
        let r = t.update(with: Self.sample(rx: 1_000, tx: 200), atNanoseconds: Self.second)
        #expect(r.downloadTotal == 0)   // rebaselined to the new, lower counter
        #expect(r.uploadTotal == 0)
        #expect(r.downloadRate == 0)    // and no rate measured on the restarting tick
    }

    @Test("a counter that restarts in one direction only still rebaselines")
    func asymmetricCounterResetRebaselines() {
        // The case above drops rx AND tx together, so either half of the `||` satisfies it on its own —
        // it passes with one clause missing. Real resets are not symmetric: a driver reload can restart
        // the rx counter while tx keeps climbing, and a send-heavy link primed at rx 0 never satisfies
        // the rx clause at all. Getting this wrong is not a wrong number: the step is a plain
        // UInt64 subtraction, which traps, so a missed rebaseline crashes the app mid-refresh.
        var rxDips = ThroughputTracker()
        rxDips.prime(with: Self.sample(rx: 5_000_000, tx: 1_000_000), atNanoseconds: 0)
        let afterRxDip = rxDips.update(with: Self.sample(rx: 1_000, tx: 2_000_000),
                                       atNanoseconds: Self.second)
        #expect(afterRxDip.downloadTotal == 0)
        #expect(afterRxDip.uploadTotal == 0)   // the step adds nothing, not even the half that rose
        #expect(afterRxDip.downloadRate == 0)

        var txDips = ThroughputTracker()
        txDips.prime(with: Self.sample(rx: 5_000_000, tx: 1_000_000), atNanoseconds: 0)
        let afterTxDip = txDips.update(with: Self.sample(rx: 9_000_000, tx: 200),
                                       atNanoseconds: Self.second)
        #expect(afterTxDip.downloadTotal == 0)
        #expect(afterTxDip.uploadTotal == 0)
        #expect(afterTxDip.downloadRate == 0)
    }

    @Test("switching interface rebaselines rather than diffing across the two")
    func interfaceSwitchRebaselines() {
        // en0's counters and en7's are unrelated numbers. Ethernet reading lower than Wi-Fi would
        // underflow; reading higher would credit the totals with traffic that never happened.
        var t = ThroughputTracker()
        t.prime(with: Self.sample("en0", rx: 1_000_000, tx: 500_000), atNanoseconds: 0)
        let r = t.update(with: Self.sample("en7", rx: 9_000_000, tx: 8_000_000),
                         atNanoseconds: Self.second)
        #expect(r.downloadTotal == 0)
        #expect(r.uploadTotal == 0)
        #expect(r.downloadRate == 0)
    }

    @Test("after a rebaseline the next interval measures normally")
    func rebaselineDoesNotWedgeTheRate() {
        // The rebaseline sets the sample time to now, so the tick after it has a proper interval again.
        // Getting that wrong would leave the rate stuck at 0 for good.
        var t = ThroughputTracker()
        t.prime(with: Self.sample("en0", rx: 1_000_000, tx: 0), atNanoseconds: 0)
        t.update(with: Self.sample("en7", rx: 0, tx: 0), atNanoseconds: Self.second)
        let r = t.update(with: Self.sample("en7", rx: 400_000, tx: 0), atNanoseconds: 2 * Self.second)
        #expect(r.downloadRate == 400_000)
        #expect(r.downloadTotal == 400_000)
    }

    // The totals are a running sum, as in Stats: a restart while they started again at zero would wipe,
    // on every move between Wi-Fi and a cable, what has been stored across launches.
    @Test("changing the primary interface and back keeps the totals and adds no step of its own")
    func interfaceSwitchKeepsTotals() {
        var t = ThroughputTracker()
        t.prime(with: Self.sample("en0", rx: 1_000, tx: 100), atNanoseconds: 0)
        t.update(with: Self.sample("en0", rx: 5_000, tx: 600), atNanoseconds: Self.second)
        let wired = t.update(with: Self.sample("en7", rx: 9_000_000, tx: 8_000_000),
                             atNanoseconds: 2 * Self.second)
        #expect(wired.downloadTotal == 4_000)
        #expect(wired.uploadTotal == 500)
        t.update(with: Self.sample("en7", rx: 9_000_300, tx: 8_000_030), atNanoseconds: 3 * Self.second)
        let back = t.update(with: Self.sample("en0", rx: 7_000, tx: 900), atNanoseconds: 4 * Self.second)
        #expect(back.downloadTotal == 4_300)
        #expect(back.uploadTotal == 530)
        #expect(back.downloadRate == 0)
        let next = t.update(with: Self.sample("en0", rx: 7_010, tx: 901), atNanoseconds: 5 * Self.second)
        #expect(next.downloadTotal == 4_310)
        #expect(next.uploadTotal == 531)
    }

    // With everything hidden nothing reads the counters, but the kernel goes on counting.
    @Test("the first read after a long stop adds the whole gap to the totals and none of it to the rate")
    func gapCountsInTotalsNotInRate() {
        var t = ThroughputTracker()
        t.prime(with: Self.sample(rx: 0, tx: 0), atNanoseconds: 0)
        t.update(with: Self.sample(rx: 1_000, tx: 100), atNanoseconds: Self.second)
        let back = t.update(with: Self.sample(rx: 50_000_000, tx: 2_000_000),
                            atNanoseconds: 3_600 * Self.second)
        #expect(back.downloadTotal == 50_000_000)
        #expect(back.uploadTotal == 2_000_000)
        #expect(back.downloadRate == 0)
        #expect(back.uploadRate == 0)
        let next = t.update(with: Self.sample(rx: 50_000_400, tx: 2_000_040),
                            atNanoseconds: 3_601 * Self.second)
        #expect(next.downloadRate == 400)
        #expect(next.uploadRate == 40)
    }

    @Test("an interval of ten seconds still gives a rate, a longer one does not", arguments: [
        (UInt64(10_000_000_000), 100.0), (UInt64(10_000_000_001), 0.0)])
    func longestMeasuredInterval(gap: UInt64, rate: Double) {
        var t = ThroughputTracker()
        t.prime(with: Self.sample(rx: 0, tx: 0), atNanoseconds: 0)
        let r = t.update(with: Self.sample(rx: 1_000, tx: 0), atNanoseconds: gap)
        #expect(r.downloadRate.rounded() == rate)
        #expect(r.downloadTotal == 1_000)
    }

    // A background read can be applied after the one taken on the spot for a reset or a quit.
    @Test("a sample read before the newest one is ignored")
    func olderSampleIsIgnored() {
        var t = ThroughputTracker()
        t.prime(with: Self.sample(rx: 0, tx: 0), atNanoseconds: 0)
        t.update(with: Self.sample(rx: 5_000, tx: 0), atNanoseconds: 2 * Self.second)
        t.update(with: Self.sample(rx: 4_000, tx: 0), atNanoseconds: Self.second)
        let r = t.update(with: Self.sample(rx: 6_000, tx: 0), atNanoseconds: 3 * Self.second)
        #expect(r.downloadTotal == 6_000)
    }

    // The timer stops while the rate is not shown, so an interface can restart and pass the baseline
    // again before the next read. Only the last sample shows that it did, and without it the total is
    // the new counter less a baseline from before the restart: a believable, wrong number.
    @Test("a restarted counter that has passed the baseline again still rebaselines")
    func restartNoticedAgainstTheLastSample() {
        var t = ThroughputTracker()
        t.prime(with: Self.sample(rx: 1_000, tx: 1_000), atNanoseconds: 0)
        t.update(with: Self.sample(rx: 5_000, tx: 5_000), atNanoseconds: Self.second)
        let r = t.update(with: Self.sample(rx: 3_000, tx: 3_000), atNanoseconds: 2 * Self.second)
        #expect(r.downloadTotal == 4_000)
        #expect(r.uploadTotal == 4_000)
        let next = t.update(with: Self.sample(rx: 3_400, tx: 3_100), atNanoseconds: 3 * Self.second)
        #expect(next.downloadTotal == 4_400)
        #expect(next.uploadTotal == 4_100)
        #expect(next.downloadRate == 400)
        #expect(next.uploadRate == 100)
    }

    @Test("either direction below its last sample rebaselines", arguments: [
        (rx: UInt64(3_000), tx: UInt64(9_000)), (rx: UInt64(9_000), tx: UInt64(3_000))])
    func oneDirectionBelowTheLastSample(rx: UInt64, tx: UInt64) {
        var t = ThroughputTracker()
        t.prime(with: Self.sample(rx: 1_000, tx: 1_000), atNanoseconds: 0)
        t.update(with: Self.sample(rx: 5_000, tx: 5_000), atNanoseconds: Self.second)
        let r = t.update(with: Self.sample(rx: rx, tx: tx), atNanoseconds: 2 * Self.second)
        #expect(r.downloadTotal == 4_000)
        #expect(r.uploadTotal == 4_000)
    }

    @Test("the last sample counts even when it came too soon to measure a rate from")
    func restartNoticedAgainstAnUnmeasuredSample() {
        var t = ThroughputTracker()
        t.prime(with: Self.sample(rx: 0, tx: 0), atNanoseconds: 0)
        t.update(with: Self.sample(rx: 1_000, tx: 0), atNanoseconds: Self.second)
        t.update(with: Self.sample(rx: 5_000, tx: 0), atNanoseconds: Self.second + 20_000_000)
        let r = t.update(with: Self.sample(rx: 3_000, tx: 0), atNanoseconds: 2 * Self.second)
        #expect(r.downloadTotal == 5_000)
    }

    @Test("an interface that comes back with restarted counters rebaselines")
    func restartNoticedAcrossADisconnection() {
        var t = ThroughputTracker()
        t.prime(with: Self.sample(rx: 1_000, tx: 0), atNanoseconds: 0)
        t.update(with: Self.sample(rx: 5_000, tx: 0), atNanoseconds: Self.second)
        t.update(with: nil, atNanoseconds: 2 * Self.second)
        let r = t.update(with: Self.sample(rx: 3_000, tx: 0), atNanoseconds: 60 * Self.second)
        #expect(r.downloadTotal == 4_000)
        #expect(r.downloadRate == 0)
    }

    // The restarting tick has nothing to measure from, and the rate of the counters before it is not
    // this one's.
    @Test("the tick that rebaselines shows no rate", arguments: [
        ("en0", UInt64(3_000)),     // below the last sample, above the baseline
        ("en0", UInt64(400)),       // below the baseline
        ("en7", UInt64(9_000))])    // another interface
    func restartingTickHasNoRate(interface: String, bytes: UInt64) {
        var t = ThroughputTracker()
        t.prime(with: Self.sample(rx: 1_000, tx: 1_000), atNanoseconds: 0)
        let before = t.update(with: Self.sample(rx: 5_000, tx: 5_000), atNanoseconds: Self.second)
        #expect(before.downloadRate == 4_000)
        #expect(before.uploadRate == 4_000)
        let r = t.update(with: Self.sample(interface, rx: bytes, tx: bytes),
                         atNanoseconds: 2 * Self.second)
        #expect(r.downloadRate == 0)
        #expect(r.uploadRate == 0)
    }

    @Test("totals keep counting past 4 GiB, and a restart after that still rebaselines")
    func totalsPassFourGibibytesAndThenRestart() {
        // The app once read counters that started again at 2^32, which looked exactly like a restart
        // and zeroed the totals. With the real ones, crossing that line is ordinary traffic, and only
        // a counter that actually drops rebaselines.
        let line: UInt64 = 1 << 32
        var t = ThroughputTracker()
        t.prime(with: Self.sample(rx: line - 1_000, tx: line - 500), atNanoseconds: 0)
        let past = t.update(with: Self.sample(rx: line + 2_000, tx: line + 1_500),
                            atNanoseconds: Self.second)
        #expect(past.downloadTotal == 3_000)
        #expect(past.uploadTotal == 2_000)
        #expect(past.downloadRate == 3_000)
        #expect(past.uploadRate == 2_000)

        let restarted = t.update(with: Self.sample(rx: 400, tx: 300), atNanoseconds: 2 * Self.second)
        #expect(restarted.downloadTotal == 3_000)
        #expect(restarted.uploadTotal == 2_000)

        let next = t.update(with: Self.sample(rx: 900, tx: 400), atNanoseconds: 3 * Self.second)
        #expect(next.downloadTotal == 3_500)
        #expect(next.uploadTotal == 2_100)
    }

    // MARK: Disconnection

    @Test("losing the interface zeroes the rate but keeps the totals")
    func disconnectionZeroesRateKeepsTotals() {
        var t = ThroughputTracker()
        t.prime(with: Self.sample(rx: 0, tx: 0), atNanoseconds: 0)
        t.update(with: Self.sample(rx: 1_000_000, tx: 400_000), atNanoseconds: Self.second)
        let r = t.update(with: nil, atNanoseconds: 2 * Self.second)
        #expect(r.downloadRate == 0)          // the glyph must stop drawing a frozen value
        #expect(r.uploadRate == 0)
        #expect(r.downloadTotal == 1_000_000) // cumulative — deliberately survives
        #expect(r.uploadTotal == 400_000)
    }

    @Test("reconnecting re-primes instead of dividing the whole offline gap")
    func reconnectionDoesNotCountTheOfflineGap() {
        // The bug this prevents: an hour offline, then one sample. Dividing the accumulated bytes by the
        // gap — or worse, dividing them by one second — invents a rate that never happened.
        var t = ThroughputTracker()
        t.prime(with: Self.sample(rx: 0, tx: 0), atNanoseconds: 0)
        t.update(with: Self.sample(rx: 1_000_000, tx: 0), atNanoseconds: Self.second)
        t.update(with: nil, atNanoseconds: 2 * Self.second)

        let hourLater = 3_600 * Self.second
        let first = t.update(with: Self.sample(rx: 9_000_000, tx: 0), atNanoseconds: hourLater)
        #expect(first.downloadRate == 0)             // the returning sample only re-primes
        #expect(first.downloadTotal == 9_000_000)    // totals are still counted from the baseline

        let next = t.update(with: Self.sample(rx: 9_500_000, tx: 0),
                            atNanoseconds: hourLater + Self.second)
        #expect(next.downloadRate == 500_000)        // and the interval after it measures normally
    }

    // MARK: Totals carried over from earlier launches

    @Test("stored totals are shown at once and counted on from")
    func seededTotals() {
        var t = ThroughputTracker(totalDownload: 10_000, totalUpload: 2_000)
        #expect(t.reading.downloadTotal == 10_000)
        #expect(t.reading.uploadTotal == 2_000)
        t.prime(with: Self.sample(rx: 5_000_000, tx: 1_000_000), atNanoseconds: 0)
        let r = t.update(with: Self.sample(rx: 5_000_400, tx: 1_000_040), atNanoseconds: Self.second)
        #expect(r.downloadTotal == 10_400)
        #expect(r.uploadTotal == 2_040)
    }

    @Test("with no interface at launch the stored totals survive the first sample")
    func seededTotalsWithoutPrime() {
        var t = ThroughputTracker(totalDownload: 10_000, totalUpload: 2_000)
        t.update(with: nil, atNanoseconds: 0)
        let r = t.update(with: Self.sample(rx: 4_000, tx: 3_000), atNanoseconds: Self.second)
        #expect(r.downloadTotal == 10_000)
        #expect(r.uploadTotal == 2_000)
    }

    @Test("a reset clears stored totals too")
    func resetClearsSeed() {
        var t = ThroughputTracker(totalDownload: 10_000, totalUpload: 2_000)
        t.resetTotals()
        #expect(t.reading.downloadTotal == 0)
        #expect(t.reading.uploadTotal == 0)
    }

    @Test("a total at the top of its range stays there instead of trapping")
    func totalsSaturate() {
        var t = ThroughputTracker(totalDownload: .max - 10, totalUpload: 0)
        t.prime(with: Self.sample(rx: 0, tx: 0), atNanoseconds: 0)
        let r = t.update(with: Self.sample(rx: 100, tx: 0), atNanoseconds: Self.second)
        #expect(r.downloadTotal == .max)
    }

    // MARK: Before anything has been read

    @Test("a fresh tracker reports zeroes")
    func freshTrackerIsZero() {
        #expect(ThroughputTracker().reading == ThroughputTracker.Reading())
    }

    @Test("the first sample yields no total and no rate")
    func firstSampleHasNoRate() {
        // Nothing to measure against yet. Note the tracker was never primed here — this is the path taken
        // when the machine had no primary interface at launch.
        var t = ThroughputTracker()
        let r = t.update(with: Self.sample(rx: 4_000, tx: 2_000), atNanoseconds: 5 * Self.second)
        #expect(r.downloadRate == 0)
        #expect(r.uploadRate == 0)
        // The first sample becomes the baseline, so the totals start from zero rather than being
        // credited with every byte since boot.
        #expect(r.downloadTotal == 0)
        #expect(r.uploadTotal == 0)
    }

    @Test("a clock that does not advance produces no reading rather than trapping")
    func nonAdvancingClockIsSafe() {
        // now == last means dividing by zero; now < last means an underflowing UInt64 subtraction. Neither
        // can happen with a monotonic clock, which is why this is a guard and not a feature.
        var t = ThroughputTracker()
        t.prime(with: Self.sample(rx: 0, tx: 0), atNanoseconds: 10 * Self.second)
        #expect(t.update(with: Self.sample(rx: 1_000, tx: 0),
                         atNanoseconds: 10 * Self.second).downloadRate == 0)
        #expect(t.update(with: Self.sample(rx: 2_000, tx: 0),
                         atNanoseconds: 9 * Self.second).downloadRate == 0)
    }

    // MARK: Resetting the totals

    @Test("Reset zeroes the totals and leaves the rate and its next interval alone")
    func resetTotals() {
        var t = ThroughputTracker()
        t.prime(with: Self.sample(rx: 0, tx: 0), atNanoseconds: 0)
        t.update(with: Self.sample(rx: 1_000, tx: 400), atNanoseconds: Self.second)
        t.resetTotals()
        #expect(t.reading.downloadTotal == 0)
        #expect(t.reading.uploadTotal == 0)
        #expect(t.reading.downloadRate == 1_000)
        let r = t.update(with: Self.sample(rx: 1_600, tx: 500), atNanoseconds: 2 * Self.second)
        #expect(r.downloadTotal == 600)
        #expect(r.uploadTotal == 100)
        #expect(r.downloadRate == 600)
    }

    @Test("Resetting before any sample is harmless")
    func resetBeforeAnySample() {
        var t = ThroughputTracker()
        t.resetTotals()
        #expect(t.reading == ThroughputTracker.Reading())
    }
}
