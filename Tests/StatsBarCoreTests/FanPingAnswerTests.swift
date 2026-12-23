// FanPingAnswerTests.swift — whether a plain Auto in the popover is the truth.
//
// The helper keeps trying to return a fan that refused, but the app only hears of it by asking. After
// sleep or a relaunch the control shows Auto with nothing under it, so an answer that is dropped here
// leaves a fan at a fixed speed with nobody told.

import Testing
@testable import StatsBarCore

@Suite("Fan ping answers")
struct FanPingAnswerTests {
    private let stuck = FanProtocol.stillReturning + "the SMC rejected the write to F0Md"
    private let lost = HelperError(description: "The fan helper did not answer.")

    @Test("a plain Auto learns that a fan is still being returned")
    func autoHearsOfRefusal() {
        #expect(FanPingAnswer.decide(.success(.error(stuck)), control: .auto, message: nil) == .stillReturning(stuck))
    }

    @Test("a plain Auto stays as it is when all is well, or when the helper cannot say")
    func autoStaysQuiet() {
        // The check runs on every wake and every opened popover, so any line here would be a flash.
        #expect(FanPingAnswer.decide(.success(.error(FanProtocol.notOverridden)), control: .auto, message: nil) == .nothing)
        #expect(FanPingAnswer.decide(.failure(lost), control: .auto, message: nil) == .nothing)
    }

    @Test("a plain Auto loses a note about a return that has completed since, and nothing else")
    func autoDropsStaleNote() {
        // Left when a command failed and the connection was lost before the follow-up Auto was answered.
        let back = Result<FanReply, HelperError>.success(.error(FanProtocol.notOverridden))
        #expect(FanPingAnswer.decide(back, control: .auto, message: "F0Tg refused. " + stuck) == .fellBack("F0Tg refused"))
        #expect(FanPingAnswer.decide(back, control: .auto, message: stuck) == .fellBack(nil))
        #expect(FanPingAnswer.decide(back, control: .auto, message: "Cancelled.") == .nothing)
    }

    @Test("a fan held behind a control that shows Auto is let go", arguments: [
        FanPingAnswer.Control.auto, .awaitingAuto,
    ])
    func heldBehindAuto(control: FanPingAnswer.Control) {
        #expect(FanPingAnswer.decide(.success(.ok), control: control, message: nil) == .sendAuto)
    }

    @Test("no late answer touches a mode the user has just picked", arguments: [
        FanReply.ok, .error(FanProtocol.notOverridden), .error("Still trying"), .version("1"),
    ])
    func applyingIsLeftAlone(reply: FanReply) {
        // "ok" matters most: between two `set` commands it is the new Manual that the helper holds.
        #expect(FanPingAnswer.decide(.success(reply), control: .applying, message: nil) == .nothing)
        #expect(FanPingAnswer.decide(.failure(lost), control: .applying, message: nil) == .nothing)
    }

    @Test("the message leaves when the fans are back")
    func awaitingEnds() {
        #expect(FanPingAnswer.decide(.success(.error(FanProtocol.notOverridden)), control: .awaitingAuto, message: nil) == .fellBack(nil))
        #expect(FanPingAnswer.decide(.success(.error(stuck)), control: .awaitingAuto, message: nil) == .stillReturning(stuck))
        #expect(FanPingAnswer.decide(.failure(lost), control: .awaitingAuto, message: nil) == .fellBack(lost.description))
    }

    @Test("the reason for going back outlives the wait for a fan that refuses")
    func reasonSurvivesWait() {
        let reason = FanHeatLimit.reason
        let waiting = FanProtocol.adding(note: stuck, to: reason)
        #expect(waiting == reason + ". " + stuck)
        #expect(FanProtocol.adding(note: stuck, to: waiting) == waiting)
        #expect(FanProtocol.adding(note: stuck, to: nil) == stuck)
        #expect(FanProtocol.adding(note: stuck, to: "It did not answer.") == "It did not answer. " + stuck)

        let back = Result<FanReply, HelperError>.success(.error(FanProtocol.notOverridden))
        #expect(FanPingAnswer.decide(back, control: .awaitingAuto, message: waiting) == .fellBack(reason))
        #expect(FanPingAnswer.decide(.failure(lost), control: .awaitingAuto, message: waiting) == .fellBack(reason))
        #expect(FanPingAnswer.decide(.failure(lost), control: .awaitingAuto, message: stuck) == .fellBack(lost.description))
    }

    @Test("a new reason keeps the note about a fan that is still stuck")
    func newReasonKeepsNote() {
        let reason = FanHeatLimit.reason
        #expect(FanProtocol.replacingReason(of: stuck, with: reason) == reason + ". " + stuck)
        #expect(FanProtocol.replacingReason(of: "F0Tg refused. " + stuck, with: reason) == reason + ". " + stuck)
        #expect(FanProtocol.replacingReason(of: "F0Tg refused", with: reason) == reason)
        #expect(FanProtocol.replacingReason(of: nil, with: reason) == reason)
    }

    @Test("Max and Manual go on while the helper holds the fans, and fall back with a reason otherwise")
    func overriding() {
        #expect(FanPingAnswer.decide(.success(.ok), control: .overriding, message: nil) == .nothing)
        #expect(FanPingAnswer.decide(.success(.error(FanProtocol.notOverridden)), control: .overriding, message: nil)
                == .fellBack("The fans went back to automatic control."))
        #expect(FanPingAnswer.decide(.success(.error(stuck)), control: .overriding, message: nil) == .stillReturning(stuck))
        #expect(FanPingAnswer.decide(.success(.version("1")), control: .overriding, message: nil)
                == .fellBack("Unexpected reply: version 1"))
        #expect(FanPingAnswer.decide(.failure(lost), control: .overriding, message: nil) == .fellBack(lost.description))
    }

    @Test("falling back from Max does not blame an old refusal of Manual")
    func overridingDropsOldReason() {
        // Shown under Max since Manual was refused; the heat may be long gone when the fans go back.
        let old = FanHeatLimit.reason
        func decide(_ answer: Result<FanReply, HelperError>) -> FanPingAnswer {
            FanPingAnswer.decide(answer, control: .overriding, message: old)
        }
        #expect(decide(.success(.ok)) == .nothing)
        #expect(decide(.success(.error(FanProtocol.notOverridden))) == .fellBack("The fans went back to automatic control."))
        #expect(decide(.success(.error(stuck))) == .stillReturning(stuck))
        #expect(decide(.success(.version("1"))) == .fellBack("Unexpected reply: version 1"))
        #expect(decide(.failure(lost)) == .fellBack(lost.description))
    }

    @Test("waiting for a fan carries the reason along, and is not announced again with every ping")
    func waitingMessage() {
        let reason = FanHeatLimit.reason
        let waiting = reason + ". " + stuck
        let answer = Result<FanReply, HelperError>.success(.error(stuck))
        #expect(FanPingAnswer.decide(answer, control: .awaitingAuto, message: reason) == .stillReturning(waiting))
        #expect(FanPingAnswer.decide(answer, control: .awaitingAuto, message: waiting) == .nothing)
        #expect(FanPingAnswer.decide(answer, control: .auto, message: waiting) == .stillReturning(waiting))
    }

    @Test("a completed return drops only its own part of the message")
    func returnNote() {
        #expect(FanProtocol.withoutReturnNote("F0Tg refused. " + stuck) == "F0Tg refused")
        #expect(FanProtocol.withoutReturnNote(stuck) == nil)
        #expect(FanProtocol.withoutReturnNote("F0Tg refused") == "F0Tg refused")
        #expect(FanProtocol.withoutReturnNote(nil) == nil)
    }
}

@Suite("Connection line after the popover closes")
struct FanConnectionLineTests {
    private let answered = Result<FanReply, HelperError>.success(.version(FanProtocol.version))
    private let silent = Result<FanReply, HelperError>.failure(HelperError(description: HelperError.noAnswer))

    @Test("a line about the connection leaves once the helper answers again", arguments: [
        HelperError.lostConnection, HelperError.noAnswer, HelperError.notRunning, HelperError.noSocket,
        // What is left of it after a return note was added to it and has gone again.
        String(HelperError.lostConnection.dropLast()),
    ])
    func connectionLineLeaves(line: String) {
        #expect(FanProtocol.messageAfterClose(line, answer: answered) == nil)
    }

    @Test("it stays while the helper does not answer")
    func staysWhileSilent() {
        #expect(FanProtocol.messageAfterClose(HelperError.lostConnection, answer: silent) == HelperError.lostConnection)
    }

    @Test("every other line stays", arguments: [
        "the SMC rejected the write to F0Tg", FanHeatLimit.reason, "Unexpected reply: ok",
        "The fans went back to automatic control.",
        FanProtocol.stillReturning + "the SMC rejected the write to F0Md",
        FanProtocol.adding(note: FanProtocol.stillReturning + "F0Md", to: HelperError.lostConnection),
    ])
    func otherLinesStay(line: String) {
        #expect(FanProtocol.messageAfterClose(line, answer: answered) == line)
    }

    @Test("no line stays no line")
    func nothingToClear() {
        #expect(FanProtocol.messageAfterClose(nil, answer: answered) == nil)
    }
}
