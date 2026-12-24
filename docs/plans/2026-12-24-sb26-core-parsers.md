# SB-26 Core Parsers Implementation Plan
> **For agentic workers:** REQUIRED SUB-SKILL: subagent-driven-strict or executing-plans-strict. Tasks are `### Task N: <name>`; steps use `- [ ]`.

**Goal / Architecture / Tech Stack / Branch:** move the Android command-output parsers and the CPU frequency average into `Sources/Core` with tests, and keep one copy of the IOReport loader in `Sources/Reader`, with no behavior change / pure values in Core, live I/O in Reader (the memory path in `CLAUDE.md`) / Swift, swift-testing / `claude/refactor-core-parsers-5f8fea` (worktree branch).
**Plan review:** Approved, round 2; rejected: [none]

## Confirmed Requirements
- Behavior-preserving refactor; bugs found in the old logic are reported, not fixed.
- Old and new are proven equal by running both on the same inputs.
- No commit, push or PR without the user's yes. The backlog file is not edited.
- `(delegated by the parent session)` This session is a dispatched sub-session and writes the code itself.

## Decision Log
none

## Scope Map
Invariant: the decisions SB-26 names are reachable by a test in `Sources/Core`, IOReport is loaded by one piece of code, and every reader produces the same values from the same input.

| Path | In/out |
|---|---|
| `adb devices -l` parser (`listDevices`) | in (Task 1): inside the backlog's line range |
| `dumpsys battery` key/value split and field conversion | in (Task 1) |
| `dumpsys batterystats` capacity parser | in (Task 1) |
| Cycle count: dumpsys keys, broadcast extra, sysfs | in (Task 1) |
| `getprop` trim | out (follow-up: a one-line trim of `getprop`, not `dumpsys` output) |
| CPU residency-weighted average and `dvfsIndex` | in (Task 2) |
| `voltage-states` byte decoding (`readVoltageStates`), "MCPU" group detection | out (follow-up: untested, outside requested scope) |
| IOReport `dlopen` and symbol lookup, both readers | in (Task 3) |
| IOReport subscription creation, repeated in both readers | out (follow-up: the item names loading only) |
| `IOSDeviceReader`, `GPUReader` parsers | none: not named by SB-26 |

## Impact Map
| Changed symbol | Caller | Before / after |
|---|---|---|
| `listDevices`, `readBattery`, `readCapacity`, `readBroadcastCycleCount`, `readSysfsCycleCount` (bodies) | `AndroidDeviceWorker.doRefresh` only | unchanged: same signatures; worker-level comparison in Task 4 |
| `cycleCountFromDumpsys`, `androidStatusText`, `androidHealthText` (moved) | `doRefresh` only | unchanged: `AndroidDumpsysTests` |
| `CPUFrequency.Reading` (now a typealias) | `CPUReader.swift:36` | unchanged: same member names; type check |
| `CPUFrequency.compute`, `dvfsIndex` | `CPUFrequency.sample` only | unchanged: `CPUFrequencyAverageTests` and Task 4 comparison |
| `CPUFrequency.setup`, `GPUPowerMeter.setup` | their own `init` | unchanged: same symbols required, same fail-soft; live comparison in Task 4 |

## Existing Data & States
none: no persisted change.

## Global Constraints
- `CLAUDE.md`: `Sources/Core` has no I/O; `./run_tests.sh`, never a bare `swift test`; `./build_app.sh --no-launch` only. Do not start, stop or replace the running app or fan helper.
- Stay out of the sibling sessions' files (`SMC.swift`, `cocobat.py`, `appcast.xml`, `update_appcast.sh`, `UpdateUserDriver.swift`, `UpdateAnnouncement.swift`, `scripts/release/test.sh`, README, `CLAUDE.md`).
- `Frameworks/` and `.sparkle-tools/` are copied in for the type check and never committed.
- Comments explain why, at the density of the surrounding files.

## Bugs found in the old logic (reported, not fixed)
- `cycleCountFromDumpsys` returns the first positive value in `Dictionary` iteration order, which is random per instance: with two "cycle" keys the card's cycle count is arbitrary. The move keeps the same loop; sorting the keys would be a behavior change.
- `level * 100 / scale` traps on overflow, so a `level` near `Int.max` in the `dumpsys battery` reply crashes the app. Kept.
- `deviceList` keeps only the first word of the state, so `no permissions` reads as `no` and the card says "Device is no — reconnect the cable." Kept.

## Technical Defaults
- `dumpsys battery` field conversion moves with the key/value split: it is the arithmetic on the raw numbers, which `CLAUDE.md` puts in Core.
- `AndroidDeviceInfo` keeps its stored fields; the reader copies them from the parsed value, so no view changes.
- The accumulator takes closures for the IOReport calls, so they stay as lazy as before (only matching channels, only DVFS states).
- Each reader still requires its own symbols; the shared loader requires only the six both use.

## Risks & Rollback
- A moved parser differs on an edge input → Task 4 compares old and new on fixed and generated inputs → revert the files; nothing persisted.
- The loader change makes IOReport unavailable → the panel hides the rows silently → Task 4 runs old and new readers live on this Mac.
- No Android device is available → `dumpsys` inputs are written by hand and generated; only the `adb devices -l` empty output is a real capture.

### Task 1: Android command-output parsers in Core
Type: refactor · Files: create `Sources/Core/AndroidDumpsys.swift`, `Tests/StatsBarCoreTests/AndroidDumpsysTests.swift`; modify `Sources/Reader/AndroidDeviceReader.swift:9-23,294-434`
Interfaces: Produces `AndroidDumpsys.deviceList(_:) -> [(serial: String, state: String)]`, `.batteryFields(_:) -> [String: String]?`, `.capacity(_:) -> (max: Int?, design: Int?)`, `.cycleCount(fields:) -> Int?`, `.broadcastCycleCount(_:) -> Int?`, `.sysfsCycleCount(_:) -> Int?`, `AndroidBatteryReading(fields:)`.
Test level: unit. `RED: n/a — behavior-preserving, covered by the old/new comparison of Task 4` (the old parsers are `private` in a reader, so no test can reach them before the move).

- [x] Add `Sources/Core/AndroidDumpsys.swift`: the parser bodies moved verbatim, each taking the command's output as a `String`; `androidStatusText`/`androidHealthText` and the field conversion of `doRefresh` become `AndroidBatteryReading.init(fields:)`.

```swift
import Foundation

struct AndroidBatteryReading: Equatable {
    var levelPercent: Int?
    var currentCapacity: Int?
    var voltageV: Double?
    var temperatureC: Double?
    var technology: String
    var isCharging: Bool
    var fullyCharged: Bool
    var healthText: String?
    var maxChargingWatts: Double?
    var cycleCount: Int?
    var externalConnected: Bool

    init(fields bat: [String: String]) {
        let level = Int(bat["level"] ?? "")
        let scale = Int(bat["scale"] ?? "") ?? 100
        if let level, scale > 0 { levelPercent = level * 100 / scale }
        if let counterUah = Int(bat["Charge counter"] ?? ""), counterUah > 0 {
            currentCapacity = counterUah / 1000   // µAh → mAh
        }
        if let v = Int(bat["voltage"] ?? "") { voltageV = Double(v) / 1000.0 }
        if let t = Int(bat["temperature"] ?? "") { temperatureC = Double(t) / 10.0 }
        technology = bat["technology"] ?? ""
        let status = Int(bat["status"] ?? "")
        isCharging = status == 2
        fullyCharged = status == 5
        healthText = Self.healthText(Int(bat["health"] ?? ""))
        if let mc = Int(bat["Max charging current"] ?? ""), let mv = Int(bat["Max charging voltage"] ?? ""),
           mc > 0, mv > 0 {
            maxChargingWatts = (Double(mc) / 1_000_000.0) * (Double(mv) / 1_000_000.0)
        }
        cycleCount = AndroidDumpsys.cycleCount(fields: bat)
        externalConnected = ["AC powered", "USB powered", "Wireless powered"]
            .contains { bat[$0] == "true" }
    }

    private static func healthText(_ code: Int?) -> String? {
        switch code {
        case 2: return "Good"
        case 3: return "Overheat"
        case 4: return "Dead"
        case 5: return "Over voltage"
        case 6: return "Unspecified failure"
        case 7: return "Cold"
        default: return nil   // 1 (unknown) or missing — not worth showing
        }
    }
}
```

- [x] In the reader, each `read…`/`listDevices` function keeps its `DeviceTool.run` call and passes the decoded string to `AndroidDumpsys`; `doRefresh` copies the eleven fields of `AndroidBatteryReading` onto `dev`.
- [x] Each new file opens with a header saying why it is in Core; comments of the moved code go with it.
- [x] Add `AndroidDumpsysTests`: a normal, a malformed and an empty case per parser; the odd behaviors kept (value split at the first colon, `scale` defaulting to 100, design capacity needing a comma, first match winning in `capacity` only); and each guard: `scale` 0 and negative, `Charge counter` 0 and negative, one max-charging value missing or 0, cycle count 0 from each of the three sources, every `health` code, `status` 2 and 5, each of the three "powered" keys. A test of `cycleCount` holds one "cycle" key only, because the order of two is random.
- [x] Run `./run_tests.sh` — expect PASS. Mutate `scale > 0` and the `n > 0` of each cycle parser one at a time; each must turn the suite red; restore.
- [x] Type check the whole tree (`./run_tests.sh` compiles only Core, so it says nothing about the reader edit): `swiftc -parse-as-library -target "$(uname -m)-apple-macos13" -sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk -typecheck $(find Sources -name '*.swift') -F Frameworks` — expect exit 0.
- [x] Ready to commit: the three files — "refactor(android): move the adb output parsers to Core"

### Task 2: CPU frequency average in Core
Type: refactor · Files: create `Sources/Core/CPUFrequencyAverage.swift`, `Tests/StatsBarCoreTests/CPUFrequencyAverageTests.swift`; modify `Sources/Reader/CPUFrequency.swift:19-27,131-188`
Interfaces: Produces `CPUFrequencyReading(allMHz:efficiencyMHz:performanceMHz:superMHz:)`, `CPUFrequencyAverage(efficiencyTable:performanceTable:perCore:)`, `mutating add(channel:stateCount:stateName:residency:)`, `var reading`, `static dvfsIndex(_:) -> Int?`.
Test level: unit. `RED: n/a — behavior-preserving, covered by the old/new comparison of Task 4`.

- [x] Add `Sources/Core/CPUFrequencyAverage.swift`:

```swift
import Foundation

struct CPUFrequencyReading: Equatable {
    let allMHz: Double
    let efficiencyMHz: Double
    let performanceMHz: Double
    /// nil on chips without a Super tier.
    let superMHz: Double?
}

struct CPUFrequencyAverage {
    private let eTable: [Double]
    private let pTable: [Double]
    private let perCore: Bool
    private var effWeighted = 0.0, effActive = 0.0
    private var perfWeighted = 0.0, perfActive = 0.0
    private var superWeighted = 0.0, superActive = 0.0

    init(efficiencyTable: [Double], performanceTable: [Double], perCore: Bool) {
        eTable = efficiencyTable
        pTable = performanceTable
        self.perCore = perCore
    }

    mutating func add(channel name: String, stateCount: () -> Int32,
                      stateName: (Int32) -> String, residency: (Int32) -> Int64) {
        let isEff = perCore ? name.contains("ECPU") : name.hasPrefix("ECPU")
        let isSuper = perCore && name.contains("PCPU")
        let isPerf = perCore ? name.contains("MCPU") : name.hasPrefix("PCPU")
        guard isEff || isPerf || isSuper else { return }
        let table = isEff ? eTable : pTable
        let count = max(0, stateCount())
        for i in 0..<count {
            guard let idx = Self.dvfsIndex(stateName(i)), idx < table.count else { continue }
            let r = Double(residency(i))
            if isEff { effWeighted += r * table[idx]; effActive += r }
            else if isSuper { superWeighted += r * table[idx]; superActive += r }
            else     { perfWeighted += r * table[idx]; perfActive += r }
        }
    }

    var reading: CPUFrequencyReading {
        let eff = effActive > 0 ? effWeighted / effActive : 0
        let perf = perfActive > 0 ? perfWeighted / perfActive : 0
        let sup: Double? = superActive > 0 ? superWeighted / superActive : (perCore ? 0 : nil)
        let totalActive = effActive + perfActive + superActive
        let all = totalActive > 0 ? (effWeighted + perfWeighted + superWeighted) / totalActive : 0
        return CPUFrequencyReading(allMHz: all, efficiencyMHz: eff, performanceMHz: perf, superMHz: sup)
    }

    static func dvfsIndex(_ name: String) -> Int? {
        guard name.hasPrefix("V"), let second = name.dropFirst().first, second.isNumber else { return nil }
        var digits = ""
        for c in name.dropFirst() {
            if c.isNumber { digits.append(c) } else { break }
        }
        return Int(digits)
    }
}
```

- [x] The block above omits comments; carry over the ones at `CPUFrequency.swift:142-145` (channel naming), `:151-157` (why `max(0, …)`), `:178-180` (`dvfsIndex`) and `:56-58` where it applies, and add a file header.
- [x] In `CPUFrequency`, `typealias Reading = CPUFrequencyReading`; `compute` builds a `CPUFrequencyAverage`, feeds each channel from `iterate`, returns `.reading`. `dvfsIndex` is removed.
- [x] Add `CPUFrequencyAverageTests`: weighted average per tier for both channel namings, no channels, unrecognised channel and state names, a negative state count, a state index past the table, `superMHz` 0 versus nil.
- [x] Run `./run_tests.sh` — expect PASS. Mutate `max(0, …)` and `idx < table.count` one at a time; each must turn the suite red; restore.
- [x] Type check the whole tree (`./run_tests.sh` compiles only Core, so it says nothing about the reader edit): `swiftc -parse-as-library -target "$(uname -m)-apple-macos13" -sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk -typecheck $(find Sources -name '*.swift') -F Frameworks` — expect exit 0.
- [x] Ready to commit: the three files — "refactor(cpu): move the frequency average to Core"

### Task 3: One IOReport loader
Type: refactor · Files: create `Sources/Reader/IOReport.swift`; modify `Sources/Reader/CPUFrequency.swift`, `Sources/Reader/GPUPowerMeter.swift`
Interfaces: Produces `IOReportLibrary()?` with `copyChannels`, `createSubscription`, `createSamples`, `createDelta`, `channelName`, `iterate`, and `symbol(_:as:)`.
Test level: e2e (live `libIOReport`, Task 4). `RED: n/a — behavior-preserving, covered by the live old/new comparison of Task 4`: the loader is live I/O, so it stays outside Core and no unit test reaches it.

- [x] Add `Sources/Reader/IOReport.swift`:

```swift
import Foundation

struct IOReportLibrary {
    typealias CopyChannelsInGroup = @convention(c) (CFString?, CFString?, UInt64, UInt64, UInt64) -> Unmanaged<CFMutableDictionary>?
    typealias CreateSubscription = @convention(c) (UnsafeRawPointer?, CFMutableDictionary, UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>?, UInt64, CFTypeRef?) -> Unmanaged<AnyObject>?
    typealias CreateSamples = @convention(c) (AnyObject?, CFMutableDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    typealias CreateSamplesDelta = @convention(c) (CFDictionary, CFDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    typealias GetChannelName = @convention(c) (CFDictionary) -> Unmanaged<CFString>?
    typealias IterateFn = @convention(c) (CFDictionary, @convention(block) (CFDictionary) -> Int32) -> Void

    let copyChannels: CopyChannelsInGroup
    let createSubscription: CreateSubscription
    let createSamples: CreateSamples
    let createDelta: CreateSamplesDelta
    let channelName: GetChannelName
    let iterate: IterateFn
    private let handle: UnsafeMutableRawPointer

    init?() {
        guard let h = dlopen("/usr/lib/libIOReport.dylib", RTLD_NOW),
              let copyChannels = Self.lookup(h, "IOReportCopyChannelsInGroup", CopyChannelsInGroup.self),
              let createSubscription = Self.lookup(h, "IOReportCreateSubscription", CreateSubscription.self),
              let createSamples = Self.lookup(h, "IOReportCreateSamples", CreateSamples.self),
              let createDelta = Self.lookup(h, "IOReportCreateSamplesDelta", CreateSamplesDelta.self),
              let channelName = Self.lookup(h, "IOReportChannelGetChannelName", GetChannelName.self),
              let iterate = Self.lookup(h, "IOReportIterate", IterateFn.self)
        else { return nil }
        handle = h
        self.copyChannels = copyChannels
        self.createSubscription = createSubscription
        self.createSamples = createSamples
        self.createDelta = createDelta
        self.channelName = channelName
        self.iterate = iterate
    }

    func symbol<T>(_ name: String, as type: T.Type) -> T? { Self.lookup(handle, name, type) }

    private static func lookup<T>(_ handle: UnsafeMutableRawPointer, _ name: String, _ type: T.Type) -> T? {
        guard let p = dlsym(handle, name) else { return nil }
        return unsafeBitCast(p, to: T.self)
    }
}
```

- [x] Add a file header to `IOReport.swift` (why it is in Reader, why it is fail-soft, why each caller keeps its own symbols).
- [x] `CPUFrequency.setup` and `GPUPowerMeter.setup` load through `guard let io = IOReportLibrary()`, take their own symbols with `io.symbol`, and drop the duplicated typealiases and the second `IOReportIterate` lookup. `CPUFrequency.setup` still reads the voltage tables first and returns before loading if both are empty. Update the typealias comments in both files.
- [x] Type check the whole tree (`./run_tests.sh` compiles only Core, so it says nothing about the reader edit): `swiftc -parse-as-library -target "$(uname -m)-apple-macos13" -sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk -typecheck $(find Sources -name '*.swift') -F Frameworks` — expect exit 0.
- [x] Ready to commit: the three files — "refactor(ioreport): load the library in one place"

### Task 4: Verification & Docs
Type: docs · Files: none in the repo (harnesses live in the session scratchpad) · `RED: n/a — no executable behavior, checked by the runs below`

- [x] Old `AndroidDeviceWorker` (`git show 7e77fa8:`) and new, over a stub `DeviceTool`, on generated `adb` output run twice per worker (the second pass hits the caches) — every `AndroidDeviceInfo` field equal, `capturedAt` compared only as nil or not (the model is not made `Equatable`). Scenarios: tool missing, empty list, `unauthorized` and `offline` devices, a command returning nil, invalid UTF-8, cycle count from each of the three sources; assert every parsed field is non-default in some row. Generated input holds at most one "cycle" key and no `level` large enough to trap.
- [x] Old and new conversion on a `level` of `Int.max`, each in a subprocess — both trap.
- [x] Old and new `cycleCount` on the same dictionary instance with two "cycle" keys — same answer.
- [x] Old compute against the new accumulator on residency histograms captured from this Mac (per-core group with `perCore: true`, per-cluster group with `perCore: false`) and on generated ones — bit-equal.
- [x] Old and new `CPUFrequency` / `GPUPowerMeter` sampling live side by side — both available, same nil-ness (`superMHz`), readings plausible. Bit equality is the captured-histogram check's job: two subscriptions sample at different instants.
- [x] `./run_tests.sh`, the `swiftc -typecheck` command of `CLAUDE.md`, and `./build_app.sh --no-launch` all pass.
- [x] Extend "Bugs found in the old logic" with anything new and put the list in the report, with the now stale line count in `CLAUDE.md` (not edited here).
- [x] Independent review (`code-review-strict`); report to the user in Vietnamese and ask before committing.

#### Deviations
- The accumulator, loader and test code carry more comments than the blocks above; `CPUFrequency` had one more typealias (`IterateFn`) left to delete.
- Malformed input reached the old/new comparison through the generator (lines without a colon, non-numeric values, CRLF, invalid UTF-8, empty replies), and the real empty `adb devices -l` capture was one of its scenarios.
- On this M6 the per-cluster channels are `EACC`/`PACC0`, which the two-tier filter does not match, so those real histograms compare as all zero. They were also run renamed to `ECPU`/`PCPU`.
