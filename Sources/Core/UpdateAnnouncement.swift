// UpdateAnnouncement.swift — what an update check is allowed to put on screen.
//
// The scheduler runs every six hours whatever the user is doing. A window raised from it lands over a
// presentation or takes a Return meant for another app, and Install is its default button. So only a
// check the user started may open the window; a scheduled find is marked on the hub and waits for a
// click. That click is itself a user check, which is why the driver can answer Sparkle's reply block
// for a scheduled find at once instead of holding the session — and every later check — open.

/// The update the hub is pointing at.
struct AnnouncedUpdate: Equatable {
    /// As shown to the user, e.g. "v2.16.0".
    let version: String
    let isCritical: Bool

    /// Sparkle's own UI does not let a critical update be skipped (SUAppcastItem.criticalUpdate).
    var allowsSkip: Bool { !isCritical }
}

enum UpdateCheckResult: Equatable {
    /// `informationOnly`: the item has a web page and nothing to install.
    case found(AnnouncedUpdate, informationOnly: Bool)
    case notFound
}

enum UpdatePresentation: Equatable {
    case window
    /// Marked on the hub; no window, no focus.
    case quiet
    case infoPage
    case nothing
}

func updatePresentation(of result: UpdateCheckResult, userInitiated: Bool) -> UpdatePresentation {
    switch result {
    case .found(_, informationOnly: true): return userInitiated ? .infoPage : .nothing
    case .found: return userInitiated ? .window : .quiet
    case .notFound: return userInitiated ? .window : .nothing
    }
}

/// The hub's mark after a check reports `result`. A user check only refreshes an existing mark and
/// never creates one, since its window already shows the update. A skip does not outlast such a check:
/// Sparkle forgets skipped versions when one starts, so the next scheduled check marks it again.
func announcedUpdate(after result: UpdateCheckResult, userInitiated: Bool,
                     current: AnnouncedUpdate?) -> AnnouncedUpdate? {
    guard case let .found(update, informationOnly: false) = result else { return nil }
    if userInitiated && current == nil { return nil }
    return update
}
