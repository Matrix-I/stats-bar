// DiskInfo.swift — the startup disk's snapshot: how full it is, how fast it is moving, and what the SSD
// says about its own health. Populated by DiskReader; the arithmetic is in Sources/Core.

import Foundation
import AppKit

/// One row of the Disk popover's TOP PROCESSES table.
struct DiskProcess: Identifiable {
    let pid: Int
    let name: String
    let icon: NSImage?
    let readRate: Double    // bytes per second
    let writeRate: Double
    var id: Int { pid }
}

struct DiskInfo {
    /// nil until the first read lands, which is not the same as an empty disk.
    var capacity: DiskCapacity?
    /// The driver's counters, which start at boot. nil when there is no driver to ask.
    var counters: DiskCounters?
    var activity = DiskActivity()
    /// nil on a drive that keeps no NVMe health log, such as a SATA SSD or a hard disk, and when the last
    /// read failed: an old temperature would pass for the current one.
    var health: NVMeHealthLog?
    /// "APFS", and how the drive is attached: "Apple Fabric", "PCI-Express", "USB". nil when macOS does
    /// not say.
    var fileSystem: String?
    var connection: String?

    /// The busiest processes, popover-only. Empty means nothing is moving data once
    /// `processesMeasured` is true, and "not measured yet" before that.
    var topProcesses: [DiskProcess] = []
    var processesMeasured = false
}
