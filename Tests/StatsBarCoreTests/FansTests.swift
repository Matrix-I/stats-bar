// FansTests.swift — the root helper's state: which fans it holds, and whether they really went back.
//
// The failure these guard against is silent by nature. A fan the SMC refused to take back keeps
// spinning at a fixed speed whatever the temperature does, and the only thing that can say so is this
// state: if it forgets the fan, the helper answers `ok`, the watchdog stops looking and the app shows
// Auto. So most tests here ask two questions of the same event — what does the SMC hold now, and does
// the helper know it.

import Foundation
import Testing
@testable import StatsBarCore

/// An SMC with two fans that refuses exactly what a test tells it to.
private final class FakeSMC: FanSMC {
    var values: [String: Double] = [
        "FNum": 2,
        "F0Mn": 1200, "F0Mx": 5779, "F0Md": 0, "F0Tg": 0,
        "F1Mn": 1200, "F1Mx": 6241, "F1Md": 0, "F1Tg": 0,
    ]
    /// Writes still to be refused, per key; `.max` refuses for ever.
    var refusals: [String: Int] = [:]
    /// Keys for which the SMC gives no answer at all, which is not the same as not having them.
    var silent: Set<String> = []
    /// Models that take a mode write only while Ftst is 1.
    var gatesMode = false
    var refusesClosing = false
    private(set) var writes: [String] = []

    func exists(_ key: String) throws -> Bool {
        if silent.contains(key) { throw FanError("no answer for \(key)") }
        return values[key] != nil
    }

    func read(_ key: String) -> Double? { silent.contains(key) ? nil : values[key] }
    func writeUInt8(_ key: String, _ value: UInt8) throws { try write(key, Double(value)) }
    func writeFloat(_ key: String, _ value: Float) throws { try write(key, Double(value)) }

    private func write(_ key: String, _ value: Double) throws {
        writes.append("\(key)=\(Int(value))")
        guard try exists(key) else { throw FanError("\(key) does not exist") }
        if gatesMode, key.hasSuffix("Md"), values["Ftst"] != 1 { throw FanError("\(key) is gated") }
        if refusesClosing, key == "Ftst", value == 0 { throw FanError("refused Ftst") }
        if let left = refusals[key], left > 0 {
            refusals[key] = left == .max ? left : left - 1
            throw FanError("refused \(key)")
        }
        values[key] = value
    }
}

private final class Bench {
    let smc = FakeSMC()
    private(set) var paused: TimeInterval = 0
    private(set) var logged: [String] = []
    private(set) lazy var fans = Fans(smc: smc, pause: { [unowned self] in paused += $0 },
                                      log: { [unowned self] in logged.append($0) })

    func tick(_ times: Int = 1, silence: TimeInterval? = 0) {
        for _ in 0..<times { fans.tick(silence: silence) }
    }
}

private func isError(_ reply: FanReply, containing text: String) -> Bool {
    if case let .error(message) = reply { return message.contains(text) }
    return false
}

@Suite("Fan helper state")
struct FansTests {

    // MARK: the plain paths

    @Test("max, ping and auto on an SMC that accepts everything")
    func plainRoundTrip() {
        let b = Bench()
        #expect(b.fans.reply(to: "max") == .ok)
        #expect(b.smc.values["F0Tg"] == 5779)
        #expect(b.smc.values["F1Tg"] == 6241)
        #expect(b.fans.overridden == [0, 1])
        #expect(b.fans.reply(to: "ping") == .ok)

        #expect(b.fans.reply(to: "auto") == .ok)
        #expect(b.smc.values["F0Md"] == 0)
        #expect(b.smc.values["F1Md"] == 0)
        #expect(b.fans.overridden.isEmpty)
        #expect(b.fans.reply(to: "ping") == .error(FanProtocol.notOverridden))
        #expect(b.paused == 0)
    }

    @Test("a refused target hands every fan back and reports the cause")
    func failedSetRestores() {
        let b = Bench()
        b.smc.refusals["F1Tg"] = .max
        #expect(b.fans.reply(to: "max") == .error("refused F1Tg"))
        #expect(b.smc.values["F0Md"] == 0)
        #expect(b.smc.values["F1Md"] == 0)
        #expect(b.fans.overridden.isEmpty)
    }

    @Test("the lower-case mode key of newer Macs is handed back too")
    func lowerCaseModeKey() {
        let b = Bench()
        b.smc.values["FNum"] = 1
        b.smc.values["F0Md"] = nil
        b.smc.values["F0md"] = 0
        #expect(b.fans.reply(to: "set 0 3000") == .ok)
        #expect(b.smc.values["F0md"] == 1)
        #expect(b.fans.reply(to: "auto") == .ok)
        #expect(b.smc.values["F0md"] == 0)
    }

    // MARK: a refused return to Auto

    @Test("a mode write refused once is retried within the same command")
    func refusedOnce() {
        let b = Bench()
        _ = b.fans.reply(to: "max")
        b.smc.refusals["F0Md"] = 1
        #expect(b.fans.reply(to: "auto") == .ok)
        #expect(b.smc.values["F0Md"] == 0)
        #expect(b.fans.overridden.isEmpty)
    }

    @Test("a fan that keeps refusing is reported, remembered, and does not hold up the other")
    func refusesForEver() {
        let b = Bench()
        _ = b.fans.reply(to: "max")
        b.smc.refusals["F0Md"] = .max
        #expect(isError(b.fans.reply(to: "auto"), containing: "refused F0Md"))
        #expect(b.smc.values["F1Md"] == 0)
        #expect(b.fans.overridden == [0])
        // Not notOverridden: that reply would tell the app everything is back to normal.
        #expect(isError(b.fans.reply(to: "ping"), containing: "refused F0Md"))
    }

    @Test("the retries of one command are bounded, whatever the number of fans refusing")
    func boundedRetries() {
        let b = Bench()
        _ = b.fans.reply(to: "max")
        b.smc.refusals = ["F0Md": .max, "F1Md": .max]
        _ = b.fans.reply(to: "auto")
        // SIGTERM and sleep wait behind this on the helper's queue.
        #expect(b.paused > 0)
        #expect(b.paused <= 0.5)
    }

    @Test("a failing max is over well inside the app's 2 s, however many fans are slow")
    func boundedCommand() {
        let b = Bench()
        b.smc.values["FNum"] = 6
        for fan in 0..<6 {
            b.smc.values["F\(fan)Mn"] = 1200
            b.smc.values["F\(fan)Mx"] = 6000
            b.smc.values["F\(fan)Md"] = 0
            b.smc.values["F\(fan)Tg"] = 0
            b.smc.refusals["F\(fan)Tg"] = 9
        }
        #expect(b.fans.reply(to: "max") == .ok)
        #expect(b.paused < 0.5)

        let before = b.paused
        for fan in 0..<6 { b.smc.refusals["F\(fan)Tg"] = fan == 5 ? .max : 9 }
        b.smc.refusals["F0Md"] = .max
        #expect(b.fans.reply(to: "auto") != .ok)
        b.smc.refusals["F0Md"] = 0
        let auto = b.paused
        #expect(auto - before < 0.5)
        #expect(b.fans.reply(to: "max") != .ok)
        #expect(b.paused - auto < 1)
    }

    @Test("the watchdog tick tries again without a client, without waiting, and without filling the log")
    func tickRetries() {
        let b = Bench()
        _ = b.fans.reply(to: "max")
        b.smc.refusals["F0Md"] = .max
        _ = b.fans.reply(to: "auto")
        let paused = b.paused
        let lines = b.logged.count

        b.tick(100, silence: nil)
        #expect(b.paused == paused)
        #expect(b.logged.count == lines)
        #expect(b.fans.overridden == [0])

        b.smc.refusals = [:]
        b.tick(silence: nil)
        #expect(b.smc.values["F0Md"] == 0)
        #expect(b.fans.overridden.isEmpty)
        #expect(b.fans.reply(to: "ping") == .error(FanProtocol.notOverridden))
        #expect(b.logged.count == lines + 1)

        let writes = b.smc.writes.count
        b.tick(10, silence: nil)
        #expect(b.smc.writes.count == writes)
    }

    @Test("a fan taken over again is not handed back by the retry of an earlier Auto")
    func overrideWinsOverRetry() {
        let b = Bench()
        _ = b.fans.reply(to: "max")
        b.smc.refusals = ["F0Md": .max, "F1Md": .max]
        _ = b.fans.reply(to: "auto")
        b.smc.refusals = [:]
        #expect(b.fans.reply(to: "set 0 3000") == .ok)
        b.tick()
        #expect(b.smc.values["F0Md"] == 1)     // the user's new choice
        #expect(b.smc.values["F1Md"] == 0)     // still owed to the earlier Auto
        #expect(b.fans.overridden == [0])
        #expect(b.fans.reply(to: "ping") == .ok)
    }

    @Test("a refused write to a fan that is not in manual mode is not a failure")
    func refusedButAlreadyAutomatic() {
        let b = Bench()
        b.smc.values["F0Md"] = 3               // a system-owned mode, neither 0 nor manual
        b.smc.refusals["F0Md"] = .max
        #expect(b.fans.reply(to: "auto") == .ok)
        #expect(b.fans.overridden.isEmpty)
    }

    @Test("a failed command says so when its clean-up failed as well")
    func failedSetAndFailedRestore() {
        let b = Bench()
        b.smc.refusals = ["F0Tg": .max]
        b.smc.silent = []
        _ = b.fans.reply(to: "set 1 3000")
        b.smc.refusals["F1Md"] = .max
        let reply = b.fans.reply(to: "set 0 3000")
        #expect(isError(reply, containing: "refused F0Tg"))
        #expect(isError(reply, containing: "refused F1Md"))
        #expect(b.fans.overridden == [1])
    }

    // MARK: the watchdog

    @Test("silence past the limit hands the fans back; a talking client keeps them")
    func watchdog() {
        let b = Bench()
        _ = b.fans.reply(to: "max")
        b.tick(silence: FanControlTiming.watchdog)
        #expect(b.fans.overridden == [0, 1])
        b.tick(silence: FanControlTiming.watchdog + 1)
        #expect(b.fans.overridden.isEmpty)
        #expect(b.smc.values["F0Md"] == 0)
    }

    @Test("a hung client and a refusing fan do not cost the queue a full retry every second")
    func watchdogAndRefusal() {
        let b = Bench()
        _ = b.fans.reply(to: "max")
        b.smc.refusals["F0Md"] = .max
        b.tick(silence: 11)
        let paused = b.paused
        b.tick(20, silence: 30)
        #expect(b.paused == paused)
        #expect(b.fans.overridden == [0])
    }

    // MARK: FNum

    @Test("an unreadable fan count is not zero fans")
    func countUnreadable() {
        let b = Bench()
        b.smc.values["F1Md"] = 1               // left behind by a helper that died
        b.smc.silent = ["FNum"]
        #expect(isError(b.fans.reply(to: "auto"), containing: "number of fans"))
        #expect(isError(b.fans.reply(to: "max"), containing: "number of fans"))

        b.smc.silent = []
        b.tick(silence: nil)
        #expect(b.smc.values["F1Md"] == 0)
        #expect(b.fans.reply(to: "auto") == .ok)
    }

    @Test("a count that becomes readable late does not take back a fan the app holds by then")
    func countReadableAfterOverride() {
        let b = Bench()
        b.smc.values["F1Md"] = 1
        b.smc.silent = ["FNum"]
        _ = b.fans.restoreAuto()
        b.smc.silent = []
        #expect(b.fans.reply(to: "set 0 3000") == .ok)
        b.tick()
        #expect(b.smc.values["F0Md"] == 1)
        #expect(b.smc.values["F1Md"] == 0)
    }

    @Test("a count that stops being readable later does not strand the fans")
    func countLostLater() {
        let b = Bench()
        _ = b.fans.reply(to: "max")
        b.smc.silent = ["FNum"]
        #expect(b.fans.reply(to: "auto") == .ok)
        #expect(b.smc.values["F0Md"] == 0)
        #expect(b.smc.values["F1Md"] == 0)
    }

    @Test("a mode key the SMC does not answer for is not a missing one")
    func modeKeySilent() {
        let b = Bench()
        b.smc.values["F0Md"] = 1
        b.smc.silent = ["F0Md"]
        #expect(isError(b.fans.reply(to: "auto"), containing: "F0Md"))
        b.smc.silent = []
        b.tick(silence: nil)
        #expect(b.smc.values["F0Md"] == 0)
    }

    @Test("a Mac without fans has nothing to report")
    func noFans() {
        let b = Bench()
        b.smc.values = ["FNum": 0]
        #expect(b.fans.reply(to: "auto") == .ok)
        #expect(b.smc.writes.isEmpty)
    }

    // MARK: Ftst

    @Test("Ftst is opened before the mode and closed after it")
    func gateOrder() {
        let b = Bench()
        b.smc.values["FNum"] = 1
        b.smc.values["Ftst"] = 0
        _ = b.fans.reply(to: "set 0 3000")
        _ = b.fans.reply(to: "auto")
        #expect(b.smc.writes == ["Ftst=1", "F0Md=1", "F0Tg=3000", "F0Md=0", "Ftst=0"])
    }

    @Test("Ftst is never written on a Mac without it")
    func gateAbsent() {
        let b = Bench()
        _ = b.fans.reply(to: "max")
        _ = b.fans.reply(to: "auto")
        #expect(!b.smc.writes.contains { $0.hasPrefix("Ftst") })
    }

    @Test("Ftst stays open while the refusals are retried, and is closed even if they never stop")
    func gateAndRefusal() {
        let b = Bench()
        b.smc.values["FNum"] = 1
        b.smc.values["Ftst"] = 0
        _ = b.fans.reply(to: "max")
        b.smc.refusals["F0Md"] = 2
        #expect(b.fans.reply(to: "auto") == .ok)
        #expect(b.smc.writes.suffix(4) == ["F0Md=0", "F0Md=0", "F0Md=0", "Ftst=0"])

        _ = b.fans.reply(to: "max")
        b.smc.refusals["F0Md"] = .max
        #expect(isError(b.fans.reply(to: "auto"), containing: "refused F0Md"))
        #expect(b.smc.values["Ftst"] == 0)
    }

    @Test("a refused Ftst is reported and retried like a fan")
    func gateRefuses() {
        let b = Bench()
        b.smc.values["Ftst"] = 0
        _ = b.fans.reply(to: "max")
        b.smc.refusals["Ftst"] = .max
        #expect(isError(b.fans.reply(to: "auto"), containing: "refused Ftst"))
        b.smc.refusals = [:]
        b.tick(silence: nil)
        #expect(b.smc.values["Ftst"] == 0)
        #expect(b.fans.reply(to: "ping") == .error(FanProtocol.notOverridden))
    }

    @Test("an Ftst an earlier Auto could not close stays open for a fan taken over since")
    func pendingGateYieldsToOverride() {
        let b = Bench()
        b.smc.values["Ftst"] = 0
        _ = b.fans.reply(to: "max")
        b.smc.refusals["Ftst"] = .max
        _ = b.fans.reply(to: "auto")
        b.smc.refusals = [:]
        #expect(b.fans.reply(to: "set 0 3000") == .ok)
        b.tick()
        #expect(b.smc.values["Ftst"] == 1)
    }

    @Test("the retry leaves Ftst open while another fan is held on purpose")
    func gateStaysOpenForHeldFan() {
        let b = Bench()
        b.smc.values["Ftst"] = 0
        _ = b.fans.reply(to: "max")
        b.smc.refusals["F1Md"] = .max
        _ = b.fans.reply(to: "auto")
        _ = b.fans.reply(to: "set 0 3000")
        b.smc.refusals = [:]
        b.tick()
        #expect(b.smc.values["F1Md"] == 0)
        #expect(b.smc.values["Ftst"] == 1)
    }

    // MARK: a mode write that needs Ftst

    private func gatedBench() -> Bench {
        let b = Bench()
        b.smc.values["Ftst"] = 0
        b.smc.gatesMode = true
        return b
    }

    @Test("a gated fan that refuses for a while goes back, whichever path is trying", arguments: [1, 9, 11, 25])
    func gatedRefusals(refusals: Int) {
        let b = gatedBench()
        _ = b.fans.reply(to: "max")
        b.smc.refusals["F0Md"] = refusals
        _ = b.fans.reply(to: "auto")
        #expect(b.smc.values["Ftst"] == 0)
        #expect(b.smc.values["F1Md"] == 0)
        for _ in 0..<refusals {
            b.tick(silence: nil)
            #expect(b.smc.values["Ftst"] == 0)
        }
        #expect(b.smc.values["F0Md"] == 0)
        #expect(b.fans.reply(to: "ping") == .error(FanProtocol.notOverridden))
    }

    @Test("a second Auto succeeds after the first left the gate closed")
    func gatedSecondAuto() {
        let b = gatedBench()
        _ = b.fans.reply(to: "max")
        b.smc.refusals["F0Md"] = 12
        #expect(isError(b.fans.reply(to: "auto"), containing: "F0Md"))
        #expect(b.fans.reply(to: "auto") == .ok)
        #expect(b.smc.values["F0Md"] == 0)
        #expect(b.smc.values["Ftst"] == 0)
    }

    @Test("startup recovers a fan left in manual mode behind a closed gate", arguments: [0, 4])
    func gatedCrashRecovery(refusals: Int) {
        let b = gatedBench()
        b.smc.values["F1Md"] = 1
        b.smc.refusals["F1Md"] = refusals
        #expect(b.fans.restoreAuto() == nil)
        #expect(b.smc.values["F1Md"] == 0)
        #expect(b.smc.values["Ftst"] == 0)
    }

    @Test("retrying one gated fan leaves the gate alone while the app holds another")
    func gatedRetryBesideHeldFan() {
        let b = gatedBench()
        _ = b.fans.reply(to: "max")
        b.smc.refusals["F1Md"] = .max
        _ = b.fans.reply(to: "auto")
        #expect(b.fans.reply(to: "set 0 3000") == .ok)
        let writes = b.smc.writes.count
        b.tick(5)
        #expect(!b.smc.writes.dropFirst(writes).contains { $0.hasPrefix("Ftst") || $0.hasPrefix("F0") })
        #expect(b.smc.values["Ftst"] == 1)
        #expect(b.smc.values["F0Md"] == 1)
    }

    @Test("a gate opened for a retry and then refusing to close is still owed")
    func gatedCloseRefused() {
        let b = gatedBench()
        b.smc.values["F0Md"] = 1
        b.smc.values["F1Md"] = 1
        b.smc.refusals["F1Md"] = .max
        _ = b.fans.restoreAuto()
        b.smc.refusals = [:]
        b.smc.refusesClosing = true
        b.tick(silence: nil)
        #expect(b.smc.values["F1Md"] == 0)
        #expect(isError(b.fans.reply(to: "ping"), containing: "refused Ftst"))
        b.smc.refusesClosing = false
        b.tick(silence: nil)
        #expect(b.smc.values["Ftst"] == 0)
        #expect(b.fans.reply(to: "ping") == .error(FanProtocol.notOverridden))
    }

    // MARK: startup

    @Test("startup hands back what a dead helper left in manual mode", arguments: [0, 3])
    func crashRecovery(refusals: Int) {
        let b = Bench()
        b.smc.values["F0Md"] = 1
        b.smc.values["F1Md"] = 1
        b.smc.values["Ftst"] = 1
        b.smc.refusals["F1Md"] = refusals
        #expect(b.fans.restoreAuto() == nil)
        #expect(b.smc.values["F0Md"] == 0)
        #expect(b.smc.values["F1Md"] == 0)
        #expect(b.smc.values["Ftst"] == 0)
    }

    @Test("a fan that refuses at startup is remembered although this helper never set it")
    func crashRecoveryRefused() {
        let b = Bench()
        b.smc.values["F1Md"] = 1
        b.smc.refusals["F1Md"] = .max
        #expect(b.fans.restoreAuto() != nil)
        #expect(b.fans.overridden == [1])
        b.smc.refusals = [:]
        b.tick(silence: nil)
        #expect(b.smc.values["F1Md"] == 0)
        #expect(b.fans.overridden.isEmpty)
    }
}
