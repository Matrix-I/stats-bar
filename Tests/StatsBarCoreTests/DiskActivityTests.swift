// DiskActivityTests.swift — pins the conditions under which a pair of disk samples is a rate.

import Testing
@testable import StatsBarCore

@Suite("Disk activity")
struct DiskActivityTests {
    private static let second: UInt64 = 1_000_000_000
    private func counters(_ read: UInt64, _ written: UInt64) -> DiskCounters {
        DiskCounters(bytesRead: read, bytesWritten: written)
    }

    /// Primed at t = 100 s with counters that already stand far above zero, as they do on a running Mac.
    private func primed() -> DiskActivity {
        var a = DiskActivity()
        a.update(with: counters(190_000_000_000, 85_000_000_000), atNanoseconds: 100 * Self.second)
        return a
    }

    @Test("The first sample is not a rate, and not a chart point")
    func firstSample() {
        // Everything since boot divided by one tick would open the chart with a 190 GB/s spike.
        let a = primed()
        #expect(a.readRate == nil)
        #expect(a.writeRate == nil)
        #expect(a.readHistory.samples.isEmpty)
        #expect(a.writeHistory.samples.isEmpty)
    }

    @Test("Rates are the difference over the interval, reads and writes kept apart")
    func measures() {
        var a = primed()
        a.update(with: counters(190_020_000_000, 85_000_058_000), atNanoseconds: 102 * Self.second)
        #expect(a.readRate == 10_000_000)
        #expect(a.writeRate == 29_000)
        #expect(a.readHistory.samples == [10_000_000])
        #expect(a.writeHistory.samples == [29_000])
    }

    @Test("A disk nobody is using reads 0, which is not the same as no reading")
    func idle() {
        var a = primed()
        a.update(with: counters(190_000_000_000, 85_000_000_000), atNanoseconds: 101 * Self.second)
        #expect(a.readRate == 0)
        #expect(a.writeRate == 0)
        #expect(a.readHistory.samples == [0])
    }

    @Test("A sample too soon holds the rate, adds no chart point, and is measured across next time")
    func tooSoon() {
        var a = primed()
        a.update(with: counters(190_010_000_000, 85_000_000_000), atNanoseconds: 101 * Self.second)
        a.update(with: counters(190_010_500_000, 85_000_000_000), atNanoseconds: 101 * Self.second + 50_000_000)
        #expect(a.readRate == 10_000_000)
        #expect(a.readHistory.samples == [10_000_000])
        // One second after the last measurement, not 0.95 s after the declined sample.
        a.update(with: counters(190_012_000_000, 85_000_000_000), atNanoseconds: 102 * Self.second)
        #expect(a.readRate == 2_000_000)
    }

    @Test("A gap nobody polled through re-primes instead of averaging over it")
    func longGap() {
        var a = primed()
        a.update(with: counters(190_010_000_000, 85_010_000_000), atNanoseconds: 101 * Self.second)
        a.update(with: counters(196_000_000_000, 86_000_000_000), atNanoseconds: 701 * Self.second)
        #expect(a.readRate == nil)
        #expect(a.writeRate == nil)
        #expect(a.readHistory.samples == [10_000_000])
        a.update(with: counters(196_005_000_000, 86_000_000_000), atNanoseconds: 702 * Self.second)
        #expect(a.readRate == 5_000_000)
    }

    @Test("Counters or a clock running backwards restart the measurement instead of trapping")
    func backwards() {
        var a = primed()
        a.update(with: counters(1000, 86_000_000_000), atNanoseconds: 101 * Self.second)
        #expect(a.readRate == nil)
        a.update(with: counters(3000, 86_000_001_000), atNanoseconds: 102 * Self.second)
        #expect(a.readRate == 2000)
        #expect(a.writeRate == 1000)
        a.update(with: counters(4000, 500), atNanoseconds: 103 * Self.second)
        #expect(a.writeRate == nil)
        a.update(with: counters(5000, 600), atNanoseconds: 90 * Self.second)
        #expect(a.readRate == nil)
        #expect(a.readHistory.samples == [2000])
    }

    @Test("A failed read is no rate rather than an idle disk; it keeps the chart, and measures nothing on the way back")
    func failedRead() {
        var a = primed()
        a.update(with: counters(190_010_000_000, 85_001_000_000), atNanoseconds: 101 * Self.second)
        a.update(with: nil, atNanoseconds: 102 * Self.second)
        #expect(a.readRate == nil)
        #expect(a.writeRate == nil)
        a.update(with: counters(190_090_000_000, 85_001_000_000), atNanoseconds: 103 * Self.second)
        #expect(a.readRate == nil)
        #expect(a.readHistory.samples == [10_000_000])
    }

    @Test("Each half of the chart has its own axis, and idle noise does not fill it")
    func axes() {
        var a = primed()
        #expect(a.readAxis == DiskActivity.minimumAxis)
        a.update(with: counters(190_072_800_000, 85_000_004_000), atNanoseconds: 101 * Self.second)
        #expect(a.readAxis == 72_800_000)
        #expect(a.writeAxis == DiskActivity.minimumAxis)
    }

    @Test("The spoken chart names rates, not percentages")
    func spoken() {
        var a = DiskActivity()
        #expect(a.spokenSummary == "no readings yet")
        a = primed()
        a.update(with: counters(190_010_000_000, 85_000_029_000), atNanoseconds: 101 * Self.second)
        a.update(with: counters(190_012_000_000, 85_000_029_000), atNanoseconds: 102 * Self.second)
        #expect(a.spokenSummary == "read 2.0 MB/s, highest 10.0 MB/s; write 0 bytes/s, highest 29.0 KB/s")
        a.update(with: nil, atNanoseconds: 103 * Self.second)
        #expect(a.spokenSummary
            == "read not measured, highest 10.0 MB/s; write not measured, highest 29.0 KB/s")
    }
}
