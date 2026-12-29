// StoredTotals.swift — keeping the Network popover's totals across launches: what is accepted back from
// the defaults, and how often they are written. Bytes moved while StatsBar is not running are not
// counted: the totals go on from where they were stored.

import Foundation

struct NetworkTotals: Equatable {
    var download: UInt64
    var upload: UInt64
}

/// Reading back what the defaults hold, which anything may have written.
enum StoredTotals {
    /// A missing, negative or non-numeric value is zero.
    static func bytes(_ stored: Any?) -> UInt64 {
        guard let number = stored as? NSNumber else { return 0 }
        let value = number.doubleValue
        // NaN fails both comparisons; the upper bound is past UInt64.
        guard value >= 0, value < 0x1p64 else { return 0 }
        return number.uint64Value
    }

    static func date(_ stored: Any?) -> Date? { stored as? Date }
}

/// The totals move every second while there is traffic; the defaults are written every half minute at
/// most, except for a reset and a quit.
struct TotalsWriteThrottle {
    static let interval: Duration = .seconds(30)

    private var written: NetworkTotals
    private var writtenAt: ContinuousClock.Instant?

    init(stored: NetworkTotals) { written = stored }

    /// True when `totals` are to be written now; the caller then writes them.
    mutating func shouldWrite(_ totals: NetworkTotals, at now: ContinuousClock.Instant,
                              force: Bool = false) -> Bool {
        if !force {
            guard totals != written else { return false }
            if let writtenAt, writtenAt.duration(to: now) < Self.interval { return false }
        }
        written = totals
        writtenAt = now
        return true
    }
}
