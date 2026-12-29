// DiskCapacityTests.swift — pins which "free" figure is used and what happens when one is missing.

import Testing
@testable import StatsBarCore

@Suite("Disk capacity")
struct DiskCapacityTests {
    @Test("Free is the figure Finder shows, purgeable space included")
    func prefersImportantUsage() throws {
        // Read off a 245 GB Mac whose Finder said 80.6 GB available while df said 78.6.
        let c = try #require(DiskCapacity(total: 245_054_767_104, available: 78_557_790_208,
                                          importantUsage: 80_582_142_584))
        #expect(c.free == 80_582_142_584)
        #expect(c.used == 164_472_624_520)
        #expect(roundedInt(c.usagePercent) == 67)
    }

    @Test("A volume that does not answer the important-usage key is not drawn as full",
          arguments: [Int64?.none, 0])
    func fallsBackToAvailable(importantUsage: Int64?) throws {
        let c = try #require(DiskCapacity(total: 1000, available: 400, importantUsage: importantUsage))
        #expect(c.free == 400)
        #expect(c.used == 600)
    }

    @Test("Free above total is clamped, not subtracted into a crash")
    func clampsFree() throws {
        let c = try #require(DiskCapacity(total: 1000, available: 900, importantUsage: 1200))
        #expect(c.free == 1000)
        #expect(c.used == 0)
        #expect(c.usedFraction == 0)
    }

    @Test("A disk that really is full reads 100%")
    func fullDisk() throws {
        let c = try #require(DiskCapacity(total: 1000, available: 0, importantUsage: 0))
        #expect(c.usagePercent == 100)
    }

    @Test("No size, or no free figure, is no reading rather than 0%")
    func missingFigures() {
        #expect(DiskCapacity(total: nil, available: 1, importantUsage: 1) == nil)
        #expect(DiskCapacity(total: 0, available: 0, importantUsage: 0) == nil)
        #expect(DiskCapacity(total: 1000, available: nil, importantUsage: nil) == nil)
        #expect(DiskCapacity(total: 1000, available: -1, importantUsage: nil) == nil)
    }
}
