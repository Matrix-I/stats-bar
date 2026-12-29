// MenuBarLayout.swift — horizontal layout arithmetic for the unified menu-bar status item.
//
// StatsBar used to register one NSStatusItem per metric plus one for the Control Center ("main")
// hub. macOS has no public API to constrain the relative order of separate NSStatusItems: toggling
// visibility, relaunching, or macOS Control Center restoring saved positions can place individual
// metric items randomly on either side of the main icon, or let other apps' icons slip in between.
//
// Hosting every visible metric and the main hub inside a single NSStatusItem eliminates that class
// of drift completely: every metric segment is laid out strictly to the left of `main`, in a fixed
// left-to-right order, with zero gaps between hit targets.

import Foundation
import CoreGraphics

struct MenuBarSegmentFrame<ID: Hashable>: Equatable {
    let id: ID
    let x: CGFloat
    let width: CGFloat

    var maxX: CGFloat { x + width }
}

struct MenuBarLayout<ID: Hashable>: Equatable {
    /// Visible metric segments, in left-to-right order, all strictly to the left of `mainFrame`.
    let metricFrames: [MenuBarSegmentFrame<ID>]
    /// The always-present main (Control Center) segment, anchored at the right edge of the bar.
    let mainFrame: MenuBarSegmentFrame<ID>
    /// Total width to assign to the single `NSStatusItem.length`.
    let totalWidth: CGFloat

    /// Resolves a horizontal coordinate in the status button's bounds to the segment under it.
    /// Clicks outside the left/right edges clamp to the nearest outer segment so status-bar edge
    /// padding never becomes a dead zone.
    func segmentID(atX x: CGFloat) -> ID {
        if let first = metricFrames.first, x < first.x {
            return first.id
        }
        for frame in metricFrames where x >= frame.x && x < frame.maxX {
            return frame.id
        }
        return mainFrame.id
    }

    /// Resolves a click on the status button. `x` is the cursor in the button's bounds, `cursor` and
    /// `buttonDisplay` are the cursor and the frame of the display holding the button's window, both in
    /// screen coordinates.
    ///
    /// Every display draws a menu bar, but that window is on one of them. For a click on another
    /// display's bar `x` says nothing about the segment, and the edge clamping above turned it into the
    /// first or the last one — a popover picked by where the displays stand. No segment can be told
    /// there, so it is `main`. A window on no known screen is read by `x` as it always was.
    ///
    /// NSMouseInRect rather than CGRect.contains: a cursor pushed against the top of a display reports
    /// y == maxY, which `contains` leaves out and which is where menu-bar clicks often land.
    func segmentID(atX x: CGFloat, cursor: CGPoint, buttonDisplay: CGRect?) -> ID {
        if let buttonDisplay, !NSMouseInRect(cursor, buttonDisplay, false) {
            return mainFrame.id
        }
        return segmentID(atX: x)
    }
}

/// Whether a click lands on our own status item, where the button's action handles it and the
/// outside-click monitor must not. `click` and `itemWindow`, the frame of the status button's window,
/// are in screen coordinates.
///
/// The window rather than the button: the action fires for the window's side padding and for the bar
/// above the button too, so testing the button would leave strips that close and at once reopen.
/// NSMouseInRect for the reason given in `segmentID(atX:cursor:buttonDisplay:)`. With no window there
/// is nothing to be on, and the click dismisses. The item's copy on another display is outside this
/// frame, so a click there counts as elsewhere. Whether the action also fires in the strip between the
/// button's bottom edge and the window's was not measured.
func isOnStatusItem(_ click: CGPoint, itemWindow: CGRect?) -> Bool {
    guard let itemWindow else { return false }
    return NSMouseInRect(click, itemWindow, false)
}

/// Whether the outside-click monitor must leave this click to the button's action. Being on the item
/// is not enough, as measured on macOS 27.3.1: a Command or Control click there never reaches the
/// action, and with the menu bar hidden outright the window keeps its frame while nothing of the item
/// is on screen. Ignoring either would leave a popover that the click used to dismiss.
func isLeftToButtonAction(_ click: CGPoint, itemWindow: CGRect?,
                          commandOrControl: Bool, menuBarHidden: Bool) -> Bool {
    !commandOrControl && !menuBarHidden && isOnStatusItem(click, itemWindow: itemWindow)
}

/// Computes contiguous horizontal frames for all visible metric segments followed by the rightmost
/// `main` segment. Negative widths or padding are clamped to zero so a malformed glyph cannot
/// overlap a neighbour or push a metric past `main`.
func layoutMenuBar<ID: Hashable>(
    metrics: [(id: ID, contentWidth: CGFloat)],
    main: (id: ID, contentWidth: CGFloat),
    horizontalPadding: CGFloat = 7
) -> MenuBarLayout<ID> {
    let pad = max(horizontalPadding, 0)
    var cursor: CGFloat = 0
    var metricFrames: [MenuBarSegmentFrame<ID>] = []
    metricFrames.reserveCapacity(metrics.count)

    for metric in metrics {
        let w = ceil(max(metric.contentWidth, 0)) + pad * 2
        metricFrames.append(MenuBarSegmentFrame(id: metric.id, x: cursor, width: w))
        cursor += w
    }

    let mainW = ceil(max(main.contentWidth, 0)) + pad * 2
    let mainFrame = MenuBarSegmentFrame(id: main.id, x: cursor, width: mainW)
    cursor += mainW

    return MenuBarLayout(metricFrames: metricFrames, mainFrame: mainFrame, totalWidth: cursor)
}
