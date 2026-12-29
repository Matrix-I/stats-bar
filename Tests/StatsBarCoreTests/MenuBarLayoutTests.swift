import Testing
import CoreGraphics
@testable import StatsBarCore

@Suite("MenuBarLayout")
struct MenuBarLayoutTests {
    @Test("Every metric sits strictly to the left of main with contiguous frames")
    func metricsLeftOfMain() {
        let layout = layoutMenuBar(
            metrics: [
                (id: "network", contentWidth: 50),
                (id: "memory", contentWidth: 44.2),
                (id: "gpu", contentWidth: 44),
                (id: "cpu", contentWidth: 44),
                (id: "battery", contentWidth: 13),
            ],
            main: (id: "main", contentWidth: 14),
            horizontalPadding: 7
        )

        #expect(layout.metricFrames.count == 5)
        #expect(layout.metricFrames.map(\.id) == ["network", "memory", "gpu", "cpu", "battery"])

        // Contiguous from 0 with no gaps or overlaps.
        var expectedX: CGFloat = 0
        for frame in layout.metricFrames {
            #expect(frame.x == expectedX)
            #expect(frame.maxX <= layout.mainFrame.x)
            expectedX = frame.maxX
        }

        // Main sits immediately after the last metric, at the far right edge.
        #expect(layout.mainFrame.id == "main")
        #expect(layout.mainFrame.x == expectedX)
        #expect(layout.mainFrame.width == 28)
        #expect(layout.totalWidth == layout.mainFrame.maxX)
        // Fractional content width (44.2 -> 45) is rounded up so glyphs never clip.
        #expect(layout.metricFrames[1].width == CGFloat(45 + 14))
    }

    @Test("When all metrics are hidden, main sits alone at x = 0")
    func onlyMainVisible() {
        let layout = layoutMenuBar(
            metrics: [],
            main: (id: "main", contentWidth: 14),
            horizontalPadding: 7
        )

        #expect(layout.metricFrames.isEmpty)
        #expect(layout.mainFrame == MenuBarSegmentFrame(id: "main", x: 0, width: 28))
        #expect(layout.totalWidth == 28)
    }

    @Test("Negative content widths or padding clamp to zero instead of overlapping main")
    func negativeInputsClamped() {
        let layout = layoutMenuBar(
            metrics: [(id: "cpu", contentWidth: -10)],
            main: (id: "main", contentWidth: 14),
            horizontalPadding: -4
        )

        #expect(layout.metricFrames[0] == MenuBarSegmentFrame(id: "cpu", x: 0, width: 0))
        #expect(layout.mainFrame == MenuBarSegmentFrame(id: "main", x: 0, width: 14))
        #expect(layout.totalWidth == 14)
    }

    @Test("Hit-testing by X coordinate resolves each segment and clamps outer edges")
    func hitTestByX() {
        let layout = layoutMenuBar(
            metrics: [
                (id: "network", contentWidth: 50), // 0 ..< 64
                (id: "gpu", contentWidth: 44),     // 64 ..< 122
            ],
            main: (id: "main", contentWidth: 14),  // 122 ..< 150
            horizontalPadding: 7
        )

        #expect(layout.segmentID(atX: -5) == "network")
        #expect(layout.segmentID(atX: 0) == "network")
        #expect(layout.segmentID(atX: 63.9) == "network")
        #expect(layout.segmentID(atX: 64) == "gpu")
        #expect(layout.segmentID(atX: 121.9) == "gpu")
        #expect(layout.segmentID(atX: 122) == "main")
        #expect(layout.segmentID(atX: 200) == "main")
    }

    // network 0 ..< 64, gpu 64 ..< 122, main 122 ..< 150
    private let clickLayout = layoutMenuBar(
        metrics: [(id: "network", contentWidth: 50), (id: "gpu", contentWidth: 44)],
        main: (id: "main", contentWidth: 14),
        horizontalPadding: 7
    )
    private let display = CGRect(x: 0, y: 0, width: 1440, height: 900)

    // Every display draws the menu bar, but the button's window is on one of them. An x converted
    // from a cursor on another display is meaningless, and clamping it opened the first or the last
    // popover depending on which side that display stood.
    @Test("A click from another display opens main, whatever x it converts to", arguments: [
        (CGPoint(x: -800, y: 890), CGFloat(-2100)),  // display on the left
        (CGPoint(x: 2400, y: 1070), CGFloat(1100)),  // display on the right
        (CGPoint(x: 700, y: 1960), CGFloat(30)),     // display above, x landing on a segment
        (CGPoint(x: 1440, y: 890), CGFloat(-5)),     // first column of the neighbour
        (CGPoint(x: 700, y: 0), CGFloat(70)),        // top pixel row of the display below
    ])
    func clickFromAnotherDisplay(cursor: CGPoint, x: CGFloat) {
        #expect(clickLayout.segmentID(atX: x, cursor: cursor, buttonDisplay: display) == "main")
    }

    @Test("A click on the button's own display is told by x, the clamped edges included", arguments: [
        (CGFloat(-5), "network"), (CGFloat(70), "gpu"), (CGFloat(200), "main"),
    ])
    func clickOnOwnDisplay(x: CGFloat, expected: String) {
        let cursor = CGPoint(x: 700, y: 890)
        #expect(clickLayout.segmentID(atX: x, cursor: cursor, buttonDisplay: display) == expected)
    }

    // A cursor pushed against the top of the screen reports y == maxY, which CGRect.contains leaves
    // out. That is where a menu-bar click often lands.
    @Test("The topmost pixel row of the display still counts as on it")
    func clickOnTopmostRow() {
        let cursor = CGPoint(x: 700, y: 900)
        #expect(clickLayout.segmentID(atX: 70, cursor: cursor, buttonDisplay: display) == "gpu")
    }

    @Test("A window on no known screen is told by x, as before")
    func clickWithUnknownDisplay() {
        let cursor = CGPoint(x: 5000, y: 5000)
        #expect(clickLayout.segmentID(atX: 70, cursor: cursor, buttonDisplay: nil) == "gpu")
    }
}

/// The outside-click monitor must leave clicks on our own status item to the button's action.
/// When it did not, it closed the open popover and the action, finding nothing shown, opened it
/// again, so a second click on a segment never closed it.
@Suite("MenuBarStatusItemHit")
struct MenuBarStatusItemHitTests {
    /// The item's window as measured on macOS 27.3.1: a 30 pt menu bar on a 1920x1080 display. The
    /// button inside it is 22 pt high and 8 pt narrower on each side, yet its action fires across
    /// the whole window width and up to the top of the display.
    private let window = CGRect(x: 1103, y: 1050, width: 417, height: 30)

    @Test("Clicks on the item are on it, above and beside the button too", arguments: [
        CGPoint(x: 1300, y: 1065),    // middle
        CGPoint(x: 1300, y: 1080),    // cursor pushed to the top of the display: y == maxY
        CGPoint(x: 1300, y: 1078),    // above the button
        CGPoint(x: 1300, y: 1052),    // below the button, still in the bar
        CGPoint(x: 1103, y: 1071),    // left edge
        CGPoint(x: 1106, y: 1071),    // left of the button
        CGPoint(x: 1519.5, y: 1071),  // right edge
    ])
    func onItem(click: CGPoint) {
        #expect(isOnStatusItem(click, itemWindow: window))
    }

    @Test("Clicks elsewhere are not, so they still dismiss", arguments: [
        CGPoint(x: 1102, y: 1071),    // beside it, left
        CGPoint(x: 1520, y: 1071),    // beside it, right
        CGPoint(x: 1300, y: 1050),    // first row below the bar
        CGPoint(x: 1300, y: 500),     // desktop
        CGPoint(x: 3220, y: 1071),    // the same spot on a display to the right
        CGPoint(x: 1300, y: 2151),    // the same spot on a display above
    ])
    func offItem(click: CGPoint) {
        #expect(!isOnStatusItem(click, itemWindow: window))
    }

    @Test("With no button window every click dismisses")
    func noWindow() {
        #expect(!isOnStatusItem(CGPoint(x: 1300, y: 1065), itemWindow: nil))
    }
}

/// A click on the item is left alone only if the button's action really receives it. When it does
/// not and the monitor still ignores the click, the popover cannot be dismissed there.
@Suite("MenuBarButtonActionClick")
struct MenuBarButtonActionClickTests {
    private let window = CGRect(x: 1103, y: 1050, width: 417, height: 30)
    private let onItem = CGPoint(x: 1300, y: 1071)

    @Test("A plain click on the item is left to the action")
    func plainClick() {
        #expect(isLeftToButtonAction(onItem, itemWindow: window, commandOrControl: false, menuBarHidden: false))
    }

    @Test("Command and Control clicks never reach the action, so they dismiss")
    func modifiedClick() {
        #expect(!isLeftToButtonAction(onItem, itemWindow: window, commandOrControl: true, menuBarHidden: false))
    }

    @Test("With the menu bar hidden the item is not there, though its window keeps the same frame")
    func hiddenBar() {
        #expect(!isLeftToButtonAction(onItem, itemWindow: window, commandOrControl: false, menuBarHidden: true))
    }

    @Test("A plain click elsewhere dismisses")
    func elsewhere() {
        #expect(!isLeftToButtonAction(CGPoint(x: 1300, y: 500), itemWindow: window,
                                      commandOrControl: false, menuBarHidden: false))
    }
}
