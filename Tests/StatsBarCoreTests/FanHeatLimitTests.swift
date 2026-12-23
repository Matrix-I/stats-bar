// FanHeatLimitTests.swift — a fan the user slowed down must not stay slow on a hot Mac.
//
// The mistakes worth guarding against pull in opposite directions: a Manual that slips through because
// its commands were still under way, and a Max that is taken away by the very rule meant to cool the Mac.

import Foundation
import Testing
@testable import StatsBarCore

@Suite("Fan heat limit")
struct FanHeatLimitTests {
    private func hot(_ event: FanHeatLimit.Event, shown: FanMode, underWay: [FanMode] = []) -> FanHeatLimit.Action {
        FanHeatLimit.decide(event, shown: shown, underWay: underWay, tooHot: true)
    }

    @Test("macOS's two upper thermal states are too hot, the lower two are not", arguments: [
        (ProcessInfo.ThermalState.nominal, false), (.fair, false), (.serious, true), (.critical, true),
    ])
    func states(state: ProcessInfo.ThermalState, expected: Bool) {
        #expect(FanHeatLimit.isTooHot(state) == expected)
    }

    @Test("Manual ends when the Mac gets too hot")
    func manualEnds() {
        #expect(hot(.stateRead, shown: .manual) == .returnToAuto)
        #expect(hot(.stateRead, shown: .manual, underWay: [.manual]) == .returnToAuto)
    }

    @Test("Max and Auto are left alone", arguments: [FanMode.max, .auto])
    func othersStay(mode: FanMode) {
        #expect(hot(.stateRead, shown: mode) == .goOn)
        #expect(hot(.wanted(mode), shown: .manual) == .goOn)
        #expect(hot(.applied(mode), shown: .auto) == .goOn)
    }

    @Test("choosing Manual on a hot Mac changes nothing", arguments: [FanMode.auto, .max])
    func manualRefused(shown: FanMode) {
        // From Max in particular: a refusal that went to Auto would take the cooling away.
        #expect(hot(.wanted(.manual), shown: shown) == .refuse)
    }

    @Test("a slider moved on a hot Mac ends Manual instead of setting a speed")
    func sliderEndsManual() {
        #expect(hot(.wanted(.manual), shown: .manual) == .returnToAuto)
    }

    @Test("a Manual that was under way when the Mac got too hot does not stay", arguments: [
        FanMode.auto, .manual,
    ])
    func manualUnderWay(shown: FanMode) {
        #expect(hot(.applied(.manual), shown: shown) == .returnToAuto)
    }

    @Test("a Manual that was under way behind Max gives way to Max, not to Auto")
    func manualUnderWayFromMax() {
        // The fans it slowed down were at their ceilings before, and the control still says so.
        #expect(hot(.applied(.manual), shown: .max) == .returnToMax)
    }

    @Test("a Max already on its way is not followed by an Auto", arguments: [
        FanHeatLimit.Event.stateRead, .wanted(.manual), .applied(.manual),
    ])
    func maxUnderWay(event: FanHeatLimit.Event) {
        #expect(hot(event, shown: .manual, underWay: [.manual, .max]) == .leaveToMax)
    }

    @Test("nothing is limited while the Mac is cool", arguments: [
        FanHeatLimit.Event.stateRead, .wanted(.manual), .applied(.manual),
    ])
    func cool(event: FanHeatLimit.Event) {
        #expect(FanHeatLimit.decide(event, shown: .manual, underWay: [], tooHot: false) == .goOn)
    }
}
