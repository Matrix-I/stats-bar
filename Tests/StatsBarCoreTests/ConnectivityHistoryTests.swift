// ConnectivityHistoryTests.swift — the grid of probe results. What it must never do is colour a probe
// that was not sent as an outage.

import Testing
@testable import StatsBarCore

@Suite("Connectivity history")
struct ConnectivityHistoryTests {

    @Test("Before the first probe every square is empty")
    func empty() {
        let h = ConnectivityHistory()
        #expect(h.cells == [Bool?](repeating: nil, count: 90))
        #expect(h.spokenSummary == "no checks yet")
    }

    @Test("Results fill from the end, the newest last")
    func fillsFromTheEnd() {
        var h = ConnectivityHistory()
        h.append(true)
        h.append(false)
        #expect(h.cells.count == 90)
        #expect(h.cells.suffix(3) == [nil, true, false])
        #expect(h.spokenSummary == "1 of 2 checks answered")
    }

    @Test("A full grid drops the oldest result")
    func dropsTheOldest() {
        var h = ConnectivityHistory()
        h.append(false)
        for _ in 0..<90 { h.append(true) }
        #expect(h.cells == [Bool?](repeating: true, count: 90))
    }
}
