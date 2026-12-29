// DiskCapacity.swift — how full the startup disk is, from the volume figures macOS hands out.
//
// macOS gives two different answers to "how much is free". The plain one (df, volumeAvailableCapacity)
// counts only blocks nobody holds. The other, volumeAvailableCapacityForImportantUsage, adds the
// purgeable space macOS would clear when something needs it, and is the figure Finder shows. On the
// machine this was written on they were 78.6 GB and 80.6 GB. The second is used here, so the panel
// agrees with Finder.

import Foundation

struct DiskCapacity: Equatable {
    let total: UInt64
    let free: UInt64

    /// nil when there is no usable reading: a disk of unknown size has no percentage, and 0% would read
    /// as an empty disk.
    ///
    /// `importantUsage` falls back to `available` when it is missing or 0. A volume that does not support
    /// the key reports 0 rather than failing, which would draw a disk with room on it as 100% full.
    init?(total: Int64?, available: Int64?, importantUsage: Int64?) {
        guard let total, total > 0 else { return nil }
        let important = importantUsage.flatMap { $0 > 0 ? $0 : nil }
        guard let free = important ?? available, free >= 0 else { return nil }
        self.total = UInt64(total)
        // Clamped because `used` subtracts it: the two figures come from different services, and an
        // unsigned subtraction below zero is a crash.
        self.free = UInt64(min(free, total))
    }

    var used: UInt64 { total - free }
    var usedFraction: Double { Double(used) / Double(total) }
    var usagePercent: Double { usedFraction * 100 }
}
