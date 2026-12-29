// DiskCounters.swift — the block-storage driver's "Statistics" dictionary turned into a value type.
//
// The driver counts from the moment it attached to the disk, which for the startup disk is boot. That
// makes the raw counters the "since startup" totals as they stand; the live rate is DiskActivity's job.

import Foundation

struct DiskCounters: Equatable {
    var bytesRead: UInt64
    var bytesWritten: UInt64

    init(bytesRead: UInt64, bytesWritten: UInt64) {
        self.bytesRead = bytesRead
        self.bytesWritten = bytesWritten
    }

    /// nil unless both counters are there. A missing one coerced to 0 would look like a disk nobody has
    /// written to, and would turn into a huge rate on the tick the key came back.
    init?(statistics: [String: Any]) {
        guard let read = statistics["Bytes (Read)"] as? NSNumber,
              let written = statistics["Bytes (Write)"] as? NSNumber else { return nil }
        self.init(bytesRead: read.uint64Value, bytesWritten: written.uint64Value)
    }
}
