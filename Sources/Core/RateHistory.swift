// RateHistory.swift — the two-way series behind the Network popover's chart: upload above a centre
// line, download below it.
//
// Each half is scaled to its own peak, as the labels at its ends say. One shared axis would flatten
// the upload of any ordinary connection into the centre line. The mirroring is here rather than in
// the view because a half drawn upside down, or against the other half's peak, still looks like a
// chart.

import Foundation
import CoreGraphics

struct RateHistory: Equatable {
    private(set) var upload: UsageHistory
    private(set) var download: UsageHistory

    init(capacity: Int = UsageHistory.standardCapacity) {
        upload = UsageHistory(capacity: capacity)
        download = UsageHistory(capacity: capacity)
    }

    /// Both rates or neither: one half a sample longer than the other would put the same moment at two
    /// places on the time axis for the rest of the window.
    mutating func append(upload up: Double, download down: Double, atNanoseconds now: UInt64) {
        guard up.isFinite, down.isFinite else { return }
        upload.append(up, atNanoseconds: now)
        download.append(down, atNanoseconds: now)
    }

    /// Upload as a line rising from the centre of a `width` × `height` box to its top edge.
    func uploadPoints(width: CGFloat, height: CGFloat) -> [CGPoint] {
        upload.plotPoints(width: width, height: height / 2, maximum: upload.peak)
    }

    /// Download as a line falling from the centre to the bottom edge.
    func downloadPoints(width: CGFloat, height: CGFloat) -> [CGPoint] {
        download.plotPoints(width: width, height: height / 2, maximum: download.peak)
            .map { CGPoint(x: $0.x, y: height - $0.y) }
    }

    var spokenSummary: String {
        "upload " + upload.spokenSummary(format: fmtNetworkRate) + "; download "
            + download.spokenSummary(format: fmtNetworkRate)
    }
}
