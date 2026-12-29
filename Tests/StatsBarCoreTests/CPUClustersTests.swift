import Testing
@testable import StatsBarCore

@Suite("CPU clusters")
struct CPUClustersTests {
    private func level(_ name: String?, _ count: Int) -> CPUClusters.Level { .init(name: name, count: count) }

    @Test("Super and Performance levels keep the system's names")
    func superAndPerformanceOnly() {
        // By position two levels are Performance and Efficiency, which this chip does not have.
        let c = CPUClusters.from(levels: [level("Super", 6), level("Performance", 12)])
        #expect(c == CPUClusters(efficiency: 0, performance: 12, superCores: 6))
    }

    @Test("today's chips map as before")
    func knownShapes() {
        #expect(CPUClusters.from(levels: [level("Performance", 8), level("Efficiency", 2)])
                == CPUClusters(efficiency: 2, performance: 8))
        #expect(CPUClusters.from(levels: [level("Super", 2), level("Performance", 4), level("Efficiency", 6)])
                == CPUClusters(efficiency: 6, performance: 4, superCores: 2))
    }

    @Test("a missing, empty or unknown name falls back to position for every level",
          arguments: [nil, "", "Turbo"] as [String?])
    func fallsBackToPosition(name: String?) {
        #expect(CPUClusters.from(levels: [level("Super", 6), level(name, 12)])
                == CPUClusters(efficiency: 12, performance: 6))
        #expect(CPUClusters.from(levels: [level(name, 2), level(name, 4), level(name, 6)])
                == CPUClusters(efficiency: 6, performance: 4, superCores: 2))
    }

    @Test("a single level is Performance, and no levels is no clusters")
    func fewerThanTwoLevels() {
        #expect(CPUClusters.from(levels: [level(nil, 8), level(nil, 0)]) == CPUClusters(performance: 8))
        #expect(CPUClusters.from(levels: []) == CPUClusters())
    }

    @Test("core colours follow the index order: efficiency, super, performance with all three")
    func tierOfCore() {
        // The order read off an M6: its device tree puts the Super cores on the CPUs right after the
        // efficiency ones (CoreOrderTests has the figures).
        let three = CPUClusters(efficiency: 2, performance: 2, superCores: 1)
        #expect((0..<5).map(three.tier(ofCore:))
                == [.efficiency, .efficiency, .superCore, .performance, .performance])
        let superOnly = CPUClusters(performance: 2, superCores: 1)
        #expect((0..<3).map(superOnly.tier(ofCore:)) == [.performance, .performance, .superCore])
    }

    @Test("a core beyond the sysctl counts goes to the last tier present")
    func tierBeyondTheCounts() {
        // sysctl's counts and the cores host_processor_info enumerates are two separate reads. A core
        // past the counts must still get a tier, or it loses its colour and the tier in its VoiceOver name.
        #expect(CPUClusters(efficiency: 2, performance: 6).tier(ofCore: 9) == .performance)
        #expect(CPUClusters(efficiency: 6, performance: 4, superCores: 2).tier(ofCore: 12) == .performance)
        #expect(CPUClusters(performance: 2, superCores: 1).tier(ofCore: 5) == .superCore)
    }

    @Test("a chip with one cluster or none has no tiers to tell apart")
    func noTierWithoutASplit() {
        #expect(CPUClusters(performance: 8).tier(ofCore: 0) == nil)
        #expect(CPUClusters().tier(ofCore: 0) == nil)
    }

    @Test("the split label names each cluster present")
    func splitLabel() {
        #expect(CPUClusters(efficiency: 2, performance: 8).splitLabel == "2E/8P")
        #expect(CPUClusters(efficiency: 6, performance: 4, superCores: 2).splitLabel == "2S/4P/6E")
        #expect(CPUClusters(performance: 12, superCores: 6).splitLabel == "6S/12P")
        #expect(CPUClusters(performance: 8).splitLabel == nil)
    }

    @Test("a chip with Super and Efficiency cores maps, colours and labels both")
    func superAndEfficiency() {
        let c = CPUClusters.from(levels: [level("Super", 4), level("Efficiency", 6)])
        #expect(c == CPUClusters(efficiency: 6, superCores: 4))
        #expect([0, 5, 6, 9].map(c.tier(ofCore:)) == [.efficiency, .efficiency, .superCore, .superCore])
        #expect(c.splitLabel == "4S/6E")
    }

    private func rows(_ c: CPUClusters, superMHz: Double?) -> CPUClusters.ClockRows {
        c.clockRows(efficiencyMHz: 1000, performanceMHz: 3000, superMHz: superMHz)
    }

    @Test("a chip with a middle tier shows each cluster's own clock")
    func clockRowsWithMiddleTier() {
        #expect(rows(CPUClusters(efficiency: 6, performance: 4, superCores: 2), superMHz: 4000)
                == .init(efficiency: 1000, performance: 3000, superCores: 4000))
        #expect(rows(CPUClusters(performance: 12, superCores: 6), superMHz: 4000)
                == .init(efficiency: nil, performance: 3000, superCores: 4000))
    }

    @Test("without a middle tier the fast clock is named after the chip's fast cluster")
    func clockRowsWithoutMiddleTier() {
        #expect(rows(CPUClusters(efficiency: 2, performance: 8), superMHz: nil)
                == .init(efficiency: 1000, performance: 3000, superCores: nil))
        #expect(rows(CPUClusters(efficiency: 6, superCores: 4), superMHz: nil)
                == .init(efficiency: 1000, performance: nil, superCores: 3000))
    }

    @Test("one fast clock cannot be named when the chip has both Super and Performance cores")
    func clockRowsAmbiguousFastClock() {
        #expect(rows(CPUClusters(performance: 12, superCores: 6), superMHz: nil)
                == .init(efficiency: nil, performance: nil, superCores: nil))
    }

    @Test("a cluster the chip does not have gets no row")
    func clockRowsAbsentCluster() {
        #expect(rows(CPUClusters(efficiency: 6, superCores: 4), superMHz: 4000)
                == .init(efficiency: 1000, performance: nil, superCores: 4000))
        #expect(rows(CPUClusters(), superMHz: nil) == .init(efficiency: nil, performance: nil, superCores: nil))
    }
}
