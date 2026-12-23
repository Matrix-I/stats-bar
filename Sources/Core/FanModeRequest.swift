// FanModeRequest.swift — which mode the user asked for last, and what still has to be sent for it.
//
// A mode takes one command (Max) or one per fan (Manual), each answered only after the helper has written
// to the SMC, and the user can choose again before that. The helper carries out whatever arrives, in
// order, so the app has to see to it that nothing of an older choice is sent after a newer one, and that
// the answer to an older choice does not move the control. Both are decided here, where the tests can
// play the answers in any order. FanController sends the commands and passes the answers in.
//
// One command is on its way at a time. That costs nothing, because the connection is serial anyway, and
// it means that a new choice has only one older answer to wait for and ignore.

import Foundation

struct FanModeRequest {
    enum Step: Equatable {
        /// Nothing to do until the next answer or choice.
        case wait
        case send(FanCommand)
        /// The helper has carried out every command. `note` goes under the control.
        case applied(FanMode, note: String?)
        /// A command for the mode chosen last failed; the rest is not sent.
        case failed(String)
    }

    private enum Awaited { case nothing, current, superseded }

    /// Max or Manual while its commands are not all answered; the control still shows the mode before it.
    private(set) var underWay: FanMode?
    private var unsent: [FanCommand] = []
    private var note: String?
    /// Whose answer comes next.
    private var awaited = Awaited.nothing

    /// The user's last choice, given the mode the control `shown`. A new choice is compared with this:
    /// compared with `shown`, an Auto that takes back a Max still under way would look like no change.
    func latest(shown: FanMode) -> FanMode { underWay ?? shown }

    /// Max or Manual was chosen; it replaces whatever is under way.
    mutating func choose(_ mode: FanMode, commands: [FanCommand], note: String? = nil) -> Step {
        drop()
        underWay = mode
        unsent = commands
        self.note = note
        return next()
    }

    /// A slider was moved in Manual. This adds to a Manual under way instead of replacing it: the other
    /// fans still need their commands, and a failure of the one on its way returns every fan to Auto.
    mutating func adjust(fan: Int, rpm: Double) -> Step {
        let command = FanCommand.set(fan: fan, rpm: rpm)
        guard underWay == .manual else { return choose(.manual, commands: [command]) }
        unsent.removeAll { if case .set(fan, _) = $0 { return true } else { return false } }
        unsent.append(command)
        return next()
    }

    /// The fans go to Auto: nothing more is sent, and the answer still to come says nothing about the
    /// control. The `auto` command itself is the caller's; the connection keeps it behind the last one.
    mutating func drop() {
        underWay = nil
        unsent = []
        note = nil
        if awaited == .current { awaited = .superseded }
    }

    /// The answer to the last `send`.
    mutating func answered(_ answer: Result<FanReply, HelperError>) -> Step {
        let isCurrent = awaited == .current
        awaited = .nothing
        // A failure of an older choice needs no answer either: the helper has returned the fans to Auto by
        // then, and the commands of the newer choice, if there are any, start from there.
        guard isCurrent else { return next() }
        switch answer {
        case .success(.ok): return next()
        case let .success(.error(reason)): return fail(reason)
        case let .success(other): return fail("Unexpected reply: \(other.line)")
        case let .failure(error): return fail(error.description)
        }
    }

    private mutating func fail(_ reason: String) -> Step {
        drop()
        return .failed(reason)
    }

    private mutating func next() -> Step {
        guard awaited == .nothing, let mode = underWay else { return .wait }
        guard unsent.isEmpty else {
            awaited = .current
            return .send(unsent.removeFirst())
        }
        let applied = Step.applied(mode, note: note)
        drop()
        return applied
    }
}
