// RateHistoryTests.swift — the two-way network chart. A half that is drawn upside down, or against the
// other half's peak, still looks like a chart, so only the coordinates can say it is wrong.

import Testing
import CoreGraphics
@testable import StatsBarCore

@Suite("Rate history")
struct RateHistoryTests {
    private let second: UInt64 = 1_000_000_000

    private func history(_ pairs: [(up: Double, down: Double)], capacity: Int = 2) -> RateHistory {
        var h = RateHistory(capacity: capacity)
        for (i, p) in pairs.enumerated() {
            h.append(upload: p.up, download: p.down, atNanoseconds: UInt64(i + 1) * second)
        }
        return h
    }

    @Test("Upload rises from the centre line and its peak touches the top edge")
    func uploadRises() {
        let h = history([(0, 0), (500, 0)])
        #expect(h.uploadPoints(width: 100, height: 80) == [CGPoint(x: 0, y: 40), CGPoint(x: 100, y: 0)])
    }

    @Test("Download falls from the centre line and its peak touches the bottom edge")
    func downloadFalls() {
        let h = history([(0, 0), (0, 500)])
        #expect(h.downloadPoints(width: 100, height: 80) == [CGPoint(x: 0, y: 40), CGPoint(x: 100, y: 80)])
    }

    @Test("Each half is scaled to its own peak")
    func halvesHaveTheirOwnScale() {
        let h = history([(1, 1_000_000), (2, 500_000)])
        #expect(h.uploadPoints(width: 100, height: 80).map(\.y) == [20, 0])
        #expect(h.downloadPoints(width: 100, height: 80).map(\.y) == [80, 60])
    }

    @Test("A rate that cannot be drawn is refused on both sides, so the halves stay in step")
    func halvesStayAligned() {
        let h = history([(1, 1), (.nan, 2), (3, .infinity), (4, 4)], capacity: 10)
        #expect(h.upload.samples == [1, 4])
        #expect(h.download.samples == [1, 4])
    }

    @Test("A silent link draws nothing rather than dividing by a peak of zero")
    func silentLink() {
        let h = history([(0, 0), (0, 0)])
        #expect(h.uploadPoints(width: 100, height: 80).isEmpty)
        #expect(h.downloadPoints(width: 100, height: 80).isEmpty)
    }

    @Test("VoiceOver hears rates, not percentages")
    func spoken() {
        #expect(history([(1_000, 2_000), (3_000, 4_000)]).spokenSummary
            == "upload latest 3 KB/s, average 2 KB/s, highest 3 KB/s; "
             + "download latest 4 KB/s, average 3 KB/s, highest 4 KB/s")
    }
}
