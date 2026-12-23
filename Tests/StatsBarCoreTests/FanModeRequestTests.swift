// FanModeRequestTests.swift — the mode chosen last is the one the fans end up in.
//
// Every case here is a second choice made before the first one was answered. Getting it wrong shows as a
// click that did nothing, or as a control in Manual with one fan still on Auto.

import Testing
@testable import StatsBarCore

@Suite("Fan mode request")
struct FanModeRequestTests {
    private let ok = Result<FanReply, HelperError>.success(.ok)
    private let slow0 = FanCommand.set(fan: 0, rpm: 1500)
    private let slow1 = FanCommand.set(fan: 1, rpm: 1600)

    /// Manual for two fans, with the first command on its way.
    private func manualUnderWay() -> FanModeRequest {
        var request = FanModeRequest()
        #expect(request.choose(.manual, commands: [slow0, slow1]) == .send(slow0))
        return request
    }

    @Test("commands go out one at a time, and the mode counts once all are answered")
    func inOrder() {
        var request = manualUnderWay()
        #expect(request.underWay == .manual)
        #expect(request.answered(ok) == .send(slow1))
        #expect(request.answered(ok) == .applied(.manual, note: nil))
        #expect(request.underWay == nil)
    }

    @Test("Auto is a new choice while Max is under way, although the control still shows Auto")
    func autoDuringMax() {
        var request = FanModeRequest()
        #expect(request.latest(shown: .auto) == .auto)
        #expect(request.choose(.max, commands: [.max]) == .send(.max))
        #expect(request.latest(shown: .auto) == .max)
        request.drop()
        #expect(request.latest(shown: .auto) == .auto)
        #expect(request.answered(ok) == .wait)
    }

    @Test("nothing of a Manual is sent after an Auto that came between its commands")
    func autoDuringManual() {
        var request = manualUnderWay()
        request.drop()
        #expect(request.answered(ok) == .wait)
        #expect(request.underWay == nil)
    }

    @Test("a late answer to Manual does not replace the Max chosen after it", arguments: [
        Result<FanReply, HelperError>.success(.ok), .success(.error("refused")),
        .failure(HelperError(description: "gone")),
    ])
    func maxDuringManual(late: Result<FanReply, HelperError>) {
        var request = manualUnderWay()
        #expect(request.choose(.max, commands: [.max]) == .wait)
        #expect(request.answered(late) == .send(.max))
        #expect(request.answered(ok) == .applied(.max, note: nil))
    }

    @Test("a choice made after an Auto still waits for the answer from before it")
    func maxAfterAutoDuringManual() {
        var request = manualUnderWay()
        request.drop()
        #expect(request.choose(.max, commands: [.max]) == .wait)
        #expect(request.answered(ok) == .send(.max))
    }

    @Test("a failure ends the request with its reason", arguments: [
        (Result<FanReply, HelperError>.success(.error("refused")), "refused"),
        (.success(.version("1")), "Unexpected reply: version 1"),
        (.failure(HelperError(description: "gone")), "gone"),
    ])
    func failure(answer: Result<FanReply, HelperError>, reason: String) {
        var request = manualUnderWay()
        #expect(request.answered(answer) == .failed(reason))
        #expect(request.underWay == nil)
        // The next choice does not wait for anything.
        #expect(request.choose(.max, commands: [.max]) == .send(.max))
    }

    @Test("a slider moved during Manual replaces that fan's speed and keeps the other fan's command")
    func sliderDuringManual() {
        var request = FanModeRequest()
        _ = request.choose(.manual, commands: [slow0, slow1, .set(fan: 2, rpm: 1700)])
        #expect(request.adjust(fan: 1, rpm: 3000) == .wait)
        #expect(request.answered(ok) == .send(.set(fan: 2, rpm: 1700)))
        #expect(request.answered(ok) == .send(.set(fan: 1, rpm: 3000)))
        #expect(request.answered(ok) == .applied(.manual, note: nil))
    }

    @Test("a slider moved while another one is on its way does not hide that one's failure")
    func twoSliders() {
        var request = FanModeRequest()
        #expect(request.adjust(fan: 0, rpm: 3000) == .send(.set(fan: 0, rpm: 3000)))
        #expect(request.adjust(fan: 1, rpm: 3000) == .wait)
        #expect(request.answered(.success(.error("refused"))) == .failed("refused"))
    }

    // MARK: - With the heat limit

    private func hot(_ event: FanHeatLimit.Event, shown: FanMode, _ request: FanModeRequest) -> FanHeatLimit.Action {
        FanHeatLimit.decide(event, shown: shown, underWay: request.underWay.map { [$0] } ?? [], tooHot: true)
    }

    @Test("on a hot Mac a Max that took over from Manual is left alone")
    func hotMaxDuringManual() {
        var request = manualUnderWay()
        _ = request.choose(.max, commands: [.max])
        #expect(hot(.stateRead, shown: .manual, request) == .leaveToMax)
        #expect(request.answered(ok) == .send(.max))
        #expect(hot(.stateRead, shown: .manual, request) == .leaveToMax)
    }

    @Test("a Manual that took over from Max ends when the Mac gets too hot")
    func hotManualDuringMax() {
        var request = FanModeRequest()
        _ = request.choose(.max, commands: [.max])
        _ = request.choose(.manual, commands: [slow0])
        // The Max that is still being answered must not count as the one that cools the Mac.
        #expect(hot(.stateRead, shown: .manual, request) == .returnToAuto)
    }

    @Test("a Manual that gets through behind Max is followed by Max, with the reason")
    func hotManualBehindMax() {
        var request = FanModeRequest()
        _ = request.choose(.manual, commands: [slow0])
        #expect(request.answered(ok) == .applied(.manual, note: nil))
        #expect(hot(.applied(.manual), shown: .max, request) == .returnToMax)
        #expect(request.choose(.max, commands: [.max], note: FanHeatLimit.reason) == .send(.max))
        #expect(request.answered(ok) == .applied(.max, note: FanHeatLimit.reason))
    }

    @Test("the reason of a Max driven by the heat limit does not stay for the next choice")
    func noteIsDropped() {
        var request = FanModeRequest()
        _ = request.choose(.max, commands: [.max], note: FanHeatLimit.reason)
        #expect(request.choose(.manual, commands: [slow0]) == .wait)
        #expect(request.answered(ok) == .send(slow0))
        #expect(request.answered(ok) == .applied(.manual, note: nil))
    }
}
