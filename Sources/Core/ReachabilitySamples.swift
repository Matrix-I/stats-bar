// ReachabilitySamples.swift — the Network popover's Internet connection, Latency and Jitter figures,
// built from the reachability probes as Stats builds them: jitter moves a sixteenth of the way to each
// new difference between consecutive latencies, and both figures shown are means of the last 90.
//
// Two differences from Stats, on purpose. A failed probe adds no latency, where Stats records its
// time-out, so one dropped request does not put seconds into the mean; and nothing stands in for a value
// that has not been measured, where Stats puts a 0 into the jitter mean before there is a jitter.
//
// A probe that had to open its connection says the Internet answers and nothing about latency: TCP and
// TLS set-up is several round trips, and Stats, probing all day, never shows it.
//
// The probe runs only while the popover is open, so samples can be hours apart. Old ones, and those of
// another primary interface, are dropped rather than averaged with the new network's.

import Foundation

/// What one probe came back with. Latencies are in milliseconds.
enum ProbeOutcome: Equatable {
    case failed
    /// Answered, on a connection opened for this request.
    case newConnection(latency: Double)
    /// Answered on a connection already open: the latency is a round trip.
    case reusedConnection(latency: Double)
}

struct ReachabilitySamples: Equatable {
    static let capacity = 90
    static let maximumAge: Duration = .seconds(90)
    /// Answers in a row on new connections after which their times are taken after all: something on the
    /// way, a proxy say, keeps no connection, and there would never be a figure.
    static let newConnectionsBeforeSampling = 3

    private var latencies: [Double] = []
    private var jitters: [Double] = []
    private var previousLatency: Double?
    private var jitter: Double?
    private var lastSucceeded: Bool?
    private var lastProbeAt: ContinuousClock.Instant?
    private var interface: String?
    private var newConnectionsInARow = 0

    /// Changes each time the samples are dropped, so that a reply to a probe sent before is not taken for
    /// one of the new network.
    private(set) var generation = 0

    init() {}

    private init(generation: Int, interface: String?) {
        self.generation = generation
        self.interface = interface
    }

    /// One probe's outcome, for the generation it was sent in.
    mutating func record(_ outcome: ProbeOutcome, generation sent: Int, at now: ContinuousClock.Instant) {
        guard sent == generation else { return }
        // A popover left open through sleep is never reopened, so dropIfStale does not run. The same
        // generation: this reply is the first of the new samples, not one of the old network's.
        if isStale(at: now) { self = ReachabilitySamples(generation: generation, interface: interface) }
        lastProbeAt = now
        lastSucceeded = outcome != .failed
        let latency: Double
        switch outcome {
        case .failed:
            newConnectionsInARow = 0
            return
        case .newConnection(let time):
            newConnectionsInARow += 1
            guard newConnectionsInARow > Self.newConnectionsBeforeSampling else { return }
            latency = time
        case .reusedConnection(let time):
            newConnectionsInARow = 0
            latency = time
        }
        Self.append(latency, to: &latencies)
        if let previousLatency {
            let difference = abs(latency - previousLatency)
            let next = jitter.map { $0 + (difference - $0) / 16 } ?? difference
            jitter = next
            Self.append(next, to: &jitters)
        }
        previousLatency = latency
    }

    /// Called when the popover opens.
    mutating func dropIfStale(at now: ContinuousClock.Instant) {
        if isStale(at: now) { drop() }
    }

    /// ContinuousClock instants, which go on through sleep.
    private func isStale(at now: ContinuousClock.Instant) -> Bool {
        guard let lastProbeAt else { return false }
        return lastProbeAt.duration(to: now) > Self.maximumAge
    }

    /// Called with every read of the primary interface, nil while there is none.
    mutating func observe(interface current: String?) {
        if let interface, interface != current { drop() }
        interface = current
    }

    /// "Checking…" until the first probe has come back: "Offline" there would report an outage nobody has
    /// measured.
    var statusText: String {
        guard let lastSucceeded else { return "Checking…" }
        return lastSucceeded ? "Online" : "Offline"
    }

    var latencyMs: Double? { Self.mean(latencies) }
    var jitterMs: Double? { Self.mean(jitters) }
    var latencyText: String { text(latencyMs) }
    var jitterText: String { text(jitterMs) }

    private func text(_ milliseconds: Double?) -> String {
        if lastSucceeded == false { return "Unknown" }
        return milliseconds.map { String(format: "%.2f ms", $0) } ?? "n/a"
    }

    private mutating func drop() {
        self = ReachabilitySamples(generation: generation + 1, interface: interface)
    }

    private static func append(_ value: Double, to values: inout [Double]) {
        values.append(value)
        if values.count > capacity { values.removeFirst(values.count - capacity) }
    }

    private static func mean(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }
}
