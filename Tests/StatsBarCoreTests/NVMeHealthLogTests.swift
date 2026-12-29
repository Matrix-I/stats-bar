// NVMeHealthLogTests.swift — pins the byte offsets of the SSD health log. A wrong one still prints a
// believable temperature or total.

import Testing
@testable import StatsBarCore

@Suite("NVMe health log")
struct NVMeHealthLogTests {
    /// The page an APPLE SSD AP0256Z returned, with every neighbouring field filled in too, so that
    /// reading the wrong offset gives a wrong number rather than a zero.
    private func page(warning: UInt8 = 0, kelvin: UInt16 = 330, spare: UInt8 = 100, used: UInt8 = 3,
                      read: UInt64 = 59_734_721, written: UInt64 = 10_346_905) -> [UInt8] {
        var b = [UInt8](repeating: 0, count: 512)
        b[0] = warning
        b[1] = UInt8(kelvin & 0xff); b[2] = UInt8(kelvin >> 8)
        b[3] = spare
        b[4] = 99                                 // available spare threshold
        b[5] = used
        func put(_ v: UInt64, at offset: Int) {
            for i in 0..<8 { b[offset + i] = UInt8(truncatingIfNeeded: v >> UInt64(8 * i)) }
        }
        put(read, at: 32)
        put(written, at: 48)
        put(3_149_534, at: 64)                    // host read commands
        put(2_959_810, at: 80)                    // host write commands
        put(407, at: 96)                          // controller busy time
        put(218, at: 112)                         // power cycles
        put(1_432, at: 128)                       // power-on hours
        put(21, at: 144)                          // unsafe shutdowns
        return b
    }

    @Test("Decodes temperature, endurance and lifetime totals")
    func decodes() throws {
        let log = try #require(NVMeHealthLog(page()))
        #expect(roundedInt(try #require(log.temperatureC)) == 57)
        #expect(log.percentageUsed == 3)
        #expect(log.healthPercent == 97)
        #expect(log.lifetimeBytesRead == 30_584_177_152_000)
        #expect(log.lifetimeBytesWritten == 5_297_615_360_000)
    }

    @Test("Decodes power cycles, power-on hours and spare")
    func decodesSmart() throws {
        let log = try #require(NVMeHealthLog(page()))
        #expect(log.powerCycles == 218)
        #expect(log.powerOnHours == 1_432)
        #expect(log.availableSparePercent == 100)
        #expect(log.spareThresholdPercent == 99)
    }

    @Test("Spare is low below the drive's own threshold, not at it")
    func lowSpare() throws {
        #expect(try #require(NVMeHealthLog(page(spare: 99))).isSpareLow == false)
        #expect(try #require(NVMeHealthLog(page(spare: 98))).isSpareLow)
    }

    @Test("Every critical-warning bit is named, one without a meaning included", arguments: [
        (0, []), (0x01, ["Spare below threshold"]), (0x02, ["Temperature out of range"]),
        (0x04, ["Reliability degraded"]), (0x08, ["Read-only mode"]), (0x10, ["Backup failed"]),
        (0x20, ["Persistent memory read-only"]), (0x40, ["Unknown warning"]), (0x80, ["Unknown warning"]),
        (0x81, ["Spare below threshold", "Unknown warning"]),
    ] as [(UInt8, [String])])
    func criticalWarnings(byte: UInt8, expected: [String]) throws {
        #expect(try #require(NVMeHealthLog(page(warning: byte))).criticalWarnings == expected)
    }

    @Test("A drive past its rated endurance is at 0%, not below")
    func pastRating() throws {
        #expect(try #require(NVMeHealthLog(page(used: 130))).healthPercent == 0)
    }

    @Test("An implausible temperature is no reading", arguments: [0, 200, 500] as [UInt16])
    func implausibleTemperature(kelvin: UInt16) throws {
        #expect(try #require(NVMeHealthLog(page(kelvin: kelvin))).temperatureC == nil)
    }

    @Test("Totals too large for 64 bits saturate instead of trapping")
    func saturates() throws {
        #expect(try #require(NVMeHealthLog(page(read: .max))).lifetimeBytesRead == .max)
        var high = page()
        high[56] = 1                              // upper half of the 128-bit written count
        high[120] = 1                             // and of the power cycles
        let log = try #require(NVMeHealthLog(high))
        #expect(log.lifetimeBytesWritten == .max)
        #expect(log.powerCycles == .max)
    }

    @Test("A short page or an unfilled one is no reading, not a healthy drive")
    func unusablePages() {
        #expect(NVMeHealthLog([]) == nil)
        #expect(NVMeHealthLog(Array(page().prefix(511))) == nil)
        #expect(NVMeHealthLog([UInt8](repeating: 0, count: 512)) == nil)
    }
}
