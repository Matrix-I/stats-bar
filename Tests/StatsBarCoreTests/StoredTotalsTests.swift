// StoredTotalsTests.swift — the Network totals that outlive the app. What is read back is whatever is in
// the defaults, and what is written is written every half minute at most.

import Foundation
import Testing
@testable import StatsBarCore

@Suite("Stored totals")
struct StoredTotalsTests {

    private let start = ContinuousClock.now

    @Test("a stored byte count is read back as it is")
    func validBytes() {
        #expect(StoredTotals.bytes(NSNumber(value: 123)) == 123)
        #expect(StoredTotals.bytes(NSNumber(value: UInt64(9_000_000_000_000))) == 9_000_000_000_000)
    }

    @Test("a missing, negative or non-numeric value is zero")
    func invalidBytes() {
        for stored: Any? in [nil, NSNumber(value: -1), NSNumber(value: -5.5), NSNumber(value: Double.nan),
                             NSNumber(value: Double.infinity), "12", Date()] {
            #expect(StoredTotals.bytes(stored) == 0, "\(String(describing: stored))")
        }
    }

    @Test("the reset time is a date or nothing")
    func resetDate() {
        let date = Date(timeIntervalSince1970: 1_000)
        #expect(StoredTotals.date(date) == date)
        #expect(StoredTotals.date("yesterday") == nil)
        #expect(StoredTotals.date(nil) == nil)
    }

    private let stored = NetworkTotals(download: 100, upload: 50)
    private let more = NetworkTotals(download: 200, upload: 60)

    @Test("unchanged totals are not written again")
    func unchanged() {
        var throttle = TotalsWriteThrottle(stored: stored)
        let written = throttle.shouldWrite(stored, at: start)
        #expect(!written)
    }

    @Test("changing totals are written at most every 30 s")
    func throttled() {
        var throttle = TotalsWriteThrottle(stored: stored)
        let first = throttle.shouldWrite(more, at: start)
        let later = NetworkTotals(download: 300, upload: 70)
        let early = throttle.shouldWrite(later, at: start + .seconds(29))
        let due = throttle.shouldWrite(later, at: start + .seconds(30))
        #expect([first, early, due] == [true, false, true])
    }

    @Test("a reset or a quit writes at once, and the half minute starts again from there")
    func forced() {
        var throttle = TotalsWriteThrottle(stored: stored)
        let first = throttle.shouldWrite(more, at: start)
        let zero = NetworkTotals(download: 0, upload: 0)
        let reset = throttle.shouldWrite(zero, at: start + .seconds(1), force: true)
        let tooSoon = throttle.shouldWrite(more, at: start + .seconds(2))
        let quit = throttle.shouldWrite(zero, at: start + .seconds(2), force: true)
        #expect([first, reset, tooSoon, quit] == [true, true, false, true])
    }
}
