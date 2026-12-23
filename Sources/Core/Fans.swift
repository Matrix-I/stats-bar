// Fans.swift — what the helper does to the fans: put one in manual mode at a speed, drive them all to
// their ceilings, and hand them all back to the SMC.
//
// The sequence, as measured on the M1 Pro this was written on: F<n>Md (`ui8 `) is the mode, 0 for the
// SMC's own controller and 1 for manual; F<n>Tg (`flt `) is the target, and in manual mode it is what
// the fan servoes to. Some Apple Silicon models additionally gate manual mode behind `Ftst`, which has
// to be 1 before F<n>Md is accepted — this machine does not have that key, so it is written only where
// it exists. A refused return to Auto opens it again for the same reason. Every number written comes
// out of FanTarget, the clamp both binaries compile.
//
// Only the helper uses this, yet it lives in Core: it decides whether a fan is still at a fixed speed,
// and a mistake there is silent — the app shows Auto while the fan ignores the temperature. Behind
// FanSMC the tests can make an SMC refuse, which no real one does on request. The hardware, the clock
// and the log all come in from Helper/main.swift.

import Foundation

/// The SMC as the fan logic needs it; SMCWriter in the helper, a fake in the tests.
protocol FanSMC: AnyObject {
    /// Throws when the SMC gives no answer. That is kept apart from "no such key" because the fan logic
    /// skips a key that does not exist, and skipping one that does leaves a fan in manual mode.
    func exists(_ key: String) throws -> Bool
    /// nil for a missing key, a failed read, or a value that is not a finite number.
    func read(_ key: String) -> Double?
    func writeUInt8(_ key: String, _ value: UInt8) throws
    func writeFloat(_ key: String, _ value: Float) throws
}

struct FanError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

final class Fans {
    /// Some Apple Silicon models refuse a write for a moment after a mode change. Half a second is far
    /// longer than that settle, and short enough for what waits behind it on the helper's queue: the
    /// app gives a command 2 s, launchd gives SIGTERM 20 s, and sleep waits 30 s.
    private static let attempts = 10
    private static let pauseBetweenAttempts: TimeInterval = 0.05

    private let smc: FanSMC
    private let pause: (TimeInterval) -> Void
    private let log: (String) -> Void

    /// Fans in manual mode as far as this helper knows: those it holds for the app, and those it is
    /// trying to hand back.
    private(set) var overridden: Set<Int> = []

    // What a return to Auto still owes. Each part stays set until the SMC has accepted it, and `tick`
    // keeps working through them.
    /// Fans to hand back. Never one the app has taken over again since.
    private var returning: Set<Int> = []
    /// FNum has not been readable since the last restoreAuto, so there may be fans not in `returning`.
    private var countPending = false
    private var gatePending = false
    /// Why the last attempt did not finish.
    private var refusal = ""

    /// The last FNum that named any fans. Fans do not come and go, so a later failed read must not make
    /// the helper forget the ones it is holding.
    private var knownCount: Int?

    init(smc: FanSMC, pause: @escaping (TimeInterval) -> Void, log: @escaping (String) -> Void) {
        self.smc = smc
        self.pause = pause
        self.log = log
    }

    /// The fans the app wants at a fixed speed, which the watchdog and `ping` go by.
    private var held: Set<Int> { overridden.subtracting(returning) }

    /// The message for a return to Auto that is not complete; nil when nothing is owed.
    private var unfinishedReturn: String? {
        guard !returning.isEmpty || countPending || gatePending else { return nil }
        return FanProtocol.stillReturning + refusal
    }

    /// FNum, bounded to the protocol's index range; nil when it has never been readable, which is not
    /// the same as 0. The bound is applied to the Double, before the Int conversion: `read` has already
    /// refused non-finite values, and clamping first means the conversion can never be handed something
    /// out of Int's range.
    var count: Int? {
        guard let n = smc.read("FNum") else { return knownCount }
        let count = Int(min(Double(FanCommand.fanIndices.upperBound), max(0, n)))
        guard count > 0 else { return knownCount ?? 0 }
        knownCount = count
        return count
    }

    private func requireCount() throws -> Int {
        guard let count else { throw FanError("the number of fans could not be read") }
        return count
    }

    // MARK: - Commands

    /// Carries out one line from the app and returns the answer.
    func reply(to line: String) -> FanReply {
        guard let command = FanCommand(line: line) else { return .error("unknown command") }
        do {
            switch command {
            case .version:
                return .version(FanProtocol.version)
            case .ping:
                if !held.isEmpty { return .ok }
                return .error(unfinishedReturn ?? FanProtocol.notOverridden)
            case let .set(fan, rpm):
                try set(fan: fan, rpm: rpm)
            case .max:
                try driveAllToMax()
            case .auto:
                if let unfinished = restoreAuto() { return .error(unfinished) }
            }
            return .ok
        } catch {
            // A half-applied override is worse than none: hand everything back before reporting.
            log("\(line): \(error)")
            let unfinished = restoreAuto()
            return .error([String(describing: error), unfinished].compactMap { $0 }.joined(separator: FanProtocol.noteSeparator))
        }
    }

    private func limits(_ fan: Int) -> (minimum: Double, maximum: Double)? {
        guard let lo = smc.read("F\(fan)Mn"), let hi = smc.read("F\(fan)Mx") else { return nil }
        return (lo, hi)
    }

    private func set(fan: Int, rpm: Double) throws {
        guard try fan < requireCount() else { throw FanError("fan \(fan) does not exist") }
        guard let l = limits(fan),
              let target = FanTarget.clamped(rpm: rpm, minimum: l.minimum, maximum: l.maximum) else {
            throw FanError("fan \(fan) publishes no usable speed range")
        }
        try drive([(fan, target)])
    }

    private func driveAllToMax() throws {
        let all = try (0..<requireCount()).compactMap { fan in
            limits(fan).map { (fan: fan, minimum: $0.minimum, maximum: $0.maximum) }
        }
        let targets = FanTarget.maxTargets(all)
        guard !targets.isEmpty else { throw FanError("no fan publishes a usable speed range") }
        try drive(targets)
    }

    /// The mode key is `F<n>Md` on M1-era Macs but `F<n>md` on newer ones (e.g. M5/M6 Mac mini); nil
    /// when the fan has neither.
    private func modeKey(_ fan: Int) throws -> String? {
        try ["F\(fan)Md", "F\(fan)md"].first { try smc.exists($0) }
    }

    /// The fans share the retries, so this pauses for at most 0.45 s however many of them are slow.
    private func drive(_ targets: [(fan: Int, rpm: Double)]) throws {
        if try smc.exists("Ftst") { try smc.writeUInt8("Ftst", 1) }
        gatePending = false     // open on purpose now, so an earlier Auto must not close it
        for t in targets {
            guard let mode = try modeKey(t.fan) else { throw FanError("fan \(t.fan) has no mode key") }
            try smc.writeUInt8(mode, 1)
            overridden.insert(t.fan)
            returning.remove(t.fan)
        }
        // Retried because the SMC can refuse F<n>Tg until it has acted on the mode change. A key that
        // still refuses after that is reported, not retried forever.
        var remaining = targets
        for attempt in 1...Self.attempts {
            var refused: Error?
            remaining = remaining.filter { t in
                do { try smc.writeFloat("F\(t.fan)Tg", Float(t.rpm)); return false } catch { refused = error; return true }
            }
            guard let refused else { return }
            guard attempt < Self.attempts else { throw refused }
            pause(Self.pauseBetweenAttempts)
        }
    }

    // MARK: - Back to Auto

    /// Every fan back under SMC control; nil on success, or what is still outstanding, which `tick` then
    /// keeps trying. One fan refusing does not stop the others from being handed back. Covers all fans,
    /// not only the ones in `overridden` — at startup the set is empty but a previous instance of the
    /// helper may have died with fans still in manual mode.
    ///
    /// The fans share the retries, so this pauses for at most 0.45 s however many of them refuse.
    @discardableResult
    func restoreAuto() -> String? {
        returning = overridden
        countPending = true
        gatePending = true
        for attempt in 1...Self.attempts {
            tryToReturn(isLastAttempt: attempt == Self.attempts)
            if unfinishedReturn == nil { return nil }
            if attempt < Self.attempts { pause(Self.pauseBetweenAttempts) }
        }
        if let unfinishedReturn { log(unfinishedReturn) }
        return unfinishedReturn
    }

    /// Called every second. `silence` is the time since the app last said anything, nil without an app.
    func tick(silence: TimeInterval?) {
        // One attempt and no pause, so a fan that never gives in costs the queue nothing; and no log
        // line until it does, because restoreAuto has already written why.
        if unfinishedReturn != nil {
            tryToReturn(isLastAttempt: true)
            if unfinishedReturn == nil { log("the fans that had refused are back under automatic control") }
        }
        if !held.isEmpty, silence ?? .infinity > FanControlTiming.watchdog {
            log("no ping for \(Int(FanControlTiming.watchdog)) s — restoring automatic control")
            restoreAuto()
        }
    }

    private func tryToReturn(isLastAttempt: Bool) {
        var failures: [String] = []
        if countPending {
            if let count {
                returning.formUnion(Set(0..<count).subtracting(held))
                countPending = false
            } else {
                failures.append("the number of fans could not be read")
            }
        }
        for fan in returning.sorted() {
            do {
                try handBack(fan)
                returning.remove(fan)
                overridden.remove(fan)
            } catch {
                overridden.insert(fan)
                failures.append(String(describing: error))
            }
        }
        // Ftst goes last, since the mode writes may need it open. It is closed even when a fan has not
        // let go: that is how the SMC gets the other fans back, and handBack can open it again.
        if gatePending, isLastAttempt || (returning.isEmpty && !countPending) {
            do {
                if try smc.exists("Ftst") { try writeZero("Ftst") { $0 == 0 } }
                gatePending = false
            } catch {
                failures.append(String(describing: error))
            }
        }
        refusal = failures.joined(separator: "; ")
    }

    private func handBack(_ fan: Int) throws {
        guard let key = try modeKey(fan) else { return }
        do {
            try writeZero(key) { $0 != 1 }
        } catch {
            guard try openGateForReturn() else { throw error }
            try writeZero(key) { $0 != 1 }
        }
    }

    /// True when Ftst was closed and is now open, which makes a refused mode write worth repeating. The
    /// closing is noted as owed first, because even a write reported as refused may have landed. With a
    /// fan held for the app the gate is open already, and is not this method's to touch.
    private func openGateForReturn() throws -> Bool {
        guard held.isEmpty, try smc.exists("Ftst"), smc.read("Ftst") != 1 else { return false }
        gatePending = true
        try smc.writeUInt8("Ftst", 1)
        return true
    }

    /// Writes 0, and accepts a refusal if the key already reads as something harmless: newer SMCs have
    /// modes besides 0 and 1, and a fan the system owns is not one this helper has to give back.
    private func writeZero(_ key: String, orAlready isHarmless: (Double) -> Bool) throws {
        do {
            try smc.writeUInt8(key, 0)
        } catch {
            guard let value = smc.read(key), isHarmless(value) else { throw error }
        }
    }
}
