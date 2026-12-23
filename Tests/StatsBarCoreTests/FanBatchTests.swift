// FanBatchTests.swift — a batch that goes on after a failure is how Manual ends up with one fan on Auto.

import Testing
@testable import StatsBarCore

@Suite("Fan batch")
struct FanBatchTests {
    typealias Answer = Result<FanReply, HelperError>

    private let two = [FanCommand.set(fan: 0, rpm: 1500), .set(fan: 1, rpm: 1600)]

    /// Sends `commands` to a helper that gives `answers` in turn, and `ok` after those.
    private func send(_ commands: [FanCommand], answers: [Answer]) -> (answer: Answer, sent: [FanCommand]) {
        var sent: [FanCommand] = []
        let answer = FanBatch.send(commands) { command in
            sent.append(command)
            return sent.count <= answers.count ? answers[sent.count - 1] : .success(.ok)
        }
        return (answer, sent)
    }

    @Test("every command is sent, in order, while the answers are ok")
    func allOk() {
        let result = send(two, answers: [])
        #expect(result.answer == .success(.ok))
        #expect(result.sent == two)
    }

    @Test("nothing is sent after a failure, and the failure is the answer", arguments: [
        Answer.success(.error("refused")), .failure(HelperError(description: "gone", isConnectionClosed: true)),
    ])
    func stopsAtFailure(failure: Answer) {
        let result = send(two, answers: [failure])
        #expect(result.answer == failure)
        #expect(result.sent == [two[0]])
    }

    @Test("a last reply other than ok is the answer")
    func lastReply() {
        let version = Answer.success(.version("1"))
        #expect(send(two, answers: [.success(.ok), version]).answer == version)
    }

    @Test("a single command is answered with its own reply")
    func single() {
        let result = send([.version], answers: [.success(.version("1"))])
        #expect(result.answer == .success(.version("1")))
        #expect(result.sent == [.version])
    }
}
