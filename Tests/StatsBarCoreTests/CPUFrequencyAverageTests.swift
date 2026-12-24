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
