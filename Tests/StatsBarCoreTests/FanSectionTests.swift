// FanSectionTests.swift — the Fans section stays while there is a fan to control, and only then.
//
// Both mistakes are silent. Hidden too often, it takes the way back to Auto with it while the fans are at
// Max. Shown too often, a MacBook Air gets a fan control for fans it does not have.

import Testing
@testable import StatsBarCore

@Suite("Fan section")
struct FanSectionTests {
    @Test("a Mac that says it has fans keeps the section when none can be read",
          arguments: [FanMode.auto, .max, .manual])
    func declaredButUnreadable(mode: FanMode) {
        #expect(FanSection.isShown(listed: 0, fanCount: 2, mode: mode))
    }

    @Test("a mode other than Auto keeps it, whatever the count says",
          arguments: [FanMode.max, .manual], [0, nil] as [Int?])
    func overridden(mode: FanMode, fanCount: Int?) {
        #expect(FanSection.isShown(listed: 0, fanCount: fanCount, mode: mode))
    }

    @Test("a Mac without fans, or one that does not say, shows nothing in Auto", arguments: [0, nil] as [Int?])
    func fanless(fanCount: Int?) {
        #expect(!FanSection.isShown(listed: 0, fanCount: fanCount, mode: .auto))
    }

    @Test("fans that were read are shown, also when the Mac does not say how many it has")
    func listedWithoutCount() {
        #expect(FanSection.isShown(listed: 2, fanCount: nil, mode: .auto))
    }

    @Test("the line stands in for the rows, so it is there only without them")
    func noteOnlyWithoutRows() {
        #expect(FanSection.note(listed: 0, message: nil) == FanSection.unreadable)
        #expect(FanSection.note(listed: 1, message: nil) == nil)
    }

    @Test("a message about something else does not replace the line")
    func unrelatedMessage() {
        #expect(FanSection.note(listed: 0, message: FanHeatLimit.reason) == FanSection.unreadable)
    }

    @Test("a refused Manual says it already, also with a return note added or removed again")
    func notSaidTwice() {
        let refusal = FanManual.unreadableReason
        let withNote = FanProtocol.adding(note: FanProtocol.stillReturning + "refused F0Md", to: refusal)
        for message in [refusal, withNote, FanProtocol.withoutReturnNote(withNote)] {
            #expect(FanSection.note(listed: 0, message: message) == nil)
        }
    }
}
