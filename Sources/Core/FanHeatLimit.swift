// FanHeatLimit.swift — when Manual has to give way to the SMC because the Mac is hot.
//
// The helper's watchdog guards against an app that has gone; nothing in it notices a user who has. With
// a fan set to its minimum, a long build and a closed popover, the pings keep coming and the fan stays
// slow under full load. macOS already judges how hot is too hot (ProcessInfo.thermalState), so there is
// no temperature of our own here, and no curve: Manual ends, and the user can choose it again later.
//
// Max is never touched. It is the strongest cooling there is, and leaving it would make a hot Mac hotter.

import Foundation

/// The three positions of the popover's fan control.
enum FanMode: Equatable { case auto, max, manual }

enum FanHeatLimit {
    /// The line under the control, both when Manual ends and when it is refused. It has no full stop, so
    /// that the note about a fan still being returned can follow it.
    static let reason = "The Mac is too hot for Manual. Choose it again once it has cooled down"

    enum Event: Equatable {
        /// The thermal state was read: because macOS reported a change, after wake, or along with a ping,
        /// so it is often the same as before.
        case stateRead
        /// The user chose a mode, or moved a slider in the mode shown.
        case wanted(FanMode)
        /// The helper has carried out all commands for a mode.
        case applied(FanMode)
    }

    enum Action: Equatable {
        /// The limit does not apply.
        case goOn
        /// Do not send anything; the fans stay as they are. Show `reason`.
        case refuse
        /// Show Auto with `reason`, and tell the helper to let go.
        case returnToAuto
        /// Manual got through to the fans although the control shows Max: drive them to Max again, and
        /// show `reason`.
        case returnToMax
        /// Max is on its way and drives every fan, so neither Manual nor an Auto may follow it.
        case leaveToMax
    }

    static func isTooHot(_ state: ProcessInfo.ThermalState) -> Bool {
        switch state {
        case .nominal, .fair: return false
        case .serious, .critical: return true
        // A state newer than this code: not knowing how hot it is, let the SMC have the fans.
        @unknown default: return true
        }
    }

    /// `shown` is the mode under the user's eyes, `underWay` those whose commands are not answered yet.
    static func decide(_ event: Event, shown: FanMode, underWay: [FanMode], tooHot: Bool) -> Action {
        guard tooHot else { return .goOn }
        switch event {
        case .stateRead:
            guard shown == .manual else { return .goOn }
        case let .wanted(mode):
            guard mode == .manual else { return .goOn }
            guard shown == .manual else { return .refuse }
        case let .applied(mode):
            guard mode == .manual else { return .goOn }
        }
        if underWay.contains(.max) { return .leaveToMax }
        return shown == .max ? .returnToMax : .returnToAuto
    }
}
