// FanModeRequest.swift — which mode the user asked for last, and what still has to be sent for it.
//
// A mode takes one command (Max) or one per fan (Manual), each answered only after the helper has written
// to the SMC, and the user can choose again before that. The helper carries out whatever arrives, in
// order, so the app has to see to it that no command of an older choice follows a newer one, and that
// the answer to an older choice does not move the control. Both are decided here, where the tests can
// play the answers in any order. FanController sends the commands and passes the answers in.
//
// All commands for a mode go to the connection together. Nothing else gets between them, so either every
// fan is set on one and the same connection, or one fails and every fan goes back to Auto. One such batch
// is on its way at a time. That costs nothing, because the connection is serial anyway, and it means that
// a new choice has only one older answer to wait for and ignore.

import Foundation

enum FanBatch {
    /// Sends `commands` in order through `exchange`, and stops at the first reply that is not `ok`, which
    /// is the answer. Going on would leave some fans set and others not: after a refusal or a lost
    /// connection the helper has returned every fan to Auto, those set before it included.
    static func send(_ commands: [FanCommand],
                     exchange: (FanCommand) -> Result<FanReply, HelperError>) -> Result<FanReply, HelperError> {
        var answer = Result<FanReply, HelperError>.success(.ok)
        for command in commands {
            answer = exchange(command)
            guard answer == .success(.ok) else { break }
        }
        return answer
    }
}

enum FanManual {
    static let unreadableReason = "Manual is not available while the fans cannot all be read."

    /// The speed to send each fan: the one chosen before, or else the one it is spinning at. nil when a
    /// fan the Mac has would get neither. The helper drives only the fans it is sent, so Manual without it
    /// would leave that fan on Auto, or at Max, under a control that says Manual. A fan that cannot be read
    /// now but has a chosen speed is still sent. Also nil when `fanCount` is: nothing then says that the
    /// readings are all the fans, and a helper that cannot read the count either refuses every `set`. And nil
    /// when there is no target at all: a batch without commands is answered `ok`, so the control would show
    /// Manual with every fan still where the mode before it left it.
    static func targets(chosen: [Int: Double], readings: [Int: Double], fanCount: Int?) -> [Int: Double]? {
        guard let fanCount else { return nil }
        let targets = chosen.merging(readings) { speed, _ in speed }
        guard !targets.isEmpty, (0..<fanCount).allSatisfy({ targets[$0] != nil }) else { return nil }
        return targets
    }
}

struct FanModeRequest {
    enum Step: Equatable {
        /// Nothing to do until the next answer or choice.
        case wait
        /// To be sent as one batch, which ends at the first failure.
        case send([FanCommand])
        /// The helper has carried out every command. `note` goes under the control.
        case applied(FanMode, note: String?)
        /// A command for the mode chosen last failed.
        case failed(String)
    }

    private enum Awaited { case nothing, current, superseded }

    /// Max or Manual while its commands are not all answered; the control still shows the mode before it.
    private(set) var underWay: FanMode?
    private var unsent: [FanCommand]?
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

    /// Manual was chosen, or a slider was moved in it. Every fan is sent, also when only one changed: the
    /// helper may have returned them all to Auto since the last command (it restarted, or it missed the
    /// pings), and then a single `set` would leave the control in Manual with the other fans on Auto.
    mutating func chooseManual(_ targets: [Int: Double]) -> Step {
        choose(.manual, commands: targets.sorted { $0.key < $1.key }.map { .set(fan: $0.key, rpm: $0.value) })
    }

    /// The fans go to Auto: a batch that is waiting here is not sent, and the answer to one already with
    /// the connection says nothing about the control. The `auto` command itself is the caller's; the
    /// connection sends it after the rest of that batch, so it has the last word.
    mutating func drop() {
        underWay = nil
        unsent = nil
        note = nil
        if awaited == .current { awaited = .superseded }
    }

    /// The answer to the last `send`: that of the command it ended with.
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
        if let commands = unsent {
            unsent = nil
            awaited = .current
            return .send(commands)
        }
        let applied = Step.applied(mode, note: note)
        drop()
        return applied
    }
}
