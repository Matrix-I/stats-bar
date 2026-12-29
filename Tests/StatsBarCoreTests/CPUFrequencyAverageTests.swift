// CPUFrequencyAverageTests.swift — the residency-weighted clock speed. A wrong channel filter or a
// wrong table here still prints a believable MHz figure, which is why the tiers are told apart with
// tables whose values cannot be mistaken for one another.

import Testing
@testable import StatsBarCore

@Suite("CPU frequency average")
struct CPUFrequencyAverageTests {

    static let efficiency: [Double] = [1000, 2000]
    static let performance: [Double] = [3000, 4000]

    typealias Channel = (name: String, states: [(String, Int64)])

    static func reading(_ channels: [Channel], perCore: Bool) -> CPUFrequencyReading {
        var average = CPUFrequencyAverage(efficiencyTable: efficiency, performanceTable: performance,
                                          perCore: perCore)
        for c in channels {
            average.add(channel: c.name, stateCount: { Int32(c.states.count) },
                        stateName: { c.states[Int($0)].0 }, residency: { c.states[Int($0)].1 })
        }
        return average.reading
    }

    @Test("Per-cluster channels: ECPU is efficiency and PCPU performance, weighted by time")
    func perCluster() {
        let r = Self.reading([("ECPU", [("IDLE", 900), ("V0P1", 1), ("V1P0", 3)]),
                              ("PCPU", [("V0P1", 1), ("V1P0", 1)])], perCore: false)
        #expect(r.efficiencyMHz == 1750)
        #expect(r.performanceMHz == 3500)
        #expect(r.superMHz == nil)
        #expect(r.allMHz == 14_000.0 / 6)
    }

    @Test("Per-core channels: MCPU is performance and PCPU the Super tier")
    func perCore() {
        let r = Self.reading([("EACC_ECPU0", [("V1P0", 1)]), ("PACC0_MCPU2", [("V0P1", 1)]),
                              ("PACC0_PCPU0", [("V1P0", 2)])], perCore: true)
        #expect(r.efficiencyMHz == 2000)
        #expect(r.performanceMHz == 3000)
        #expect(r.superMHz == 4000)
        #expect(r.allMHz == 13_000.0 / 4)
    }

    @Test("Channels of one tier add up before the average is taken")
    func manyChannels() {
        let r = Self.reading([("ECPU0", [("V0P1", 3)]), ("ECPU1", [("V1P0", 1)])], perCore: false)
        #expect(r.efficiencyMHz == 1250)
    }

    @Test("Channels of no tier are asked for nothing",
          arguments: ["ECPM", "PCPM", "EACC", "PACC0_CPM", ""])
    func otherChannels(name: String) {
        var average = CPUFrequencyAverage(efficiencyTable: Self.efficiency, performanceTable: Self.performance,
                                          perCore: false)
        var asked = false
        average.add(channel: name, stateCount: { asked = true; return 1 },
                    stateName: { _ in "V0P1" }, residency: { _ in 100 })
        #expect(!asked)
        #expect(average.reading.allMHz == 0)
    }

    // Four distinct clocks, none of them in the efficiency table, so a figure can only have come from one
    // place: core channels request V3P0 (8000) and V2P0 (7000), the complex ran V0P1 (5000).
    static let threeTier: [Double] = [5000, 6000, 7000, 8000]

    static func threeTierReading(_ channels: [Channel]) -> CPUFrequencyReading {
        var average = CPUFrequencyAverage(efficiencyTable: efficiency, performanceTable: threeTier,
                                          perCore: true)
        for c in channels {
            average.add(channel: c.name, stateCount: { Int32(c.states.count) },
                        stateName: { c.states[Int($0)].0 }, residency: { c.states[Int($0)].1 })
        }
        return average.reading
    }

    static let cores: [Channel] = [("EACC_ECPU0", [("V1P0", 5)]),
                                   ("PACC0_MCPU2", [("IDLE", 7), ("V2P0", 3)]),
                                   ("PACC0_PCPU0", [("IDLE", 9), ("V3P0", 2)])]
    static let cpm: Channel = ("PACC0_CPM", [("IDLE", 50), ("V0P1", 1)])

    // On the M6 the Super and Performance cores share the PACC0 complex. Its core channels kept
    // reporting the top state (4788 MHz) while cycle counters on those cores read about 4.47 GHz;
    // only PACC0_CPM stayed within 1% of the counters.
    @Test("Three-tier: the shared complex runs at the PACC0_CPM clock, not the cores' requested state")
    func deliveredClock() {
        // Indices 14 and 19 of the M6 voltage-states5 table; the others are never held here.
        var table = [Double](repeating: 1000, count: 20)
        table[14] = 4512
        table[19] = 4788
        var average = CPUFrequencyAverage(efficiencyTable: Self.efficiency, performanceTable: table,
                                          perCore: true)
        let channels: [Channel] = [("PACC0_PCPU0", [("V19P0", 100)]),
                                   ("PACC0_MCPU2", [("V19P0", 100)]),
                                   ("PACC0_CPM", [("V14P5", 100)])]
        for c in channels {
            average.add(channel: c.name, stateCount: { Int32(c.states.count) },
                        stateName: { c.states[Int($0)].0 }, residency: { c.states[Int($0)].1 })
        }
        #expect(average.reading.superMHz == 4512)
        #expect(average.reading.performanceMHz == 4512)
    }

    @Test("The CPM channel may come before or after the core channels")
    func cpmOrder() {
        let after = Self.threeTierReading(Self.cores + [Self.cpm])
        #expect(after.performanceMHz == 5000)
        #expect(after.superMHz == 5000)
        #expect(Self.threeTierReading([Self.cpm] + Self.cores) == after)
    }

    @Test("Each tier's share of the overall clock is its core time, not the complex's")
    func allWithCPM() {
        let r = Self.threeTierReading(Self.cores + [Self.cpm])
        #expect(r.efficiencyMHz == 2000)
        // 5 efficiency at 2000, 3 performance and 2 super at the CPM clock.
        #expect(r.allMHz == 3500)
    }

    @Test("Without active CPM time the core channels' figures stand",
          arguments: [false, true])
    func noDeliveredClock(idleCPM: Bool) {
        let idle: [Channel] = idleCPM ? [("PACC0_CPM", [("IDLE", 100), ("V0P1", 0)])] : []
        let r = Self.threeTierReading(Self.cores + idle)
        #expect(r.performanceMHz == 7000)
        #expect(r.superMHz == 8000)
        #expect(r.allMHz == 4700)   // (5×2000 + 3×7000 + 2×8000) / 10
    }

    @Test("A tier with no active time reads 0 while the other reads the CPM clock",
          arguments: ["PACC0_MCPU2", "PACC0_PCPU0"])
    func idleTier(active: String) {
        let other = active == "PACC0_MCPU2" ? "PACC0_PCPU0" : "PACC0_MCPU2"
        let r = Self.threeTierReading([(active, [("V3P0", 1)]), (other, [("IDLE", 1)]), Self.cpm])
        #expect(r.performanceMHz == (active == "PACC0_MCPU2" ? 5000 : 0))
        #expect(r.superMHz == (active == "PACC0_PCPU0" ? 5000 : 0))
        #expect(r.allMHz == 5000)
    }

    // One average over two complexes would be a clock neither ran at, written over both tiers. An idle
    // second complex counts too, so the figures don't change source from one sample to the next.
    @Test("With a second performance complex the core channels' figures stand",
          arguments: [false, true])
    func twoComplexes(secondIdle: Bool) {
        let second: Channel = ("PACC1_CPM", secondIdle ? [("IDLE", 1)] : [("V1P0", 9)])
        for channels in [Self.cores + [Self.cpm, second], [second, Self.cpm] + Self.cores] {
            let r = Self.threeTierReading(channels)
            #expect(r.performanceMHz == 7000)
            #expect(r.superMHz == 8000)
            #expect(r.allMHz == 4700)
        }
    }

    @Test("The same CPM channel twice is one complex")
    func sameComplexTwice() {
        let r = Self.threeTierReading(Self.cores + [Self.cpm, Self.cpm])
        #expect(r.performanceMHz == 5000)
        #expect(r.superMHz == 5000)
    }

    @Test("Three-tier: other complex channels are asked for nothing",
          arguments: ["EACC", "EACC_CPM", "EACC_CPM_IDLE", "PACC0", "PACC0_CPM_IDLE"])
    func otherComplexChannels(name: String) {
        var average = CPUFrequencyAverage(efficiencyTable: Self.efficiency, performanceTable: Self.performance,
                                          perCore: true)
        var asked = false
        average.add(channel: name, stateCount: { asked = true; return 1 },
                    stateName: { _ in "V0P1" }, residency: { _ in 100 })
        #expect(!asked)
    }

    @Test("Residency is read only for states in the table")
    func lazyResidency() {
        var average = CPUFrequencyAverage(efficiencyTable: Self.efficiency, performanceTable: Self.performance,
                                          perCore: false)
        let names = ["IDLE", "V0P1", "V2P0", "DOWN"]
        var read: [Int32] = []
        average.add(channel: "ECPU", stateCount: { Int32(names.count) },
                    stateName: { names[Int($0)] }, residency: { read.append($0); return 5 })
        #expect(read == [1])
        #expect(average.reading.efficiencyMHz == 1000)
    }

    @Test("A negative state count skips the channel instead of trapping")
    func negativeCount() {
        var average = CPUFrequencyAverage(efficiencyTable: Self.efficiency, performanceTable: Self.performance,
                                          perCore: false)
        average.add(channel: "ECPU", stateCount: { -1 }, stateName: { _ in "V0P1" }, residency: { _ in 100 })
        #expect(average.reading.efficiencyMHz == 0)
    }

    @Test("No channels, or no active time, read zero; a missing Super tier is nil, an idle one zero")
    func nothing() {
        let zeroTwoTier = CPUFrequencyReading(allMHz: 0, efficiencyMHz: 0, performanceMHz: 0, superMHz: nil)
        let zeroThreeTier = CPUFrequencyReading(allMHz: 0, efficiencyMHz: 0, performanceMHz: 0, superMHz: 0)
        #expect(Self.reading([], perCore: false) == zeroTwoTier)
        #expect(Self.reading([("ECPU", [("IDLE", 500), ("V0P1", 0)])], perCore: false) == zeroTwoTier)
        #expect(Self.reading([], perCore: true) == zeroThreeTier)
    }

    @Test("The state index is the digits after a leading V",
          arguments: zip(["V0P6", "V12P0", "V7", "IDLE", "OFF", "DOWN", "V", "VP1", "v1P0", "",
                          "V99999999999999999999"],
                         [0, 12, 7, nil, nil, nil, nil, nil, nil, nil, nil] as [Int?]))
    func dvfsIndex(name: String, index: Int?) {
        #expect(CPUFrequencyAverage.dvfsIndex(name) == index)
    }
}
