// DiskCountersTests.swift — pins the driver keys the disk totals are read from.

import Foundation
import Testing
@testable import StatsBarCore

@Suite("Disk counters")
struct DiskCountersTests {
    @Test("Reads the driver's byte counters, not its operation counts")
    func parses() {
        // A trimmed copy of a real IOBlockStorageDriver dictionary.
        let c = DiskCounters(statistics: [
            "Operations (Read)": NSNumber(value: 3_149_534), "Operations (Write)": NSNumber(value: 2_959_810),
            "Bytes (Read)": NSNumber(value: 191_660_711_936 as UInt64),
            "Bytes (Write)": NSNumber(value: 85_539_721_216 as UInt64),
        ])
        #expect(c == DiskCounters(bytesRead: 191_660_711_936, bytesWritten: 85_539_721_216))
    }

    @Test("A missing or wrong-typed counter is no reading, not a zero")
    func missingKey() {
        #expect(DiskCounters(statistics: ["Bytes (Read)": NSNumber(value: 1)]) == nil)
        #expect(DiskCounters(statistics: ["Bytes (Write)": NSNumber(value: 1)]) == nil)
        #expect(DiskCounters(statistics: ["Bytes (Read)": "1", "Bytes (Write)": NSNumber(value: 1)]) == nil)
    }
}
