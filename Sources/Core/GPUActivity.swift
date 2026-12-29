// GPUActivity.swift — the two figures of the GPU popover that are quotients of IOReport counters:
// frames per second and an estimate of how busy the Neural Engine is.
//
// FRAMES. The display controllers (the DCP groups) count the frames they swap in, split over channels
// named "swap subframes(n)". Their sum over a second is how many new frames reached the screen, which is
// not the panel's refresh rate: a still desktop reads near 0 on a 60 Hz panel. It covers every display
// together.
//
// NEURAL ENGINE. No counter reports how busy it is. The Energy Model group has ANE energy channels on
// some chips, and energy over time is watts; dividing by the most the engine draws gives a share. That
// divisor is a table of rough per-family figures (the ones Stats uses), not something the machine
// reports, so the figure's tooltip calls it an estimate. An M6 was found to publish no ANE channel at all;
// there the figure is nil, and the popover decides what to print for that (GPUSection). On an M1 Pro a
// channel exists but was only ever seen at 0, so a channel counts as data once it has moved
// (NeuralEngineLoad).

import Foundation

/// The estimate, withheld until the energy channel has moved for the first time. Until then an idle engine
/// and a channel the chip never feeds look the same, and only one of them is 0 %.
struct NeuralEngineLoad {
    private var hasMoved = false

    mutating func percent(watts: Double?, chipName: String?) -> Double? {
        guard let watts else { return nil }
        if watts > 0 { hasMoved = true }
        return hasMoved ? GPUActivity.neuralEnginePercent(watts: watts, chipName: chipName) : nil
    }
}

/// Whether the frame counter is data: the same rule as NeuralEngineLoad. A counter that exists and is
/// never fed would otherwise read 0 FPS for good.
struct FrameCounter {
    private(set) var hasMoved = false

    mutating func record(framesPerSecond: Double?) {
        if let framesPerSecond, framesPerSecond > 0 { hasMoved = true }
    }
}

enum GPUActivity {

    /// The swap counts of all channels added up. A negative count is skipped: the private call answers
    /// Int64.min for a channel of another format. The sum saturates, because overflow would trap.
    static func totalSwaps(_ counts: [Int64]) -> Int64 {
        counts.reduce(0) { sum, count in
            guard count >= 0 else { return sum }
            let (total, overflow) = sum.addingReportingOverflow(count)
            return overflow ? .max : total
        }
    }

    /// A shorter interval, from a refresh right after a tick, holds too few frames to divide: the figure
    /// would be 0 or a spike. The same limit as ProcessGPUShares and ProcessNetworkRates; GPUReader keeps
    /// the last figure meanwhile.
    static let minimumInterval: Double = 0.2

    /// Events per second, or nil when the interval or the counter makes no sense (a counter that went
    /// down has restarted).
    static func framesPerSecond(swaps: Int64, seconds: Double) -> Double? {
        guard seconds >= minimumInterval, swaps >= 0 else { return nil }
        return Double(swaps) / seconds
    }

    /// An energy count in joules. The unit label differs between channels and arrives padded with
    /// spaces; an unlabelled count is nanojoules, as the GPU's is. An unknown label is nil, because a
    /// guess here is wrong by a factor of a thousand.
    static func joules(_ count: Int64, unit: String?) -> Double? {
        guard count >= 0 else { return nil }
        switch unit?.trimmingCharacters(in: .whitespaces).lowercased() {
        case nil, "", "nj": return Double(count) / 1e9
        case "uj", "µj":    return Double(count) / 1e6
        case "mj":          return Double(count) / 1e3
        case "pj":          return Double(count) / 1e12
        default:            return nil
        }
    }

    /// Estimated share of the Neural Engine in use, 0…100, or nil on a chip with no known maximum.
    static func neuralEnginePercent(watts: Double, chipName: String?) -> Double? {
        guard watts.isFinite, watts >= 0, let most = neuralEngineMaximumWatts(chipName: chipName) else { return nil }
        return min(100, watts / most * 100)
    }

    /// Rough most the engine draws, by chip family. An Ultra is two dies and so two engines.
    static func neuralEngineMaximumWatts(chipName: String?) -> Double? {
        let words = (chipName ?? "").split(separator: " ")
        let single: Double
        switch words.first(where: { $0.first == "M" && Int($0.dropFirst()) != nil }) {
        case "M1": single = 2
        case "M2": single = 2.5
        case "M3": single = 3
        case "M4": single = 6
        case "M5": single = 8
        case "M6": single = 16
        default:   return nil
        }
        return words.contains("Ultra") ? single * 2 : single
    }
}
