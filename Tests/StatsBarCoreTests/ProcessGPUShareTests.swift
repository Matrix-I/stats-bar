// ProcessGPUShareTests.swift — cumulative GPU time per connection into a share per process. Every
// mistake here yields a tidy ranked table with the wrong process on top.

import Testing
@testable import StatsBarCore

@Suite("Process GPU share")
struct ProcessGPUShareTests {
    private let second: UInt64 = 1_000_000_000

    private func client(_ id: UInt64, pid: Int, _ command: String = "app", ms: UInt64) -> GPUClientSample {
        GPUClientSample(client: id, pid: pid, command: command, gpuNanoseconds: ms * 1_000_000)
    }

    // MARK: The registry's owner string

    @Test("The owner is read from the registry's text")
    func owner() {
        let plain = GPUClientSample.owner(from: "pid 415, WindowServer")
        #expect(plain?.pid == 415)
        #expect(plain?.command == "WindowServer")
        #expect(GPUClientSample.owner(from: "pid 7, Foo, Inc. Helper")?.command == "Foo, Inc. Helper")
    }

    @Test("Text in another form has no owner", arguments: [
        "", "WindowServer", "pid , WindowServer", "pid x, WindowServer", "pid 0, kernel_task", "pid 5", "pid 5, ",
    ])
    func ownerRejected(text: String) {
        #expect(GPUClientSample.owner(from: text) == nil)
    }

    // MARK: Shares

    @Test("The first sample measures nothing, however much time it carries")
    func firstSample() {
        var s = ProcessGPUShares()
        s.update(with: [client(1, pid: 10, ms: 900_000)], atNanoseconds: second)
        #expect(s.shares.isEmpty)
        #expect(!s.hasMeasured)
    }

    @Test("The share is GPU time over the time that passed")
    func share() {
        var s = ProcessGPUShares()
        s.update(with: [client(1, pid: 10, ms: 1_000)], atNanoseconds: second)
        s.update(with: [client(1, pid: 10, ms: 1_500)], atNanoseconds: 3 * second)
        #expect(s.shares == [ProcessGPUShare(pid: 10, command: "app", percent: 25)])
        #expect(s.hasMeasured)
    }

    @Test("One process's connections are added together, and one closing does not cancel another")
    func connectionsAddUp() {
        var s = ProcessGPUShares()
        s.update(with: [client(1, pid: 10, ms: 5_000), client(2, pid: 10, ms: 100), client(3, pid: 10, ms: 100)],
                 atNanoseconds: second)
        s.update(with: [client(2, pid: 10, ms: 200), client(3, pid: 10, ms: 300)], atNanoseconds: 2 * second)
        #expect(s.shares == [ProcessGPUShare(pid: 10, command: "app", percent: 30)])
    }

    @Test("A connection seen for the first time counts from now")
    func newConnection() {
        var s = ProcessGPUShares()
        s.update(with: [client(1, pid: 10, ms: 0)], atNanoseconds: second)
        s.update(with: [client(1, pid: 10, ms: 100), client(2, pid: 20, ms: 800_000)], atNanoseconds: 2 * second)
        #expect(s.shares.map(\.pid) == [10, 20])
        #expect(s.shares.map(\.percent) == [10, 0])
    }

    @Test("A counter that fell, or a connection under another pid, counts nothing and does not trap")
    func restartedCounter() {
        var s = ProcessGPUShares()
        s.update(with: [client(1, pid: 10, ms: 500), client(2, pid: 20, ms: 100)], atNanoseconds: second)
        s.update(with: [client(1, pid: 10, ms: 100), client(2, pid: 21, ms: 900)], atNanoseconds: 2 * second)
        #expect(s.shares.map(\.percent) == [0, 0])
    }

    @Test("Highest first, the pid deciding between equals; idle processes stay in the table")
    func ranking() {
        var s = ProcessGPUShares()
        let ids: [(UInt64, Int)] = [(1, 30), (2, 10), (3, 20)]
        s.update(with: ids.map { client($0.0, pid: $0.1, ms: 0) }, atNanoseconds: second)
        s.update(with: [client(1, pid: 30, ms: 0), client(2, pid: 10, ms: 0), client(3, pid: 20, ms: 400)],
                 atNanoseconds: 2 * second)
        #expect(s.shares.map(\.pid) == [20, 10, 30])
    }

    @Test("Overlapping queues cannot take more than the whole GPU")
    func capped() {
        var s = ProcessGPUShares()
        s.update(with: [client(1, pid: 10, ms: 0)], atNanoseconds: second)
        s.update(with: [client(1, pid: 10, ms: 1_700)], atNanoseconds: 2 * second)
        #expect(s.shares.first?.percent == 100)
    }

    @Test("A sample too soon changes nothing, and the next one measures the whole interval")
    func tooSoon() {
        var s = ProcessGPUShares()
        s.update(with: [client(1, pid: 10, ms: 0)], atNanoseconds: second)
        s.update(with: [client(1, pid: 10, ms: 90)], atNanoseconds: second + second / 10)
        #expect(!s.hasMeasured)
        s.update(with: [client(1, pid: 10, ms: 500)], atNanoseconds: 2 * second)
        #expect(s.shares.first?.percent == 50)
    }

    @Test("After a long gap the table is measuring again, not showing an average over the gap")
    func longGap() {
        var s = ProcessGPUShares()
        s.update(with: [client(1, pid: 10, ms: 0)], atNanoseconds: second)
        s.update(with: [client(1, pid: 10, ms: 500)], atNanoseconds: 2 * second)
        s.update(with: [client(1, pid: 10, ms: 9_000)], atNanoseconds: 60 * second)
        #expect(s.shares.isEmpty)
        #expect(!s.hasMeasured)
        s.update(with: [client(1, pid: 10, ms: 9_100)], atNanoseconds: 61 * second)
        #expect(s.shares.first?.percent == 10)
    }

    @Test("A baseline is needed with no sample, after a long gap, or when the clock went back")
    func needsBaseline() {
        var s = ProcessGPUShares()
        #expect(s.needsBaseline(atNanoseconds: second))
        s.update(with: [], atNanoseconds: 5 * second)
        #expect(!s.needsBaseline(atNanoseconds: 5 * second))
        #expect(!s.needsBaseline(atNanoseconds: 15 * second))
        #expect(s.needsBaseline(atNanoseconds: 15 * second + 1))
        #expect(s.needsBaseline(atNanoseconds: 4 * second))
    }

    @Test("A clock that goes backwards re-primes instead of trapping")
    func backwardsClock() {
        var s = ProcessGPUShares()
        s.update(with: [client(1, pid: 10, ms: 0)], atNanoseconds: 5 * second)
        s.update(with: [client(1, pid: 10, ms: 100)], atNanoseconds: second)
        s.update(with: [client(1, pid: 10, ms: 300)], atNanoseconds: 2 * second)
        #expect(s.shares.first?.percent == 20)
    }
}
