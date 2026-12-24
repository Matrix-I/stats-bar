// FanManualTests.swift — Manual is sent only when it has a speed for every fan the Mac has.
//
// The list of fans stops at the first one the SMC does not answer for. A batch built from it alone left
// the rest on Auto, or still at Max, under a control that showed Manual.

import Testing
@testable import StatsBarCore

@Suite("Fan manual targets")
struct FanManualTests {
    @Test("a fan missing from the readings, with no chosen speed, refuses Manual")
    func missingFan() {
        #expect(FanManual.targets(chosen: [:], readings: [0: 2000], fanCount: 2) == nil)
    }

    @Test("a gap below the last fan refuses it too, although there are as many speeds as fans")
    func gap() {
        #expect(FanManual.targets(chosen: [0: 1500, 2: 1700], readings: [:], fanCount: 2) == nil)
    }

    @Test("a fan that cannot be read now keeps the speed chosen for it before")
    func chosenEarlier() {
        #expect(FanManual.targets(chosen: [0: 1500, 1: 1600], readings: [0: 2000], fanCount: 2)
                == [0: 1500, 1: 1600])
    }

    @Test("a chosen speed wins over the reading, and a fan without one starts where it spins")
    func merge() {
        #expect(FanManual.targets(chosen: [0: 1500], readings: [0: 2000, 1: 2300], fanCount: 2)
                == [0: 1500, 1: 2300])
    }

    @Test("an unknown number of fans refuses Manual, also when speeds were chosen before")
    func unknownCount() {
        #expect(FanManual.targets(chosen: [:], readings: [0: 2000], fanCount: nil) == nil)
        #expect(FanManual.targets(chosen: [0: 1500, 1: 1600], readings: [0: 2000, 1: 2300], fanCount: nil) == nil)
    }

    // Reachable with the control at Max: it stays on screen when the count reads 0 (FanSection).
    @Test("a count of zero refuses Manual, because there is nothing to send")
    func noFans() {
        #expect(FanManual.targets(chosen: [:], readings: [:], fanCount: 0) == nil)
    }
}
