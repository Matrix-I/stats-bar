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
}

enum FanPingAnswer: Equatable {
    /// What the mode control is doing when the answer arrives.
    enum Control: Equatable {
        /// Auto, and as far as the app knows that is the whole truth.
        case auto
        /// Auto, while the helper is known to be still returning a fan.
        case awaitingAuto
        /// Auto, with the commands for Max or Manual under way.
        case applying
        /// Max or Manual.
        case overriding
    }

    case nothing
    /// Show Auto, with this line under it.
    case fellBack(String?)
    /// Show Auto and the reason, and keep asking until the fans are back.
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
            case .awaitingAuto: return .fellBack(nil)
            case .auto, .applying:
                // Nothing is owed, so a note that says otherwise is stale. Any other line stays.
                let kept = FanProtocol.withoutReturnNote(message)
                return kept == message ? .nothing : .fellBack(kept)
            }
        case let .success(.error(reason)):
            return .stillReturning(reason)
        case let .success(other):
            return control == .auto ? .nothing : .fellBack("Unexpected reply: \(other.line)")
        case let .failure(error):
            // A plain Auto claims nothing that a silent helper disproves; `version` reports its absence.
            return control == .auto ? .nothing : .fellBack(error.description)
        }
    }
}
