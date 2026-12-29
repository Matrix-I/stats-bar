# Disk Metric Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: subagent-driven-strict or executing-plans-strict. Tasks are `### Task N: <name>`; steps use `- [ ]`.

**Goal:** StatsBar shows the startup disk the way the Stats app does: how full it is, live read and write rates with a history, totals, temperature, health, and the processes behind the traffic.
**Architecture:** The memory path's four steps. `Reader/DiskDevice` finds the startup disk in the IOKit registry and reads its driver counters and NVMe health log; `Reader/ProcessDisk` reads per-process counters; the arithmetic is in `Sources/Core` (`DiskCapacity`, `DiskCounters`, `DiskActivity`, `NVMeHealthLog`); `Model/DiskInfo` holds the result; `View/DiskSection` draws it. No subprocess, no root, no new dependency.
**Tech Stack:** Swift, SwiftUI and AppKit, IOKit, swift-testing through `./run_tests.sh`.
**Branch:** `feature/disk-metrics`, from `origin/main` at a00d5f3.

**Plan review:** Approved, round 3 (round 1: 4 Important, round 2: 2 Important, all fixed); rejected: none. Task 8, added during execution: one round, 3 Important, all fixed, the fixes not reviewed again

## Confirmed Requirements

- Contents follow the Stats screenshot the user supplied: usage ring, Free, Used, Write, Read, usage history, totals, temperature, health, top processes with read and write columns.
- The menu-bar item is on by default, like every other metric, so existing users see it after updating.
- Startup disk only. External disks are not listed.
- Totals show both figures: since startup, which is what Stats shows, and over the SSD's life, from SMART.
- DETAILS and SMART are two sections with every field Stats shows in them (Task 8, added during execution).

## Decision Log

| Decision | Where recorded |
|---|---|
| Item on by default; startup disk only; both totals (user, 2026-12-29) | not posted: the project has no ticket system. PR line: "Disk is on by default, covers the startup disk only, and shows totals both since startup and over the SSD's life." |
| DETAILS and SMART split, with all of Stats' fields (user, 2026-12-29, during execution) | not posted: as above. PR line: "The popover carries the Details and SMART rows of Stats 3.1.6." |

## Measured before planning

Taken on this Mac (Mac18,5, macOS 27.3.1) with throwaway programs. All code below was compiled and run in a copy of the repo.

| Question | Result |
|---|---|
| Which "free" does Stats show? | 80.6 GB in the screenshot. `volumeAvailableCapacityForImportantUsage` gave 80.58 GB, `volumeAvailableCapacity` 78.56 GB |
| What is Stats' "Total read"? | 190.43 GB in the screenshot; the driver's `Bytes (Read)` read 191.66 GB minutes later. It counts from boot |
| SMART without root? | Yes: 57 °C, 0% used, 30.6 TB read and 5.3 TB written over the drive's life |
| Are the counters right? | 268,435,456 bytes written and read back: the driver counted 268,931,072 and 268,435,456, `proc_pid_rusage` exactly 268,435,456 both ways |
| Cost | driver counters 6 µs; capacity 3–35 ms; health log about 1 ms; per-process sweep about 1.2 ms for 848 pids |
| Which processes are visible? | 516 of 848. The others belong to other users, mostly root |
| Do the tests catch a removed guard? | Six guards removed one at a time; the suite went red each time |

Not verified: the live Stats app could not be opened from here, so the comparison rests on the user's screenshot. No Intel Mac, SATA disk or Fusion Drive was available; the tree does typecheck for x86_64.

## Scope Map

Invariant: every figure in the Disk popover, the hub row and the menu bar describes the disk that holds `/`, and a figure that could not be read is shown as missing, never as zero. One exception: after a failed capacity read the last capacity stays, because it moves slowly.

| Path | Verdict |
|---|---|
| Capacity, counters, rates, health log | in (Tasks 1–4) |
| A mounted `.dmg` with its own block-storage driver | in (Task 4): the disk is found from `/`; checked with an image mounted |
| Drive without an NVMe health log | in (Tasks 4, 5, 8): the SMART section, Temperature and Health are left out; rendered in Task 8 |
| ATA SMART, for a SATA startup disk | out (follow-up): Stats reads it only behind a setting that is off by default |
| Popover, menu-bar glyph, hub row, hub switch, hub Refresh | in (Tasks 5–8) |
| Popover taller than the screen (903 pt with every row) | in (Task 8): the rows scroll past 90% of the screen height, the buttons stay |
| Any figure before its first read or after a failed one | in (Tasks 2, 4, 5, 6): "…" in the popover and the hub, the drive symbol alone in the menu bar |
| External and network disks | out (user excluded) |
| Fusion Drive | out (follow-up: the walk follows one of its two drives; outside requested scope) |
| Other users' processes in the table | out: only root may read them. The popover says so under the table and in its empty text, and the README says it too |
| Low-space or temperature alerts | out (follow-up; not requested) |

## Impact Map

| Changed symbol | Caller | Before → after | Verdict |
|---|---|---|---|
| `ProcessRow` gains `leadingValue: String? = nil` | `MemorySection.swift:184`, `CPUSection.swift:327`, `NetworkSection.swift:219` | same view: with nil the old `Text` is drawn | unchanged (Task 7 looks at one of them) |
| `StatMetric` gains `.disk` | `StatsBarApp.swift` `allCases` loops and two switches | one more item, between Memory and Network | intended (Tasks 6, 7) |
| `ControlCenterView` gains a `disk` argument | `StatsBarApp.swift:234`, its only caller | must pass the reader | intended (Task 6; does not compile without it) |
| `ProcessNetworkSample`, `UsageHistory` | reused, not changed | — | unchanged |
| `ProcessNetworkRates` gains `sweepFailed()` (deviation, from the whole-branch review: a failed process sweep read as an idle disk) | only `DiskReader` calls it | — | unchanged for the Network popover |
| `BatteryDetailView.initialScreenHeight`, `panelHeightFraction` lose `private` (Task 8) | the Battery popover, and now the Disk popover | same values | unchanged |

## Existing Data & States

| Case | Behaviour | Checked by |
|---|---|---|
| Existing user, no `showDiskItem` key | item shown (confirmed) | Task 7 |
| Item hidden, popover and hub closed | reader stops reading | Task 4 program, "nothing is read when nobody looks" |
| Only the hub open | capacity and rates stay live; no health log or process sweep | Task 4 program |
| Item shown again after more than 10 s hidden | rates restart; no average over the gap | Task 2, `longGap` |
| App starts on a Mac that has been up for days | first sample is not a rate | Task 2, `firstSample` |
| Volume that reports 0 for the important-usage key | falls back to the plain free figure | Task 1, `fallsBackToAvailable` |
| SSD past its rated endurance | health 0%, not negative | Task 3, `pastRating` |
| Read reports success with an empty page | no reading, not "100% healthy" | Task 3, `unusablePages` |
| Drive with several warnings at once, or one the specification does not name | one line each, in red; "Unknown warning" | Task 8, `criticalWarnings` and the `alert` render |
| Spare exactly at the drive's threshold | not low; Apple's drives report a threshold of 99 with 100 left | Task 8, `lowSpare` |

## Global Constraints

- Project and global rules: `CLAUDE.md`, `~/.claude/CLAUDE.md`. No I/O in `Sources/Core`; comments say why; `&-` is not a substitute for a guard.
- Commit only when the user asks. "Ready to commit" steps stop at listing the files.
- Do not quit, replace or launch over the user's running StatsBar without asking; use `./build_app.sh --no-launch`, since the plain form runs `pkill`.
- Do not change the version in `build_app.sh`.
- Verification: `./run_tests.sh`, the whole-tree typecheck in `CLAUDE.md`, `./build_app.sh --no-launch`.

## Technical Defaults

- Ring green, orange, red at 70 and 85%, not Stats' blue — the RAM tab and the hub already use that ramp.
- Reads blue, writes red — as in the Stats screenshot, and as download and upload are in the Network tab.
- Each half of the chart has its own axis, as in Stats, but never below 1 MB/s, so idle noise does not look like load.
- Decimal units (`fmtBytes`) — Finder's and Stats' convention for disks.
- `ProcessNetworkRates` is reused for the table; renaming it to something neutral is a separate refactor.
- A new `DiskActivity` instead of `ThroughputTracker` — the chart needs to know which ticks measured something; its header says so.
- Health is 100 minus the drive's percentage used, which is how Stats' 100% reads here.
- DETAILS and SMART follow the rows and order of Stats 3.1.6's `popup.swift`, always open rather than behind its expand button. Its two "Total read" / "Total written" pairs keep this plan's names, "since startup" and "Lifetime", so that they can be told apart. Where Stats shows "Unavailable", the row is left out, and SMART goes with its heading.
- Power cycles and hours are plain integers, as in Stats.
- Deviations after the whole-branch review (the user's decision, 2026-12-29): the process table always keeps the height of five rows, so the popover does not jump or lose its scroll position; a second sweep 0.3 s after a priming one fills the table sooner, as in the Network popover; the two rate columns have spoken labels.
- Up to five rows. Capacity is read about every 10 s, health about every 5 s, processes every second; the last two only while the popover is open.
- `NVMeSMARTLibExternal.h` is not in the IOKit module, so the one function needed is called through its table offset; a bridging header would change the build for every file.

## Risks & Rollback

| Risk | Mitigation | Revert |
|---|---|---|
| The SMART function table changes in a future macOS | It is a public, versioned COM interface; a failed `QueryInterface` hides the rows | revert Task 4's `healthLog()` |
| The capacity call is slow | runs in the background, one at a time | raise the interval |
| A crowded menu bar | one switch in the hub turns the item off | — |

Nothing is persisted except the `showDiskItem` preference, which an older version ignores. Reverting the PR removes the feature.

### Task 1: Disk capacity

**Type:** feature · **Test level:** unit

**Files:**
- Create `Sources/Core/DiskCapacity.swift`
- Create `Tests/StatsBarCoreTests/DiskCapacityTests.swift`

**Interfaces:** Consumes `roundedInt(_:)` (Formatting.swift). Produces `DiskCapacity.init?(total: Int64?, available: Int64?, importantUsage: Int64?)`, `total`, `free`, `used: UInt64`, `usedFraction`, `usagePercent: Double`.

- [x] Write the failing test. `Tests/StatsBarCoreTests/DiskCapacityTests.swift` (new file, complete):

```swift
// DiskCapacityTests.swift — pins which "free" figure is used and what happens when one is missing.

import Testing
@testable import StatsBarCore

@Suite("Disk capacity")
struct DiskCapacityTests {
    @Test("Free is the figure Finder shows, purgeable space included")
    func prefersImportantUsage() throws {
        // Read off a 245 GB Mac whose Finder said 80.6 GB available while df said 78.6.
        let c = try #require(DiskCapacity(total: 245_054_767_104, available: 78_557_790_208,
                                          importantUsage: 80_582_142_584))
        #expect(c.free == 80_582_142_584)
        #expect(c.used == 164_472_624_520)
        #expect(roundedInt(c.usagePercent) == 67)
    }

    @Test("A volume that does not answer the important-usage key is not drawn as full",
          arguments: [Int64?.none, 0])
    func fallsBackToAvailable(importantUsage: Int64?) throws {
        let c = try #require(DiskCapacity(total: 1000, available: 400, importantUsage: importantUsage))
        #expect(c.free == 400)
        #expect(c.used == 600)
    }

    @Test("Free above total is clamped, not subtracted into a crash")
    func clampsFree() throws {
        let c = try #require(DiskCapacity(total: 1000, available: 900, importantUsage: 1200))
        #expect(c.free == 1000)
        #expect(c.used == 0)
        #expect(c.usedFraction == 0)
    }

    @Test("A disk that really is full reads 100%")
    func fullDisk() throws {
        let c = try #require(DiskCapacity(total: 1000, available: 0, importantUsage: 0))
        #expect(c.usagePercent == 100)
    }

    @Test("No size, or no free figure, is no reading rather than 0%")
    func missingFigures() {
        #expect(DiskCapacity(total: nil, available: 1, importantUsage: 1) == nil)
        #expect(DiskCapacity(total: 0, available: 0, importantUsage: 0) == nil)
        #expect(DiskCapacity(total: 1000, available: nil, importantUsage: nil) == nil)
        #expect(DiskCapacity(total: 1000, available: -1, importantUsage: nil) == nil)
    }
}
```

- [x] Run `./run_tests.sh --filter 'Disk capacity|DiskCapacity'`. Expect FAIL: the test target does not compile, `cannot find 'DiskCapacity' in scope`.
- [x] Write the implementation. `Sources/Core/DiskCapacity.swift` (new file, complete):

```swift
// DiskCapacity.swift — how full the startup disk is, from the volume figures macOS hands out.
//
// macOS gives two different answers to "how much is free". The plain one (df, volumeAvailableCapacity)
// counts only blocks nobody holds. The other, volumeAvailableCapacityForImportantUsage, adds the
// purgeable space macOS would clear when something needs it, and is the figure Finder shows. On the
// machine this was written on they were 78.6 GB and 80.6 GB. The second is used here, so the panel
// agrees with Finder.

import Foundation

struct DiskCapacity: Equatable {
    let total: UInt64
    let free: UInt64

    /// nil when there is no usable reading: a disk of unknown size has no percentage, and 0% would read
    /// as an empty disk.
    ///
    /// `importantUsage` falls back to `available` when it is missing or 0. A volume that does not support
    /// the key reports 0 rather than failing, which would draw a disk with room on it as 100% full.
    init?(total: Int64?, available: Int64?, importantUsage: Int64?) {
        guard let total, total > 0 else { return nil }
        let important = importantUsage.flatMap { $0 > 0 ? $0 : nil }
        guard let free = important ?? available, free >= 0 else { return nil }
        self.total = UInt64(total)
        // Clamped because `used` subtracts it: the two figures come from different services, and an
        // unsigned subtraction below zero is a crash.
        self.free = UInt64(min(free, total))
    }

    var used: UInt64 { total - free }
    var usedFraction: Double { Double(used) / Double(total) }
    var usagePercent: Double { usedFraction * 100 }
}
```

- [x] Run `./run_tests.sh --filter 'Disk capacity|DiskCapacity'`. Expect PASS.
- [x] Ready to commit: `Sources/Core/DiskCapacity.swift`, `Tests/StatsBarCoreTests/DiskCapacityTests.swift` — "feat(disk): work out how full the startup disk is"

### Task 2: Disk counters, rates and history

**Type:** feature · **Test level:** unit

**Files:**
- Create `Sources/Core/DiskCounters.swift`
- Create `Sources/Core/DiskActivity.swift`
- Create `Tests/StatsBarCoreTests/DiskCountersTests.swift`
- Create `Tests/StatsBarCoreTests/DiskActivityTests.swift`

**Interfaces:** Consumes `UsageHistory`, `fmtRate(_:)`. Produces `DiskCounters.init?(statistics: [String: Any])`, `bytesRead`, `bytesWritten: UInt64`; `DiskActivity.update(with: DiskCounters?, atNanoseconds: UInt64)`, `readRate`, `writeRate: Double?`, `readAxis`, `writeAxis: Double`, `readHistory`, `writeHistory: UsageHistory`, `spokenSummary: String`.

- [x] Write the failing test. `Tests/StatsBarCoreTests/DiskCountersTests.swift` (new file, complete):

```swift
// DiskCountersTests.swift — pins the driver keys the disk totals are read from.

import Foundation
import Testing
@testable import StatsBarCore

@Suite("Disk counters")
struct DiskCountersTests {
    @Test("Reads the driver's byte counters, not its operation counts")
    func parses() {
        // A trimmed copy of a real IOBlockStorageDriver dictionary.
        let c = DiskCounters(statistics: [
            "Operations (Read)": NSNumber(value: 3_149_534), "Operations (Write)": NSNumber(value: 2_959_810),
            "Bytes (Read)": NSNumber(value: 191_660_711_936 as UInt64),
            "Bytes (Write)": NSNumber(value: 85_539_721_216 as UInt64),
        ])
        #expect(c == DiskCounters(bytesRead: 191_660_711_936, bytesWritten: 85_539_721_216))
    }

    @Test("A missing or wrong-typed counter is no reading, not a zero")
    func missingKey() {
        #expect(DiskCounters(statistics: ["Bytes (Read)": NSNumber(value: 1)]) == nil)
        #expect(DiskCounters(statistics: ["Bytes (Write)": NSNumber(value: 1)]) == nil)
        #expect(DiskCounters(statistics: ["Bytes (Read)": "1", "Bytes (Write)": NSNumber(value: 1)]) == nil)
    }
}
```
 `Tests/StatsBarCoreTests/DiskActivityTests.swift` (new file, complete):

```swift
// DiskActivityTests.swift — pins the conditions under which a pair of disk samples is a rate.

import Testing
@testable import StatsBarCore

@Suite("Disk activity")
struct DiskActivityTests {
    private static let second: UInt64 = 1_000_000_000
    private func counters(_ read: UInt64, _ written: UInt64) -> DiskCounters {
        DiskCounters(bytesRead: read, bytesWritten: written)
    }

    /// Primed at t = 100 s with counters that already stand far above zero, as they do on a running Mac.
    private func primed() -> DiskActivity {
        var a = DiskActivity()
        a.update(with: counters(190_000_000_000, 85_000_000_000), atNanoseconds: 100 * Self.second)
        return a
    }

    @Test("The first sample is not a rate, and not a chart point")
    func firstSample() {
        // Everything since boot divided by one tick would open the chart with a 190 GB/s spike.
        let a = primed()
        #expect(a.readRate == nil)
        #expect(a.writeRate == nil)
        #expect(a.readHistory.samples.isEmpty)
        #expect(a.writeHistory.samples.isEmpty)
    }

    @Test("Rates are the difference over the interval, reads and writes kept apart")
    func measures() {
        var a = primed()
        a.update(with: counters(190_020_000_000, 85_000_058_000), atNanoseconds: 102 * Self.second)
        #expect(a.readRate == 10_000_000)
        #expect(a.writeRate == 29_000)
        #expect(a.readHistory.samples == [10_000_000])
        #expect(a.writeHistory.samples == [29_000])
    }

    @Test("A disk nobody is using reads 0, which is not the same as no reading")
    func idle() {
        var a = primed()
        a.update(with: counters(190_000_000_000, 85_000_000_000), atNanoseconds: 101 * Self.second)
        #expect(a.readRate == 0)
        #expect(a.writeRate == 0)
        #expect(a.readHistory.samples == [0])
    }

    @Test("A sample too soon holds the rate, adds no chart point, and is measured across next time")
    func tooSoon() {
        var a = primed()
        a.update(with: counters(190_010_000_000, 85_000_000_000), atNanoseconds: 101 * Self.second)
        a.update(with: counters(190_010_500_000, 85_000_000_000), atNanoseconds: 101 * Self.second + 50_000_000)
        #expect(a.readRate == 10_000_000)
        #expect(a.readHistory.samples == [10_000_000])
        // One second after the last measurement, not 0.95 s after the declined sample.
        a.update(with: counters(190_012_000_000, 85_000_000_000), atNanoseconds: 102 * Self.second)
        #expect(a.readRate == 2_000_000)
    }

    @Test("A gap nobody polled through re-primes instead of averaging over it")
    func longGap() {
        var a = primed()
        a.update(with: counters(190_010_000_000, 85_010_000_000), atNanoseconds: 101 * Self.second)
        a.update(with: counters(196_000_000_000, 86_000_000_000), atNanoseconds: 701 * Self.second)
        #expect(a.readRate == nil)
        #expect(a.writeRate == nil)
        #expect(a.readHistory.samples == [10_000_000])
        a.update(with: counters(196_005_000_000, 86_000_000_000), atNanoseconds: 702 * Self.second)
        #expect(a.readRate == 5_000_000)
    }

    @Test("Counters or a clock running backwards restart the measurement instead of trapping")
    func backwards() {
        var a = primed()
        a.update(with: counters(1000, 86_000_000_000), atNanoseconds: 101 * Self.second)
        #expect(a.readRate == nil)
        a.update(with: counters(3000, 86_000_001_000), atNanoseconds: 102 * Self.second)
        #expect(a.readRate == 2000)
        #expect(a.writeRate == 1000)
        a.update(with: counters(4000, 500), atNanoseconds: 103 * Self.second)
        #expect(a.writeRate == nil)
        a.update(with: counters(5000, 600), atNanoseconds: 90 * Self.second)
        #expect(a.readRate == nil)
        #expect(a.readHistory.samples == [2000])
    }

    @Test("A failed read is no rate rather than an idle disk; it keeps the chart, and measures nothing on the way back")
    func failedRead() {
        var a = primed()
        a.update(with: counters(190_010_000_000, 85_001_000_000), atNanoseconds: 101 * Self.second)
        a.update(with: nil, atNanoseconds: 102 * Self.second)
        #expect(a.readRate == nil)
        #expect(a.writeRate == nil)
        a.update(with: counters(190_090_000_000, 85_001_000_000), atNanoseconds: 103 * Self.second)
        #expect(a.readRate == nil)
        #expect(a.readHistory.samples == [10_000_000])
    }

    @Test("Each half of the chart has its own axis, and idle noise does not fill it")
    func axes() {
        var a = primed()
        #expect(a.readAxis == DiskActivity.minimumAxis)
        a.update(with: counters(190_072_800_000, 85_000_004_000), atNanoseconds: 101 * Self.second)
        #expect(a.readAxis == 72_800_000)
        #expect(a.writeAxis == DiskActivity.minimumAxis)
    }

    @Test("The spoken chart names rates, not percentages")
    func spoken() {
        var a = DiskActivity()
        #expect(a.spokenSummary == "no readings yet")
        a = primed()
        a.update(with: counters(190_010_000_000, 85_000_029_000), atNanoseconds: 101 * Self.second)
        a.update(with: counters(190_012_000_000, 85_000_029_000), atNanoseconds: 102 * Self.second)
        #expect(a.spokenSummary == "read 2.0 MB/s, highest 10.0 MB/s; write 0 bytes/s, highest 29.0 KB/s")
        a.update(with: nil, atNanoseconds: 103 * Self.second)
        #expect(a.spokenSummary
            == "read not measured, highest 10.0 MB/s; write not measured, highest 29.0 KB/s")
    }
}
```

- [x] Run `./run_tests.sh --filter 'DiskCounters|DiskActivity'`. Expect FAIL: the test target does not compile, `cannot find 'DiskCounters' in scope`.
- [x] Write the implementation. `Sources/Core/DiskCounters.swift` (new file, complete):

```swift
// DiskCounters.swift — the block-storage driver's "Statistics" dictionary turned into a value type.
//
// The driver counts from the moment it attached to the disk, which for the startup disk is boot. That
// makes the raw counters the "since startup" totals as they stand; the live rate is DiskActivity's job.

import Foundation

struct DiskCounters: Equatable {
    var bytesRead: UInt64
    var bytesWritten: UInt64

    init(bytesRead: UInt64, bytesWritten: UInt64) {
        self.bytesRead = bytesRead
        self.bytesWritten = bytesWritten
    }

    /// nil unless both counters are there. A missing one coerced to 0 would look like a disk nobody has
    /// written to, and would turn into a huge rate on the tick the key came back.
    init?(statistics: [String: Any]) {
        guard let read = statistics["Bytes (Read)"] as? NSNumber,
              let written = statistics["Bytes (Write)"] as? NSNumber else { return nil }
        self.init(bytesRead: read.uint64Value, bytesWritten: written.uint64Value)
    }
}
```
 `Sources/Core/DiskActivity.swift` (new file, complete):

```swift
// DiskActivity.swift — cumulative disk counters in, the live read/write rate and its history out.
//
// The same shape as ThroughputTracker, with two differences that keep it from being reused. The totals
// here are the driver's own counters, so there is no session baseline. And every measured rate is also a
// point on the chart, so this has to know which ticks measured something: ThroughputTracker answers a
// tick it declined with the previous rate, and charting that would draw the same reading twice.
//
// The clock is a parameter, so a test can state the interval a rate is divided by.

import Foundation

struct DiskActivity: Equatable {
    /// Shortest interval a rate is divided by, matching ThroughputTracker: opening the popover reads at
    /// once, often milliseconds after a tick.
    static let minimumInterval: Double = 0.2
    /// Longest interval still treated as a measurement, matching ProcessNetworkRates. Nothing polls while
    /// the item is hidden, and an average over that gap is not the current rate.
    static let maximumInterval: Double = 10
    static let historyCapacity = 60

    /// Bytes per second over the last measured interval. nil when there is none: before the second sample,
    /// after a gap, or when the counters could not be read. A 0 there would say the disk is idle.
    private(set) var readRate: Double?
    private(set) var writeRate: Double?
    private(set) var readHistory = UsageHistory(capacity: DiskActivity.historyCapacity)
    private(set) var writeHistory = UsageHistory(capacity: DiskActivity.historyCapacity)

    private struct Sample: Equatable {
        var counters: DiskCounters
        var nanoseconds: UInt64
    }
    private var previous: Sample?

    /// Fold one reading in. `now` must come from a monotonic clock. Pass nil when the read failed: the
    /// rate goes with it, because a frozen last value would read as live traffic.
    mutating func update(with counters: DiskCounters?, atNanoseconds now: UInt64) {
        guard let counters else {
            previous = nil
            readRate = nil
            writeRate = nil
            return
        }
        // Backwards counters would trap in the subtraction below, a clock that did would trap in the
        // one after it.
        guard let last = previous, now >= last.nanoseconds,
              counters.bytesRead >= last.counters.bytesRead,
              counters.bytesWritten >= last.counters.bytesWritten else {
            prime(with: counters, at: now)
            return
        }
        let elapsed = Double(now - last.nanoseconds) / 1_000_000_000
        // Too soon: keep the older sample, so the next tick measures across both.
        guard elapsed >= Self.minimumInterval else { return }
        guard elapsed <= Self.maximumInterval else {
            prime(with: counters, at: now)
            return
        }
        let read = Double(counters.bytesRead - last.counters.bytesRead) / elapsed
        let write = Double(counters.bytesWritten - last.counters.bytesWritten) / elapsed
        readRate = read
        writeRate = write
        readHistory.append(read)
        writeHistory.append(write)
        previous = Sample(counters: counters, nanoseconds: now)
    }

    private mutating func prime(with counters: DiskCounters, at now: UInt64) {
        previous = Sample(counters: counters, nanoseconds: now)
        readRate = nil
        writeRate = nil
    }

    // MARK: Chart

    /// The least a chart axis spans, in bytes per second. An idle disk still moves a few KB/s; scaled to
    /// its own peak, that noise would fill the panel like a real load.
    static let minimumAxis: Double = 1_000_000

    /// Top of each half of the chart. Separate, because reads and writes often differ by an order of
    /// magnitude and one shared axis would flatten the smaller to a line.
    var readAxis: Double { Self.axis(readHistory) }
    var writeAxis: Double { Self.axis(writeHistory) }

    private static func axis(_ history: UsageHistory) -> Double {
        max(minimumAxis, history.samples.max() ?? 0)
    }

    /// The chart in one sentence, for VoiceOver. UsageHistory's own summary speaks percentages.
    var spokenSummary: String {
        guard let read = readHistory.samples.max(), let write = writeHistory.samples.max() else {
            return "no readings yet"
        }
        func now(_ rate: Double?) -> String { rate.map(fmtRate) ?? "not measured" }
        return "read \(now(readRate)), highest \(fmtRate(read)); "
            + "write \(now(writeRate)), highest \(fmtRate(write))"
    }
}
```

- [x] Run `./run_tests.sh --filter 'DiskCounters|DiskActivity'`. Expect PASS.
- [x] Ready to commit: `Sources/Core/DiskCounters.swift`, `Sources/Core/DiskActivity.swift`, `Tests/StatsBarCoreTests/DiskCountersTests.swift`, `Tests/StatsBarCoreTests/DiskActivityTests.swift` — "feat(disk): turn the driver's counters into rates and a history"

### Task 3: NVMe health log

**Type:** feature · **Test level:** unit

**Files:**
- Create `Sources/Core/NVMeHealthLog.swift`
- Create `Tests/StatsBarCoreTests/NVMeHealthLogTests.swift`

**Interfaces:** Produces `NVMeHealthLog.init?(_ bytes: [UInt8])`, `byteCount = 512`, `temperatureC: Double?`, `percentageUsed`, `healthPercent: Int`, `lifetimeBytesRead`, `lifetimeBytesWritten: UInt64`.

- [x] Write the failing test. `Tests/StatsBarCoreTests/NVMeHealthLogTests.swift` (new file, complete):

```swift
// NVMeHealthLogTests.swift — pins the byte offsets of the SSD health log. A wrong one still prints a
// believable temperature or total.

import Testing
@testable import StatsBarCore

@Suite("NVMe health log")
struct NVMeHealthLogTests {
    /// The page an APPLE SSD AP0256Z returned, with every neighbouring field filled in too, so that
    /// reading the wrong offset gives a wrong number rather than a zero.
    private func page(kelvin: UInt16 = 330, used: UInt8 = 3,
                      read: UInt64 = 59_734_721, written: UInt64 = 10_346_905) -> [UInt8] {
        var b = [UInt8](repeating: 0, count: 512)
        b[0] = 0                                  // critical warning
        b[1] = UInt8(kelvin & 0xff); b[2] = UInt8(kelvin >> 8)
        b[3] = 100                                // available spare
        b[4] = 99                                 // available spare threshold
        b[5] = used
        func put(_ v: UInt64, at offset: Int) {
            for i in 0..<8 { b[offset + i] = UInt8(truncatingIfNeeded: v >> UInt64(8 * i)) }
        }
        put(read, at: 32)
        put(written, at: 48)
        put(3_149_534, at: 64)                    // host read commands
        put(2_959_810, at: 80)                    // host write commands
        return b
    }

    @Test("Decodes temperature, endurance and lifetime totals")
    func decodes() throws {
        let log = try #require(NVMeHealthLog(page()))
        #expect(roundedInt(try #require(log.temperatureC)) == 57)
        #expect(log.percentageUsed == 3)
        #expect(log.healthPercent == 97)
        #expect(log.lifetimeBytesRead == 30_584_177_152_000)
        #expect(log.lifetimeBytesWritten == 5_297_615_360_000)
    }

    @Test("A drive past its rated endurance is at 0%, not below")
    func pastRating() throws {
        #expect(try #require(NVMeHealthLog(page(used: 130))).healthPercent == 0)
    }

    @Test("An implausible temperature is no reading", arguments: [0, 200, 500] as [UInt16])
    func implausibleTemperature(kelvin: UInt16) throws {
        #expect(try #require(NVMeHealthLog(page(kelvin: kelvin))).temperatureC == nil)
    }

    @Test("Totals too large for 64 bits saturate instead of trapping")
    func saturates() throws {
        #expect(try #require(NVMeHealthLog(page(read: .max))).lifetimeBytesRead == .max)
        var high = page()
        high[56] = 1                              // upper half of the 128-bit written count
        #expect(try #require(NVMeHealthLog(high)).lifetimeBytesWritten == .max)
    }

    @Test("A short page or an unfilled one is no reading, not a healthy drive")
    func unusablePages() {
        #expect(NVMeHealthLog([]) == nil)
        #expect(NVMeHealthLog(Array(page().prefix(511))) == nil)
        #expect(NVMeHealthLog([UInt8](repeating: 0, count: 512)) == nil)
    }
}
```

- [x] Run `./run_tests.sh --filter 'NVMeHealthLog'`. Expect FAIL: the test target does not compile, `cannot find 'NVMeHealthLog' in scope`.
- [x] Write the implementation. `Sources/Core/NVMeHealthLog.swift` (new file, complete):

```swift
// NVMeHealthLog.swift — the SSD's own health record: the 512-byte SMART / Health Information log page
// every NVMe drive keeps, decoded by offset.
//
// Decoded from raw bytes rather than through Apple's NVMeSMARTData struct, because the header declaring
// it is not part of the IOKit module Swift imports. The offsets are the NVMe specification's (SMART /
// Health Information, log identifier 02h), and that layout is fixed for every NVMe drive.

import Foundation

struct NVMeHealthLog: Equatable {
    static let byteCount = 512

    /// nil when the drive reports nothing plausible.
    let temperatureC: Double?
    /// The drive's own estimate of how much of its rated endurance is spent. May pass 100: the
    /// specification lets it run on to 255 for a drive that outlives its rating.
    let percentageUsed: Int
    /// Over the drive's whole life, not since boot.
    let lifetimeBytesRead: UInt64
    let lifetimeBytesWritten: UInt64

    /// What is left of the rated endurance, 0…100 — the figure other tools label Health.
    var healthPercent: Int { max(0, 100 - percentageUsed) }

    /// nil for anything but a whole log page, and for a page of zeroes: a read that reports success
    /// without filling the buffer would otherwise come out as a new drive in perfect health.
    init?(_ bytes: [UInt8]) {
        guard bytes.count == Self.byteCount, bytes.contains(where: { $0 != 0 }) else { return nil }
        // Kelvin, two bytes, little-endian.
        let kelvin = Int(bytes[1]) | Int(bytes[2]) << 8
        let celsius = Double(kelvin) - 273.15
        temperatureC = (celsius > 0 && celsius < 150) ? celsius : nil
        percentageUsed = Int(bytes[5])
        lifetimeBytesRead = Self.dataUnits(bytes, at: 32)
        lifetimeBytesWritten = Self.dataUnits(bytes, at: 48)
    }

    /// A 16-byte little-endian count of "data units", each one thousand 512-byte blocks, as bytes.
    /// Saturates instead of trapping: the field is 128 bits wide, and it is the drive that fills it in.
    private static func dataUnits(_ bytes: [UInt8], at offset: Int) -> UInt64 {
        func word(_ start: Int) -> UInt64 {
            (0..<8).reduce(0) { $0 | UInt64(bytes[start + $1]) << UInt64(8 * $1) }
        }
        guard word(offset + 8) == 0 else { return .max }
        let (value, overflow) = word(offset).multipliedReportingOverflow(by: 512_000)
        return overflow ? .max : value
    }
}
```

- [x] Run `./run_tests.sh --filter 'NVMeHealthLog'`. Expect PASS.
- [x] Ready to commit: `Sources/Core/NVMeHealthLog.swift`, `Tests/StatsBarCoreTests/NVMeHealthLogTests.swift` — "feat(disk): decode the SSD's health log"

### Task 4: Reader

**Type:** feature · **Test level:** integration, against this Mac's real disk. `CLAUDE.md` keeps readers out of the test target, so the check is a throwaway program outside the repo (`$SCRATCH`, any temporary folder) and is not committed.

**Files:**
- Create `Sources/Model/DiskInfo.swift`
- Create `Sources/Reader/DiskDevice.swift`
- Create `Sources/Reader/ProcessDisk.swift`
- Create `Sources/Reader/DiskReader.swift`
- Modify `Sources/Reader/MetricReader.swift:36`
- Modify `Sources/Reader/ProcessList.swift:1-3` (header comment)

**Interfaces:** Consumes Tasks 1–3, `PollingTimer`, `ThrottledBackgroundValue`, `PanelAudience`, `ProcessList.identity(pid:fallback:)`, `ProcessNetworkRates`, `ProcessNetworkSample`. Produces `DiskReader: ObservableObject, MetricReader` with `info: DiskInfo`; `DiskInfo.capacity`, `counters`, `activity`, `health`, `topProcesses: [DiskProcess]`, `processesMeasured`; `DiskProcess.pid/name/icon/readRate/writeRate`.

- [x] `mkdir -p "$SCRATCH/check"`, then write the failing check as `$SCRATCH/check/main.swift`:

```swift
// Drives the real DiskReader for a few seconds while moving a known number of bytes through the disk.
import AppKit
import Combine
let megabytes = 256
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
var failures = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "ok  " : "FAIL", what); if !ok { failures += 1 } }

MainActor.assumeIsolated {
    let reader = DiskReader()
    reader.setPanelOpen(true)
    // Two more readers, one per state in which something must NOT be read.
    let hubOnly = DiskReader()
    hubOnly.setItemVisible(false)
    hubOnly.setHubOpen(true)
    let hidden = DiskReader()
    hidden.setPanelOpen(true)
    hidden.setPanelOpen(false)
    hidden.setItemVisible(false)
    var hiddenPublishes = 0
    var subscription: AnyCancellable?
    // Two seconds for the reads already under way to land.
    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
        MainActor.assumeIsolated { subscription = hidden.$info.dropFirst().sink { _ in hiddenPublishes += 1 } }
    }
    let before = reader.info.counters
    var peakRead = 0.0, peakWrite = 0.0, sawOurselves = false
    let watch = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in
        MainActor.assumeIsolated {
            peakRead = max(peakRead, reader.info.activity.readRate ?? 0)
            peakWrite = max(peakWrite, reader.info.activity.writeRate ?? 0)
            if reader.info.topProcesses.contains(where: { $0.pid == Int(getpid()) && $0.writeRate > 0 }) { sawOurselves = true }
        }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
        Thread.detachNewThread {
            let path = NSTemporaryDirectory() + "statsbar-disk-check-\(getpid())"
            let fd = open(path, O_CREAT | O_RDWR | O_TRUNC, 0o600)
            unlink(path)
            _ = fcntl(fd, F_NOCACHE, 1)
            var block = [UInt8](repeating: 0, count: 1 << 20)
            arc4random_buf(&block, block.count)
            for _ in 0..<megabytes { _ = write(fd, &block, block.count); usleep(5_000) }
            _ = fcntl(fd, F_FULLFSYNC)
            lseek(fd, 0, SEEK_SET)
            for _ in 0..<megabytes { _ = read(fd, &block, block.count); usleep(5_000) }
            close(fd)
        }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
        MainActor.assumeIsolated {
            watch.invalidate()
            withExtendedLifetime(hidden) {}   // freed earlier, it could not poll and the check could not fail
            let info = reader.info
            let moved = UInt64(megabytes) << 20
            if let before, let after = info.counters {
                check(after.bytesWritten - before.bytesWritten >= moved, "driver counted the \(megabytes) MiB written")
                check(after.bytesRead - before.bytesRead >= moved, "driver counted the \(megabytes) MiB read back")
            } else { check(false, "driver counters available") }
            check(peakWrite > 20_000_000 && peakRead > 20_000_000, "rates rose: write \(fmtRate(peakWrite)), read \(fmtRate(peakRead))")
            check(sawOurselves, "this process appeared in the table")
            check(info.activity.readHistory.samples.count >= 5, "history has \(info.activity.readHistory.samples.count) points")
            check(subscription != nil && hiddenPublishes == 0, "nothing is read when nobody looks (\(hiddenPublishes) publishes)")
            check(hubOnly.info.capacity != nil && hubOnly.info.activity.readHistory.samples.count >= 5, "the hub alone keeps the figure live")
            check(hubOnly.info.health == nil && !hubOnly.info.processesMeasured, "the hub alone reads no health log and no processes")
            var fs = statfs(); statfs("/", &fs)
            check(info.capacity?.total == UInt64(fs.f_blocks) * UInt64(fs.f_bsize), "capacity matches statfs")
            print("capacity", info.capacity.map { "\(fmtBytes($0.free)) free, \(roundedInt($0.usagePercent))% used" } ?? "none")
            print("health", info.health.map { "\($0.healthPercent)% \($0.temperatureC ?? -1) C, written \(fmtBytes($0.lifetimeBytesWritten))" } ?? "none")
            exit(failures == 0 ? 0 : 1)
        }
    }
}
app.run()
```

- [x] Run it (about 30 s). On a machine whose default SDK compiles SwiftUI, drop `-sdk`:

```bash
swiftc -target "$(uname -m)-apple-macos13" -sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk "$SCRATCH/check/main.swift" Sources/Core/*.swift Sources/Model/DiskInfo.swift Sources/Reader/{DiskDevice,DiskReader,ProcessDisk,PollingTimer,ThrottledBackgroundValue,ProcessList}.swift -o "$SCRATCH/check/diskcheck" && "$SCRATCH/check/diskcheck"
```

  Expect FAIL: `DiskInfo.swift`, `DiskDevice.swift`, `DiskReader.swift` and `ProcessDisk.swift` do not exist.
- [x] Write the implementation. `Sources/Model/DiskInfo.swift` (new file, complete):

```swift
// DiskInfo.swift — the startup disk's snapshot: how full it is, how fast it is moving, and what the SSD
// says about its own health. Populated by DiskReader; the arithmetic is in Sources/Core.

import Foundation
import AppKit

/// One row of the Disk popover's TOP PROCESSES table.
struct DiskProcess: Identifiable {
    let pid: Int
    let name: String
    let icon: NSImage?
    let readRate: Double    // bytes per second
    let writeRate: Double
    var id: Int { pid }
}

struct DiskInfo {
    /// nil until the first read lands, which is not the same as an empty disk.
    var capacity: DiskCapacity?
    /// The driver's counters, which start at boot. nil when there is no driver to ask.
    var counters: DiskCounters?
    var activity = DiskActivity()
    /// nil on a drive that keeps no NVMe health log, such as a SATA SSD or a hard disk, and when the last
    /// read failed: an old temperature would pass for the current one.
    var health: NVMeHealthLog?

    /// The busiest processes, popover-only. Empty means nothing is moving data once
    /// `processesMeasured` is true, and "not measured yet" before that.
    var topProcesses: [DiskProcess] = []
    var processesMeasured = false
}
```
 `Sources/Reader/DiskDevice.swift` (new file, complete):

```swift
// DiskDevice.swift — the startup disk in the IOKit registry: its driver's byte counters and, on an NVMe
// drive, its health log. No root needed for either.
//
// The disk is found by walking up from the volume mounted at "/", not by taking the first driver in the
// registry: a mounted .dmg has a block-storage driver of its own, with counters that look just as real.
// On an APFS Mac the walk goes snapshot → volume → container → physical partition → driver → device.
// Where a volume spans two drives (a Fusion Drive) it follows the first parent, so it describes one.

import Foundation
import IOKit

/// Immutable after init, and IOKit calls on a registry entry are thread-safe, so the health log can be
/// read on a background queue while the main thread reads the counters.
final class DiskDevice: @unchecked Sendable {
    private let driver: io_registry_entry_t
    /// The entry that offers the NVMe SMART interface; IO_OBJECT_NULL when the drive has none.
    private let smartService: io_registry_entry_t

    /// The disk holding "/", or nil when the walk finds no driver.
    init?() {
        var fs = statfs()
        guard statfs("/", &fs) == 0 else { return nil }
        let device = withUnsafeBytes(of: &fs.f_mntfromname) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        let prefix = "/dev/"
        guard device.hasPrefix(prefix) else { return nil }
        let media = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOBSDNameMatching(kIOMainPortDefault, 0, String(device.dropFirst(prefix.count))))
        guard media != IO_OBJECT_NULL else { return nil }

        guard let driver = Self.ancestor(of: media, where: { IOObjectConformsTo($0, "IOBlockStorageDriver") != 0 })
        else { return nil }
        self.driver = driver
        IOObjectRetain(driver)   // `ancestor` consumes the entry it starts from
        smartService = Self.ancestor(of: driver, where: {
            IORegistryEntryCreateCFProperty($0, "NVMe SMART Capable" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? Bool == true
        }) ?? IO_OBJECT_NULL
    }

    deinit {
        IOObjectRelease(driver)
        if smartService != IO_OBJECT_NULL { IOObjectRelease(smartService) }
    }

    /// The nearest entry at or above `start` that matches. Releases `start` and everything it passes;
    /// the caller owns what it returns.
    private static func ancestor(of start: io_registry_entry_t,
                                 where matches: (io_registry_entry_t) -> Bool) -> io_registry_entry_t? {
        var entry = start
        while !matches(entry) {
            var parent: io_registry_entry_t = IO_OBJECT_NULL
            let result = IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent)
            IOObjectRelease(entry)
            guard result == KERN_SUCCESS else { return nil }
            entry = parent
        }
        return entry
    }

    /// About 6 µs, so it runs on the main thread.
    func counters() -> DiskCounters? {
        guard let statistics = IORegistryEntryCreateCFProperty(driver, "Statistics" as CFString,
                                                               kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? [String: Any] else { return nil }
        return DiskCounters(statistics: statistics)
    }

    // MARK: Health log

    // From IOKit's NVMeSMARTLibExternal.h and IOCFPlugIn.h, which declare them as C macros that Swift
    // does not import.
    private static let smartUserClientType = CFUUIDCreateFromString(
        nil, "AA0FA6F9-C2D6-457F-B10B-59A13253292F" as CFString)
    private static let smartInterface = CFUUIDCreateFromString(
        nil, "CCD1DB19-FD9A-4DAF-BF95-12454B230AB6" as CFString)
    private static let plugInInterface = CFUUIDCreateFromString(
        nil, "C244E858-109C-11D4-91D4-0050E4C6426F" as CFString)

    /// Where the functions we call sit in IONVMeSMARTInterface: a reserved pointer, the three COM
    /// functions, two UInt16 versions padded to a pointer, then SMARTReadData. Read by offset because
    /// the header is outside the IOKit module, and adding a bridging header for one call would change
    /// how the whole app is built.
    private static let releaseOffset = 24
    private static let smartReadDataOffset = 40
    private typealias ReleaseFunction = @convention(c) (UnsafeMutableRawPointer) -> UInt32
    private typealias SMARTReadDataFunction =
        @convention(c) (UnsafeMutableRawPointer, UnsafeMutableRawPointer) -> IOReturn

    /// About a millisecond, and it waits on the drive: call it off the main thread.
    func healthLog() -> NVMeHealthLog? {
        guard smartService != IO_OBJECT_NULL else { return nil }
        var plugIn: UnsafeMutablePointer<UnsafeMutablePointer<IOCFPlugInInterface>?>?
        var score: Int32 = 0
        guard IOCreatePlugInInterfaceForService(smartService, Self.smartUserClientType, Self.plugInInterface,
                                                &plugIn, &score) == KERN_SUCCESS,
              let plugIn, let functions = plugIn.pointee else { return nil }
        defer { IODestroyPlugInInterface(plugIn) }

        var interface: UnsafeMutableRawPointer?
        guard functions.pointee.QueryInterface(plugIn, CFUUIDGetUUIDBytes(Self.smartInterface), &interface) == S_OK,
              let interface else { return nil }
        // A COM object is a pointer to a pointer to its function table.
        let table = interface.load(as: UnsafeRawPointer.self)
        let release = table.load(fromByteOffset: Self.releaseOffset, as: ReleaseFunction.self)
        defer { _ = release(interface) }
        let readData = table.load(fromByteOffset: Self.smartReadDataOffset, as: SMARTReadDataFunction.self)

        var page = [UInt8](repeating: 0, count: NVMeHealthLog.byteCount)
        let result = page.withUnsafeMutableBytes { readData(interface, $0.baseAddress!) }
        return result == kIOReturnSuccess ? NVMeHealthLog(page) : nil
    }
}
```
 `Sources/Reader/ProcessDisk.swift` (new file, complete):

```swift
// ProcessDisk.swift — one sweep of per-process disk counters, from proc_pid_rusage.
//
// macOS answers only for the user's own processes: 516 of 848 on the machine this was written on. The
// rest are other users' daemons, root's above all, and only root may ask about them. So the table can
// miss the process behind a busy disk (Spotlight's indexer, a Time Machine backup), and the popover
// says whose processes it lists.
//
// The samples are ProcessNetworkSample and go through ProcessNetworkRates: a counter pair per pid turned
// into a ranked rate is the same problem whatever the bytes went through, down to pid reuse. "In" is
// read from the disk, "out" is written to it.

import Foundation

enum ProcessDisk {
    /// Every process we may ask about, idle ones included: ProcessNetworkRates needs a process's counters
    /// from before it became busy. About 1 ms for 850 pids.
    static func read() -> [ProcessNetworkSample] {
        // The call reports how many pids there are; the slack covers those started before the second one.
        let expected = proc_listallpids(nil, 0)
        guard expected > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(expected) + 64)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        guard count > 0 else { return [] }

        return pids.prefix(Int(count)).compactMap { pid in
            guard pid > 0, let usage = usage(of: pid) else { return nil }
            return ProcessNetworkSample(pid: Int(pid), command: name(of: pid),
                                        bytesIn: usage.ri_diskio_bytesread,
                                        bytesOut: usage.ri_diskio_byteswritten)
        }
    }

    private static func usage(of pid: pid_t) -> rusage_info_v2? {
        var info = rusage_info_v2()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
            }
        }
        return result == 0 ? info : nil
    }

    private static func name(of pid: pid_t) -> String {
        var buffer = [UInt8](repeating: 0, count: 2 * Int(MAXCOMLEN) + 1)
        let length = proc_name(pid, &buffer, UInt32(buffer.count))
        return length > 0 ? String(decoding: buffer.prefix(Int(length)), as: UTF8.self) : "pid \(pid)"
    }
}
```
 `Sources/Reader/DiskReader.swift` (new file, complete):

```swift
// DiskReader.swift — the ObservableObject behind the Disk menu-bar item. Four sources, by what they cost:
//   • the driver's byte counters, about 6 µs, on the main thread every tick;
//   • the capacity, 3 to 35 ms because macOS works out the purgeable space, in the background;
//   • the SSD's health log, about 1 ms but waiting on the drive, in the background, popover only;
//   • the per-process counters, about 1 ms, in the background, popover only.
//
// Only the startup disk is read. See DiskDevice for how it is found.

import Foundation
import Combine

@MainActor
final class DiskReader: ObservableObject {
    @Published var info = DiskInfo()

    private lazy var poll = PollingTimer { [weak self] in self?.tick() }
    // The popover and the Control Center report separately and in no fixed order (see PanelAudience).
    private var audience = PanelAudience()
    private var itemVisible = true

    private static let idleInterval: TimeInterval = 2    // menu-bar % and the chart's history
    private static let activeInterval: TimeInterval = 1  // live readout while the popover or hub is open

    /// Found once: the startup disk cannot change while the system runs from it.
    private let device = DiskDevice()
    private var activity = DiskActivity()
    private var processRates = ProcessNetworkRates()

    // Each throttle is just under a whole number of ticks: it runs from the end of the last read, so a
    // round figure would miss its tick by a few ms and wait for the next one.
    /// Free space moves slowly and the read is the expensive one.
    private lazy var capacityRead = ThrottledBackgroundValue<DiskCapacity?>(label: "DiskReader.capacity", every: 9.5)
    private lazy var healthRead = ThrottledBackgroundValue<NVMeHealthLog?>(label: "DiskReader.health", every: 4.5)
    private lazy var processRead = ThrottledBackgroundValue<ProcessSweep>(label: "DiskReader.top", every: 0.9)
    private static let topCount = 5

    /// The time is taken with the counters: by the time they reach the main thread it may have been busy,
    /// and the wait would count as part of the interval.
    private struct ProcessSweep: Sendable {
        let samples: [ProcessNetworkSample]
        let nanoseconds: UInt64
    }

    init() {
        applyCadence()
        refresh()
    }

    func setPanelOpen(_ open: Bool) {
        audience.popover = open
        applyCadence()
        if open { tick() }
    }

    /// Called by the Control Center, which shows the usage figure and nothing else from this reader.
    func setHubOpen(_ open: Bool) {
        audience.hub = open
        applyCadence()
        if open { tick() }
    }

    /// Driven by AppDelegate off the "showDiskItem" toggle.
    func setItemVisible(_ visible: Bool) {
        guard visible != itemVisible else { return }
        itemVisible = visible
        applyCadence()
        if visible && !audience.isWatched { tick() }
    }

    private func applyCadence() {
        if audience.isWatched { poll.schedule(every: Self.activeInterval) }
        else if itemVisible { poll.schedule(every: Self.idleInterval) }
        else { poll.stop() }
    }

    /// The Refresh buttons: the slow reads run now instead of waiting out their throttle.
    func refresh() { read(force: true) }

    private func tick() { read(force: false) }

    private func read(force: Bool) {
        // Nothing displays the disk when popover and hub are closed and the item is hidden.
        guard audience.isWatched || itemVisible else { return }

        let counters = device?.counters()
        activity.update(with: counters, atNanoseconds: DispatchTime.now().uptimeNanoseconds)
        var out = info
        out.counters = counters
        out.activity = activity
        info = out

        capacityRead.request(force: force, produce: { Self.readCapacity() }) { [weak self] capacity in
            // A failed read keeps the last figure, which moves slowly enough to stay true meanwhile.
            if let capacity { self?.info.capacity = capacity }
        }
        guard audience.wantsDetail else { return }
        if let device {
            healthRead.request(force: force, produce: { device.healthLog() }) { [weak self] health in
                self?.info.health = health
            }
        }
        processRead.request(produce: {
            ProcessSweep(samples: ProcessDisk.read(), nanoseconds: DispatchTime.now().uptimeNanoseconds)
        }) { [weak self] in self?.applyProcesses($0) }
    }

    /// A new URL each time: a URL caches the resource values it has been asked for.
    nonisolated private static func readCapacity() -> DiskCapacity? {
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityKey,
                                         .volumeAvailableCapacityForImportantUsageKey]
        guard let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys) else { return nil }
        return DiskCapacity(total: values.volumeTotalCapacity.map(Int64.init),
                            available: values.volumeAvailableCapacity.map(Int64.init),
                            importantUsage: values.volumeAvailableCapacityForImportantUsage)
    }

    /// Names and icons are looked up only for the rows that are shown, as in MemoryReader.
    private func applyProcesses(_ sweep: ProcessSweep) {
        let rates = processRates.update(with: sweep.samples, atNanoseconds: sweep.nanoseconds)
        var out = info
        out.processesMeasured = processRates.hasMeasured
        out.topProcesses = rates.prefix(Self.topCount).map { rate in
            let (name, icon) = ProcessList.identity(pid: rate.pid, fallback: rate.command)
            return DiskProcess(pid: rate.pid, name: name, icon: icon,
                               readRate: rate.bytesInPerSec, writeRate: rate.bytesOutPerSec)
        }
        info = out
    }
}
```
 `Sources/Reader/MetricReader.swift`:

```diff
--- a/Sources/Reader/MetricReader.swift
+++ b/Sources/Reader/MetricReader.swift
@@ -34,4 +34,5 @@
 extension GPUReader: MetricReader {}
 extension MemoryReader: MetricReader {}
+extension DiskReader: MetricReader {}
 extension NetworkReader: MetricReader {}
 extension BluetoothReader: MetricReader {}
```
 `Sources/Reader/ProcessList.swift`:

```diff
--- a/Sources/Reader/ProcessList.swift
+++ b/Sources/Reader/ProcessList.swift
@@ -1,5 +1,4 @@
-// ProcessList.swift — shared helper for the TOP PROCESSES tables in the CPU and RAM popovers:
-// resolving a pid to a display name + app icon. Used by both CPUReader and MemoryReader so the two
-// tables identify processes identically.
+// ProcessList.swift — shared helper for the TOP PROCESSES tables in the detail popovers:
+// resolving a pid to a display name + app icon, so every table identifies processes identically.
 
 import Foundation
```

- [x] Run the same command. Expect exit 0 and nine `ok` lines. Compare the last two lines with Finder's free space and with Stats' temperature and health.
- [x] Check it finds the startup disk with a disk image mounted: `hdiutil create -size 20m -fs APFS -volname DiskCheck "$SCRATCH/t.dmg" && hdiutil attach "$SCRATCH/t.dmg"`, run the check again (same result expected), then `hdiutil detach /Volumes/DiskCheck`.
- [x] Ready to commit: the four new files, `Sources/Reader/MetricReader.swift`, `Sources/Reader/ProcessList.swift` — "feat(disk): read the startup disk's capacity, traffic and health"

### Task 5: Popover

**Type:** feature · **Test level:** end-to-end render. SwiftUI layout needs a running `NSApplication`, which the test target does not have; the arithmetic behind it is tested in Tasks 1–3, and what it does with missing readings is rendered here.

**Files:**
- Create `Sources/View/DiskSection.swift`
- Modify `Sources/View/Components.swift:194-224` (`ProcessRow`)
- Modify `Sources/View/MenuBar.swift` (`diskMenuBarSymbol`, `diskMenuBarItem(_:)`)

**Interfaces:** Consumes `DiskReader`, `DiskInfo` (Task 4), `RingGauge`, `SectionCaption`, `InfoRow`, `WindowVisibilityReporter`. Produces `DiskDetailView(reader: DiskReader)`; `ProcessRow.leadingValue: String? = nil`, `ProcessRow.valueColumnWidth`; `diskMenuBarSymbol`, `diskMenuBarItem(_:)`.

- [x] `mkdir -p "$SCRATCH/render"`, then write the failing render check as `$SCRATCH/render/main.swift`:

```swift
import SwiftUI
import AppKit
let app = NSApplication.shared; app.setActivationPolicy(.prohibited)
let out = CommandLine.arguments[1]
MainActor.assumeIsolated {
    // The menu-bar item, with and without a reading.
    let none = diskMenuBarItem(nil), some = diskMenuBarItem(DiskCapacity(total: 1000, available: 330, importantUsage: nil))
    let noneWidth = none.render().size.width, someWidth = some.render().size.width
    guard none.label == "Disk", noneWidth > 5, some.key == "67", some.label == "Disk 67%", someWidth > noneWidth + 20,
          none.key != diskMenuBarItem(DiskCapacity(total: 1000, available: 1000, importantUsage: nil)).key
    else { print("FAIL menu-bar item", none.label, noneWidth, some.key, some.label, someWidth); exit(1) }
    print("ok   menu-bar item")
    let reader = DiskReader()
    reader.setPanelOpen(true)
    let path = out + "/load.tmp"
    Thread.detachNewThread {
        let fd = open(path, O_CREAT|O_RDWR|O_TRUNC, 0o600); _ = fcntl(fd, F_NOCACHE, 1)
        var b = [UInt8](repeating: 7, count: 1<<20)
        for i in 0..<80 { write(fd, &b, b.count); if i > 30 { lseek(fd, 0, SEEK_SET); for _ in 0..<3 { read(fd, &b, b.count) } }; usleep(100_000) }
        close(fd); unlink(path)
    }
    let host = NSHostingView(rootView: DiskDetailView(reader: reader).environment(\.colorScheme, .dark).background(Color(white: 0.17)))
    let w = NSWindow(contentRect: NSRect(x: -5000, y: -5000, width: 300, height: 700), styleMask: .borderless, backing: .buffered, defer: false)
    w.appearance = NSAppearance(named: .darkAqua); w.contentView = host
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { MainActor.assumeIsolated { reader.setPanelOpen(true) } }
    DispatchQueue.main.asyncAfter(deadline: .now() + 9.5) {
        MainActor.assumeIsolated {
            host.setFrameSize(host.fittingSize); host.layoutSubtreeIfNeeded()
            let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!; host.cacheDisplay(in: host.bounds, to: rep)
            try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out + "/disk.png"))
            let i = reader.info
            print("cap", i.capacity as Any); print("counters", i.counters as Any); print("health", i.health as Any)
            print("rates", i.activity.readRate, i.activity.writeRate, "points", i.activity.readHistory.samples.count, "measured", i.processesMeasured)
            for p in i.topProcesses { print(p.pid, p.name, Int(p.readRate), Int(p.writeRate)) }
            // The same popover with nothing readable, as on a disk with no driver or health log.
            reader.setPanelOpen(false)
            reader.setItemVisible(false)
            reader.info = DiskInfo()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { MainActor.assumeIsolated {
                reader.info = DiskInfo()   // again, in case a read under way landed
                host.layoutSubtreeIfNeeded(); host.setFrameSize(host.fittingSize); host.layoutSubtreeIfNeeded()
                let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!; host.cacheDisplay(in: host.bounds, to: rep)
                try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out + "/disk-missing.png"))
                exit(0)
            } }
        }
    }
}
app.run()
```

- [x] Run it (about 30 s):

```bash
swiftc -target "$(uname -m)-apple-macos13" -sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk "$SCRATCH/render/main.swift" Sources/Core/*.swift Sources/Model/DiskInfo.swift Sources/Reader/{DiskDevice,DiskReader,ProcessDisk,PollingTimer,ThrottledBackgroundValue,ProcessList}.swift Sources/View/{DiskSection,Components,AppKitBridges,MenuBar}.swift -o "$SCRATCH/render/h" && "$SCRATCH/render/h" "$SCRATCH/render"
```

  Expect FAIL: `DiskSection.swift` does not exist.
- [x] Write the implementation. `Sources/View/DiskSection.swift` (new file, complete):

```swift
// DiskSection.swift — the Disk menu-bar item's popover: how full the startup disk is beside its live
// read and write rates, their recent history, the SSD's totals and health, and the processes behind the
// traffic. Reads are blue and writes red throughout, as download and upload are in the Network popover.

import SwiftUI
import AppKit

struct DiskDetailView: View {
    @ObservedObject var reader: DiskReader

    private var info: DiskInfo { reader.info }

    static let readColor = Color.blue
    static let writeColor = Color.red

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Disk")
                .font(.system(size: 19.5, weight: .semibold))
                .frame(maxWidth: .infinity, alignment: .center)

            summary

            SectionCaption("USAGE HISTORY")
            DiskHistoryChart(activity: info.activity)

            if info.counters != nil || info.health != nil { details }

            topProcesses

            Divider()

            HStack {
                Button("Refresh") { reader.refresh() }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
            .controlSize(.small)
        }
        .padding(14)
        .frame(width: 300)
        .fixedSize(horizontal: false, vertical: true)
        .background(WindowVisibilityReporter(onChange: { reader.setPanelOpen($0) }))
    }

    // MARK: Summary

    private var summary: some View {
        HStack(spacing: 24) {
            usageRing
            VStack(alignment: .leading, spacing: 8) {
                DiskFigure(symbol: "circle", color: .secondary, label: "Free",
                           value: info.capacity.map { fmtBytes($0.free) } ?? "…")
                DiskFigure(symbol: "circle.fill", color: .secondary, label: "Used",
                           value: info.capacity.map { fmtBytes($0.used) } ?? "…")
                DiskFigure(symbol: "arrow.up", color: Self.writeColor, label: "Write",
                           value: info.activity.writeRate.map(fmtRate) ?? "…")
                DiskFigure(symbol: "arrow.down", color: Self.readColor, label: "Read",
                           value: info.activity.readRate.map(fmtRate) ?? "…")
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }

    private var usageRing: some View {
        let text = info.capacity.map { "\(roundedInt($0.usagePercent))%" } ?? "…"
        return RingGauge(label: "Disk usage", value: text, segments: [
            .init(value: info.capacity?.usedFraction ?? 0, color: usageColor(info.capacity?.usagePercent ?? 0)),
        ]) {
            Text(text)
                .font(.system(size: 22, weight: .semibold))
                .monospacedDigit()
        }
        .frame(width: 100, height: 100)
    }

    private func usageColor(_ pct: Double) -> Color {
        pct < 70 ? .green : (pct < 85 ? .orange : .red)
    }

    // MARK: Details

    /// A row with no reading is left out: a SATA or external startup disk keeps no NVMe health log.
    private var details: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionCaption("DETAILS")
            VStack(spacing: 6) {
                if let counters = info.counters {
                    InfoRow(label: "Read since startup", value: fmtBytes(counters.bytesRead))
                    InfoRow(label: "Written since startup", value: fmtBytes(counters.bytesWritten))
                }
                if let health = info.health {
                    InfoRow(label: "Lifetime read", value: fmtBytes(health.lifetimeBytesRead))
                    InfoRow(label: "Lifetime written", value: fmtBytes(health.lifetimeBytesWritten))
                    if let celsius = health.temperatureC {
                        InfoRow(label: "Temperature", value: "\(roundedInt(celsius))°C")
                    }
                    InfoRow(label: "Health", value: "\(health.healthPercent)%")
                }
            }
        }
    }

    // MARK: Top processes

    @ViewBuilder
    private var topProcesses: some View {
        SectionCaption("TOP PROCESSES")
        if info.topProcesses.isEmpty {
            Text(info.processesMeasured ? "None of your processes is using the disk." : "Measuring…")
                .font(.caption2).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(spacing: 6) {
                DiskProcessHeader()
                ForEach(info.topProcesses) { p in
                    ProcessRow(pid: p.pid, icon: p.icon, name: p.name, value: fmtRate(p.writeRate),
                               leadingValue: fmtRate(p.readRate))
                }
                // Without this a disk kept busy by a system daemon looks like a broken table: the rate
                // above is high and no row accounts for it (see ProcessDisk).
                Text("Your processes only. macOS hides the system’s.")
                    .font(.caption2).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// One figure beside the ring: a glyph, the value, and what it is underneath.
private struct DiskFigure: View {
    let symbol: String
    let color: Color
    let label: String
    let value: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 12)).foregroundStyle(color).frame(width: 14)
            VStack(alignment: .leading, spacing: 0) {
                Text(value).font(.system(size: 13, weight: .semibold)).monospacedDigit().lineLimit(1)
                Text(label).font(.system(size: 10)).foregroundStyle(.secondary)
            }
        }
        // Wide enough for "999.9 MB/s", so the ring does not slide as the rates change.
        .frame(width: 110, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }
}

/// Header of the two rate columns, coloured like the chart.
private struct DiskProcessHeader: View {
    var body: some View {
        HStack(spacing: 8) {
            Text("Process").foregroundStyle(.secondary)
            Spacer()
            Text("Read").foregroundStyle(DiskDetailView.readColor)
                .frame(width: ProcessRow.valueColumnWidth, alignment: .trailing)
            Text("Write").foregroundStyle(DiskDetailView.writeColor)
                .frame(width: ProcessRow.valueColumnWidth, alignment: .trailing)
        }
        .font(.system(size: 10, weight: .semibold))
        .tracking(0.5)
        .padding(.leading, ProcessRow.iconSize + 8)
    }
}

/// Writes above the midline, reads mirrored below it, newest at the right. The points come from
/// UsageHistory.plotPoints and the axes from DiskActivity; the lower half is the same shape flipped.
private struct DiskHistoryChart: View {
    let activity: DiskActivity

    var body: some View {
        VStack(spacing: 1) {
            half(activity.writeHistory, maximum: activity.writeAxis, color: DiskDetailView.writeColor)
            half(activity.readHistory, maximum: activity.readAxis, color: DiskDetailView.readColor)
                .scaleEffect(x: 1, y: -1)
        }
        .frame(height: 80)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.07)))
        .overlay(alignment: .topLeading) { axisLabel(activity.writeAxis) }
        .overlay(alignment: .bottomLeading) { axisLabel(activity.readAxis) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Disk activity history")
        .accessibilityValue(activity.spokenSummary)
    }

    private func axisLabel(_ bytesPerSec: Double) -> some View {
        Text(fmtRate(bytesPerSec)).font(.system(size: 9)).foregroundStyle(.secondary).padding(4)
    }

    private func half(_ history: UsageHistory, maximum: Double, color: Color) -> some View {
        GeometryReader { geo in
            let points = history.plotPoints(width: geo.size.width, height: geo.size.height, maximum: maximum)
            if let first = points.first, let last = points.last, points.count > 1 {
                Path { path in
                    path.addLines(points)
                    path.addLine(to: CGPoint(x: last.x, y: geo.size.height))
                    path.addLine(to: CGPoint(x: first.x, y: geo.size.height))
                    path.closeSubpath()
                }
                .fill(color.opacity(0.35))
                Path { $0.addLines(points) }
                    .stroke(color, style: StrokeStyle(lineWidth: 1.4, lineJoin: .round))
            }
        }
    }
}
```
 `Sources/View/Components.swift`:

```diff
--- a/Sources/View/Components.swift
+++ b/Sources/View/Components.swift
@@ -193,5 +193,6 @@
 
 /// One row of a TOP PROCESSES table: the app icon, the (truncating) process name, and a
-/// right-aligned value — a CPU % on the CPU tab, a memory size on the RAM tab. Right-clicking a row
+/// right-aligned value — a CPU % on the CPU tab, a memory size on the RAM tab. The Disk tab has two,
+/// read and write, in columns of a fixed width so they line up. Right-clicking a row
 /// that belongs to a GUI app offers to quit it, which is usually what you came to the list to do.
 struct ProcessRow: View {
@@ -200,6 +201,9 @@
     let name: String
     let value: String
+    var leadingValue: String? = nil
 
     static let iconSize: CGFloat = 16
+    /// Fits "999.9 MB/s" and "999 bytes/s" at the row's size.
+    static let valueColumnWidth: CGFloat = 70
 
     var body: some View {
@@ -208,5 +212,10 @@
             Text(name).lineLimit(1).truncationMode(.tail)
             Spacer(minLength: 8)
-            Text(value).fontWeight(.medium).monospacedDigit()
+            if let leadingValue {
+                column(leadingValue)
+                column(value)
+            } else {
+                Text(value).fontWeight(.medium).monospacedDigit()
+            }
         }
         .font(.system(size: 12))
@@ -222,4 +231,9 @@
         }
     }
+
+    private func column(_ text: String) -> some View {
+        Text(text).fontWeight(.medium).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
+            .frame(width: Self.valueColumnWidth, alignment: .trailing)
+    }
 }
 
```
 `Sources/View/MenuBar.swift`:

```diff
--- a/Sources/View/MenuBar.swift
+++ b/Sources/View/MenuBar.swift
@@ -168,5 +168,6 @@
 /// A menu-bar glyph made of an SF Symbol followed by a live percentage, baked into a single
 /// **template** image (so the system tints it white-on-dark / black-on-light like the battery glyph).
-/// Shared by the CPU (`cpu`) and RAM (`memorychip`) items. The number sits in a field kept as wide as
+/// Shared by the CPU (`cpu`), GPU, RAM (`memorychip`) and Disk (`internaldrive`) items. The number
+/// sits in a field kept as wide as
 /// "100%" and is right-aligned in it, so the item's width does not change at 9% → 10% → 100% (it used
 /// to step 34.8 → 41.8 → 48.8 pt). That is not cosmetic: this item is a popover anchor, and NSPopover
@@ -210,5 +211,26 @@
 /// glyph stands in for it.
 let gpuMenuBarSymbol = "square.stack.3d.up.fill"
+
+/// The Disk item's SF Symbol, shared the same way.
+let diskMenuBarSymbol = "internaldrive"
+
+/// What the Disk item shows: its cache key, its VoiceOver label and its image. With no capacity, which is
+/// the moment before the first read or a read that keeps failing, it is the symbol alone, because "0%"
+/// would be a claim about the disk. One function, so that the image and the label cannot disagree.
+@MainActor
+func diskMenuBarItem(_ capacity: DiskCapacity?) -> (key: String, label: String, render: () -> NSImage) {
+    guard let capacity else { return ("none", "Disk", diskMenuBarPlaceholder) }
+    let pct = roundedInt(capacity.usagePercent)
+    return ("\(pct)", "Disk \(pct)%", { symbolPercentMenuBarImage(symbol: diskMenuBarSymbol, percent: pct) })
+}
 
+private func diskMenuBarPlaceholder() -> NSImage {
+    let image = NSImage(systemSymbolName: diskMenuBarSymbol, accessibilityDescription: nil) ?? NSImage()
+    let height: CGFloat = 12   // the symbol's height in symbolPercentMenuBarImage
+    image.size = NSSize(width: height * image.size.width / max(image.size.height, 1), height: height)
+    image.isTemplate = true
+    return image
+}
+
 /// Bluetooth menu-bar glyph: the Bluetooth rune drawn as a resolution-independent **template**
 /// NSImage (so the system tints it white-on-dark / black-on-light like the battery and CPU glyphs).
```

- [x] Run the same command. Expect `ok   menu-bar item`: the symbol alone and "Disk" with no reading, "Disk 67%" with one. Open `disk.png`. Expect: ring and Free/Used/Write/Read beside it; the chart's red half above the midline and blue below, newest at the right; six DETAILS rows; TOP PROCESSES with Read and Write columns lined up under their headers, and the "Your processes only" line below them; no clipped text.
- [x] Open `disk-missing.png`. Expect: "…" in the ring and for Free, Used, Write and Read; an empty chart; no DETAILS heading and no rows under it; "Measuring…" under TOP PROCESSES. No "0%" and no "0 bytes/s" anywhere.
- [x] Typecheck the whole tree with the command under "Verifying a change" in `CLAUDE.md`. Expect no errors.
- [x] Ready to commit: `Sources/View/DiskSection.swift`, `Sources/View/Components.swift`, `Sources/View/MenuBar.swift` — "feat(disk): add the Disk popover and glyph"

### Task 6: Menu-bar item and hub

**Type:** feature · **Test level:** compile, then end-to-end in Task 7. The wiring is AppKit status items and a SwiftUI view, which the test target does not compile. A missing `switch` case does not compile, because the switches over `StatMetric` have no `default`; the hub row, the hub switch, the `readers` list and `addMetric` would compile if left out, so Task 7 checks each by hand.

**Files:**
- Modify `Sources/App/StatsBarApp.swift` (reader property, hub argument, `addMetric`, `metricReader(for:)`, `accessibilityLabel(for:)`, two order comments)
- Modify `Sources/View/ControlCenterView.swift` (`StatMetric`, reader, `showDiskItem`, overview row, switch, `readers`)
- `Sources/View/MenuBar.swift` is changed in Task 5 (`diskMenuBarSymbol`, `diskMenuBarItem(_:)`)

**Interfaces:** Consumes `DiskReader`, `DiskDetailView`, and from Task 5 the two `MenuBar.swift` symbols. Produces `StatMetric.disk`; uses `diskMenuBarSymbol`, `diskMenuBarItem(_ capacity: DiskCapacity?) -> (key: String, label: String, render: () -> NSImage)`, the `showDiskItem` key.

- [x] RED: add only `disk` to `StatMetric` and typecheck the whole tree. Expect two errors in `StatsBarApp.swift`, `switch must be exhaustive`.
- [x] Apply the rest. `Sources/View/ControlCenterView.swift`:

```diff
--- a/Sources/View/ControlCenterView.swift
+++ b/Sources/View/ControlCenterView.swift
@@ -5,5 +5,5 @@
 //
 // Three sections:
-//   • Overview      — one tappable row per metric (Battery / CPU / GPU / RAM / Network / Bluetooth);
+//   • Overview      — one tappable row per metric (Battery / CPU / GPU / RAM / Disk / Network / Bluetooth);
 //                     a tap
 //                     closes this popover and opens that metric's own detail popover (openDetail).
@@ -21,5 +21,5 @@
 /// The metrics the overview can open. AppDelegate maps each to its popover + anchor button, and
 /// iterates `allCases` (declaration order = menu-bar order) to build and refresh the items.
-enum StatMetric: CaseIterable { case battery, cpu, gpu, memory, network, bluetooth }
+enum StatMetric: CaseIterable { case battery, cpu, gpu, memory, disk, network, bluetooth }
 
 struct ControlCenterView: View {
@@ -28,4 +28,5 @@
     @ObservedObject var gpu: GPUReader
     @ObservedObject var memory: MemoryReader
+    @ObservedObject var disk: DiskReader
     @ObservedObject var network: NetworkReader
     @ObservedObject var bluetooth: BluetoothReader
@@ -58,4 +59,5 @@
     @AppStorage("showGPUItem")       private var showGPU = true
     @AppStorage("showMemoryItem")    private var showMemory = true
+    @AppStorage("showDiskItem")      private var showDisk = true
     @AppStorage("showNetworkItem")   private var showNetwork = true
     @AppStorage("showBluetoothItem") private var showBluetooth = true
@@ -145,5 +147,5 @@
     /// The Bluetooth overview glyph is a fixed, state-independent rune (SF Symbols ships none), so
     /// bake the template NSImage once instead of re-allocating it on every `overview` re-evaluation —
-    /// which happens several times per second while the popover is open, as all five observed readers
+    /// which happens several times per second while the popover is open, as all seven observed readers
     /// publish at ~1 Hz.
     private static let bluetoothGlyph = bluetoothMenuBarImage()
@@ -180,4 +182,10 @@
                         valueColor: usageTint(memory.info.usagePercent)) { openDetail(.memory) }
 
+            OverviewRow(icon: .symbol(diskMenuBarSymbol, .secondary),
+                        label: "Disk", value: disk.info.capacity.map { "\(pct($0.usagePercent))%" } ?? "…",
+                        valueColor: disk.info.capacity.map { usageTint($0.usagePercent) } ?? .secondary) {
+                openDetail(.disk)
+            }
+
             OverviewRow(icon: .symbol("arrow.up.arrow.down", .secondary),
                         label: "Network", value: networkValue,
@@ -198,4 +206,5 @@
             switchRow("GPU", isOn: $showGPU)
             switchRow("RAM", isOn: $showMemory)
+            switchRow("Disk", isOn: $showDisk)
             switchRow("Network", isOn: $showNetwork)
             switchRow("Bluetooth", isOn: $showBluetooth)
@@ -294,5 +303,5 @@
     /// hub-open forwarding below drive them in one loop instead of naming each by hand. (Reading
     /// each reader's typed `.info` still goes through the @ObservedObject properties above.)
-    private var readers: [any MetricReader] { [battery, cpu, gpu, memory, network, bluetooth] }
+    private var readers: [any MetricReader] { [battery, cpu, gpu, memory, disk, network, bluetooth] }
 
     /// DisplayReader isn't a MetricReader (no cadence to manage, nothing to gate on panel visibility),
```
 `Sources/App/StatsBarApp.swift`:

```diff
--- a/Sources/App/StatsBarApp.swift
+++ b/Sources/App/StatsBarApp.swift
@@ -35,4 +35,5 @@
     private let gpuReader = GPUReader()
     private let memoryReader = MemoryReader()
+    private let diskReader = DiskReader()
     private let bluetoothReader = BluetoothReader()
     // Event-driven rather than polled, and shown only inside the Control Center hub — so it has no
@@ -233,5 +234,5 @@
         configure(popover: controlCenterPopover,
                   root: ControlCenterView(battery: batteryReader, cpu: cpuReader, gpu: gpuReader,
-                                          memory: memoryReader,
+                                          memory: memoryReader, disk: diskReader,
                                           network: networkReader, bluetooth: bluetoothReader,
                                           displays: displayReader,
@@ -254,6 +255,6 @@
 
         // The toggleable metrics, laid out strictly to the left of Control Center (Bluetooth →
-        // Network → Memory → GPU → CPU → Battery → Main). Each pairs its reader-typed detail view
-        // with the glyph builder refreshLabels rebuilds each tick; the Bluetooth glyph is static,
+        // Network → Disk → Memory → GPU → CPU → Battery → Main). Each pairs its reader-typed detail
+        // view with the glyph builder refreshLabels rebuilds each tick; the Bluetooth glyph is static,
         // so it's passed as a one-shot image with no live builder.
         addMetric(.battery, key: "showBatteryItem",
@@ -278,4 +279,10 @@
                       let pct = roundedInt(s.memoryReader.info.usagePercent)
                       return ("\(pct)", { symbolPercentMenuBarImage(symbol: "memorychip", percent: pct) })
+                  } })
+        addMetric(.disk, key: "showDiskItem",
+                  root: DiskDetailView(reader: diskReader),
+                  glyph: { [weak self] in self.map { s in
+                      let item = diskMenuBarItem(s.diskReader.info.capacity)
+                      return (item.key, item.render)
                   } })
         addMetric(.network, key: "showNetworkItem",
@@ -429,4 +436,5 @@
         case .gpu:       return gpuReader
         case .memory:    return memoryReader
+        case .disk:      return diskReader
         case .network:   return networkReader
         case .bluetooth: return bluetoothReader
@@ -486,5 +494,5 @@
     /// Recomputes segment frames inside the unified status item so every visible metric sits
     /// strictly to the left of Control Center ("main") in canonical left-to-right order:
-    /// Bluetooth → Network → Memory → GPU → CPU → Battery → Main.
+    /// Bluetooth → Network → Disk → Memory → GPU → CPU → Battery → Main.
     private func relayoutStatusBar() {
         guard let button = statusItem.button else { return }
@@ -535,4 +543,6 @@
         case .memory:
             return "Memory \(roundedInt(memoryReader.info.usagePercent))%"
+        case .disk:
+            return diskMenuBarItem(diskReader.info.capacity).label
         case .network:
             let info = networkReader.info
```

- [x] Typecheck the whole tree. Expect no errors.
- [x] Ready to commit: the two files — "feat(disk): add Disk to the menu bar and the hub"

### Task 7: Verification & Docs

**Type:** docs, plus the final gate · RED: n/a — no executable behavior, checked by diff review of the two documents and the steps below

**Files:**
- Modify `README.md:70` and `README.md:84`
- Modify `CLAUDE.md` (line count under "Verifying a change")

- [x] Update the README. `README.md`:

```diff
--- a/README.md
+++ b/README.md
@@ -68,5 +68,5 @@
 and macOS wants your approval, the hub says so and links to that page.)
 
-Six further menu-bar items are optional, each with its own popover:
+Seven further menu-bar items are optional, each with its own popover:
 
 - **Battery** — charge, macOS's own Maximum Capacity, cycle count against the pack's rated life,
@@ -83,4 +83,8 @@
   or compute. No ANE utilisation and no FPS — neither exists to read (see `Sources/View/GPUSection.swift`).
 - **Memory** — App / Wired / Compressed / Cached Files / Free, with the same per-process list.
+- **Disk** — the startup disk: free space as Finder counts it, live read and write rates over a history
+  chart, bytes moved since startup and over the SSD's life, its temperature and remaining endurance, and the
+  processes behind the traffic. macOS reports disk use only for your own processes, so a system daemon such
+  as Spotlight's indexer does not appear there.
 - **Network** — interface, addresses, DNS resolvers, Wi-Fi name and signal, public IP with country flag,
   live throughput and session totals.
```

- [x] Recount with the `find` commands in `CLAUDE.md` and correct its figures if they differ from these. `CLAUDE.md`:

```diff
--- a/CLAUDE.md
+++ b/CLAUDE.md
@@ -72,5 +72,5 @@
 ## Verifying a change
 
-`./run_tests.sh` covers roughly one line in four — about 3,900 of the 14,100 under `Sources/` — so a green
+`./run_tests.sh` covers roughly one line in four — about 4,300 of the 15,200 under `Sources/` — so a green
 suite says something about the arithmetic and nothing about the rest. Deliberately approximate:
 the exact pair written here before ("541 of 8,139") was falsified two commits later by a new file in
```

- [x] Run `./run_tests.sh`. Expect all suites to pass, the pure-layer guard included.
- [x] Run the whole-tree typecheck from `CLAUDE.md`, then `./build_app.sh --no-launch`. Expect no errors.
- [x] Rerun the Task 4 and Task 5 programs on the final tree.
**Do Task 8 first.** The steps below cover it too.

- [x] Ask the user before replacing their running StatsBar with the new build. With their yes, launch it and check:
  - the Disk item sits between Network and RAM and shows the same percentage as the popover and the hub row;
  - clicking the item, and the hub's Disk row, opens the Disk popover;
  - the hub's Disk switch hides and shows the item, and with it hidden the hub row still opens the popover;
  - with the item hidden and everything closed for 15 s, reopening the popover shows no spike in the chart (that reading stops is checked in Task 4);
  - Refresh in the hub updates the free space after a large file is deleted;
  - the RAM popover's process table looks as it did before;
  - Free, Used, and every DETAILS and SMART row of Task 8 (since-startup totals, temperature, health, file system, connection type, lifetime totals, power cycles, power on hours, critical warning, available spare) agree with Stats, open side by side with its details expanded;
  - with the popover open on the shortest screen available, a second display if there is one, Refresh and Quit are on screen, and the rows scroll if they do not all fit.

  Without it, report these as not verified.

  Done on 2026-12-29: the user opened the build with Task 8 in it and said it was good, without naming the items, so they are not recorded one by one. Seen separately in an earlier build: the item appears by default, between Network and RAM, with the percentage computed outside the app, and follows a 3 GB file written and deleted. The review fixes came after both.
- [x] Final gate from `~/.claude/CLAUDE.md`, including `code-review-strict`. CI runs the unit tests and the build; it does not run the Task 4 and 5 programs, so put their output in the PR.
- [x] Ready to commit: `README.md`, `CLAUDE.md`, this plan — "docs(disk): describe the Disk item"

### Task 8: DETAILS and SMART as in Stats

**Type:** feature, docs · **Test level:** unit for the decoding; end-to-end render, on this Mac's real drive, for the reader and the view, for the reason given in Task 5

Added during execution, after the user asked for both sections with all of Stats' fields. It replaces the DETAILS rows of Task 5 and comes before the open steps of Task 7, which then cover it too: the popover has six DETAILS rows and six SMART rows.

Field list, read from Stats 3.1.6 (`Modules/Disk/popup.swift`), the version running on this Mac. Details: total read, total written, temperature, health, file system, connection type. SMART: total read, total written, power cycles, power on hours, critical warning, available spare.

**Files:**
- Modify `Sources/Core/NVMeHealthLog.swift`, `Tests/StatsBarCoreTests/NVMeHealthLogTests.swift`
- Modify `Sources/Model/DiskInfo.swift`, `Sources/Reader/DiskDevice.swift`, `Sources/Reader/DiskReader.swift`
- Modify `Sources/View/DiskSection.swift`, `Sources/View/BatteryDetailView.swift` (two constants lose `private`)
- Modify `README.md` (the Disk item)

**Interfaces:** Consumes Tasks 3–5. Produces `NVMeHealthLog.powerCycles`, `powerOnHours: UInt64`, `criticalWarnings: [String]`, `availableSparePercent`, `spareThresholdPercent: Int`, `isSpareLow: Bool`; `DiskDevice.fileSystem`, `connection: String?`; `DiskInfo.fileSystem`, `connection: String?`; `DiskDetailView(reader:screenHeight:)`, the second with a default.

- [x] Write the failing tests. `Tests/StatsBarCoreTests/NVMeHealthLogTests.swift`:

```diff
--- a/Tests/StatsBarCoreTests/NVMeHealthLogTests.swift
+++ b/Tests/StatsBarCoreTests/NVMeHealthLogTests.swift
@@ -8,12 +8,12 @@ import Testing
 struct NVMeHealthLogTests {
     /// The page an APPLE SSD AP0256Z returned, with every neighbouring field filled in too, so that
     /// reading the wrong offset gives a wrong number rather than a zero.
-    private func page(kelvin: UInt16 = 330, used: UInt8 = 3,
+    private func page(warning: UInt8 = 0, kelvin: UInt16 = 330, spare: UInt8 = 100, used: UInt8 = 3,
                       read: UInt64 = 59_734_721, written: UInt64 = 10_346_905) -> [UInt8] {
         var b = [UInt8](repeating: 0, count: 512)
-        b[0] = 0                                  // critical warning
+        b[0] = warning
         b[1] = UInt8(kelvin & 0xff); b[2] = UInt8(kelvin >> 8)
-        b[3] = 100                                // available spare
+        b[3] = spare
         b[4] = 99                                 // available spare threshold
         b[5] = used
         func put(_ v: UInt64, at offset: Int) {
@@ -23,6 +23,10 @@ struct NVMeHealthLogTests {
         put(written, at: 48)
         put(3_149_534, at: 64)                    // host read commands
         put(2_959_810, at: 80)                    // host write commands
+        put(407, at: 96)                          // controller busy time
+        put(218, at: 112)                         // power cycles
+        put(1_432, at: 128)                       // power-on hours
+        put(21, at: 144)                          // unsafe shutdowns
         return b
     }
 
@@ -36,6 +40,31 @@ struct NVMeHealthLogTests {
         #expect(log.lifetimeBytesWritten == 5_297_615_360_000)
     }
 
+    @Test("Decodes power cycles, power-on hours and spare")
+    func decodesSmart() throws {
+        let log = try #require(NVMeHealthLog(page()))
+        #expect(log.powerCycles == 218)
+        #expect(log.powerOnHours == 1_432)
+        #expect(log.availableSparePercent == 100)
+        #expect(log.spareThresholdPercent == 99)
+    }
+
+    @Test("Spare is low below the drive's own threshold, not at it")
+    func lowSpare() throws {
+        #expect(try #require(NVMeHealthLog(page(spare: 99))).isSpareLow == false)
+        #expect(try #require(NVMeHealthLog(page(spare: 98))).isSpareLow)
+    }
+
+    @Test("Every critical-warning bit is named, one without a meaning included", arguments: [
+        (0, []), (0x01, ["Spare below threshold"]), (0x02, ["Temperature out of range"]),
+        (0x04, ["Reliability degraded"]), (0x08, ["Read-only mode"]), (0x10, ["Backup failed"]),
+        (0x20, ["Persistent memory read-only"]), (0x40, ["Unknown warning"]), (0x80, ["Unknown warning"]),
+        (0x81, ["Spare below threshold", "Unknown warning"]),
+    ] as [(UInt8, [String])])
+    func criticalWarnings(byte: UInt8, expected: [String]) throws {
+        #expect(try #require(NVMeHealthLog(page(warning: byte))).criticalWarnings == expected)
+    }
+
     @Test("A drive past its rated endurance is at 0%, not below")
     func pastRating() throws {
         #expect(try #require(NVMeHealthLog(page(used: 130))).healthPercent == 0)
@@ -51,7 +80,10 @@ struct NVMeHealthLogTests {
         #expect(try #require(NVMeHealthLog(page(read: .max))).lifetimeBytesRead == .max)
         var high = page()
         high[56] = 1                              // upper half of the 128-bit written count
-        #expect(try #require(NVMeHealthLog(high)).lifetimeBytesWritten == .max)
+        high[120] = 1                             // and of the power cycles
+        let log = try #require(NVMeHealthLog(high))
+        #expect(log.lifetimeBytesWritten == .max)
+        #expect(log.powerCycles == .max)
     }
 
     @Test("A short page or an unfilled one is no reading, not a healthy drive")
```

- [x] Run `./run_tests.sh --filter 'NVMeHealthLog'`. Expect FAIL: the test target does not compile, `value of type 'NVMeHealthLog' has no member 'powerCycles'`.
- [x] Write the decoding. `Sources/Core/NVMeHealthLog.swift`:

```diff
--- a/Sources/Core/NVMeHealthLog.swift
+++ b/Sources/Core/NVMeHealthLog.swift
@@ -18,10 +18,19 @@ struct NVMeHealthLog: Equatable {
     /// Over the drive's whole life, not since boot.
     let lifetimeBytesRead: UInt64
     let lifetimeBytesWritten: UInt64
+    let powerCycles: UInt64
+    let powerOnHours: UInt64
+    /// What the drive is warning about, in words; empty when it is not.
+    let criticalWarnings: [String]
+    /// Spare blocks left to replace worn ones, and the level below which the drive says to worry.
+    let availableSparePercent: Int
+    let spareThresholdPercent: Int
 
     /// What is left of the rated endurance, 0…100 — the figure other tools label Health.
     var healthPercent: Int { max(0, 100 - percentageUsed) }
 
+    var isSpareLow: Bool { availableSparePercent < spareThresholdPercent }
+
     /// nil for anything but a whole log page, and for a page of zeroes: a read that reports success
     /// without filling the buffer would otherwise come out as a new drive in perfect health.
     init?(_ bytes: [UInt8]) {
@@ -30,19 +39,37 @@ struct NVMeHealthLog: Equatable {
         let kelvin = Int(bytes[1]) | Int(bytes[2]) << 8
         let celsius = Double(kelvin) - 273.15
         temperatureC = (celsius > 0 && celsius < 150) ? celsius : nil
+        criticalWarnings = Self.warnings(bytes[0])
+        availableSparePercent = Int(bytes[3])
+        spareThresholdPercent = Int(bytes[4])
         percentageUsed = Int(bytes[5])
         lifetimeBytesRead = Self.dataUnits(bytes, at: 32)
         lifetimeBytesWritten = Self.dataUnits(bytes, at: 48)
+        powerCycles = Self.count(bytes, at: 112)
+        powerOnHours = Self.count(bytes, at: 128)
     }
 
-    /// A 16-byte little-endian count of "data units", each one thousand 512-byte blocks, as bytes.
-    /// Saturates instead of trapping: the field is 128 bits wide, and it is the drive that fills it in.
-    private static func dataUnits(_ bytes: [UInt8], at offset: Int) -> UInt64 {
+    /// One phrase per bit of the critical-warning byte. A bit the specification has not given a meaning
+    /// still gets one: leaving it out would show "None" for a drive that is warning about something.
+    private static func warnings(_ byte: UInt8) -> [String] {
+        let known = ["Spare below threshold", "Temperature out of range", "Reliability degraded",
+                     "Read-only mode", "Backup failed", "Persistent memory read-only"]
+        let named = known.indices.filter { byte & (1 << UInt8($0)) != 0 }.map { known[$0] }
+        return byte >> UInt8(known.count) == 0 ? named : named + ["Unknown warning"]
+    }
+
+    /// A 16-byte little-endian count. Saturates instead of trapping or dropping the upper half: it is the
+    /// drive that fills the field in.
+    private static func count(_ bytes: [UInt8], at offset: Int) -> UInt64 {
         func word(_ start: Int) -> UInt64 {
             (0..<8).reduce(0) { $0 | UInt64(bytes[start + $1]) << UInt64(8 * $1) }
         }
-        guard word(offset + 8) == 0 else { return .max }
-        let (value, overflow) = word(offset).multipliedReportingOverflow(by: 512_000)
+        return word(offset + 8) == 0 ? word(offset) : .max
+    }
+
+    /// A count of "data units", each one thousand 512-byte blocks, as bytes.
+    private static func dataUnits(_ bytes: [UInt8], at offset: Int) -> UInt64 {
+        let (value, overflow) = count(bytes, at: offset).multipliedReportingOverflow(by: 512_000)
         return overflow ? .max : value
     }
 }
```

- [x] Run `./run_tests.sh --filter 'NVMeHealthLog'`. Expect PASS, 8 tests.
- [x] `mkdir -p "$SCRATCH/smart"`, then write the failing render check as `$SCRATCH/smart/main.swift`:

```swift
// Renders the Disk popover through the hosting setup the app uses, for each state the new rows have.
import SwiftUI
import AppKit
let app = NSApplication.shared; app.setActivationPolicy(.prohibited)
let out = CommandLine.arguments[1]
@MainActor func shot(_ host: NSHostingController<some View>, _ name: String) -> CGFloat {
    host.view.setFrameSize(host.view.fittingSize); host.view.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.4))
    host.view.setFrameSize(host.view.fittingSize); host.view.layoutSubtreeIfNeeded()
    let v = host.view, rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!; v.cacheDisplay(in: v.bounds, to: rep)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out + "/\(name).png"))
    print(name, "height", v.bounds.height, "preferred", host.preferredContentSize.height)
    return v.bounds.height
}
@MainActor func page(warning: UInt8, spare: UInt8) -> NVMeHealthLog {
    var b = [UInt8](repeating: 0, count: 512)
    b[0] = warning; b[1] = 0x4a; b[2] = 1; b[3] = spare; b[4] = 10; b[5] = 3; b[34] = 0x8f; b[50] = 0x9d; b[112] = 218; b[129] = 5
    return NVMeHealthLog(b)!
}
MainActor.assumeIsolated {
    let reader = DiskReader()
    print("file system", reader.info.fileSystem ?? "nil", "connection", reader.info.connection ?? "nil")
    reader.setPanelOpen(true)
    RunLoop.main.run(until: Date().addingTimeInterval(3))
    print("live", reader.info.health as Any)
    guard let live = reader.info.health, live.powerCycles > 0, live.powerOnHours > 0, reader.info.fileSystem == "APFS",
          reader.info.connection != nil else { print("FAIL a field was not read"); exit(1) }
    reader.setPanelOpen(false); reader.setItemVisible(false)
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    let rows = (0..<5).map { DiskProcess(pid: 90_000 + $0, name: "A process with a long name \($0)", icon: nil, readRate: 999_900_000, writeRate: 1_200_000) }
    func host(_ screen: CGFloat) -> NSHostingController<some View> {
        let h = NSHostingController(rootView: DiskDetailView(reader: reader, screenHeight: screen).environment(\.colorScheme, .dark).background(Color(white: 0.17)))
        h.sizingOptions = [.preferredContentSize]
        h.view.appearance = NSAppearance(named: .darkAqua)
        return h
    }
    reader.info.topProcesses = rows; reader.info.processesMeasured = true
    let full = shot(host(2000), "full")
    reader.info.health = page(warning: 0x03, spare: 4)
    let alert = shot(host(2000), "alert")
    reader.info.health = live
    let small = shot(host(800), "small")
    reader.info.health = nil
    let noSmart = shot(host(2000), "no-smart")
    // The cap has to follow the popover to another screen, which only this callback tells it about.
    let moved = host(2000)
    _ = shot(moved, "moved")
    func reporter(in view: NSView) -> WindowVisibilityView? {
        (view as? WindowVisibilityView) ?? view.subviews.lazy.compactMap { reporter(in: $0) }.first
    }
    reporter(in: moved.view)?.onScreenHeight?(700)
    _ = shot(moved, "moved")
    let afterMove = moved.preferredContentSize.height   // what NSPopover sizes itself by
    guard afterMove <= 630, afterMove > 500 else { print("FAIL the cap did not follow the screen"); exit(1) }
    guard full > 800, small <= 720, small > 600, alert > full, noSmart < full - 120 else { print("FAIL heights"); exit(1) }
    print("ok   heights"); exit(0)
}
```

- [x] Run it (about 30 s; not inside a sandbox, which hides the drive's health log):

```bash
swiftc -target "$(uname -m)-apple-macos13" -sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk "$SCRATCH/smart/main.swift" $(find Sources -name '*.swift' ! -name StatsBarApp.swift) -F Frameworks -framework Sparkle -Xlinker -rpath -Xlinker "$PWD/Frameworks" -o "$SCRATCH/smart/h" && "$SCRATCH/smart/h" "$SCRATCH/smart"
```

  Expect FAIL: `value of type 'DiskInfo' has no member 'fileSystem'`.
- [x] Write the reader and the view. `Sources/Model/DiskInfo.swift`:

```diff
--- a/Sources/Model/DiskInfo.swift
+++ b/Sources/Model/DiskInfo.swift
@@ -23,6 +23,10 @@ struct DiskInfo {
     /// nil on a drive that keeps no NVMe health log, such as a SATA SSD or a hard disk, and when the last
     /// read failed: an old temperature would pass for the current one.
     var health: NVMeHealthLog?
+    /// "APFS", and how the drive is attached: "Apple Fabric", "PCI-Express", "USB". nil when macOS does
+    /// not say.
+    var fileSystem: String?
+    var connection: String?
 
     /// The busiest processes, popover-only. Empty means nothing is moving data once
     /// `processesMeasured` is true, and "not measured yet" before that.
```
 `Sources/Reader/DiskDevice.swift`:

```diff
--- a/Sources/Reader/DiskDevice.swift
+++ b/Sources/Reader/DiskDevice.swift
@@ -15,6 +15,9 @@ final class DiskDevice: @unchecked Sendable {
     private let driver: io_registry_entry_t
     /// The entry that offers the NVMe SMART interface; IO_OBJECT_NULL when the drive has none.
     private let smartService: io_registry_entry_t
+    /// The two names in the DETAILS rows. Read once: neither can change while the system runs from the disk.
+    let fileSystem: String?
+    let connection: String?
 
     /// The disk holding "/", or nil when the walk finds no driver.
     init?() {
@@ -38,6 +41,16 @@ final class DiskDevice: @unchecked Sendable {
             IORegistryEntryCreateCFProperty($0, "NVMe SMART Capable" as CFString, kCFAllocatorDefault, 0)?
                 .takeRetainedValue() as? Bool == true
         }) ?? IO_OBJECT_NULL
+
+        let type = withUnsafeBytes(of: &fs.f_fstypename) { raw in
+            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
+        }
+        fileSystem = type.isEmpty ? nil : type.uppercased()
+        // On an entry above the driver, and which one differs between drives, so the search goes upwards.
+        let protocolCharacteristics = IORegistryEntrySearchCFProperty(
+            driver, kIOServicePlane, "Protocol Characteristics" as CFString, kCFAllocatorDefault,
+            IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)) as? [String: Any]
+        connection = protocolCharacteristics?["Physical Interconnect"] as? String
     }
 
     deinit {
```
 `Sources/Reader/DiskReader.swift`:

```diff
--- a/Sources/Reader/DiskReader.swift
+++ b/Sources/Reader/DiskReader.swift
@@ -42,6 +42,8 @@ final class DiskReader: ObservableObject {
     }
 
     init() {
+        info.fileSystem = device?.fileSystem
+        info.connection = device?.connection
         applyCadence()
         refresh()
     }
```
 `Sources/View/BatteryDetailView.swift`:

```diff
--- a/Sources/View/BatteryDetailView.swift
+++ b/Sources/View/BatteryDetailView.swift
@@ -78,7 +78,8 @@ struct BatteryDetailView: View {
 
     // Fraction of the shown-on screen's height the popover may occupy before it starts scrolling.
     // screeninfo.swift holds a copy of this factor: change the two together.
-    private static let panelHeightFraction: CGFloat = 0.9
+    // Shared with the Disk popover.
+    static let panelHeightFraction: CGFloat = 0.9
 
     // Caps the popover so it never grows past `panelHeightFraction` of the screen it's shown on —
     // beyond that, the content scrolls instead of pushing the window further down.
@@ -86,7 +87,7 @@ struct BatteryDetailView: View {
 
     // Best guess before the popover window exists: the menu-bar screen (frame origin (0,0) in
     // AppKit's global space — rock-solid, unlike screens[] order or focus-following NSScreen.main).
-    private static var initialScreenHeight: CGFloat {
+    static var initialScreenHeight: CGFloat {
         let menuBarScreen = NSScreen.screens.first(where: { $0.frame.origin == .zero })
             ?? NSScreen.screens.first
             ?? NSScreen.main
```
 `Sources/View/DiskSection.swift`:

```diff
--- a/Sources/View/DiskSection.swift
+++ b/Sources/View/DiskSection.swift
@@ -1,6 +1,7 @@
 // DiskSection.swift — the Disk menu-bar item's popover: how full the startup disk is beside its live
-// read and write rates, their recent history, the SSD's totals and health, and the processes behind the
-// traffic. Reads are blue and writes red throughout, as download and upload are in the Network popover.
+// read and write rates, their recent history, the disk's details, the SSD's SMART record, and the
+// processes behind the traffic. DETAILS and SMART carry the rows Stats shows, in its order. Reads are
+// blue and writes red throughout, as download and upload are in the Network popover.
 
 import SwiftUI
 import AppKit
@@ -8,12 +9,34 @@ import AppKit
 struct DiskDetailView: View {
     @ObservedObject var reader: DiskReader
 
+    /// Of the screen the popover is on; a guess until it has a window (see BatteryDetailView).
+    @State var screenHeight = BatteryDetailView.initialScreenHeight
+
     private var info: DiskInfo { reader.info }
 
     static let readColor = Color.blue
     static let writeColor = Color.red
 
+    /// Every row at once is about 900 pt tall, more than a 13-inch screen has, so past the cap the rows
+    /// scroll and the buttons stay in reach. ViewThatFits rather than BatteryDetailView's measuring: this
+    /// popover has one scrolling part and nothing in it expands.
     var body: some View {
+        VStack(spacing: 14) {
+            ViewThatFits(in: .vertical) {
+                content
+                ScrollView { content.background(OverlayScrollerConfigurator()) }
+            }
+            footer
+        }
+        .padding(.vertical, 14)
+        .frame(width: 300)
+        .frame(maxHeight: screenHeight * BatteryDetailView.panelHeightFraction)
+        .fixedSize(horizontal: false, vertical: true)
+        .background(WindowVisibilityReporter(onChange: { reader.setPanelOpen($0) },
+                                             onScreenHeight: { if $0 > 0 { screenHeight = $0 } }))
+    }
+
+    private var content: some View {
         VStack(alignment: .leading, spacing: 14) {
             Text("Disk")
                 .font(.system(size: 19.5, weight: .semibold))
@@ -24,12 +47,17 @@ struct DiskDetailView: View {
             SectionCaption("USAGE HISTORY")
             DiskHistoryChart(activity: info.activity)
 
-            if info.counters != nil || info.health != nil { details }
+            if hasDetails { details }
+            if let health = info.health { smart(health) }
 
             topProcesses
+        }
+        .padding(.horizontal, 14)
+    }
 
+    private var footer: some View {
+        VStack(spacing: 14) {
             Divider()
-
             HStack {
                 Button("Refresh") { reader.refresh() }
                 Spacer()
@@ -37,10 +65,7 @@ struct DiskDetailView: View {
             }
             .controlSize(.small)
         }
-        .padding(14)
-        .frame(width: 300)
-        .fixedSize(horizontal: false, vertical: true)
-        .background(WindowVisibilityReporter(onChange: { reader.setPanelOpen($0) }))
+        .padding(.horizontal, 14)
     }
 
     // MARK: Summary
@@ -81,6 +106,10 @@ struct DiskDetailView: View {
 
     // MARK: Details
 
+    private var hasDetails: Bool {
+        info.counters != nil || info.health != nil || info.fileSystem != nil || info.connection != nil
+    }
+
     /// A row with no reading is left out: a SATA or external startup disk keeps no NVMe health log.
     private var details: some View {
         VStack(alignment: .leading, spacing: 14) {
@@ -91,13 +120,32 @@ struct DiskDetailView: View {
                     InfoRow(label: "Written since startup", value: fmtBytes(counters.bytesWritten))
                 }
                 if let health = info.health {
-                    InfoRow(label: "Lifetime read", value: fmtBytes(health.lifetimeBytesRead))
-                    InfoRow(label: "Lifetime written", value: fmtBytes(health.lifetimeBytesWritten))
                     if let celsius = health.temperatureC {
                         InfoRow(label: "Temperature", value: "\(roundedInt(celsius))°C")
                     }
                     InfoRow(label: "Health", value: "\(health.healthPercent)%")
                 }
+                if let fileSystem = info.fileSystem { InfoRow(label: "File system", value: fileSystem) }
+                if let connection = info.connection { InfoRow(label: "Connection type", value: connection) }
+            }
+        }
+    }
+
+    // MARK: SMART
+
+    private func smart(_ health: NVMeHealthLog) -> some View {
+        VStack(alignment: .leading, spacing: 14) {
+            SectionCaption("SMART")
+            VStack(spacing: 6) {
+                InfoRow(label: "Lifetime read", value: fmtBytes(health.lifetimeBytesRead))
+                InfoRow(label: "Lifetime written", value: fmtBytes(health.lifetimeBytesWritten))
+                InfoRow(label: "Power cycles", value: "\(health.powerCycles)")
+                InfoRow(label: "Power on hours", value: "\(health.powerOnHours)")
+                DiskAlertRow(label: "Critical warning",
+                             values: health.criticalWarnings.isEmpty ? ["None"] : health.criticalWarnings,
+                             isAlert: !health.criticalWarnings.isEmpty)
+                DiskAlertRow(label: "Available spare", values: ["\(health.availableSparePercent)%"],
+                             isAlert: health.isSpareLow)
             }
         }
     }
@@ -151,6 +199,26 @@ private struct DiskFigure: View {
     }
 }
 
+/// An InfoRow that turns red when the drive is reporting trouble. Each value has its own line: a drive can
+/// raise several warnings at once, and ValueText cuts a longer line off.
+private struct DiskAlertRow: View {
+    let label: String
+    let values: [String]
+    let isAlert: Bool
+
+    var body: some View {
+        HStack(alignment: .top) {
+            Text(label)
+            Spacer()
+            VStack(alignment: .trailing, spacing: 2) {
+                ForEach(values, id: \.self) { ValueText(value: $0) }
+            }
+            .foregroundStyle(isAlert ? Color.red : Color.primary)
+        }
+        .font(.system(size: 12))
+    }
+}
+
 /// Header of the two rate columns, coloured like the chart.
 private struct DiskProcessHeader: View {
     var body: some View {
```

- [x] Run the same command. Expect `ok   heights` and exit 0 (the last `moved` line has a preferred height of 630 at most); `live` with the drive's own cycles and hours. Open the four images. `full.png`: DETAILS with six rows, SMART with six rows, "None" and the spare in the normal colour. `alert.png`: two warnings on two lines and the spare, all red. `small.png`: 720 pt high, Refresh and Quit at the bottom. `no-smart.png`: no SMART heading, and DETAILS without Temperature and Health.
- [x] Rerun the Task 4 and Task 5 programs. Expect the same results; `disk.png` now has the two sections, its table possibly scrolled out of view on a screen under about 1,000 pt, and `disk-missing.png` has neither. The Task 5 command needs `Sources/View/BatteryDetailView.swift` for the two constants, which pulls in most of the tree, so compile it with this task's file list instead.
- [x] Update the README. `README.md`:

```diff
--- a/README.md
+++ b/README.md
@@ -83,9 +83,10 @@ Seven further menu-bar items are optional, each with its own popover:
   or compute. No ANE utilisation and no FPS — neither exists to read (see `Sources/View/GPUSection.swift`).
 - **Memory** — App / Wired / Compressed / Cached Files / Free, with the same per-process list.
 - **Disk** — the startup disk: free space as Finder counts it, live read and write rates over a history
-  chart, bytes moved since startup and over the SSD's life, its temperature and remaining endurance, and the
-  processes behind the traffic. macOS reports disk use only for your own processes, so a system daemon such
-  as Spotlight's indexer does not appear there.
+  chart, bytes moved since startup, file system and connection, and the processes behind the traffic. An
+  NVMe drive adds its SMART record: temperature, remaining endurance, lifetime totals, power cycles and
+  hours, spare blocks and any critical warning. macOS reports disk use only for your own processes, so a
+  system daemon such as Spotlight's indexer does not appear there.
 - **Network** — interface, addresses, DNS resolvers, Wi-Fi name and signal, public IP with country flag,
   live throughput and session totals.
 - **Bluetooth** — connected accessories and their battery levels, including BLE devices that
```

- [x] Recount the lines as in Task 7 and correct `CLAUDE.md` if its rounded figures no longer hold. Run `./run_tests.sh`, the whole-tree typecheck and `./build_app.sh --no-launch`. Expect no errors.
- [x] Ready to commit: the files above — "feat(disk): show the Details and SMART rows Stats has"
