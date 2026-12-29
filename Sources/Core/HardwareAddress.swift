// HardwareAddress.swift — the "Physical address" of the Network popover, out of the two places it is read
// from. In the pure layer because the choice is what keeps a placeholder off the screen.

/// What macOS answers in place of an interface's address when it withholds it.
private let withheldAddress = "02:00:00:00:00:00"

/// The system configuration's address, else the link-level one; nil, so no row, when neither is real.
func hardwareAddress(system: String?, link: String?) -> String? {
    [system, link].compactMap { $0 }.first { !$0.isEmpty && $0 != withheldAddress }
}
