// ConnectivityHistory.swift — whether each of the last reachability probes got an answer: the grid of
// squares in the Network popover.
//
// The probe runs only while that popover is open (NetworkProbePolicy), so this is a count of probes and
// not a stretch of time, and most of the grid is empty the first times it is opened. An empty square is
// nil, never false: a probe that was not sent is not an outage.

import Foundation

struct ConnectivityHistory: Equatable {
    static let columns = 30
    static let rows = 3
    static var capacity: Int { columns * rows }

    /// Oldest first. Never longer than `capacity`.
    private(set) var results: [Bool] = []

    mutating func append(_ reachable: Bool) {
        results.append(reachable)
        if results.count > Self.capacity { results.removeFirst(results.count - Self.capacity) }
    }

    /// Exactly `capacity` squares in reading order, the newest last.
    var cells: [Bool?] {
        [Bool?](repeating: nil, count: Self.capacity - results.count) + results.map(Optional.some)
    }

    var spokenSummary: String {
        guard !results.isEmpty else { return "no checks yet" }
        return "\(results.filter { $0 }.count) of \(results.count) checks answered"
    }
}
