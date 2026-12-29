// CoreOrderTests.swift — which logical CPU indices belong to which tier on a three-tier chip.
//
// Read off an Apple M6 (6 efficiency, 4 performance, 2 super cores): the device tree's
// logical-cpu-id / cluster-type give 0-5 "E", 6-7 "P", 8-11 "M", hw.perflevelN gives Super two CPUs
// and Performance four, and host_processor_info indexes CPUs the same way as pthread_cpu_number_np.
// So the two Super cores are CPUs 6-7, ahead of Performance. Laying the tiers out as efficiency,
// performance, super swaps them, and the panel still shows believable percentages.

import Testing
@testable import StatsBarCore

@Suite("Three-tier core order")
struct CoreOrderTests {

    private let m6 = CPUClusters(efficiency: 6, performance: 4, superCores: 2)

    @Test("load on CPUs 6-7 of a 6E/4P/2S chip is Super load, not Performance load")
    func loadOnSuperCores() {
        let previous = Array(repeating: CoreTicks(), count: 12)
        let current = (0..<12).map { (6...7).contains($0) ? CoreTicks(user: 100) : CoreTicks(idle: 100) }

        let load = CPULoad.between(previous: previous, current: current,
                                   efficiencyCores: m6.efficiency, performanceCores: m6.performance,
                                   superCores: m6.superCores)

        #expect(load?.superPercent == 100)
        #expect(load?.performancePercent == 0)
        #expect(load?.efficiencyPercent == 0)
    }

    @Test("core colours on a 6E/4P/2S chip put Super at CPUs 6-7 and Performance at 8-11")
    func tiersOfCores() {
        let expected: [CPUClusters.Tier?] = Array(repeating: .efficiency, count: 6)
            + Array(repeating: .superCore, count: 2)
            + Array(repeating: .performance, count: 4)

        #expect((0..<12).map(m6.tier(ofCore:)) == expected)
    }

    @Test("each of the three tiers averages its own cores")
    func distinctAverages() {
        // Unequal loads, so that swapping any two tiers or misplacing a boundary changes a figure.
        let busy: [UInt32] = Array(repeating: 10, count: 6) + [80, 100] + [20, 40, 60, 40]
        let previous = Array(repeating: CoreTicks(), count: 12)
        let current = busy.map { CoreTicks(user: $0, idle: 100 - $0) }

        let load = CPULoad.between(previous: previous, current: current,
                                   efficiencyCores: m6.efficiency, performanceCores: m6.performance,
                                   superCores: m6.superCores)

        #expect(load?.efficiencyPercent == 10)
        #expect(load?.superPercent == 90)
        #expect(load?.performancePercent == 40)
    }

    @Test("a tier that runs past the enumerated cores is declined, the tiers before it are not")
    func overrunWithThreeTiers() {
        let load = { (cores: Int) in
            CPULoad.between(previous: Array(repeating: CoreTicks(), count: cores),
                            current: Array(repeating: CoreTicks(user: 100), count: cores),
                            efficiencyCores: 6, performanceCores: 4, superCores: 2)
        }

        // Eight cores hold efficiency and super; performance would start where they end.
        #expect(load(8)?.efficiencyPercent == 100)
        #expect(load(8)?.superPercent == 100)
        #expect(load(8)?.performancePercent == nil)
        // Seven cut the super cluster in two.
        #expect(load(7)?.superPercent == nil)
        #expect(load(7)?.performancePercent == nil)
    }
}
