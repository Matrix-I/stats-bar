// LoadAverages.swift — the 1-, 5- and 15-minute load averages, raw and per core.
//
// The raw figure is what `uptime`, Activity Monitor and Stats print, so it is the big number. It is also
// unreadable without the core count: 8.0 is full use of an 8-core Mac and twice what a 4-core one can
// do. So the popover gives the per-core figure, labelled as such, in the tooltip of each, and VoiceOver
// speaks it.

import Foundation

struct LoadAverages: Equatable {
    let raw: [Double]
    let perCore: [Double]

    /// Nil unless there are exactly three averages and at least one core to divide by.
    init?(raw: [Double], cores: Int) {
        guard raw.count == 3, cores > 0 else { return nil }
        self.raw = raw
        perCore = raw.map { $0 / Double(cores) }
    }
}
