// GPUActivityTests.swift — frames per second and the Neural Engine estimate. Both are quotients, and a
// quotient with the wrong unit or divisor is a believable number.

import Testing
@testable import StatsBarCore

@Suite("GPU activity")
struct GPUActivityTests {

    @Test("Frames are divided by the time they took")
    func frames() {
        #expect(GPUActivity.framesPerSecond(swaps: 60, seconds: 1) == 60)
        #expect(GPUActivity.framesPerSecond(swaps: 60, seconds: 2) == 30)
        #expect(GPUActivity.framesPerSecond(swaps: 0, seconds: 1) == 0)
    }

    @Test("No interval and a restarted counter are no reading, not zero")
    func framesRejected() {
        #expect(GPUActivity.framesPerSecond(swaps: 60, seconds: 0) == nil)
        #expect(GPUActivity.framesPerSecond(swaps: -1, seconds: 1) == nil)
    }

    @Test("An interval under 0.2 s gives no frame rate; 0.2 s does")
    func framesTooSoon() {
        #expect(GPUActivity.framesPerSecond(swaps: 1, seconds: 0.005) == nil)
        #expect(GPUActivity.framesPerSecond(swaps: 12, seconds: 0.199) == nil)
        let atLimit = GPUActivity.framesPerSecond(swaps: 12, seconds: 0.2)
        #expect(atLimit.map { abs($0 - 60) < 1e-9 } == true)
    }

    @Test("Channels are added up; a negative one is skipped and huge ones saturate")
    func totalSwaps() {
        #expect(GPUActivity.totalSwaps([]) == 0)
        #expect(GPUActivity.totalSwaps([40, 20]) == 60)
        #expect(GPUActivity.totalSwaps([40, .min, 20, -1]) == 60)
        #expect(GPUActivity.totalSwaps([.max, .max]) == .max)
    }

    @Test("A frame counter that has never moved is no data; once it has, it stays one")
    func frameCounterMoves() {
        var counter = FrameCounter()
        counter.record(framesPerSecond: nil)
        counter.record(framesPerSecond: 0)
        #expect(!counter.hasMoved)
        counter.record(framesPerSecond: 60)
        #expect(counter.hasMoved)
        counter.record(framesPerSecond: 0)
        counter.record(framesPerSecond: nil)
        #expect(counter.hasMoved)
    }

    @Test("Every unit label lands on the same joule", arguments: [
        (Int64(2_000_000_000), "nJ"), (2_000_000, "uJ"), (2_000_000, "µJ"), (2_000, "mJ"),
        (2_000_000_000_000, "pJ"), (2_000_000_000, " nJ  "), (2_000_000_000, ""),
    ])
    func units(count: Int64, unit: String) {
        #expect(GPUActivity.joules(count, unit: unit) == 2)
    }

    @Test("No label means nanojoules; an unknown label or a negative count is no reading")
    func unitEdges() {
        #expect(GPUActivity.joules(1_000_000_000, unit: nil) == 1)
        #expect(GPUActivity.joules(1, unit: "events") == nil)
        #expect(GPUActivity.joules(-1, unit: "nJ") == nil)
    }

    @Test("The maximum follows the family, and an Ultra has two engines", arguments: [
        ("Apple M1", 2.0), ("Apple M1 Pro", 2), ("Apple M2 Ultra", 5), ("Apple M4 Max", 6),
        ("Apple M5", 8), ("Apple M6", 16), ("Apple M6 Ultra", 32),
    ])
    func maximum(chip: String, watts: Double) {
        #expect(GPUActivity.neuralEngineMaximumWatts(chipName: chip) == watts)
    }

    @Test("A chip with no known maximum has no estimate", arguments: [
        "Apple M9", "Intel(R) Core(TM) i7-9750H CPU @ 2.60GHz", "", nil,
    ])
    func unknownChip(chip: String?) {
        #expect(GPUActivity.neuralEnginePercent(watts: 1, chipName: chip) == nil)
    }

    @Test("The share is watts over the maximum, capped at 100")
    func share() {
        #expect(GPUActivity.neuralEnginePercent(watts: 1, chipName: "Apple M1") == 50)
        #expect(GPUActivity.neuralEnginePercent(watts: 9, chipName: "Apple M1") == 100)
        #expect(GPUActivity.neuralEnginePercent(watts: 0, chipName: "Apple M1") == 0)
        #expect(GPUActivity.neuralEnginePercent(watts: .nan, chipName: "Apple M1") == nil)
    }

    @Test("A channel that has never moved is no data; once it has, its zero is a reading")
    func withheldUntilItMoves() {
        var load = NeuralEngineLoad()
        #expect(load.percent(watts: nil, chipName: "Apple M1") == nil)
        #expect(load.percent(watts: 0, chipName: "Apple M1") == nil)
        #expect(load.percent(watts: 1, chipName: "Apple M1") == 50)
        #expect(load.percent(watts: 0, chipName: "Apple M1") == 0)
        #expect(load.percent(watts: nil, chipName: "Apple M1") == nil)
    }
}
