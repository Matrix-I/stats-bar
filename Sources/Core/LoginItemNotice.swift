// LoginItemNotice.swift — what the "Launch at login" switch has to say for itself. The switch shows the
// status read back from macOS, so a request that did not take just snaps back; without a line under it
// that looks like a dead control. Kept apart from LoginItem so it can be tested without registering
// anything on the machine running the tests.

enum LoginItemNotice: Equatable {
    /// Registered, but macOS will not launch it until the user allows it in Login Items.
    case needsApproval
    /// The switch was flipped and the status did not follow.
    case failed

    /// `requested` is what the user last asked of the switch, nil if nothing since the popover opened.
    init?(requested: Bool?, isEnabled: Bool, needsApproval: Bool) {
        // Approval is also pending after the user turned the item off in System Settings on purpose,
        // so without a request from them there is nothing to explain.
        guard let requested, requested != isEnabled else { return nil }
        self = needsApproval ? .needsApproval : .failed
    }
}
