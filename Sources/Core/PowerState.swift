// PowerState.swift — what a battery is doing, told apart from merely being on external power.
//
// The battery view's status line and the menu-bar item's VoiceOver label both read it, so the two
// cannot disagree: a Mac held at a charge limit is plugged in and is not charging.

enum PowerState: Equatable {
    case full, charging, notCharging, onBattery

    static func of(isCharging: Bool, externalConnected: Bool, fullyCharged: Bool) -> PowerState {
        if fullyCharged && externalConnected { return .full }
        if isCharging { return .charging }
        return externalConnected ? .notCharging : .onBattery
    }

    /// A phone's status row puts charging ahead of full, unlike the Mac's status line, and the spoken
    /// state has to say what that row shows.
    static func ofPhone(isCharging: Bool, externalConnected: Bool, fullyCharged: Bool) -> PowerState {
        if isCharging { return .charging }
        return of(isCharging: false, externalConnected: externalConnected, fullyCharged: fullyCharged)
    }

    var spoken: String {
        switch self {
        case .full:        return "fully charged"
        case .charging:    return "charging"
        case .notCharging: return "plugged in, not charging"
        case .onBattery:   return "on battery"
        }
    }
}
