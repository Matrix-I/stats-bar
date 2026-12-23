// FanModeRequestTests.swift — the mode chosen last is the one the fans end up in.
//
// Every case here is a second choice made before the first one was answered. Getting it wrong shows as a
// click that did nothing, or as a control in Manual with one fan still on Auto. The second also happens
// when the helper lets go of the fans between two commands.

import Testing
@testable import StatsBarCore

@Suite("Fan mode request")
struct FanModeRequestTests {
    private let ok = Result<FanReply, HelperError>.success(.ok)
    private let slow0 = FanCommand.set(fan: 0, rpm: 1500)
    private let slow1 = FanCommand.set(fan: 1, rpm: 1600)

    /// Manual for two fans, with its commands on their way.
    private func manualUnderWay() -> FanModeRequest {
        var request = FanModeRequest()
        #expect(request.choose(.manual, commands: [slow0, slow1]) == .send([slow0, slow1]))
        return request
    }

    @Test("the mode counts once its commands are answered")
    func inOrder() {
        var request = manualUnderWay()
        #expect(request.underWay == .manual)
        #expect(request.answered(ok) == .applied(.manual, note: nil))
        #expect(request.underWay == nil)
    }

    @Test("Auto is a new choice while Max is under way, although the control still shows Auto")
    func autoDuringMax() {
        var request = FanModeRequest()
        #expect(request.latest(shown: .auto) == .auto)
        #expect(request.choose(.max, commands: [.max]) == .send([.max]))
        #expect(request.latest(shown: .auto) == .max)
        request.drop()
        #expect(request.latest(shown: .auto) == .auto)
        #expect(request.answered(ok) == .wait)
    }

    @Test("an Auto chosen while Manual is under way is not undone by the answer to Manual")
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
        #expect(request.answered(late) == .send([.max]))
        #expect(request.answered(ok) == .applied(.max, note: nil))
    }

    @Test("a choice made after an Auto still waits for the answer from before it")
    func maxAfterAutoDuringManual() {
        var request = manualUnderWay()
        request.drop()
        #expect(request.choose(.max, commands: [.max]) == .wait)
        #expect(request.answered(ok) == .send([.max]))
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
        #expect(request.choose(.max, commands: [.max]) == .send([.max]))
    }

    // MARK: - Manual is whole or not at all

    @Test("a slider moved in Manual sends every fan, because the others may be on Auto by now")
    func sliderSendsEveryFan() {
        // Manual is in place, so nothing is under way; the helper may have restarted since.
        var request = FanModeRequest()
        #expect(request.chooseManual([1: 1600, 0: 3000]) == .send([.set(fan: 0, rpm: 3000), slow1]))
        #expect(request.answered(ok) == .applied(.manual, note: nil))
    }

    @Test("a slider moved while Manual is under way sends every fan once more", arguments: [
        Result<FanReply, HelperError>.success(.ok), .success(.error("refused")),
        .failure(HelperError(description: "gone")),
    ])
    func sliderDuringManual(late: Result<FanReply, HelperError>) {
        // Whether the older commands got through or returned the fans to Auto, the newer ones cover it.
        var request = manualUnderWay()
        #expect(request.chooseManual([0: 1500, 1: 3000]) == .wait)
        #expect(request.answered(late) == .send([slow0, .set(fan: 1, rpm: 3000)]))
        #expect(request.answered(ok) == .applied(.manual, note: nil))
    }

    @Test("a slider that fails ends Manual with the reason")
    func sliderFails() {
        var request = FanModeRequest()
        _ = request.chooseManual([0: 3000, 1: 1600])
        #expect(request.answered(.failure(HelperError(description: "gone"))) == .failed("gone"))
        #expect(request.latest(shown: .auto) == .auto)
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
        #expect(request.answered(ok) == .send([.max]))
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
        #expect(request.choose(.max, commands: [.max], note: FanHeatLimit.reason) == .send([.max]))
        #expect(request.answered(ok) == .applied(.max, note: FanHeatLimit.reason))
    }

    @Test("the reason of a Max driven by the heat limit does not stay for the next choice")
    func noteIsDropped() {
        var request = FanModeRequest()
        _ = request.choose(.max, commands: [.max], note: FanHeatLimit.reason)
        #expect(request.choose(.manual, commands: [slow0]) == .wait)
        #expect(request.answered(ok) == .send([slow0]))
        #expect(request.answered(ok) == .applied(.manual, note: nil))
    }
}
