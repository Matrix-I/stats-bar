// FanHelperRetryTests.swift — a restarted helper must not look like a broken one, and nothing that moves a
// fan may be sent twice.

import Testing
@testable import StatsBarCore

@Suite("Fan helper retry")
struct FanHelperRetryTests {
    private let closed = HelperError(description: "gone", isConnectionClosed: true)

    @Test("version is asked again when the open socket turns out to be closed")
    func staleSocket() {
        #expect(closed.allowsRetry(of: .version, socketWasOpen: true))
    }

    @Test("not on a connection that was just made, so there is no second retry")
    func freshSocket() {
        #expect(!closed.allowsRetry(of: .version, socketWasOpen: false))
    }

    @Test("not when the helper is there but does not answer")
    func silentHelper() {
        #expect(!HelperError(description: "silent").allowsRetry(of: .version, socketWasOpen: true))
    }

    @Test("no other command is sent again", arguments: [
        FanCommand.ping, .max, .auto, .set(fan: 0, rpm: 3000),
    ])
    func otherCommands(command: FanCommand) {
        #expect(!closed.allowsRetry(of: command, socketWasOpen: true))
    }
}
