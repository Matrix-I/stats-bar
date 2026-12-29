// LoadAveragesTests.swift — the raw figure must match `uptime`; the per-core one is the same divided by
// the core count. Printed the wrong way round, both still look like load averages.

import Testing
@testable import StatsBarCore

@Suite("Load averages")
struct LoadAveragesTests {

    @Test("Raw stays as the kernel gave it, per core is divided")
    func rawAndPerCore() {
        let load = LoadAverages(raw: [2, 4, 6], cores: 8)
        #expect(load?.raw == [2, 4, 6])
        #expect(load?.perCore == [0.25, 0.5, 0.75])
    }

    @Test("No answer, a short answer and no cores are all nil")
    func rejects() {
        #expect(LoadAverages(raw: [], cores: 8) == nil)
        #expect(LoadAverages(raw: [1, 2], cores: 8) == nil)
        #expect(LoadAverages(raw: [1, 2, 3], cores: 0) == nil)
    }
}
