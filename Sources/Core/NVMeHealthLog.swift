// NVMeHealthLog.swift — the SSD's own health record: the 512-byte SMART / Health Information log page
// every NVMe drive keeps, decoded by offset.
//
// Decoded from raw bytes rather than through Apple's NVMeSMARTData struct, because the header declaring
// it is not part of the IOKit module Swift imports. The offsets are the NVMe specification's (SMART /
// Health Information, log identifier 02h), and that layout is fixed for every NVMe drive.

import Foundation

struct NVMeHealthLog: Equatable {
    static let byteCount = 512

    /// nil when the drive reports nothing plausible.
    let temperatureC: Double?
    /// The drive's own estimate of how much of its rated endurance is spent. May pass 100: the
    /// specification lets it run on to 255 for a drive that outlives its rating.
    let percentageUsed: Int
    /// Over the drive's whole life, not since boot.
    let lifetimeBytesRead: UInt64
    let lifetimeBytesWritten: UInt64
    let powerCycles: UInt64
    let powerOnHours: UInt64
    /// What the drive is warning about, in words; empty when it is not.
    let criticalWarnings: [String]
    /// Spare blocks left to replace worn ones, and the level below which the drive says to worry.
    let availableSparePercent: Int
    let spareThresholdPercent: Int

    /// What is left of the rated endurance, 0…100 — the figure other tools label Health.
    var healthPercent: Int { max(0, 100 - percentageUsed) }

    var isSpareLow: Bool { availableSparePercent < spareThresholdPercent }

    /// nil for anything but a whole log page, and for a page of zeroes: a read that reports success
    /// without filling the buffer would otherwise come out as a new drive in perfect health.
    init?(_ bytes: [UInt8]) {
        guard bytes.count == Self.byteCount, bytes.contains(where: { $0 != 0 }) else { return nil }
        // Kelvin, two bytes, little-endian.
        let kelvin = Int(bytes[1]) | Int(bytes[2]) << 8
        let celsius = Double(kelvin) - 273.15
        temperatureC = (celsius > 0 && celsius < 150) ? celsius : nil
        criticalWarnings = Self.warnings(bytes[0])
        availableSparePercent = Int(bytes[3])
        spareThresholdPercent = Int(bytes[4])
        percentageUsed = Int(bytes[5])
        lifetimeBytesRead = Self.dataUnits(bytes, at: 32)
        lifetimeBytesWritten = Self.dataUnits(bytes, at: 48)
        powerCycles = Self.count(bytes, at: 112)
        powerOnHours = Self.count(bytes, at: 128)
    }

    /// One phrase per bit of the critical-warning byte. A bit the specification has not given a meaning
    /// still gets one: leaving it out would show "None" for a drive that is warning about something.
    private static func warnings(_ byte: UInt8) -> [String] {
        let known = ["Spare below threshold", "Temperature out of range", "Reliability degraded",
                     "Read-only mode", "Backup failed", "Persistent memory read-only"]
        let named = known.indices.filter { byte & (1 << UInt8($0)) != 0 }.map { known[$0] }
        return byte >> UInt8(known.count) == 0 ? named : named + ["Unknown warning"]
    }

    /// A 16-byte little-endian count. Saturates instead of trapping or dropping the upper half: it is the
    /// drive that fills the field in.
    private static func count(_ bytes: [UInt8], at offset: Int) -> UInt64 {
        func word(_ start: Int) -> UInt64 {
            (0..<8).reduce(0) { $0 | UInt64(bytes[start + $1]) << UInt64(8 * $1) }
        }
        return word(offset + 8) == 0 ? word(offset) : .max
    }

    /// A count of "data units", each one thousand 512-byte blocks, as bytes.
    private static func dataUnits(_ bytes: [UInt8], at offset: Int) -> UInt64 {
        let (value, overflow) = count(bytes, at: offset).multipliedReportingOverflow(by: 512_000)
        return overflow ? .max : value
    }
}
