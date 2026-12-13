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
}
