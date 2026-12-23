// FanPingAnswer.swift — what the helper's answer to a `ping` means for the popover's mode control.
//
// The same answer means different things depending on what the app was doing when it arrived. "Still
// trying to return the fans" is news to a control that shows a plain Auto, and "ok" there means that
// the control is wrong. Deciding it here keeps the timing cases (an answer that arrives while the
// user's next choice is on its way) within reach of the tests, which cannot open the helper's socket.

import Foundation

/// The helper could not be asked, as opposed to its answering with an error.
struct HelperError: Error, CustomStringConvertible, Equatable {
    let description: String
    /// The helper's end of the socket is closed, as opposed to a helper that is there and silent.
    var isConnectionClosed = false

    /// Whether to connect and send `command` once more. A socket left open from before a restart of the
    /// helper fails like this once, with a healthy helper waiting behind it. Only for `version`: after
    /// the restart the fans are on Auto, and a `set` sent again would change one of them behind a control
    /// that has not heard of that yet.
    func allowsRetry(of command: FanCommand, socketWasOpen: Bool) -> Bool {
        isConnectionClosed && socketWasOpen && command == .version
    }
}

extension HelperError {
    /// What the line under the mode control says when the helper could not be reached. Named here because
    /// the line is all that is kept of a failure, so this is how it is recognised later.
    static let lostConnection = "Lost the connection to the fan helper."
    static let noAnswer = "The fan helper did not answer."
    static let notRunning = "The fan helper is not running."
    static let noSocket = "Could not create a socket."

    /// Whether `message` says only that. Without its period it is the same line: that is what remains
    /// after a note that a fan is still being returned was added to it and has gone again.
    static func isAboutConnection(_ message: String?) -> Bool {
        guard let message else { return false }
        return [lostConnection, noAnswer, notRunning, noSocket].contains { message == $0 || message + "." == $0 }
    }
}

extension FanProtocol {
    /// The line under the control once the popover has closed, given the helper's answer to a `version`
    /// sent then. A lost connection is over when the helper answers, but the line is the only thing that
    /// says why the fans went to Auto, and a restarted helper answers as soon as the popover opens. So
    /// it goes on closing: whoever had the popover open has had it in front of them.
    static func messageAfterClose(_ message: String?, answer: Result<FanReply, HelperError>) -> String? {
        guard case .success = answer, HelperError.isAboutConnection(message) else { return message }
        return nil
    }

    /// `message` with the helper's `note` that a fan is still being returned. The note comes with every
    /// ping, so it replaces an older one, but never the reason why the fans had to go back at all.
    static func adding(note: String, to message: String?) -> String {
        guard var cause = withoutReturnNote(message) else { return note }
        if cause.hasSuffix(".") { cause.removeLast() }
        return cause + noteSeparator + note
    }

    /// `message` with another reason, keeping the note if it has one: a refusal does not make the fan
    /// that is still being returned any less stuck.
    static func replacingReason(of message: String?, with reason: String) -> String {
        guard let message, let note = message.range(of: stillReturning) else { return reason }
        return adding(note: String(message[note.lowerBound...]), to: reason)
    }
}

enum FanPingAnswer: Equatable {
    /// What the mode control is doing when the answer arrives.
    enum Control: Equatable {
        /// Auto, and as far as the app knows that is the whole truth.
        case auto
        /// Auto, while the helper is known to be still returning a fan.
        case awaitingAuto
        /// The commands for Max or Manual are under way, whatever the control shows until then.
        case applying
        /// Max or Manual.
        case overriding
    }

    case nothing
    /// Show Auto, with this line under it.
    case fellBack(String?)
    /// Show Auto with this line, and keep asking until the fans are back.
    case stillReturning(String)
    /// The helper holds a fan although the control shows Auto: tell it to let go.
    case sendAuto

    /// `message` is the line under the control when the answer arrives.
    static func decide(_ answer: Result<FanReply, HelperError>, control: Control,
                       message: String?) -> FanPingAnswer {
        // The reply to the commands under way settles everything, and may contradict this one.
        if control == .applying { return .nothing }
        switch answer {
        case .success(.ok):
            // The helper serves one client, so a fan held behind Auto can only be one this app let go of
            // without the helper noticing.
            return control == .overriding ? .nothing : .sendAuto
        case .success(.error(FanProtocol.notOverridden)):
            switch control {
            case .overriding: return .fellBack("The fans went back to automatic control.")
            case .awaitingAuto: return .fellBack(FanProtocol.withoutReturnNote(message))
            case .auto, .applying:
                // Nothing is owed, so a note that says otherwise is stale. Any other line stays.
                let kept = FanProtocol.withoutReturnNote(message)
                return kept == message ? .nothing : .fellBack(kept)
            }
        case let .success(.error(reason)):
            // Under Max or Manual the line is about something else, such as an earlier refusal of Manual.
            let text = control == .overriding ? reason : FanProtocol.adding(note: reason, to: message)
            return control == .awaitingAuto && text == message ? .nothing : .stillReturning(text)
        case let .success(other):
            return control == .auto ? .nothing : .fellBack("Unexpected reply: \(other.line)")
        case let .failure(error):
            // A plain Auto claims nothing that a silent helper disproves; `version` reports its absence.
            if control == .auto { return .nothing }
            // Losing the connection returns the fans, so the reason they had to go back says more. Under
            // Max or Manual there is no such reason yet: the lost connection is it.
            let reason = control == .awaitingAuto ? FanProtocol.withoutReturnNote(message) : nil
            return .fellBack(reason ?? error.description)
        }
    }
}
