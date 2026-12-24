// FanSection.swift — whether the battery popover shows its Fans section, and what it says without speeds.
//
// The section used to follow the list of fans alone. That list stops at the first fan the SMC does not
// answer for, so when that is fan 0 the list is empty on a Mac that has fans, and the section went with it:
// the control still at Max or Manual, and no way back to Auto short of quitting. The section therefore
// stays while there is anything to control or to say, and only a Mac without fans shows nothing.

import Foundation

enum FanSection {
    static let unreadable = "The fan speeds cannot be read right now."

    /// `listed` is how many fans were read, `fanCount` how many the Mac says it has, nil when it did not
    /// say. An unknown count is no reason to show the section, because it is all a Mac without an SMC ever
    /// reports. A mode other than Auto is one whatever the count, and so is `message`, the line under the
    /// mode control: the control shows Auto as soon as it is chosen or a command fails, while the fans may
    /// still be on their way back, and that line is all that says so. Nothing sets it on a Mac where fan
    /// control was never used.
    static func isShown(listed: Int, fanCount: Int?, mode: FanMode, message: String?) -> Bool {
        listed > 0 || (fanCount ?? 0) > 0 || mode != .auto || message != nil
    }

    /// The line in place of the fan rows; nil when there are rows. Also nil when `message`, the line under
    /// the mode control, is the refusal of Manual, which says already that the fans cannot be read.
    static func note(listed: Int, message: String?) -> String? {
        guard listed == 0 else { return nil }
        // Without its period, because that is gone once a note about a fan still being returned was added
        // to the refusal and has been removed again (FanProtocol.withoutReturnNote).
        if let message, message.contains(FanManual.unreadableReason.dropLast()) { return nil }
        return unreadable
    }
}
