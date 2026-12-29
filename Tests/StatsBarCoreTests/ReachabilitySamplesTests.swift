// ReachabilitySamplesTests.swift — the Network popover's latency and jitter figures. What they must not
// do is average in something that was never measured: a failed probe's time-out, a leading zero, or the
// samples of another network.

import Testing
@testable import StatsBarCore

@Suite("Reachability samples")
struct ReachabilitySamplesTests {

    private let start = ContinuousClock.now

    /// Samples from probes one second apart on a kept connection; nil is a failed one.
    private func samples(_ latencies: [Double?]) -> ReachabilitySamples {
        samples(outcomes: latencies.map { $0.map(ProbeOutcome.reusedConnection) ?? .failed })
    }

    private func samples(outcomes: [ProbeOutcome]) -> ReachabilitySamples {
        var s = ReachabilitySamples()
        for (i, outcome) in outcomes.enumerated() {
            s.record(outcome, generation: s.generation, at: start + .seconds(i))
        }
        return s
    }

    @Test("before the first answer the popover says it is checking and has no figures")
    func beforeTheFirstAnswer() {
        let s = ReachabilitySamples()
        #expect(s.statusText == "Checking…")
        #expect(s.latencyText == "n/a")
        #expect(s.jitterText == "n/a")
    }

    @Test("one answer gives a latency and no jitter yet, not a jitter of zero")
    func oneAnswer() {
        let s = samples([20])
        #expect(s.statusText == "Online")
        #expect(s.latencyText == "20.00 ms")
        #expect(s.jitterMs == nil)
        #expect(s.jitterText == "n/a")
    }

    @Test("jitter starts at the first difference and then moves a sixteenth of the way")
    func jitter() {
        // Differences 10 and 30: J is 10, then 10 + (30 - 10) / 16 = 11.25. The mean of the two is shown.
        #expect(samples([20, 30]).jitterText == "10.00 ms")
        let s = samples([20, 30, 60])
        #expect(s.jitterMs == 10.625)
        #expect(s.latencyText == "36.67 ms")
    }

    @Test("a failed probe adds no sample and reads Offline and Unknown until an answer comes")
    func failedProbe() {
        var s = samples([20, 30, nil])
        #expect(s.statusText == "Offline")
        #expect(s.latencyText == "Unknown")
        #expect(s.jitterText == "Unknown")
        s.record(.reusedConnection(latency: 40), generation: s.generation, at: start + .seconds(3))
        #expect(s.latencyMs == 30)          // 20, 30, 40: no time-out among them
        #expect(s.jitterMs == 10)           // differences 10 and 10, the second from the last answer
    }

    @Test("a first probe that fails reads Offline")
    func firstProbeFails() {
        let s = samples([nil])
        #expect(s.statusText == "Offline")
        #expect(s.latencyText == "Unknown")
    }

    // A connection's first request pays for TCP and TLS, several times a round trip.
    @Test("an answer on a new connection is Online but no latency sample")
    func newConnection() {
        let s = samples(outcomes: [.newConnection(latency: 122)])
        #expect(s.statusText == "Online")
        #expect(s.latencyText == "n/a")
        #expect(s.jitterText == "n/a")
    }

    @Test("a new connection in the middle of a run adds nothing and does not restart the series")
    func newConnectionMidRun() {
        let s = samples(outcomes: [.reusedConnection(latency: 20), .reusedConnection(latency: 30),
                                   .newConnection(latency: 500), .reusedConnection(latency: 60)])
        #expect(s.jitterMs == 10.625)       // as for 20, 30, 60
        #expect(s.latencyText == "36.67 ms")
    }

    // Behind a proxy that closes after every answer there would otherwise be no figure at all.
    @Test("after three answers in a row on new connections the next ones are samples")
    func onlyNewConnections() {
        let three = Array(repeating: ProbeOutcome.newConnection(latency: 122), count: 3)
        #expect(samples(outcomes: three).latencyMs == nil)
        let more = samples(outcomes: three + [.newConnection(latency: 40), .newConnection(latency: 50)])
        #expect(more.latencyMs == 45)
        #expect(more.jitterMs == 10)
    }

    @Test("a kept connection or a failure starts the count of three again", arguments: [
        ProbeOutcome.reusedConnection(latency: 20), .failed])
    func countStartsAgain(between: ProbeOutcome) {
        let two = Array(repeating: ProbeOutcome.newConnection(latency: 122), count: 2)
        let s = samples(outcomes: two + [between] + two)
        #expect(s.latencyMs == (between == .failed ? nil : 20))
    }

    @Test("the means are over the last 90 latencies and the last 90 jitters")
    func ninetySamples() {
        // 1000 and then ninety 10s: the outlier has left the latencies, and ninety-one samples have made
        // ninety jitters, the first of them |10 - 1000|.
        var latencies: [Double?] = [1_000]
        latencies += Array(repeating: 10, count: 90)
        #expect(samples(latencies).latencyMs == 10)
        let jitterBefore = samples(latencies).jitterMs!
        let jitterAfter = samples(latencies + [10]).jitterMs!
        #expect(jitterAfter < jitterBefore / 1.05)      // the first, largest jitter has left too
    }

    @Test("samples older than 90 s are dropped, those of 90 s are kept")
    func staleness() {
        var kept = samples([20])
        kept.dropIfStale(at: start + .seconds(90))
        #expect(kept.latencyMs == 20)
        var dropped = samples([20])
        dropped.dropIfStale(at: start + .seconds(91))
        #expect(dropped.latencyMs == nil)
        #expect(dropped.statusText == "Checking…")
    }

    // A popover left open through sleep is not reopened, and may wake on another network with the same
    // interface name.
    @Test("an answer more than 90 s after the last probe starts the samples again and is kept")
    func staleWhileOpen() {
        var s = samples([20, 30])
        let sent = s.generation
        s.record(.reusedConnection(latency: 40), generation: sent, at: start + .seconds(92))
        #expect(s.latencyMs == 40)
        #expect(s.jitterMs == nil)
        s.record(.reusedConnection(latency: 50), generation: s.generation, at: start + .seconds(93))
        #expect(s.latencyMs == 45)
        #expect(s.jitterMs == 10)
    }

    @Test("an answer 90 s after the last probe joins the samples")
    func notYetStaleWhileOpen() {
        var s = samples([20, 30])
        s.record(.reusedConnection(latency: 40), generation: s.generation, at: start + .seconds(91))
        #expect(s.latencyMs == 30)
    }

    @Test("a change of the primary interface drops the samples, the same interface does not")
    func interfaceChange() {
        var s = ReachabilitySamples()
        s.observe(interface: "en0")
        s.record(.reusedConnection(latency: 20), generation: s.generation, at: start)
        s.observe(interface: "en0")
        #expect(s.latencyMs == 20)
        s.observe(interface: "en7")
        #expect(s.latencyMs == nil)
        #expect(s.statusText == "Checking…")
    }

    @Test("the first interface read is not a change")
    func firstInterface() {
        var s = samples([20])
        s.observe(interface: "en0")
        #expect(s.latencyMs == 20)
    }

    @Test("a reply to a probe sent on the previous network is not recorded")
    func lateReply() {
        var s = ReachabilitySamples()
        s.observe(interface: "en0")
        let sent = s.generation
        s.observe(interface: "en7")
        s.record(.reusedConnection(latency: 20), generation: sent, at: start)
        #expect(s.latencyMs == nil)
        #expect(s.statusText == "Checking…")
    }
}
