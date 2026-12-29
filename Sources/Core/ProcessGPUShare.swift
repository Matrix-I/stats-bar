// ProcessGPUShare.swift — cumulative GPU time per client in, a ranked share of the GPU per process out.
//
// The driver keeps one registry entry per open GPU connection, each with the time its command queues
// have used since it was opened. A process can hold several and closes them as it goes, so the
// differences are taken per CONNECTION and only then added up per process. Summing first would let one
// closing connection cancel out the work of another, and the process would drop out of the table for
// that second.
//
// The rest is ProcessNetworkRates' problem and has its answers: a first sample measures nothing, a new
// connection is primed before it is measured, a counter that fell is a different one, and a gap longer
// than the machine was watching is not "now". As in that table, idle processes stay in, at 0 %.

import Foundation

struct GPUClientSample: Equatable {
    /// The connection's registry entry ID, never reused while the machine is up.
    var client: UInt64
    var pid: Int
    var command: String
    var gpuNanoseconds: UInt64

    /// The owner from the registry's "pid 415, WindowServer". Nil when it is not in that form. A name
    /// may itself contain a comma, so only the first one separates.
    static func owner(from creator: String) -> (pid: Int, command: String)? {
        guard creator.hasPrefix("pid ") else { return nil }
        let parts = creator.dropFirst(4).split(separator: ",", maxSplits: 1)
        guard parts.count == 2, let pid = Int(parts[0]), pid > 0 else { return nil }
        let command = parts[1].trimmingCharacters(in: .whitespaces)
        return command.isEmpty ? nil : (pid, command)
    }
}

struct ProcessGPUShare: Equatable {
    var pid: Int
    var command: String
    /// Of the time that passed, 0…100.
    var percent: Double
}

struct ProcessGPUShares {
    static let minimumInterval: Double = 0.2
    static let maximumInterval: Double = 10

    private var previous: [UInt64: GPUClientSample] = [:]
    private var lastSampleNanos: UInt64?
    private(set) var shares: [ProcessGPUShare] = []
    /// False until two samples close enough together have been compared, so the table can say it is
    /// still measuring.
    private(set) var hasMeasured = false

    /// Whether a sweep taken at `now` could only prime the baseline, as in ProcessNetworkRates: there
    /// is no sample yet, the last one is older than `maximumInterval`, or the clock went back.
    func needsBaseline(atNanoseconds now: UInt64) -> Bool {
        guard let last = lastSampleNanos, now >= last else { return true }
        return Double(now - last) / 1_000_000_000 > Self.maximumInterval
    }

    mutating func update(with samples: [GPUClientSample], atNanoseconds now: UInt64) {
        guard let last = lastSampleNanos, now >= last else { return prime(with: samples, at: now) }
        let elapsed = now - last
        // Too soon to divide by. The baseline stays, so the next sample measures the whole interval.
        guard Double(elapsed) / 1_000_000_000 >= Self.minimumInterval else { return }
        defer { prime(with: samples, at: now) }
        guard Double(elapsed) / 1_000_000_000 <= Self.maximumInterval else {
            shares = []
            hasMeasured = false
            return
        }

        var used: [Int: (command: String, nanoseconds: Double)] = [:]
        for sample in samples {
            var delta = 0.0
            if let before = previous[sample.client], before.pid == sample.pid,
               sample.gpuNanoseconds >= before.gpuNanoseconds {
                delta = Double(sample.gpuNanoseconds - before.gpuNanoseconds)
            }
            used[sample.pid, default: (sample.command, 0)].nanoseconds += delta
        }
        hasMeasured = true
        shares = used.map { pid, use in
            ProcessGPUShare(pid: pid, command: use.command,
                            percent: min(100, use.nanoseconds / Double(elapsed) * 100))
        }.sorted {
            $0.percent != $1.percent ? $0.percent > $1.percent : $0.pid < $1.pid
        }
    }

    private mutating func prime(with samples: [GPUClientSample], at now: UInt64) {
        previous = Dictionary(samples.map { ($0.client, $0) }, uniquingKeysWith: { first, _ in first })
        lastSampleNanos = now
    }
}
