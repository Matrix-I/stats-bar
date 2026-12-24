// PanelAudience.swift — who is looking at a reader's values: its own popover, the Control Center, or
// both. The two are kept apart because they want different things. The Control Center shows one line
// per metric, so it needs that number to stay live and nothing else; the top-process tables, the
// sensors and the interface detail are drawn only by the metric's own popover. While the hub counted
// as that popover, opening it ran two `ps` and a `nettop` every couple of seconds for rows nobody
// could see.

struct PanelAudience: Equatable {
    var popover = false
    var hub = false

    /// Somebody can see this reader's numbers: poll at the live cadence.
    var isWatched: Bool { popover || hub }

    /// Read what only the popover draws.
    var wantsDetail: Bool { popover }
}
