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

    @Test("a completed return drops only its own part of the message")
    func returnNote() {
        #expect(FanProtocol.withoutReturnNote("F0Tg refused. " + stuck) == "F0Tg refused")
        #expect(FanProtocol.withoutReturnNote(stuck) == nil)
        #expect(FanProtocol.withoutReturnNote("F0Tg refused") == "F0Tg refused")
        #expect(FanProtocol.withoutReturnNote(nil) == nil)
    }
}
