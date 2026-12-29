# Stats-style Popovers (phase 1) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: subagent-driven-strict or executing-plans-strict. Tasks are `### Task N: <name>`; steps use `- [ ]`.

**Goal:** The CPU, RAM, Network and GPU popovers look like Stats 3.1.6's and show what Stats shows, without losing what only StatsBar shows.
**Architecture:** New arithmetic (history rings, two-way chart geometry, GPU share per process, frame rate, Neural Engine estimate) is pure and lives in `Sources/Core` with tests. Readers feed it. One shared frame, `MetricPopover`, carries the header, the dashboard, the rows and the charts of the four popovers. No ADR: no boundary or format changes.
**Tech Stack:** Swift, SwiftUI, IOKit, private IOReport (already used), swift-testing through `./run_tests.sh`, `build_app.sh`.
**Branch:** one per metric, see Delivery.

**Plan review:** Approved, round 6. Rounds 5 and 6 covered the Delivery section: 1 Important (the text still said to apply the blocks as written), fixed. Rounds 3 and 4 covered what changed when the plan was moved from `a00d5f3` to `585f2a6`: round 3 found 1 Important (nothing checked the spoken column names), fixed and confirmed in round 4. Round 2, on the original: 0 Critical, 2 Important. (a) Two diffs `git apply` refused: fixed, not re-reviewed; every block was applied with `git apply` to a clean copy and matches the tested prototype. (b) Intel rows "Scheduler limit" and "Speed limit": the user agreed to leave them out. The reviewer's recommendations were taken in the same edit. rejected: none

## Confirmed Requirements

The user asked for StatsBar to match Stats in "both features and GUI" and accepted all six proposals ("Đồng ý cả 6"):

1. Phases, one plan each: (1) these four popovers, this plan; (2) menu-bar widgets and Settings; (3) the remaining modules, without Remote, and without Disk, which #62 already did.
2. What only StatsBar shows stays, placed in the matching section. Amended 2026-12-29, after the user compared the CPU popover with Stats: what Stats does not show goes to a tooltip and VoiceOver. The GPU popover follows the same rule (user, 2026-12-29).
3. RAM "Free" keeps StatsBar's meaning (free as the kernel reports it, cache listed apart). Amended 2026-12-29: Used and Free are computed as Stats does (Free includes the cache), the menu-bar percentage included; the measured free memory and Activity Monitor's Used are in the ring's tooltip.
4. ANE and FPS are added. ANE is labelled an estimate. Either is hidden on a Mac that has no data for it. Amended 2026-12-29: the GPU popover always has both rows, as Stats does; see Deviations, PR 2.
5. StatsBar's sampling rates stay: slower with the popover closed, and network probes only with the Network popover open. The user was told the cost: unevenly spaced history, and a connectivity grid that starts empty.
6. Header buttons follow Stats: left opens Activity Monitor; right opens the Control Center until phase 2 brings Settings. The Refresh/Quit footer goes; Quit stays in the Control Center.
7. The core-order bug (see Prerequisite) is fixed first, in its own PR. Done: #60.
8. Stats' Intel-only rows "Scheduler limit" and "Speed limit" are left out.
9. Disk is not part of this plan: it was done separately (#62) and already follows Stats. None of its files change, and it keeps its look and behaviour.
10. Each metric is its own PR (user, 2026-12-29). See Delivery.

## Decision Log

Not posted: there is no ticket system. For the PR description: the decisions above that concern it, and that they reverse two notes in the code (`CPUSection.swift:3-5`, no history graph and no corner icons; `GPUSection.swift:11-20`, no ANE and no FPS).

## Scope Map

Invariant: each of the four popovers shows every figure and chart of its Stats counterpart that this Mac can supply, in Stats' order, and no figure StatsBar showed before is lost.

| Path | Verdict |
|---|---|
| CPU: history, core columns, raw average load, 8 processes, dashboard | in (Tasks 1, 4, 5) |
| CPU, StatsBar only: core temperatures, die zones, thermal state, Low Power Mode, chip, load per core | in (Task 5), kept |
| RAM: history, split ring, pressure %, 8 processes | in (Tasks 1, 4, 5) |
| RAM, StatsBar only: Cached files, unused pages, Reserved, Installed, Activity Monitor's Used, phys_footprint ranking | in (Task 5), kept: the figures in the usage ring's tooltip (user rule of 2026-12-29, applied to RAM) |
| Network: two-way history, connectivity grid, totals reset, download/upload columns, 8 processes, interface details button | in (Tasks 1, 4, 5) |
| Network, StatsBar only: IPv6, public IP with flag and its switch, SSID and signal, DNS | in (Task 5), kept: public IP with flag, SSID and signal and DNS are rows, as Stats has them; the local IPv6 address is in the tooltip of Local IP (the row itself without IPv4), the lookup state in the tooltip of the address refresh button, and the switch in the Control Center (user rule of 2026-12-29, applied to Network) |
| GPU: usage and memory history, processes, FPS, ANE estimate | in (Tasks 1, 2, 3, 5) |
| GPU, StatsBar only: render, tiler, power, allocated memory, temperature, model, cores, second GPU | in (Task 5), in the usage ring's tooltip (user rule of 2026-12-29 for CPU, applied to GPU) |
| Per-core percentage as text | in (Task 5), in each column's tooltip (user, 2026-12-29) |
| Battery, Bluetooth and Control Center popovers | none: they use `SectionCaption`, `InfoRow`, `BarView`, which do not change |
| Menu-bar glyphs, Settings, user-chosen colours, history length and process count, keyboard shortcuts | out (phase 2, user-approved) |
| Disk popover, menu-bar item and hub row | out (user excluded: done in #62). It shares `ProcessRow`, `ProcessNetworkRates`, `SectionCaption` and `UsageHistory` with this work; see the Impact Map |
| Sensors, Clock | out (phase 3, user-approved) |
| Remote | out (user excluded) |
| Idle processes in the Network table, which Stats lists at 0 | in (Tasks 1, 4, 5): the user asked for the same features |
| Core-to-tier mapping (`CPUClusters.tier(ofCore:)`, `CPULoad.between`), which colours the core columns and feeds two rows | out: fixed in #60, see Prerequisite |
| Stats' Intel-only rows "Scheduler limit" and "Speed limit" (`pmset -g therm`) | out (user excluded: no Intel Mac to check them on) |

## Prerequisite

Met. On three-tier chips the core order was wrong in the shipped app: on this M6, logical CPUs 0-5 are Efficiency, 6-7 Super and 8-11 Performance. #60 fixed `CPUClusters.tier(ofCore:)` and `CPULoad.between`, and #61 the clocks per tier. The code here calls the same functions and needs no change for it. Start Task 1 from an `origin/main` that contains `585f2a6`.

## Delivery

One PR per metric, merged in this order. The tasks below are grouped by layer and stay the reference for the code; each PR takes the parts of them listed here, tests first. After the fourth, the tree is the same, byte for byte, as with Tasks 1 to 6 applied at once.

What to apply is `.sdd/slices/slice-{cpu,gpu,ram,net}.patch`, cut from the tasks' code, each relative to the one before; every state in between was typechecked and tested. `.sdd/` is not in git. If the patches are missing, cut them again: apply all the tasks to a copy of `585f2a6`, take whole files by the table, and split `MetricPopover.swift`, `Components.swift`, `StatsBarApp.swift` and `README.md` by hand. Then run the same checks and the byte-for-byte comparison before using them.

| PR | Branch | Contents |
|---|---|---|
| 1 CPU | `feature/cpu-popover` | Task 1: `UsageHistory`, `LoadAverages`, `fmtGHz`. Task 4: `CPUInfo`, `CPUReader`. Task 5: `CPUSection`, `HistoryChart`, `PopoverActions` in the app, and `MetricPopover.swift` without the network charts and `CaptionButton`; this plan |
| 2 GPU | `feature/gpu-popover` | Tasks 2 and 3. Task 5: `GPUSection` |
| 3 RAM | `feature/ram-popover` | Task 4: `MemoryInfo`, `MemoryReader`. Task 5: `MemorySection`, removal of `LegendRow` |
| 4 Network | `feature/network-popover` | Task 1: `RateHistory`, `ConnectivityHistory`, `ThroughputTracker`, `ProcessNetworkRates`. Task 4: `NetworkInfo`, `NetworkReader`. Task 5: `NetworkSection`, `RateHistoryChart`, `ConnectivityGrid`, `CaptionButton`, removal of `ProcessTableHeader`, the comments on what only Disk still uses |

- Each PR also carries its own bullet in the README and its own `actions:` argument in `StatsBarApp.swift`. The README paragraph on the layout names only the popovers done so far.
- Each PR is checked by itself: the mutants of its own code, `./run_tests.sh`, TYPECHECK for both architectures, `./build_app.sh --no-launch`, the harness (popovers not done yet are rendered too, without `actions:`), and one independent code review. The rest of Task 6 is done for each PR as far as it applies; its grep for removed names finds `historyCapacity` until PR 2, `LegendRow` until PR 3, and `NetworkSection(` and `ProcessTableHeader` until PR 4.
- The next branch may start before the previous PR is merged, but it is pushed only after it has been rebased onto the `origin/main` that contains that PR. PRs are squash-merged, so rebase with `git rebase --onto origin/main <previous branch>`. A pushed branch is never rewritten: review fixes are further commits.
- Deviations. What was built differs from the tasks' code here, so the byte-for-byte comparison no longer holds in these places, and slices cut again must keep them. PR 1: after the user compared the popover with Stats (2026-12-29), what Stats does not show is not visible in the CPU popover but in tooltips and VoiceOver (die temperature and percentage per core, die zones, load per core, chip, nominal thermal state); the Thermal row shows only when the state is not nominal; the height cap is the visible screen height minus `PopoverMetrics.screenMargin` (40 pt), not `screenShare`; comments that spoke of the old temperature ring and cells, or of where these figures are shown, are corrected; the shared `Dashboard` has a `contentShape` before `help` and repeats `help` as an accessibility hint. PR 2: `framesPerSecond` needs at least 0.2 s, because a change of Low Power Mode re-reads at once; swap counts are added with saturation and negative ones skipped; FPS reads "n/a" until its counter has moved once; a missing device utilisation is a dash without a history chart, not 0 %; process rows from before a long close are dropped on opening; `MetricPopover` takes the first screen height from `BatteryDetailView`; the README and the comment on `standardCapacity` are more exact about history; the GPU popover has no Details section, as in Stats, and the figures StatsBar alone reads are in the usage ring's tooltip; the three dashboard rows (ANE utilization, Memory usage, FPS) are always there, as in Stats (user, 2026-12-29, screenshot), and without data ANE reads 0 % on Apple silicon, as in Stats (user, 2026-12-29), while FPS and memory read "n/a", so the "hidden" of Confirmed Requirement 4 no longer holds for the GPU dashboard, and that the ANE figure is an estimate is said in its tooltip, not in its label. PR 3: what Stats does not show (cached files, unused pages, reserved and installed RAM) is in the usage ring's tooltip, not in Details; Used and Free are computed as Stats does (Free includes the cache), the menu-bar percentage included, and the measured free memory and Activity Monitor's Used are in that tooltip (user, 2026-12-29), so the bar has no Cached segment and every memory fraction is over the installed size; the Memory pressure percentage is the kernel's (100 minus `kern.memorystatus_level`, "n/a" without it), not the wired and compressed share, and `pressureFraction` is gone. PR 4: what Stats does not show is not visible in the Network popover: the local IPv6 address is in the tooltip of Local IP and takes the row only without IPv4, there is no "looking up" or "unavailable" row (the refresh button's tooltip says it), and "Show public IP" is a Control Center switch; the second public address is labelled "Public IP"; the labels are Stats' ("Wi-Fi standard", "Link speed", "DNS Server"); the interface details are folded away unless a stored choice says otherwise; the dashboard and process rates are in Stats' format (`fmtNetworkRate`, with band edges moved so that "1000 KB/s" cannot appear, and nothing above GB/s), which made `fmtRateParts` dead, so it is gone; the process rows are ranked by the larger rate, then the smaller, then the pid, on request only, so the Disk table keeps the combined rate. Latency, jitter and connectivity are measured as Stats measures them, by an HTTPS `HEAD` to `captive.apple.com` every second, but only while the popover is open (user, 2026-12-29), instead of the ICMP ping to 1.1.1.1, and `Pinger.swift` is gone; unlike Stats, a failed probe adds no latency, no 0 enters the jitter mean, and the samples are dropped after 90 s without a probe or on another primary interface. The totals are kept across restarts in three new defaults keys (`networkTotalDownload`, `networkTotalUpload`, `networkTotalsResetDate`), written every 30 s at most, on reset and on quitting; they are a running sum that an interface change no longer restarts, a read after a long stop counts its gap in the totals and not in the rate, and bytes moved while StatsBar is not running are not counted. The interface details button is labelled "Details" and filled with the accent colour while open; the Interface value carries the Wi-Fi radio's country code; "Link speed" is also shown on a wired link whose driver reports one.
- In between, the popovers not done yet keep their old layout. The one visible exception: after PR 1 the GPU popover's old layout shows the new history chart, taller, with a gradient and without its plate, until PR 2. A few comments also speak of all four popovers, or of the old ones, before the PR that makes them true.

## Impact Map

| Changed symbol | Caller | Before → after | Verdict |
|---|---|---|---|
| `UsageHistory.spokenSummary` | `HistoryChart` | same text for percentages; `spokenSummary(format:)` added | unchanged (existing tests `UsageHistoryTests.swift:142,147`) |
| `UsageHistory` (new members), `SectionCaption` (only its comment changes) | `DiskActivity`, `DiskSection` | same: Disk keeps its own capacity of 60, its own chart and its own summary | unchanged (its files are not touched; existing `DiskActivityTests`) |
| `GPUInfo.historyCapacity` (removed; 60 samples → `UsageHistory.standardCapacity`, 180) | `GPUReader` | longer chart | intended (Task 3, harness) |
| `GPUPowerMeter.sample()` returns `Reading?`, was `Double?` | `GPUReader.refresh` only | same watts, plus the Neural Engine's | intended (Task 3, harness prints watts) |
| `CPUInfo.loadAverage` → `loadAverages` | `CPUSection` only | raw and per core | intended (`LoadAveragesTests`) |
| `NetworkProcess.bytesPerSec` → `downloadPerSec`, `uploadPerSec` | `NetworkReader`, `NetworkSection` | two columns; ranked by the larger rate, then the smaller, no longer by the sum | intended (`rankedByLargerRate`) |
| `ProcessNetworkRates.update` gains `rankingByLargerRate:`, off by default | `NetworkReader.maybeReadTopProcesses`, which turns it on; `DiskReader.applyProcesses`, which does not | the Network order changes; Disk keeps the combined rate | intended; unchanged for Disk (`diskOrderIsTheCombinedRate`) |
| `ThroughputTracker.Reading` totals: per session and interface → running since the last reset | `NetworkReader`, `NetworkSection` | kept across launches, an interface change and a restarted counter; a gap counts in them and not in the rate | intended (user, 2026-12-29; `ThroughputTrackerTests`) |
| new defaults keys `networkTotalDownload`, `networkTotalUpload`, `networkTotalsResetDate` | `NetworkReader`, `StoredTotals` | nothing stored → totals from zero, "Never reset"; an older build ignores the keys | intended (`StoredTotalsTests`) |
| `Pinger` (removed) | `NetworkReader` | replaced by `ReachabilityProbe`, an HTTPS `HEAD` | intended (user, 2026-12-29); dead after this change |
| `fmtRateParts` (removed) | `NetworkSection` | replaced by `fmtNetworkRateParts` | intended (`networkRateBands`); dead after this change |
| `ProcessRow` (only its comment changes) | the CPU, RAM and Network sections; `DiskSection` | the three move to `StatProcessRow`; Disk keeps `ProcessRow` | intended for the three (Task 5); unchanged for Disk (its files are not touched, and the harness renders it) |
| `ProcessTableHeader` (removed) | the CPU, RAM and Network sections; Disk has its own `DiskProcessHeader` | replaced by `StatProcessTableHeader` | intended (Task 5); dead after this change |
| `HistoryChart` default height 52 → 90, no plate, gradient fill | `GPUSection` | as in Stats | intended (Task 5, harness) |
| `LegendRow` (removed), `NetworkSection` struct (merged into `NetworkDetailView`) | the CPU, RAM and GPU sections; `NetworkDetailView` | replaced by `StatRow` | intended (Task 5); dead after this change |
| `CPUDetailView`, `MemoryDetailView`, `NetworkDetailView`, `GPUDetailView` take `actions` | `StatsBarApp.applicationDidFinishLaunching` | header buttons open the hub, or close the popover and open Activity Monitor | intended (Task 5) |
| `ProcessNetworkRates.update` gains `includingIdle:`, off by default | `NetworkReader.maybeReadTopProcesses`, which turns it on | the table keeps 8 rows; the message, now "No process is using the network.", appears only when no process qualifies | intended (`idleProcessRanksLast`) |
| the same | `DiskReader.applyProcesses`, which does not | only processes that used the disk, as now | unchanged (existing test `idleProcessIsNotARow`; the harness prints its rows) |
| `NetworkInfo.internetReachable` (removed) | `NetworkReader`, `NetworkSection` | replaced by `connectivity` | intended (`ConnectivityHistoryTests`) |
| `MemoryBuckets.used` and `usagePercent`: App + Wired + Compressed, no longer Activity Monitor's figure (which is now `activityMonitorUsed`) | menu-bar glyph, spoken status, hub row and its colour, usage history, the RAM popover | lower by the purgeable pages and the carveout, so the colour ramp fires correspondingly later | intended (user, 2026-12-29; `usedIsAppWiredCompressed`) |
| `refresh()` of the four readers | hub Refresh, `ControlCenterView` | unchanged; adds a history point at most every 0.5 s | unchanged for the hub |

## Existing Data & States

| Case | Behavior |
|---|---|
| App just started | empty charts, "Checking…", "Measuring…" (`ConnectivityHistoryTests.empty`, `ProcessGPUShareTests.firstSample`) |
| Popover reopened within 0.5 s of a tick | no extra chart point (`UsageHistoryReadingTests.tooSoonIsDropped`) |
| GPU popover reopened after more than 10 s | "Measuring…", then the table (`ProcessGPUShareTests.longGap`); FPS "n/a" for one second |
| Menu-bar item hidden and popover closed | the reader stops, so its history pauses, as its other figures do now |
| `showPublicIP` stored as off | respected; same key |
| `showNetworkInterfaceDetails` not stored | off: folded away, as in Stats |
| No network | "No active network connection.", as now |
| GPU without per-process time (Intel, AMD) | "Measuring…" for about a second after opening, then no Top processes section |
| Chip without ANE energy channels (M6, checked on this Mac) | ANE reads 0 % on Apple silicon |
| ANE channel that exists but has only read 0 (recorded for an M1 Pro) | ANE reads 0 % on Apple silicon until it first moves (`GPUActivityTests.withheldUntilItMoves`) |

## Global Constraints

- Rules: `CLAUDE.md` in the repo (pure logic in `Sources/Core`, comments say why) and `~/.claude/CLAUDE.md`.
- Commit policy: one PR per metric, as the user asked, with one commit plus any review fixes; Claude does not merge. The "Ready to commit" lines of the tasks no longer apply. No attribution lines or co-author trailers.
- No Disk file changes: `Sources/View/DiskSection.swift`, `Sources/Reader/{DiskReader,DiskDevice,ProcessDisk}.swift`, `Sources/Core/{DiskActivity,DiskCapacity,DiskCounters,NVMeHealthLog}.swift`, `Sources/Model/DiskInfo.swift` and their tests.
- No code is copied from Stats (MIT). Sizes, order, colours and the rough ANE maximums are taken from it as facts, and the README credits it.
- Never start, stop or replace the running StatsBar or Stats; `./build_app.sh --no-launch` only.
- The code blocks were compiled and run as written, in this order, against `585f2a6`. They are the reference; what an executor applies is the slice of its PR (see Delivery), unchanged. If a slice does not apply because `main` moved, stop and report.
- Test target: only `Sources/Core` is compiled by `./run_tests.sh`. Tasks 3 to 5 touch the other layers, so their check is the typecheck below and the harness of Task 5, which runs the real readers against the real system.
- Typecheck command, called TYPECHECK below:

```bash
swiftc -parse-as-library -target "$(uname -m)-apple-macos13" -sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk -typecheck $(find Sources -name '*.swift') -F Frameworks
```

## Technical Defaults

- 180 history samples, 8 processes, 280 pt content width and Stats' default colours: Stats' own defaults.
- The four popovers get their own process row, `StatProcessRow`, rather than a wider `ProcessRow`: Disk uses that one and stays as it is. The price is a repeated Quit menu, and a one-value form of `ProcessRow` that nothing calls any more.
- The two rate columns of the Network table are spoken as "Download" and "Upload": sighted readers have only the header's colours to tell them apart, as the Disk table does with "Read" and "Write".
- Cached files has no row and no colour: Stats has no such row, so the figure is in the usage ring's tooltip.
- GPU memory history is scaled to its own peak: it is system RAM, with no pool size to divide by.
- Interface details are shown by default, so nothing visible today disappears.
- The "Show public IP" switch sits in the Address section until phase 2 has Settings.
- Activity Monitor's tab is chosen by writing its `SelectedTab` preference, as Stats does. An Activity Monitor that is already open keeps its tab.
- The GPU sweep runs off the main thread and only with the popover open.

## Risks & Rollback

- IOReport swap channels and the `AppUsage` registry key are undocumented → every step can fail, and the row or section is then hidden, except the GPU dashboard's rows, which read "n/a" or, for ANE on Apple silicon, 0 % → revert Task 3.
- ANE: no channel on this M6, so the estimate cannot be checked here. Only its arithmetic is tested. The executor reports this gap, and the PR says so.
- Intel: the code is type-checked for x86_64, not run.
- Popovers taller than the screen → `MetricPopover` scrolls (the harness renders CPU this way).
- Existing users see a new layout → the release notes say so. No persisted data or format changes, so reverting the branch restores the old state; the new preference key is then ignored.


### Task 1: History, connectivity, load and total-reset arithmetic

**Type:** feature · **Test level:** unit (pure code)
**Files:** create `Sources/Core/{RateHistory,ConnectivityHistory,LoadAverages}.swift` and their three test files; modify `Sources/Core/{UsageHistory,ThroughputTracker,Formatting,ProcessNetworkRates}.swift` and their test files
**Interfaces:** Produces `UsageHistory.standardCapacity`, `append(_:atNanoseconds:)`, `peak`, `spokenSummary(format:)`; `RateHistory.append(upload:download:atNanoseconds:)`, `uploadPoints(width:height:)`, `downloadPoints(width:height:)`; `ConnectivityHistory.append(_:)`, `cells`, `statusText`, `spokenSummary`; `LoadAverages(raw:cores:)`; `ThroughputTracker.resetTotals()`; `fmtGHz(_:)`. `ProcessNetworkRates.update(with:atNanoseconds:includingIdle:)`, which with `includingIdle: true` also returns processes that moved nothing, at zero.

- [ ] Confirm the starting point: `git merge-base --is-ancestor 585f2a6 HEAD; echo $?` prints 0. If not, stop.
- [ ] Write the tests:

`Tests/StatsBarCoreTests/RateHistoryTests.swift` (new file, or replace the whole file):

```swift
// RateHistoryTests.swift — the two-way network chart. A half that is drawn upside down, or against the
// other half's peak, still looks like a chart, so only the coordinates can say it is wrong.

import Testing
import CoreGraphics
@testable import StatsBarCore

@Suite("Rate history")
struct RateHistoryTests {
    private let second: UInt64 = 1_000_000_000

    private func history(_ pairs: [(up: Double, down: Double)], capacity: Int = 2) -> RateHistory {
        var h = RateHistory(capacity: capacity)
        for (i, p) in pairs.enumerated() {
            h.append(upload: p.up, download: p.down, atNanoseconds: UInt64(i + 1) * second)
        }
        return h
    }

    @Test("Upload rises from the centre line and its peak touches the top edge")
    func uploadRises() {
        let h = history([(0, 0), (500, 0)])
        #expect(h.uploadPoints(width: 100, height: 80) == [CGPoint(x: 0, y: 40), CGPoint(x: 100, y: 0)])
    }

    @Test("Download falls from the centre line and its peak touches the bottom edge")
    func downloadFalls() {
        let h = history([(0, 0), (0, 500)])
        #expect(h.downloadPoints(width: 100, height: 80) == [CGPoint(x: 0, y: 40), CGPoint(x: 100, y: 80)])
    }

    @Test("Each half is scaled to its own peak")
    func halvesHaveTheirOwnScale() {
        let h = history([(1, 1_000_000), (2, 500_000)])
        #expect(h.uploadPoints(width: 100, height: 80).map(\.y) == [20, 0])
        #expect(h.downloadPoints(width: 100, height: 80).map(\.y) == [80, 60])
    }

    @Test("A rate that cannot be drawn is refused on both sides, so the halves stay in step")
    func halvesStayAligned() {
        let h = history([(1, 1), (.nan, 2), (3, .infinity), (4, 4)], capacity: 10)
        #expect(h.upload.samples == [1, 4])
        #expect(h.download.samples == [1, 4])
    }

    @Test("A silent link draws nothing rather than dividing by a peak of zero")
    func silentLink() {
        let h = history([(0, 0), (0, 0)])
        #expect(h.uploadPoints(width: 100, height: 80).isEmpty)
        #expect(h.downloadPoints(width: 100, height: 80).isEmpty)
    }

    @Test("VoiceOver hears rates, not percentages")
    func spoken() {
        #expect(history([(1_000, 2_000), (3_000, 4_000)]).spokenSummary
            == "upload latest 3.0 KB/s, average 2.0 KB/s, highest 3.0 KB/s; "
             + "download latest 4.0 KB/s, average 3.0 KB/s, highest 4.0 KB/s")
    }
}
```

`Tests/StatsBarCoreTests/ConnectivityHistoryTests.swift` (new file, or replace the whole file):

```swift
// ConnectivityHistoryTests.swift — the grid of ping results. What it must never do is colour a probe
// that was not sent as an outage.

import Testing
@testable import StatsBarCore

@Suite("Connectivity history")
struct ConnectivityHistoryTests {

    @Test("Before the first probe every square is empty and the state is not Offline")
    func empty() {
        let h = ConnectivityHistory()
        #expect(h.cells == [Bool?](repeating: nil, count: 90))
        #expect(h.statusText == "Checking…")
        #expect(h.spokenSummary == "no checks yet")
    }

    @Test("Results fill from the end, the newest last")
    func fillsFromTheEnd() {
        var h = ConnectivityHistory()
        h.append(true)
        h.append(false)
        #expect(h.cells.count == 90)
        #expect(h.cells.suffix(3) == [nil, true, false])
        #expect(h.statusText == "Offline")
        #expect(h.spokenSummary == "1 of 2 checks answered")
    }

    @Test("A full grid drops the oldest result")
    func dropsTheOldest() {
        var h = ConnectivityHistory()
        h.append(false)
        for _ in 0..<90 { h.append(true) }
        #expect(h.cells == [Bool?](repeating: true, count: 90))
        #expect(h.statusText == "Online")
    }
}
```

`Tests/StatsBarCoreTests/LoadAveragesTests.swift` (new file, or replace the whole file):

```swift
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
```

`Tests/StatsBarCoreTests/UsageHistoryTests.swift`, apply this diff:

```diff
@@ -147,3 +147,55 @@ struct UsageHistorySummaryTests {
         #expect(UsageHistory(capacity: 4).spokenSummary == "no readings yet")
     }
 }
+
+@Suite("Usage history: timed readings and other units")
+struct UsageHistoryReadingTests {
+
+    private func history(capacity: Int, _ values: [Double]) -> UsageHistory {
+        var h = UsageHistory(capacity: capacity)
+        for v in values { h.append(v) }
+        return h
+    }
+
+    // MARK: Spacing between readings
+
+    @Test("A reading too soon after the last one is dropped, so opening a popover leaves no spike")
+    func tooSoonIsDropped() {
+        var h = UsageHistory(capacity: 10)
+        h.append(20, atNanoseconds: 1_000_000_000)
+        h.append(100, atNanoseconds: 1_005_000_000)
+        h.append(30, atNanoseconds: 1_500_000_000)
+        #expect(h.samples == [20, 30])
+    }
+
+    @Test("A clock that stands still or goes back is refused rather than trapping")
+    func clockNotNewer() {
+        var h = UsageHistory(capacity: 10)
+        h.append(20, atNanoseconds: 2_000_000_000)
+        h.append(30, atNanoseconds: 2_000_000_000)
+        h.append(40, atNanoseconds: 1_000_000_000)
+        #expect(h.samples == [20])
+    }
+
+    @Test("A reading that cannot be drawn does not hold back the next good one")
+    func nonFiniteDoesNotTakeTheSlot() {
+        var h = UsageHistory(capacity: 10)
+        h.append(.nan, atNanoseconds: 1_000_000_000)
+        h.append(30, atNanoseconds: 1_100_000_000)
+        #expect(h.samples == [30])
+    }
+
+    // MARK: Series that are not percentages
+
+    @Test("The peak is the highest sample, and 0 with none")
+    func peak() {
+        #expect(history(capacity: 4, [3, 9, 6]).peak == 9)
+        #expect(UsageHistory(capacity: 4).peak == 0)
+    }
+
+    @Test("The spoken summary uses the caller's units")
+    func spokenInOtherUnits() {
+        let h = history(capacity: 4, [1_000, 3_000])
+        #expect(h.spokenSummary(format: fmtRate) == "latest 3.0 KB/s, average 2.0 KB/s, highest 3.0 KB/s")
+    }
+}
```

`Tests/StatsBarCoreTests/ThroughputTrackerTests.swift`, apply this diff:

```diff
@@ -313,4 +313,28 @@ struct ThroughputTrackerTests {
         #expect(t.update(with: Self.sample(rx: 2_000, tx: 0),
                          atNanoseconds: 9 * Self.second).downloadRate == 0)
     }
+
+    // MARK: Resetting the totals
+
+    @Test("Reset zeroes the totals and leaves the rate and its next interval alone")
+    func resetTotals() {
+        var t = ThroughputTracker()
+        t.prime(with: Self.sample(rx: 0, tx: 0), atNanoseconds: 0)
+        t.update(with: Self.sample(rx: 1_000, tx: 400), atNanoseconds: Self.second)
+        t.resetTotals()
+        #expect(t.reading.downloadTotal == 0)
+        #expect(t.reading.uploadTotal == 0)
+        #expect(t.reading.downloadRate == 1_000)
+        let r = t.update(with: Self.sample(rx: 1_600, tx: 500), atNanoseconds: 2 * Self.second)
+        #expect(r.downloadTotal == 600)
+        #expect(r.uploadTotal == 100)
+        #expect(r.downloadRate == 600)
+    }
+
+    @Test("Resetting before any sample is harmless")
+    func resetBeforeAnySample() {
+        var t = ThroughputTracker()
+        t.resetTotals()
+        #expect(t.reading == ThroughputTracker.Reading())
+    }
 }
```

`Tests/StatsBarCoreTests/FormattingTests.swift`, apply this diff:

```diff
@@ -352,4 +352,10 @@ struct FormattingTests {
         #expect(roundedInt(largestExact) == Int(largestExact))
         #expect(roundedInt(-largestExact) == Int(-largestExact))
     }
+
+    @Test("Megahertz read as gigahertz with two decimals")
+    func gigahertz() {
+        #expect(fmtGHz(1809) == "1.81 GHz")
+        #expect(fmtGHz(972) == "0.97 GHz")
+    }
 }
```

`Tests/StatsBarCoreTests/ProcessNetworkRatesTests.swift`, apply this diff:

```diff
@@ -191,6 +191,18 @@ struct ProcessNetworkRatesTests {
         #expect(out.map(\.pid) == [1])
     }
 
+    @Test("asked to include idle processes, it lists them at zero below every one that moved something")
+    func idleProcessRanksLast() {
+        // The idle one has the lower pid, so only the rate can put it second.
+        var rates = ProcessNetworkRates()
+        rates.update(with: [sample(2, in: 500, out: 500), sample(1, "idle", in: 10, out: 10)],
+                     atNanoseconds: second, includingIdle: true)
+        let out = rates.update(with: [sample(2, in: 900, out: 500), sample(1, "idle", in: 10, out: 10)],
+                               atNanoseconds: 2 * second, includingIdle: true)
+        #expect(out.map(\.pid) == [2, 1])
+        #expect(out.map(\.totalPerSec) == [400, 0])
+    }
+
     @Test("rows are ranked by download and upload combined, highest first")
     func rankedByCombinedRate() {
         var rates = ProcessNetworkRates()
```

- [ ] Run `./run_tests.sh > /tmp/statsbar-t1.log 2>&1; echo $?`. Expect a non-zero code and `cannot find 'RateHistory' in scope` (and the other new names) in the log.
- [ ] Implement:

`Sources/Core/RateHistory.swift` (new file, or replace the whole file):

```swift
// RateHistory.swift — the two-way series behind the Network popover's chart: upload above a centre
// line, download below it.
//
// Each half is scaled to its own peak, as the labels at its ends say. One shared axis would flatten
// the upload of any ordinary connection into the centre line. The mirroring is here rather than in
// the view because a half drawn upside down, or against the other half's peak, still looks like a
// chart.

import Foundation
import CoreGraphics

struct RateHistory: Equatable {
    private(set) var upload: UsageHistory
    private(set) var download: UsageHistory

    init(capacity: Int = UsageHistory.standardCapacity) {
        upload = UsageHistory(capacity: capacity)
        download = UsageHistory(capacity: capacity)
    }

    /// Both rates or neither: one half a sample longer than the other would put the same moment at two
    /// places on the time axis for the rest of the window.
    mutating func append(upload up: Double, download down: Double, atNanoseconds now: UInt64) {
        guard up.isFinite, down.isFinite else { return }
        upload.append(up, atNanoseconds: now)
        download.append(down, atNanoseconds: now)
    }

    /// Upload as a line rising from the centre of a `width` × `height` box to its top edge.
    func uploadPoints(width: CGFloat, height: CGFloat) -> [CGPoint] {
        upload.plotPoints(width: width, height: height / 2, maximum: upload.peak)
    }

    /// Download as a line falling from the centre to the bottom edge.
    func downloadPoints(width: CGFloat, height: CGFloat) -> [CGPoint] {
        download.plotPoints(width: width, height: height / 2, maximum: download.peak)
            .map { CGPoint(x: $0.x, y: height - $0.y) }
    }

    var spokenSummary: String {
        "upload " + upload.spokenSummary(format: fmtRate) + "; download "
            + download.spokenSummary(format: fmtRate)
    }
}
```

`Sources/Core/ConnectivityHistory.swift` (new file, or replace the whole file):

```swift
// ConnectivityHistory.swift — whether each of the last ping bursts got an answer: the grid of squares
// in the Network popover.
//
// The ping runs only while that popover is open (NetworkProbePolicy), so this is a count of probes and
// not a stretch of time, and most of the grid is empty the first times it is opened. An empty square is
// nil, never false: a probe that was not sent is not an outage.

import Foundation

struct ConnectivityHistory: Equatable {
    static let columns = 30
    static let rows = 3
    static var capacity: Int { columns * rows }

    /// Oldest first. Never longer than `capacity`.
    private(set) var results: [Bool] = []

    mutating func append(_ reachable: Bool) {
        results.append(reachable)
        if results.count > Self.capacity { results.removeFirst(results.count - Self.capacity) }
    }

    /// Exactly `capacity` squares in reading order, the newest last.
    var cells: [Bool?] {
        [Bool?](repeating: nil, count: Self.capacity - results.count) + results.map(Optional.some)
    }

    /// The dashboard's word for the connection. "Checking…" until the first probe has come back:
    /// "Offline" there would report an outage nobody has measured.
    var statusText: String {
        guard let latest = results.last else { return "Checking…" }
        return latest ? "Online" : "Offline"
    }

    var spokenSummary: String {
        guard !results.isEmpty else { return "no checks yet" }
        return "\(results.filter { $0 }.count) of \(results.count) checks answered"
    }
}
```

`Sources/Core/LoadAverages.swift` (new file, or replace the whole file):

```swift
// LoadAverages.swift — the 1-, 5- and 15-minute load averages, raw and per core.
//
// The raw figure is what `uptime`, Activity Monitor and Stats print, so it is the big number. It is also
// unreadable without the core count: 8.0 is full use of an 8-core Mac and twice what a 4-core one can
// do. So the popover prints the per-core figure under each, labelled as such.

import Foundation

struct LoadAverages: Equatable {
    let raw: [Double]
    let perCore: [Double]

    /// Nil unless there are exactly three averages and at least one core to divide by.
    init?(raw: [Double], cores: Int) {
        guard raw.count == 3, cores > 0 else { return nil }
        self.raw = raw
        perCore = raw.map { $0 / Double(cores) }
    }
}
```

`Sources/Core/UsageHistory.swift`, apply this diff:

```diff
@@ -13,6 +13,15 @@ import Foundation
 import CoreGraphics
 
 struct UsageHistory: Equatable {
+    /// The window every popover chart uses: three minutes at the 1 Hz cadence of an open panel, and
+    /// longer than that while it is closed and the readers slow down.
+    static let standardCapacity = 180
+
+    /// Two readings closer together than this are one moment. Opening a popover re-reads at once,
+    /// milliseconds after the last tick, and a CPU share diffed over a few milliseconds is mostly
+    /// rounding: it comes out as 0 or 100 and would leave a spike in the chart on every open.
+    static let minimumSpacing: Double = 0.5
+
     /// How many samples are kept. Deliberately a count of SAMPLES and not a duration: the reader
     /// feeding this slows down when nobody has the popover open, so the window is a fixed number of
     /// readings whose spacing varies. That is also why the chart carries no time axis — labelling one
@@ -39,11 +48,31 @@ struct UsageHistory: Equatable {
         if samples.count > capacity { samples.removeFirst(samples.count - capacity) }
     }
 
-    /// The chart in one sentence, for VoiceOver. The samples are percentages, as every caller's are.
-    var spokenSummary: String {
+    private var lastAppend: UInt64?
+
+    /// `append`, unless the previous accepted reading was less than `minimumSpacing` seconds ago.
+    /// `now` is DispatchTime.uptimeNanoseconds; a reading that is not newer is refused as well, since
+    /// unsigned subtraction the other way round would trap.
+    mutating func append(_ value: Double, atNanoseconds now: UInt64) {
+        guard value.isFinite else { return }
+        if let last = lastAppend {
+            guard now > last, Double(now - last) / 1_000_000_000 >= Self.minimumSpacing else { return }
+        }
+        lastAppend = now
+        append(value)
+    }
+
+    /// Top of the y axis for a series with no natural maximum, such as a byte rate.
+    var peak: Double { samples.max() ?? 0 }
+
+    /// The chart in one sentence, for VoiceOver, for a series of percentages.
+    var spokenSummary: String { spokenSummary { "\(roundedInt($0))%" } }
+
+    /// The same sentence with the figures written by `format`, for a series in other units.
+    func spokenSummary(format: (Double) -> String) -> String {
         guard let latest = samples.last, let highest = samples.max() else { return "no readings yet" }
         let average = samples.reduce(0, +) / Double(samples.count)
-        return "latest \(roundedInt(latest))%, average \(roundedInt(average))%, highest \(roundedInt(highest))%"
+        return "latest \(format(latest)), average \(format(average)), highest \(format(highest))"
     }
 
     /// The samples as points in a `width` × `height` box, newest at the right edge and y measured
```

`Sources/Core/ThroughputTracker.swift`, apply this diff:

```diff
@@ -123,4 +123,13 @@ struct ThroughputTracker {
         lastSampleNanos = now
         return reading
     }
+
+    /// The Network popover's reset button: count the totals from here. The live rate keeps its own
+    /// baseline, so the rate on screen does not blink to zero.
+    mutating func resetTotals() {
+        baselineRx = latestRx
+        baselineTx = latestTx
+        reading.downloadTotal = 0
+        reading.uploadTotal = 0
+    }
 }
```

`Sources/Core/Formatting.swift`, apply this diff:

```diff
@@ -68,6 +68,9 @@ func fmtUptime(_ seconds: Double) -> String {
     return plural(mins, "minute")
 }
 
+/// Megahertz → "1.81 GHz", for the CPU popover's headline.
+func fmtGHz(_ mhz: Double) -> String { String(format: "%.2f GHz", mhz / 1000) }
+
 /// Bytes → "x.xx GB" using binary GiB (÷1024³), matching how macOS labels RAM (a 16 GiB Mac reads "16.00 GB").
 func fmtGB(_ bytes: UInt64) -> String {
     String(format: "%.2f GB", Double(bytes) / 1_073_741_824)
```

`Sources/Core/ProcessNetworkRates.swift`, apply this diff:

```diff
@@ -59,9 +59,9 @@ struct ProcessNetworkRates {
     private(set) var rates: [ProcessNetworkRate] = []
 
     /// Whether the rates in force came from a measurement since the last (re-)prime. An empty `rates`
-    /// is ambiguous on its own — processes that moved nothing are not rows, so a quiet machine and a
-    /// tracker that has only just (re-)primed both come out empty — and the view says different
-    /// things about the two. Without this the idle case reads "Measuring…" forever.
+    /// is ambiguous on its own — unless asked for, processes that moved nothing are not rows, so a quiet
+    /// machine and a tracker that has only just (re-)primed both come out empty — and the view says
+    /// different things about the two. Without this the idle case reads "Measuring…" forever.
     private(set) var hasMeasured = false
 
     init() {}
@@ -99,8 +99,13 @@ struct ProcessNetworkRates {
     ///
     /// `now` is a monotonic clock reading (DispatchTime.uptimeNanoseconds), so it cannot go backwards
     /// across a clock adjustment the way a wall clock can.
+    ///
+    /// `includingIdle` keeps a process that moved nothing as a row at zero, as Stats does for the network:
+    /// the ranking puts it below every one that did, and the table keeps its height instead of changing it
+    /// every second. Off for the Disk table, which lists only who is using the disk.
     @discardableResult
-    mutating func update(with samples: [ProcessNetworkSample], atNanoseconds now: UInt64) -> [ProcessNetworkRate] {
+    mutating func update(with samples: [ProcessNetworkSample], atNanoseconds now: UInt64,
+                         includingIdle: Bool = false) -> [ProcessNetworkRate] {
         defer { prime(with: samples, at: now) }
 
         guard let last = lastSampleNanos else { return [] }   // first sweep: nothing to measure against
@@ -111,7 +116,7 @@ struct ProcessNetworkRates {
             rates = []
             // Re-priming throws the measurement away, so the empty table that follows means "not
             // measured yet" again, not "measured and quiet". Left true from an earlier session, it
-            // showed "No process is moving data" for the second the new baseline takes.
+            // showed the empty-table message for the second the new baseline takes.
             hasMeasured = false
             return rates
         }
@@ -130,7 +135,7 @@ struct ProcessNetworkRates {
                   sample.bytesOut >= before.bytesOut else { continue }
             let deltaIn = Double(sample.bytesIn - before.bytesIn)
             let deltaOut = Double(sample.bytesOut - before.bytesOut)
-            guard deltaIn > 0 || deltaOut > 0 else { continue }   // idle processes are not table rows
+            guard includingIdle || deltaIn > 0 || deltaOut > 0 else { continue }
             measured.append(ProcessNetworkRate(pid: sample.pid, command: sample.command,
                                                bytesInPerSec: deltaIn / elapsed,
                                                bytesOutPerSec: deltaOut / elapsed))
```

- [ ] Run `./run_tests.sh` again. Expect every test to pass.
- [ ] Mutants, each reverted after its run: remove the `minimumSpacing` guard in `append(_:atNanoseconds:)` (expect `tooSoonIsDropped` red); replace `height - $0.y` with `$0.y` in `downloadPoints` (expect `downloadFalls` red); in `ProcessNetworkRates.update`, drop `includingIdle ||` from the guard (expect `idleProcessRanksLast` red), then remove the whole guard (expect `idleProcessIsNotARow` red, which is what protects the Disk table).
- [ ] Ready to commit: the files above — "feat(core): add two-way, connectivity and timed usage histories"

### Task 2: GPU share per process, frame rate and Neural Engine estimate

**Type:** feature · **Test level:** unit (pure code)
**Files:** create `Sources/Core/{ProcessGPUShare,GPUActivity}.swift` and `Tests/StatsBarCoreTests/{ProcessGPUShare,GPUActivity}Tests.swift`
**Interfaces:** Produces `GPUClientSample`, `GPUClientSample.owner(from:)`, `ProcessGPUShare`, `ProcessGPUShares.update(with:atNanoseconds:)`, `.shares`, `.hasMeasured`; `GPUActivity.framesPerSecond(swaps:seconds:)`, `.joules(_:unit:)`, `.neuralEnginePercent(watts:chipName:)`; `NeuralEngineLoad.percent(watts:chipName:)`.

- [ ] Write the tests:

`Tests/StatsBarCoreTests/ProcessGPUShareTests.swift` (new file, or replace the whole file):

```swift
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

    @Test("A clock that goes backwards re-primes instead of trapping")
    func backwardsClock() {
        var s = ProcessGPUShares()
        s.update(with: [client(1, pid: 10, ms: 0)], atNanoseconds: 5 * second)
        s.update(with: [client(1, pid: 10, ms: 100)], atNanoseconds: second)
        s.update(with: [client(1, pid: 10, ms: 300)], atNanoseconds: 2 * second)
        #expect(s.shares.first?.percent == 20)
    }
}
```

`Tests/StatsBarCoreTests/GPUActivityTests.swift` (new file, or replace the whole file):

```swift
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
```

- [ ] Run `./run_tests.sh > /tmp/statsbar-t2.log 2>&1; echo $?`. Expect a non-zero code and `cannot find 'ProcessGPUShares' in scope` in the log.
- [ ] Implement:

`Sources/Core/ProcessGPUShare.swift` (new file, or replace the whole file):

```swift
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
```

`Sources/Core/GPUActivity.swift` (new file, or replace the whole file):

```swift
// GPUActivity.swift — the two figures of the GPU popover that are quotients of IOReport counters:
// frames per second and an estimate of how busy the Neural Engine is.
//
// FRAMES. The display controllers (the DCP groups) count the frames they swap in, split over channels
// named "swap subframes(n)". Their sum over a second is how many new frames reached the screen, which is
// not the panel's refresh rate: a still desktop reads near 0 on a 60 Hz panel. It covers every display
// together.
//
// NEURAL ENGINE. No counter reports how busy it is. The Energy Model group has ANE energy channels on
// some chips, and energy over time is watts; dividing by the most the engine draws gives a share. That
// divisor is a table of rough per-family figures (the ones Stats uses), not something the machine
// reports, so the result is labelled an estimate. An M6 was found to publish no ANE channel at all; there
// the figure is nil and the row is hidden rather than shown as 0 %. On an M1 Pro a channel exists but was
// only ever seen at 0, so a channel counts as data once it has moved (NeuralEngineLoad).

import Foundation

/// The estimate, withheld until the energy channel has moved for the first time. Until then an idle engine
/// and a channel the chip never feeds look the same, and only one of them is 0 %.
struct NeuralEngineLoad {
    private var hasMoved = false

    mutating func percent(watts: Double?, chipName: String?) -> Double? {
        guard let watts else { return nil }
        if watts > 0 { hasMoved = true }
        return hasMoved ? GPUActivity.neuralEnginePercent(watts: watts, chipName: chipName) : nil
    }
}

enum GPUActivity {

    /// Events per second, or nil when the interval or the counter makes no sense (a counter that went
    /// down has restarted).
    static func framesPerSecond(swaps: Int64, seconds: Double) -> Double? {
        guard seconds > 0, swaps >= 0 else { return nil }
        return Double(swaps) / seconds
    }

    /// An energy count in joules. The unit label differs between channels and arrives padded with
    /// spaces; an unlabelled count is nanojoules, as the GPU's is. An unknown label is nil, because a
    /// guess here is wrong by a factor of a thousand.
    static func joules(_ count: Int64, unit: String?) -> Double? {
        guard count >= 0 else { return nil }
        switch unit?.trimmingCharacters(in: .whitespaces).lowercased() {
        case nil, "", "nj": return Double(count) / 1e9
        case "uj", "µj":    return Double(count) / 1e6
        case "mj":          return Double(count) / 1e3
        case "pj":          return Double(count) / 1e12
        default:            return nil
        }
    }

    /// Estimated share of the Neural Engine in use, 0…100, or nil on a chip with no known maximum.
    static func neuralEnginePercent(watts: Double, chipName: String?) -> Double? {
        guard watts.isFinite, watts >= 0, let most = neuralEngineMaximumWatts(chipName: chipName) else { return nil }
        return min(100, watts / most * 100)
    }

    /// Rough most the engine draws, by chip family. An Ultra is two dies and so two engines.
    static func neuralEngineMaximumWatts(chipName: String?) -> Double? {
        let words = (chipName ?? "").split(separator: " ")
        let single: Double
        switch words.first(where: { $0.first == "M" && Int($0.dropFirst()) != nil }) {
        case "M1": single = 2
        case "M2": single = 2.5
        case "M3": single = 3
        case "M4": single = 6
        case "M5": single = 8
        case "M6": single = 16
        default:   return nil
        }
        return words.contains("Ultra") ? single * 2 : single
    }
}
```

- [ ] Run `./run_tests.sh`. Expect every test to pass.
- [ ] Mutants, each reverted after its run: drop `sample.gpuNanoseconds >= before.gpuNanoseconds` (expect a crash or `restartedCounter` red); drop the `maximumInterval` guard (expect `longGap` red); return the estimate without `hasMoved` (expect `withheldUntilItMoves` red).
- [ ] Ready to commit: the files above — "feat(core): rank processes by GPU time and derive FPS and an ANE estimate"

### Task 3: GPU readers

**Type:** feature · **Test level:** e2e (Task 5's harness, against the real registry and IOReport; the test target does not compile readers)
**Files:** create `Sources/Reader/{FrameMeter,GPUClients}.swift`; modify `Sources/Reader/{GPUPowerMeter,GPUReader}.swift`, `Sources/Model/GPUInfo.swift`
**Interfaces:** Consumes everything Task 2 produces, `UsageHistory.standardCapacity` and `append(_:atNanoseconds:)`. Produces `GPUInfo.memoryHistory`, `.framesPerSecond`, `.hasFrameCounter`, `.neuralEnginePercent`, `.topProcesses: [GPUProcess]?`; `GPUPowerMeter.Reading`; `FrameMeter`; `GPUClients.read()`.

- [ ] Confirm the starting point (RED): `grep -c 'framesPerSecond\|topProcesses' Sources/Model/GPUInfo.swift` prints 0. The figures do not exist yet, and Task 5's harness, which prints them, does not compile.
- [ ] Add the two readers:

`Sources/Reader/FrameMeter.swift` (new file, or replace the whole file):

```swift
// FrameMeter.swift — how many frames per second reach the displays, from the display controllers' own
// swap counters in the private IOReport framework. Fails soft like GPUPowerMeter: no library, symbol or
// channel means `isAvailable` stays false and the popover hides the row.
//
// Each controller is its own IOReport group, and which exist depends on the Mac: an M6 with one external
// display has DCP at 0, DCPEXT0 moving, and DCPEXT1 with nothing attached to it. Asking for a group the
// machine lacks yields no subscription, so all are tried and the ones that answer are kept.
// What the counters mean, and why the result is not the refresh rate, is in GPUActivity.

import Foundation

final class FrameMeter {
    private typealias SimpleGetIntegerValue = @convention(c) (CFDictionary, Int32) -> Int64

    private struct Source {
        let subscription: AnyObject
        let channels: CFMutableDictionary
        var previous: CFDictionary?
    }

    private static let groups = ["DCP", "DCP0", "DCPEXT0", "DCPEXT1", "DCPEXT2", "DCPEXT3"]

    private let io: IOReportLibrary?
    private let simpleValue: SimpleGetIntegerValue?
    private var sources: [Source] = []
    private var previousAt: DispatchTime?

    var isAvailable: Bool { !sources.isEmpty }

    init() {
        io = IOReportLibrary()
        simpleValue = io?.symbol("IOReportSimpleGetIntegerValue", as: SimpleGetIntegerValue.self)
        guard let io, simpleValue != nil else { return }
        for group in Self.groups {
            guard let found = io.copyChannels(group as CFString, "swap" as CFString, 0, 0, 0)?.takeRetainedValue()
            else { continue }
            var subscribed: Unmanaged<CFMutableDictionary>?
            guard let subscription = io.createSubscription(nil, found, &subscribed, 0, nil)?.takeRetainedValue()
            else { continue }
            sources.append(Source(subscription: subscription,
                                  channels: subscribed?.takeRetainedValue() ?? found))
        }
    }

    /// Frames per second since the previous call; nil on the first call after a reset.
    func sample() -> Double? {
        guard let io, let simpleValue, isAvailable else { return nil }
        let now = DispatchTime.now()
        var swaps: Int64 = 0
        var compared = false
        for i in sources.indices {
            guard let current = io.createSamples(sources[i].subscription, sources[i].channels, nil)?
                .takeRetainedValue() else { continue }
            if let previous = sources[i].previous,
               let delta = io.createDelta(previous, current, nil)?.takeRetainedValue() {
                io.iterate(delta) { channel in
                    swaps += simpleValue(channel, 0)
                    return 0
                }
                compared = true
            }
            sources[i].previous = current
        }
        defer { previousAt = now }
        guard compared, let previousAt, now.uptimeNanoseconds > previousAt.uptimeNanoseconds else { return nil }
        return GPUActivity.framesPerSecond(
            swaps: swaps, seconds: Double(now.uptimeNanoseconds - previousAt.uptimeNanoseconds) / 1e9)
    }

    /// Forget the last sample, so the first figure after the popover opens is not an average over the
    /// time it was closed.
    func resetBaseline() {
        for i in sources.indices { sources[i].previous = nil }
        previousAt = nil
    }
}
```

`Sources/Reader/GPUClients.swift` (new file, or replace the whole file):

```swift
// GPUClients.swift — the open GPU connections and the GPU time each has used, from the IORegistry. The
// arithmetic on them is ProcessGPUShares, in Sources/Core.
//
// Apple's driver hangs one user-client entry per connection under the accelerator, with the owner in
// "IOUserClientCreator" and the time of its command queues in "AppUsage". Neither key is documented.
// Other drivers publish no AppUsage, and then this returns nothing.

import Foundation
import IOKit

enum GPUClients {
    struct Reading: Sendable {
        var samples: [GPUClientSample]
        /// When the sweep was made, not when its result reaches the main thread.
        var atNanoseconds: UInt64
    }

    static func read() -> Reading {
        var samples: [GPUClientSample] = []
        let now = DispatchTime.now().uptimeNanoseconds
        forEach({ IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), $0) }) { gpu in
            forEach({ IORegistryEntryGetChildIterator(gpu, kIOServicePlane, $0) }) { client in
                if let sample = sample(client) { samples.append(sample) }
            }
        }
        return Reading(samples: samples, atNanoseconds: now)
    }

    private static func sample(_ entry: io_object_t) -> GPUClientSample? {
        // AppUsage first: an entry without it is not a connection, and most lookups end here.
        guard let usage = property(entry, "AppUsage") as? [[String: Any]],
              let creator = property(entry, "IOUserClientCreator") as? String,
              let owner = GPUClientSample.owner(from: creator) else { return nil }
        var id: UInt64 = 0
        guard IORegistryEntryGetRegistryEntryID(entry, &id) == KERN_SUCCESS else { return nil }
        let nanoseconds = usage.reduce(UInt64(0)) { sum, queue in
            // The driver's figures, added without trusting them: overflow would trap.
            sum.addingReportingOverflow((queue["accumulatedGPUTime"] as? NSNumber)?.uint64Value ?? 0).partialValue
        }
        return GPUClientSample(client: id, pid: owner.pid, command: owner.command, gpuNanoseconds: nanoseconds)
    }

    private static func property(_ entry: io_object_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    private static func forEach(_ open: (UnsafeMutablePointer<io_iterator_t>) -> kern_return_t,
                                _ body: (io_object_t) -> Void) {
        var iterator: io_iterator_t = 0
        guard open(&iterator) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(iterator) }
        while case let entry = IOIteratorNext(iterator), entry != IO_OBJECT_NULL {
            body(entry)
            IOObjectRelease(entry)
        }
    }
}
```

- [ ] Change the model, the energy meter and the reader:

`Sources/Model/GPUInfo.swift`, apply this diff:

```diff
@@ -3,6 +3,7 @@
 // registry entries and the IOReport "Energy Model" group.
 
 import Foundation
+import AppKit
 
 /// One accelerator, as the IOKit registry describes it.
 struct GPUDevice: Identifiable, Equatable {
@@ -20,6 +21,16 @@ struct GPUDevice: Identifiable, Equatable {
     var temperatureC: Double? = nil
 }
 
+/// One row of the GPU popover's TOP PROCESSES table.
+struct GPUProcess: Identifiable {
+    let pid: Int
+    let name: String
+    /// Share of the GPU over the last second or so, 0…100.
+    let percent: Double
+    let icon: NSImage?
+    var id: Int { pid }
+}
+
 struct GPUInfo {
     /// In registry-enumeration order. Empty when no accelerator could be read at all, which is the
     /// case the panel reports rather than papering over with zeroes.
@@ -32,9 +43,22 @@ struct GPUInfo {
 
     /// Recent `deviceUtilization` readings for the primary GPU, oldest first. See UsageHistory for
     /// why the window is counted in samples rather than seconds.
-    var history = UsageHistory(capacity: GPUInfo.historyCapacity)
+    var history = UsageHistory(capacity: UsageHistory.standardCapacity)
+
+    /// Recent `inUseMemory` readings for the same GPU, in bytes.
+    var memoryHistory = UsageHistory(capacity: UsageHistory.standardCapacity)
+
+    /// Frames all displays together took in over the last second. nil while the popover is closed and
+    /// for its first second; `hasFrameCounter` tells that apart from a Mac without the counter.
+    var framesPerSecond: Double? = nil
+    var hasFrameCounter = false
+
+    /// An estimate, see GPUActivity. nil on a chip that publishes no Neural Engine energy channel.
+    var neuralEnginePercent: Double? = nil
 
-    static let historyCapacity = 60
+    /// Popover-only. nil until two sweeps have been compared; empty on a driver that keeps no
+    /// per-process time (every non-Apple one).
+    var topProcesses: [GPUProcess]? = nil
 
     /// The GPU the rings, the history chart and the menu-bar glyph describe. Registry order rather
     /// than a "which one is active" judgement: on Apple Silicon there is exactly one accelerator, and
```

`Sources/Reader/GPUPowerMeter.swift`, apply this diff:

```diff
@@ -27,12 +27,21 @@ final class GPUPowerMeter {
 
     // The plain-counter call, which only this reader needs; the rest are IOReportLibrary's.
     private typealias SimpleGetIntegerValue = @convention(c) (CFDictionary, Int32) -> Int64
+    private typealias UnitLabel = @convention(c) (CFDictionary) -> Unmanaged<CFString>?
+
+    /// Average draw over the interval between two samples. Each half is nil when the chip publishes no
+    /// channel for it.
+    struct Reading {
+        var gpuWatts: Double?
+        var neuralEngineWatts: Double?
+    }
 
     private var createSamples: IOReportLibrary.CreateSamples?
     private var createDelta: IOReportLibrary.CreateSamplesDelta?
     private var getName: IOReportLibrary.GetChannelName?
     private var simpleValue: SimpleGetIntegerValue?
     private var iterate: IOReportLibrary.IterateFn?
+    private var unitLabel: UnitLabel?
 
     private var subscription: AnyObject?
     private var subbed: CFMutableDictionary?
@@ -58,14 +67,16 @@ final class GPUPowerMeter {
         self.getName = io.channelName
         self.simpleValue = simpleValue
         self.iterate = io.iterate
+        // Only the Neural Engine half needs it, so a macOS without it loses nothing else.
+        self.unitLabel = io.symbol("IOReportChannelGetUnitLabel", as: UnitLabel.self)
         self.subscription = sub
         self.subbed = subbedRaw?.takeRetainedValue() ?? ch
         isAvailable = true
     }
 
-    /// Average watts over the interval since the previous call, or nil while unavailable and on the
+    /// Average draw over the interval since the previous call, or nil while unavailable and on the
     /// first call after a reset (which only primes the baseline).
-    func sample() -> Double? {
+    func sample() -> Reading? {
         guard isAvailable, let createSamples, let createDelta, let subbed else { return nil }
         let now = DispatchTime.now()
         guard let current = createSamples(subscription, subbed, nil)?.takeRetainedValue() else { return nil }
@@ -78,8 +89,9 @@ final class GPUPowerMeter {
         // failure it prevents is a crash in a background tick.
         guard now.uptimeNanoseconds >= prevAt.uptimeNanoseconds else { return nil }
         let seconds = Double(now.uptimeNanoseconds - prevAt.uptimeNanoseconds) / 1e9
-        guard let nanojoules = energyDelta(delta) else { return nil }
-        return GPUEnergy.watts(nanojoules: nanojoules, seconds: seconds)
+        return Reading(
+            gpuWatts: energyDelta(delta).flatMap { GPUEnergy.watts(nanojoules: $0, seconds: seconds) },
+            neuralEngineWatts: seconds > 0 ? neuralEngineJoules(delta).map { $0 / seconds } : nil)
     }
 
     /// Drop the baseline so the next sample() re-primes instead of diffing against a stale snapshot.
@@ -103,4 +115,20 @@ final class GPUPowerMeter {
         })
         return Self.energyChannels.compactMap { found[$0] }.first
     }
+
+    /// The Neural Engine's channels ("ANE", "ANE0", one per die) added together. nil when there is none,
+    /// as on an M6, or when one of them carries a unit GPUActivity does not know.
+    private func neuralEngineJoules(_ delta: CFDictionary) -> Double? {
+        guard let iterate, let getName, let simpleValue else { return nil }
+        var parts: [Double?] = []
+        iterate(delta, { [unitLabel] channel in
+            guard let name = getName(channel)?.takeUnretainedValue() as String?, name.hasPrefix("ANE")
+            else { return 0 }
+            parts.append(GPUActivity.joules(simpleValue(channel, 0),
+                                            unit: unitLabel?(channel)?.takeUnretainedValue() as String?))
+            return 0
+        })
+        guard !parts.isEmpty, !parts.contains(where: { $0 == nil }) else { return nil }
+        return parts.compactMap { $0 }.reduce(0, +)
+    }
 }
```

`Sources/Reader/GPUReader.swift`, apply this diff:

```diff
@@ -1,9 +1,11 @@
-// GPUReader.swift — the ObservableObject behind the GPU menu-bar item. Two sources, both cheap:
+// GPUReader.swift — the ObservableObject behind the GPU menu-bar item. Its sources, all cheap:
 //   • The IOAccelerator registry entries — one IORegistryEntryCreateCFProperties per GPU, giving the
 //     driver's live "PerformanceStatistics" dictionary plus the fixed model name and core count.
 //     This is an instantaneous snapshot the driver maintains, NOT a delta the app has to compute, so
 //     unlike the CPU's tick counters there is no baseline to keep and no first-tick blind spot.
-//   • IOReport's cumulative GPU energy counter, for the watts row (see GPUPowerMeter).
+//   • IOReport's cumulative energy counters, for the watts row and the Neural Engine estimate (see
+//     GPUPowerMeter), and its frame counters, for FPS (see FrameMeter).
+//   • The accelerator's user clients, for the time each process has used (see GPUClients).
 //
 // Matching on "IOAccelerator" rather than on the concrete driver class is what makes this portable:
 // the entry on this machine is an AGXAcceleratorG13X and on the next Apple GPU it will be something
@@ -11,8 +13,9 @@
 // why `ioreg -rc IOAccelerator` finds the AGX node here.
 //
 // Like the other readers, the expensive half is gated on someone looking: the registry snapshot runs
-// whenever the menu-bar glyph is visible (it is the glyph's only input), while the IOReport
-// subscription is sampled only while the popover or the Control Center is open.
+// whenever the menu-bar glyph is visible (it is the glyph's only input), the energy counters are
+// sampled only while the popover or the Control Center is open, and the frame counters and processes
+// only while the popover is.
 
 import Foundation
 import Combine
@@ -33,7 +36,19 @@ final class GPUReader: ObservableObject {
 
     /// Held across ticks rather than rebuilt from `info`, so a tick that fails to read the registry
     /// leaves the chart showing what it had instead of dropping a notch to zero.
-    private var history = UsageHistory(capacity: GPUInfo.historyCapacity)
+    private var history = UsageHistory(capacity: UsageHistory.standardCapacity)
+    private var memoryHistory = UsageHistory(capacity: UsageHistory.standardCapacity)
+
+    private let frames = FrameMeter()
+    private var neuralEngine = NeuralEngineLoad()
+    private let chipName = Sysctl.string("machdep.cpu.brand_string")
+
+    private var processShares = ProcessGPUShares()
+    private var cachedTop: [GPUProcess]?
+    // Half the poll interval: the throttle counts from when the last sweep finished, so one of a full
+    // second would skip every other tick.
+    private lazy var clientRead = ThrottledBackgroundValue<GPUClients.Reading>(label: "GPUReader.clients", every: 0.5)
+    private static let topCount = 8
 
     private static let idleInterval: TimeInterval = 2    // menu-bar % only
     private static let activeInterval: TimeInterval = 1  // live readout while the popover or hub is open
@@ -55,6 +70,10 @@ final class GPUReader: ObservableObject {
 
     func setPanelOpen(_ open: Bool) {
         audience.popover = open
+        if open {
+            frames.resetBaseline()
+            info.framesPerSecond = nil   // the figure on screen is from the last time it was open
+        }
         audienceChanged(opened: open)
     }
 
@@ -101,8 +120,11 @@ final class GPUReader: ObservableObject {
         // Only a real reading advances the chart. A tick that found no accelerator appends nothing,
         // so an unreadable moment leaves a flat gap in the series rather than a dive to zero that
         // would read as an idle GPU.
-        if let util = out.devices.first?.stats.deviceUtilization { history.append(util) }
+        let now = DispatchTime.now().uptimeNanoseconds
+        if let util = out.devices.first?.stats.deviceUtilization { history.append(util, atNanoseconds: now) }
+        if let used = out.devices.first?.stats.inUseMemory { memoryHistory.append(Double(used), atNanoseconds: now) }
         out.history = history
+        out.memoryHistory = memoryHistory
 
         // Only while a panel is open, like the watts below: the glyph doesn't show it, so don't pay the
         // SMC reads.
@@ -114,11 +136,39 @@ final class GPUReader: ObservableObject {
 
         // Watts are for an open panel only: the glyph doesn't show them, and the subscription is the one
         // part of this reader that costs more than a single registry read.
-        if audience.isWatched, power.isAvailable { out.powerWatts = power.sample() ?? info.powerWatts }
+        if audience.isWatched, power.isAvailable {
+            let reading = power.sample()
+            out.powerWatts = reading?.gpuWatts ?? info.powerWatts
+            out.neuralEnginePercent = neuralEngine.percent(watts: reading?.neuralEngineWatts, chipName: chipName)
+                ?? info.neuralEnginePercent
+        }
+
+        out.hasFrameCounter = frames.isAvailable
+        if audience.wantsDetail {
+            out.framesPerSecond = frames.sample() ?? info.framesPerSecond
+            maybeReadProcesses()
+        }
+        out.topProcesses = cachedTop
 
         info = out
     }
 
+    /// Off the main thread: it walks every open GPU connection, a few dozen registry lookups. Names and
+    /// icons are resolved after ranking, for the rows that are shown, as in MemoryReader.
+    private func maybeReadProcesses() {
+        clientRead.request(produce: { GPUClients.read() }) { [weak self] reading in
+            guard let self else { return }
+            self.processShares.update(with: reading.samples, atNanoseconds: reading.atNanoseconds)
+            self.cachedTop = self.processShares.hasMeasured
+                ? self.processShares.shares.prefix(Self.topCount).map { share in
+                    let (name, icon) = ProcessList.identity(pid: share.pid, fallback: share.command)
+                    return GPUProcess(pid: share.pid, name: name, percent: share.percent, icon: icon)
+                }
+                : nil
+            self.info.topProcesses = self.cachedTop
+        }
+    }
+
     // MARK: - Registry
 
     /// Every accelerator the registry lists, in enumeration order.
```

- [ ] Run TYPECHECK. Expect no output.
- [ ] Ready to commit: the files above — "feat(gpu): read frame rate, per-process GPU time and Neural Engine energy"

### Task 4: CPU, memory and network readers

**Type:** feature · **Test level:** e2e (Task 5's harness; the test target does not compile readers)
**Files:** modify `Sources/Model/{CPUInfo,MemoryInfo,NetworkInfo}.swift`, `Sources/Reader/{CPUReader,MemoryReader,NetworkReader}.swift`; three call sites in `Sources/View/{CPUSection,NetworkSection}.swift`, which Task 5 replaces
**Interfaces:** Consumes Task 1. Produces `CPUInfo.history`, `CPUInfo.loadAverages`, `MemoryInfo.history`, `NetworkInfo.history`, `NetworkInfo.connectivity`, `NetworkProcess.downloadPerSec`/`uploadPerSec`, `NetworkReader.resetTotals()`; 8 rows in each process list.

- [ ] Confirm the starting point (RED): `grep -c 'history' Sources/Model/CPUInfo.swift Sources/Model/MemoryInfo.swift Sources/Model/NetworkInfo.swift` prints 0 for each.
- [ ] Apply:

`Sources/Model/CPUInfo.swift`, apply this diff:

```diff
@@ -53,11 +53,12 @@ struct CPUInfo {
     // Whether macOS Low Power Mode is on. Also drives CPUReader's idle poll cadence.
     var lowPowerMode = false
 
-    // 1-, 5- and 15-minute load averages, ALREADY divided by the logical core count. Normalised on
-    // purpose: a raw 8.0 is full utilisation on an 8-core and 2× oversubscription on a 4-core, so the
-    // unnormalised number reads like an alarm on one machine and a shrug on another. Empty when the
+    // 1-, 5- and 15-minute load averages, raw and per core (see LoadAverages for why both). nil when the
     // kernel doesn't answer.
-    var loadAverage: [Double] = []
+    var loadAverages: LoadAverages? = nil
+
+    // Recent usage readings, oldest first, for the chart. The reader keeps its own copy across ticks.
+    var history = UsageHistory(capacity: UsageHistory.standardCapacity)
 
     // The heaviest CPU consumers right now (from `ps`, refreshed a little slower than the load).
     var topProcesses: [ProcessSample] = []
```

`Sources/Model/MemoryInfo.swift`, apply this diff:

```diff
@@ -38,6 +38,9 @@ struct MemoryInfo {
     var buckets = MemoryBuckets()
     var pressure: MemoryPressure = .normal   // authoritative macOS pressure level (set by the reader)
 
+    // Recent usage readings, oldest first, for the chart. The reader keeps its own copy across ticks.
+    var history = UsageHistory(capacity: UsageHistory.standardCapacity)
+
     // The heaviest memory consumers right now (listed by `ps`, popover-only — see MemoryReader).
     var topProcesses: [MemoryProcess] = []
 
```

`Sources/Model/NetworkInfo.swift`, apply this diff:

```diff
@@ -9,12 +9,12 @@ import AppKit
 
 /// One row of the Network tab's TOP PROCESSES table: who is moving bytes, and how fast.
 ///
-/// `bytesPerSec` is download and upload combined, which is what the rows are ranked on — see
-/// ProcessNetworkRate. Shaped like MemoryProcess so both tables can use the same ProcessRow view.
+/// The rows are ranked on the two rates combined (see ProcessNetworkRate) and show them apart.
 struct NetworkProcess: Identifiable {
     let pid: Int
     let name: String
-    let bytesPerSec: Double
+    let downloadPerSec: Double
+    let uploadPerSec: Double
     let icon: NSImage?
     var id: Int { pid }
 }
@@ -43,6 +43,9 @@ struct NetworkInfo {
     var uploadRate: Double = 0     // bytes/sec
     var downloadRate: Double = 0   // bytes/sec
 
+    /// Recent rates, for the two-way chart.
+    var history = RateHistory()
+
     // MARK: Wi-Fi radio (nil on wired links)
     var isWiFi = false
     /// nil until Location Services is granted — CoreWLAN redacts the SSID otherwise (macOS 14+).
@@ -55,8 +58,8 @@ struct NetworkInfo {
     var txRate: Double?            // negotiated transmit rate, Mbps
 
     // MARK: Internet
-    /// A real reachability probe succeeded (the latency ping came back), not just a link-up flag.
-    var internetReachable = false
+    /// Whether each recent ping came back: a real reachability probe, not just a link-up flag.
+    var connectivity = ConnectivityHistory()
     var latencyMs: Double?         // mean RTT of the last ping burst
     var jitterMs: Double?          // stddev of the last ping burst
 
```

`Sources/Reader/CPUReader.swift`, apply this diff:

```diff
@@ -50,7 +50,11 @@ final class CPUReader: ObservableObject {
     // re-running ps. cachedTop is touched on the main thread only.
     private var cachedTop: [ProcessSample] = []
     private lazy var topRead = ThrottledBackgroundValue<[ProcessSample]>(label: "CPUReader.top", every: 1)
-    nonisolated private static let topCount = 6
+    nonisolated private static let topCount = 8
+
+    /// Held across ticks rather than rebuilt from `info`, so a tick with nothing to compare against
+    /// adds no point instead of a false zero.
+    private var history = UsageHistory(capacity: UsageHistory.standardCapacity)
 
     private static let idleInterval: TimeInterval = 2   // menu-bar % only
     private static let activeInterval: TimeInterval = 1 // live readout while the popover or hub is open
@@ -151,7 +155,7 @@ final class CPUReader: ObservableObject {
         out.uptimeSeconds = Sysctl.uptime()
         out.thermalState = ProcessInfo.processInfo.thermalState
         out.lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
-        out.loadAverage = Self.loadAverage(cores: cur.count)
+        out.loadAverages = Self.loadAverages(cores: cur.count)
 
         // The delta arithmetic lives in CPULoad (Sources/Core), where it is unit-tested. A nil result
         // means the two samples weren't comparable, and leaving `out.load` at its defaults is what the
@@ -162,7 +166,9 @@ final class CPUReader: ObservableObject {
                                       performanceCores: clusters.performance,
                                       superCores: clusters.superCores) {
             out.load = load
+            history.append(load.usagePercent, atNanoseconds: DispatchTime.now().uptimeNanoseconds)
         }
+        out.history = history
         prevTicks = cur
 
         // Temperature only matters inside the popover — skip the SMC reads while it's closed. One
@@ -228,15 +234,13 @@ final class CPUReader: ObservableObject {
         return result
     }
 
-    /// The 1/5/15-minute load averages, divided by the logical core count (see CPUInfo.loadAverage
-    /// for why normalising is not optional). Uses getloadavg(3) rather than sysctl "vm.loadavg" —
-    /// that name returns a `loadavg` struct, so reading it through Sysctl.int would silently decode
-    /// the wrong bytes.
-    nonisolated private static func loadAverage(cores: Int) -> [Double] {
-        guard cores > 0 else { return [] }
+    /// The 1/5/15-minute load averages. Uses getloadavg(3) rather than sysctl "vm.loadavg" — that name
+    /// returns a `loadavg` struct, so reading it through Sysctl.int would silently decode the wrong
+    /// bytes.
+    nonisolated private static func loadAverages(cores: Int) -> LoadAverages? {
         var raw = [Double](repeating: 0, count: 3)
-        guard getloadavg(&raw, 3) == 3 else { return [] }
-        return raw.map { $0 / Double(cores) }
+        guard getloadavg(&raw, 3) == 3 else { return nil }
+        return LoadAverages(raw: raw, cores: cores)
     }
 
     // MARK: - Sampling
```

`Sources/Reader/MemoryReader.swift`, apply this diff:

```diff
@@ -30,7 +30,9 @@ final class MemoryReader: ObservableObject {
     // re-running ps. cachedTop is touched on the main thread only. Mirrors CPUReader.
     private var cachedTop: [MemoryProcess] = []
     private lazy var topRead = ThrottledBackgroundValue<[MemoryProcess]>(label: "MemoryReader.top", every: 2)
-    nonisolated private static let topCount = 6
+    nonisolated private static let topCount = 8
+
+    private var history = UsageHistory(capacity: UsageHistory.standardCapacity)
 
     init() {
         refresh()
@@ -75,6 +77,8 @@ final class MemoryReader: ObservableObject {
         guard audience.isWatched || itemVisible else { return }
         guard var out = MemoryStats.read() else { return }
         out.pressure = Self.pressureLevel()
+        history.append(out.usagePercent, atNanoseconds: DispatchTime.now().uptimeNanoseconds)
+        out.history = history
 
         // Top memory consumers — popover-only (a ps spawn); publish the last list we have.
         if audience.wantsDetail { maybeReadTopProcesses() }
@@ -117,7 +121,7 @@ final class MemoryReader: ObservableObject {
         }
         // Identity is resolved only for the survivors, and that order is load-bearing:
         // NSRunningApplication(processIdentifier:) is a lookup per pid, so hoisting it above the rank
-        // would turn six of them into one for every process on the machine — about 840 here.
+        // would turn eight of them into one for every process on the machine — about 840 here.
         return ProcessMemoryRanking.top(count, from: samples).map { sample in
             let (name, icon) = ProcessList.identity(pid: sample.pid, fallback: sample.command)
             return MemoryProcess(pid: sample.pid, name: name, bytes: sample.effectiveBytes, icon: icon)
```

`Sources/Reader/NetworkReader.swift`, apply this diff:

```diff
@@ -45,6 +45,7 @@ final class NetworkReader: NSObject, ObservableObject {
     // Session totals and the live rate. All of the baseline / previous-sample bookkeeping lives in
     // ThroughputTracker (Sources/Core), where it is unit-tested; this reader only feeds it samples.
     private var throughput = ThroughputTracker()
+    private var history = RateHistory()
 
     // TOP PROCESSES. The nettop spawn happens on a background queue and hands back raw cumulative
     // counters; the delta arithmetic that turns those into rates lives in ProcessNetworkRates
@@ -56,7 +57,7 @@ final class NetworkReader: NSObject, ObservableObject {
     // window between samples would not save work so much as change what the number means.
     private lazy var processRead = ThrottledBackgroundValue<ProcessNetwork.Reading>(
         label: "NetworkReader.processes", every: 1)
-    nonisolated private static let processCount = 5
+    nonisolated private static let processCount = 8
     // Delay before the quick second sweep taken when the popover opens without a usable baseline. It
     // must clear ProcessNetworkRates.minimumInterval (0.2 s), below which update() declines to measure,
     // and a sweep itself takes up to ~90 ms, so 0.3 s keeps the window at or above ~0.3 s while the
@@ -150,6 +151,13 @@ final class NetworkReader: NSObject, ObservableObject {
         maybePing(force: true)
     }
 
+    /// The popover's button beside the totals: count them from here.
+    func resetTotals() {
+        throughput.resetTotals()
+        info.downloadTotal = 0
+        info.uploadTotal = 0
+    }
+
     /// Everything read on this machine that somebody can currently see.
     private func reread() {
         readEpoch += 1
@@ -271,11 +279,14 @@ final class NetworkReader: NSObject, ObservableObject {
         if let bsd = r.bsd, let c = r.counters {
             sample = .init(interface: bsd, rxBytes: c.rxBytes, txBytes: c.txBytes)
         }
-        let t = throughput.update(with: sample, atNanoseconds: DispatchTime.now().uptimeNanoseconds)
+        let now = DispatchTime.now().uptimeNanoseconds
+        let t = throughput.update(with: sample, atNanoseconds: now)
         info.downloadTotal = t.downloadTotal
         info.uploadTotal = t.uploadTotal
         info.downloadRate = t.downloadRate
         info.uploadRate = t.uploadRate
+        history.append(upload: t.uploadRate, download: t.downloadRate, atNanoseconds: now)
+        info.history = history
 
         // Interface / DNS / Wi-Fi detail only comes in on a full read; on the light (menu-bar-only)
         // path leave the previously-read values untouched rather than blanking them.
@@ -322,9 +333,9 @@ final class NetworkReader: NSObject, ObservableObject {
     ///
     /// Identity is resolved AFTER ranking and only for the survivors, the same ordering MemoryReader
     /// calls load-bearing there — NSRunningApplication(processIdentifier:) is a lookup per pid, so
-    /// hoisting it above the rank would turn five of them into one for every process with a socket.
+    /// hoisting it above the rank would turn eight of them into one for every process with a socket.
     /// It runs on the main thread here rather than in `produce`, because it is an AppKit call and
-    /// five of them a second is nothing.
+    /// eight of them a second is nothing.
     ///
     /// `force` bypasses the 1 s throttle for the quick follow-up sweep, which by design lands ~0.3 s
     /// after the priming one; the in-flight guard still applies.
@@ -335,22 +346,24 @@ final class NetworkReader: NSObject, ObservableObject {
             // Asked before update(), which re-primes: this sweep is a primer when there was no usable
             // baseline, and then the table is empty until a second sweep — scheduled below.
             let wasPriming = self.processRates.needsBaseline(atNanoseconds: now)
-            let ranked = self.processRates.update(with: reading.samples, atNanoseconds: now)
+            let ranked = self.processRates.update(with: reading.samples, atNanoseconds: now,
+                                                  includingIdle: true)
             if wasPriming && self.audience.wantsDetail { self.scheduleQuickSweep() }
-            // A read error wins; otherwise an empty table means "nothing is moving" once a measurement
+            // A read error wins; otherwise an empty table means "nobody is on the network" once a measurement
             // has actually completed, and "still measuring" before that. The first sweep only ever
             // primes the baseline, so that second state is real; on open it lasts ~0.4 s (the quick
             // follow-up sweep), otherwise until the next 1 Hz tick.
             if let status = reading.status {
                 self.cachedProcessStatus = status
             } else if ranked.isEmpty && self.processRates.hasMeasured {
-                self.cachedProcessStatus = "No process is moving data right now."
+                self.cachedProcessStatus = "No process is using the network."
             } else {
                 self.cachedProcessStatus = nil
             }
             self.cachedTopProcesses = ranked.prefix(Self.processCount).map { rate in
                 let (name, icon) = ProcessList.identity(pid: rate.pid, fallback: rate.command)
-                return NetworkProcess(pid: rate.pid, name: name, bytesPerSec: rate.totalPerSec, icon: icon)
+                return NetworkProcess(pid: rate.pid, name: name, downloadPerSec: rate.bytesInPerSec,
+                                      uploadPerSec: rate.bytesOutPerSec, icon: icon)
             }
             // Republish right away so the table appears on the tick that measured it, rather than one
             // tick later — the first sweep only primes, so the table is empty until the second, and
@@ -401,7 +414,7 @@ final class NetworkReader: NSObject, ObservableObject {
                 guard let self else { return }
                 self.info.latencyMs = result.latencyMs
                 self.info.jitterMs = result.jitterMs
-                self.info.internetReachable = result.reachable
+                self.info.connectivity.append(result.reachable)
                 self.isPinging = false
             }
         }
```

`Sources/View/CPUSection.swift`, apply this diff:

```diff
@@ -160,11 +160,11 @@ struct CPUDetailView: View {
             if info.lowPowerMode {
                 InfoRow(label: "Low Power Mode", value: "On")
             }
-            if info.loadAverage.count == 3 {
+            if let load = info.loadAverages {
                 // "/ core" is load-bearing, not decoration: `uptime`, Activity Monitor and every
                 // other tool print the RAW load average, so an unqualified "Load avg" here would
                 // disagree with all of them by a factor of coreCount and look like a bug.
-                InfoRow(label: "Load avg / core (1/5/15m)", value: loadText(info.loadAverage))
+                InfoRow(label: "Load avg / core (1/5/15m)", value: loadText(load.perCore))
             }
             InfoRow(label: "Uptime", value: fmtUptime(info.uptimeSeconds))
         }
```

`Sources/View/NetworkSection.swift`, apply this diff:

```diff
@@ -77,7 +77,7 @@ struct NetworkSection: View {
             NetTotalRow(color: .blue, label: "Total download", value: fmtBytes(info.downloadTotal))
 
             NetBadgeRow(label: "Status", up: info.isUp)
-            NetBadgeRow(label: "Internet connection", up: info.internetReachable)
+            NetBadgeRow(label: "Internet connection", up: info.connectivity.results.last == true)
 
             InfoRow(label: "Latency",
                     value: info.latencyMs.map { String(format: "%.2f ms", $0) } ?? "—")
@@ -216,7 +216,8 @@ struct NetworkSection: View {
             VStack(spacing: 6) {
                 ProcessTableHeader(valueLabel: "Network")
                 ForEach(info.topProcesses) { p in
-                    ProcessRow(pid: p.pid, icon: p.icon, name: p.name, value: fmtRate(p.bytesPerSec))
+                    ProcessRow(pid: p.pid, icon: p.icon, name: p.name,
+                               value: fmtRate(p.downloadPerSec + p.uploadPerSec))
                 }
             }
         }
```

- [ ] Run TYPECHECK. Expect no output.
- [ ] Ready to commit: the files above — "feat(readers): keep usage, rate and connectivity histories"

### Task 5: The four popovers

**Type:** feature · **Test level:** e2e (a harness that shows the real views with the real readers; SwiftUI views and the app shell cannot be compiled by the test target)
**Files:** create `Sources/View/MetricPopover.swift`; replace `Sources/View/{CPUSection,MemorySection,NetworkSection,GPUSection}.swift`; modify `Sources/View/Components.swift`, `Sources/App/StatsBarApp.swift`; no Disk file
**Interfaces:** Consumes Tasks 1 to 4. Produces `MetricPopover`, `PopoverCaption`, `CaptionButton`, `StatRow`, `StatProcessRow`, `StatProcessTableHeader`, `Dashboard`, `UsageRing`, `RateHistoryChart`, `ConnectivityGrid`, `ProcessTablePlaceholder`, `PopoverActions(openHub:close:)`; the four detail views take `actions: PopoverActions`.

- [ ] Write the harness outside the repo, in a scratch directory called `$H`, as `main.swift`:

```swift
import SwiftUI
import AppKit
@MainActor func run() {
  UserDefaults.standard.set(false, forKey: "showPublicIP")
  let cpu = CPUReader(), gpu = GPUReader(), mem = MemoryReader(), net = NetworkReader(), disk = DiskReader()
  let actions = PopoverActions(openHub: {}, close: {})
  var wins: [(String, NSWindow)] = []
  func show(_ n: String, _ v: some View) {
    let host = NSHostingController(rootView: AnyView(v.background(Color(nsColor: .windowBackgroundColor))))
    host.sizingOptions = [.preferredContentSize]
    let w = NSWindow(contentViewController: host); w.styleMask = [.borderless]
    w.appearance = NSAppearance(named: n.hasSuffix("light") ? .aqua : .darkAqua)
    w.setFrameOrigin(NSPoint(x: -3000, y: 0)); w.orderFrontRegardless(); wins.append((n, w))
  }
  show("cpu", CPUDetailView(reader: cpu, actions: actions))
  show("gpu", GPUDetailView(reader: gpu, actions: actions))
  show("ram", MemoryDetailView(reader: mem, actions: actions))
  show("net", NetworkDetailView(reader: net, actions: actions))
  show("ram-light", MemoryDetailView(reader: mem, actions: actions))
  show("disk", DiskDetailView(reader: disk))
  for r in [cpu, gpu, mem, net, disk] as [any MetricReader] { r.setPanelOpen(true) }
  DispatchQueue.main.asyncAfter(deadline: .now() + 12) {
    for (n, w) in wins {
      let v = w.contentView!; v.layoutSubtreeIfNeeded()
      let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!; v.cacheDisplay(in: v.bounds, to: rep)
      try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1] + "/\(n).png"))
      print(n, v.bounds.size)
    }
    print("fps", gpu.info.framesPerSecond as Any, "frameCounter", gpu.info.hasFrameCounter, "ane", gpu.info.neuralEnginePercent as Any, "watts", gpu.info.powerWatts as Any)
    print("gpu top", gpu.info.topProcesses?.map { "\($0.name) \($0.percent)" } as Any)
    print("hist", cpu.info.history.samples.count, mem.info.history.samples.count, net.info.history.upload.samples.count, gpu.info.memoryHistory.samples.count, "conn", net.info.connectivity.results)
    print("net top", net.info.topProcesses.map { "\($0.name) \($0.downloadPerSec) \($0.uploadPerSec)" })
    print("disk top", disk.info.processesMeasured, disk.info.topProcesses.map { "\($0.name) \($0.readRate) \($0.writeRate)" })
    print("load", cpu.info.loadAverages as Any)
    exit(0)
  }
}
let app = NSApplication.shared; app.setActivationPolicy(.accessory)
MainActor.assumeIsolated { run() }
app.run()
```

- [ ] Build it from the repo root, with this command, called HARNESS below. Expect it to fail with `cannot find 'PopoverActions' in scope` (RED).

```bash
swiftc -O -target "$(uname -m)-apple-macos13" -sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk $(find Sources -name '*.swift' ! -name StatsBarApp.swift ! -path '*Updater*' ! -name UpdateUserDriver.swift ! -name ControlCenterView.swift) "$H/main.swift" -F Frameworks -framework Sparkle -Xlinker -rpath -Xlinker "$PWD/Frameworks" -o "$H/h"
```

- [ ] Add the shared frame and parts:

`Sources/View/MetricPopover.swift` (new file, or replace the whole file):

```swift
// MetricPopover.swift — the frame and the parts shared by the CPU, RAM, Network and GPU popovers. Their
// layout follows Stats (github.com/exelban/stats), at the user's request: its sizes, order and default
// colours, written from scratch here. None of its code is used.
//
// Battery, Bluetooth and Disk keep their own look and the older parts in Components.swift.

import SwiftUI
import AppKit

enum PopoverMetrics {
    static let contentWidth: CGFloat = 280
    static let margin: CGFloat = 8
    static let headerHeight: CGFloat = 42
    static let dashboardHeight: CGFloat = 120
    static let rowHeight: CGFloat = 22
    static let screenShare: CGFloat = 0.92
}

/// The colour of a series that stands for no category, as in Stats: the system accent.
let popoverChartColor = Color.accentColor

// MARK: - Frame

private struct PopoverContentHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// What a popover's header can ask of the app shell.
struct PopoverActions {
    let openHub: () -> Void
    let close: () -> Void
}

/// Header, then the sections, scrolling only when they are taller than the screen allows: the CPU
/// popover is some 1000 pt high on a chip with many cores.
///
/// The un-scrolled layout comes first and the ScrollView, with a fixed height, only once the content has
/// been measured as too tall. BatteryDetailView does the same and says what went wrong otherwise: a
/// ScrollView's own ideal height made the popover vanish.
struct MetricPopover<Content: View>: View {
    let title: String
    /// Activity Monitor's tab for this metric, or nil when it has none.
    let activityMonitorTab: Int?
    let actions: PopoverActions
    let onVisibilityChange: (Bool) -> Void
    @ViewBuilder let content: Content

    @State private var contentHeight: CGFloat = 0
    @State private var screenHeight: CGFloat = NSScreen.main?.visibleFrame.height ?? 800

    private var maxContentHeight: CGFloat {
        max(200, screenHeight * PopoverMetrics.screenShare - PopoverMetrics.headerHeight)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if contentHeight > maxContentHeight {
                // No indicator: with "always show scroll bars" on, one takes its width out of the content,
                // which is laid out for exactly this width and would be cut off at the side.
                ScrollView { sections }
                    .scrollIndicators(.never)
                    .frame(height: maxContentHeight)
            } else {
                sections
            }
        }
        .frame(width: PopoverMetrics.contentWidth + 2 * PopoverMetrics.margin)
        .onPreferenceChange(PopoverContentHeight.self) { contentHeight = $0 }
        .background(WindowVisibilityReporter(onChange: onVisibilityChange,
                                             onScreenHeight: { if $0 > 0 { screenHeight = $0 } }))
    }

    private var sections: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(width: PopoverMetrics.contentWidth)
            .padding(.horizontal, PopoverMetrics.margin)
            .padding(.bottom, PopoverMetrics.margin)
            .fixedSize(horizontal: false, vertical: true)
            .background(GeometryReader {
                Color.clear.preference(key: PopoverContentHeight.self, value: $0.size.height)
            })
    }

    private var header: some View {
        HStack {
            iconButton("chart.bar.fill", "Open Activity Monitor") {
                // Nothing else would: the popovers close on a click elsewhere, not when another app comes
                // forward, and an open one keeps reading every second.
                actions.close()
                openActivityMonitor(tab: activityMonitorTab)
            }
            Spacer()
            Text(title).font(.system(size: 16, weight: .medium))
                .accessibilityAddTraits(.isHeader)
            Spacer()
            // Stats opens this module's settings here. StatsBar's are in the Control Center, as is Quit.
            iconButton("command", "Open Control Center", action: actions.openHub)
        }
        .padding(.horizontal, PopoverMetrics.margin + 2)
        .frame(height: PopoverMetrics.headerHeight)
    }

    private func iconButton(_ symbol: String, _ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14)).foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
    }
}

/// Opens Activity Monitor on a tab. The tab is Activity Monitor's own remembered selection, written the
/// way Stats does it; an Activity Monitor that is already running does not re-read it and just comes
/// forward.
@MainActor
private func openActivityMonitor(tab: Int?) {
    guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor")
    else { return }
    if let tab { UserDefaults(suiteName: "com.apple.ActivityMonitor")?.set(tab, forKey: "SelectedTab") }
    NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
}

// MARK: - Sections and rows

/// A section title between two hairlines, with an optional button at the right end.
struct PopoverCaption<Trailing: View>: View {
    private let text: String
    private let trailing: Trailing

    init(_ text: String, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.text = text
        self.trailing = trailing()
    }

    var body: some View {
        ZStack {
            HStack(spacing: 10) {
                hairline
                Text(text).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).fixedSize()
                    .accessibilityAddTraits(.isHeader)
                hairline
            }
            HStack { Spacer(); trailing }
        }
        .frame(height: 30)
    }

    private var hairline: some View {
        Rectangle().fill(Color.secondary.opacity(0.3)).frame(height: 1)
    }
}

/// The small button a PopoverCaption can carry.
struct CaptionButton: View {
    let symbol: String
    let name: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                // Covers the hairline behind it, which would otherwise run through the symbol.
                .background(.regularMaterial, in: Rectangle())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
    }
}

/// One "Label:   value" row, with a colour key when the row belongs to a chart.
struct StatRow: View {
    var color: Color? = nil
    let label: String
    let value: String

    var body: some View {
        HStack(spacing: 7) {
            if let color { RoundedRectangle(cornerRadius: 2.5).fill(color).frame(width: 10, height: 10) }
            Text(label + ":").lineLimit(1)
            Spacer(minLength: 8)
            ValueText(value: value).help(value)   // an IPv6 address does not always fit
        }
        .font(.system(size: 13))
        .padding(.horizontal, 3)
        .frame(height: PopoverMetrics.rowHeight)
    }
}

// MARK: - Dashboard

/// The top of a popover: something large on the left, up to three figures on the right.
struct Dashboard<Leading: View>: View {
    struct Figure: Identifiable {
        let symbol: String
        let value: String
        let caption: String
        var help: String? = nil
        var id: String { caption }
    }

    let figures: [Figure]
    @ViewBuilder let leading: Leading

    var body: some View {
        HStack(spacing: 0) {
            leading.frame(width: PopoverMetrics.contentWidth / 2)
            VStack(alignment: .leading, spacing: 3) {
                ForEach(figures) { figure in
                    HStack(spacing: 9) {
                        Image(systemName: figure.symbol).font(.system(size: 13)).foregroundStyle(.secondary)
                            .frame(width: 16)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(figure.value).font(.system(size: 12, weight: .semibold)).monospacedDigit()
                                .lineLimit(1).minimumScaleFactor(0.8)
                            Text(figure.caption).font(.system(size: 9)).foregroundStyle(.secondary)
                        }
                    }
                    .help(figure.help ?? "")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(figure.caption)
                    .accessibilityValue(figure.value)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: PopoverMetrics.dashboardHeight)
    }
}

/// The dashboard ring of the CPU, RAM and GPU popovers: a percentage inside its breakdown.
struct UsageRing: View {
    let label: String
    let percent: Double
    let segments: [(value: Double, color: Color)]

    var body: some View {
        RingGauge(label: label, value: "\(roundedInt(percent))%",
                  segments: segments.map { .init(value: $0.value, color: $0.color) }, lineWidth: 10) {
            Text("\(roundedInt(percent))%").font(.system(size: 18, weight: .medium)).monospacedDigit()
        }
        .frame(width: 94, height: 94)
    }
}

// MARK: - Top processes

/// One row of a process table: the icon, the (truncating) name, and one or two right-aligned figures: a
/// share, a size, or a download and an upload rate. The Disk popover has its own, ProcessRow.
struct StatProcessRow: View {
    struct Figure {
        let text: String
        /// Spoken before the figure. Needed with two of them: the header tells them apart by colour only.
        var name: String? = nil
    }

    let pid: Int
    let icon: NSImage?
    let name: String
    let figures: [Figure]

    static let iconSize: CGFloat = 13
    /// Wide enough for "999.9 MB/s". Used only with two figures, which must line up under their heads.
    static let columnWidth: CGFloat = 66

    var body: some View {
        HStack(spacing: 8) {
            ProcessIcon(icon: icon).frame(width: Self.iconSize, height: Self.iconSize)
            Text(name).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 4)
            ForEach(Array(figures.enumerated()), id: \.offset) { _, figure in
                if let name = figure.name {
                    cell(figure.text).accessibilityLabel(name).accessibilityValue(figure.text)
                } else {
                    cell(figure.text)
                }
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 3)
        .frame(height: PopoverMetrics.rowHeight)
        .contextMenu {
            // ProcessRow's offer, on the same terms: only for a running app, and never a force quit.
            if let app = NSRunningApplication(processIdentifier: pid_t(pid)) {
                Button("Quit \(name)") { app.terminate() }
            }
        }
    }

    private func cell(_ text: String) -> some View {
        Text(text).font(.system(size: figures.count > 1 ? 11 : 13, weight: .semibold)).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.8)
            .frame(width: figures.count > 1 ? Self.columnWidth : nil, alignment: .trailing)
    }
}

/// What a process table says while it has no rows.
struct ProcessTablePlaceholder: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11)).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 3)
    }
}

/// The head of a process table, indented so "Process" lines up with the names, past the icons.
/// The columns are named, or keyed by colour when they are the two directions of the network chart.
struct StatProcessTableHeader: View {
    enum Column {
        case text(String)
        case color(Color, name: String)
    }

    let columns: [Column]

    var body: some View {
        HStack(spacing: 8) {
            Text("Process")
            Spacer()
            ForEach(Array(columns.enumerated()), id: \.offset) { _, column in
                Group {
                    switch column {
                    case .text(let text):
                        Text(text)
                    case .color(let color, let name):
                        RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 12, height: 12)
                            .help(name)
                            .accessibilityLabel(name)
                    }
                }
                .frame(width: columns.count > 1 ? StatProcessRow.columnWidth : nil, alignment: .trailing)
            }
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.secondary)
        .padding(.leading, StatProcessRow.iconSize + 11)
        .padding(.trailing, 3)
        .frame(height: PopoverMetrics.rowHeight)
    }
}

// MARK: - Charts

/// Upload above the centre line, download below it, each against its own peak (see RateHistory).
struct RateHistoryChart: View {
    let history: RateHistory
    let uploadColor: Color
    let downloadColor: Color

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                half(history.uploadPoints(width: size.width, height: size.height), uploadColor, size)
                half(history.downloadPoints(width: size.width, height: size.height), downloadColor, size)
                Rectangle().fill(downloadColor).frame(height: 1)
                VStack {
                    peakLabel(history.upload.peak)
                    Spacer()
                    peakLabel(history.download.peak)
                }
            }
        }
        .frame(height: 90)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Network usage history")
        .accessibilityValue(history.spokenSummary)
    }

    private func peakLabel(_ rate: Double) -> some View {
        Text(fmtRate(rate)).font(.system(size: 9)).frame(maxWidth: .infinity, alignment: .leading).padding(2)
    }

    @ViewBuilder
    private func half(_ points: [CGPoint], _ color: Color, _ size: CGSize) -> some View {
        if points.count > 1 {
            chartArea(points, baseline: size.height / 2).fill(color.opacity(0.6))
            chartLine(points).stroke(color, style: StrokeStyle(lineWidth: 1, lineJoin: .round))
        }
    }
}

/// The last pings, one square each: answered, unanswered, or not sent yet.
struct ConnectivityGrid: View {
    let history: ConnectivityHistory

    var body: some View {
        let cells = history.cells
        VStack(spacing: 2) {
            ForEach(0..<ConnectivityHistory.rows, id: \.self) { row in
                HStack(spacing: 2) {
                    ForEach(0..<ConnectivityHistory.columns, id: \.self) { column in
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(color(cells[row * ConnectivityHistory.columns + column]))
                    }
                }
            }
        }
        .frame(height: 30)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Connectivity history")
        .accessibilityValue(history.spokenSummary)
    }

    private func color(_ answered: Bool?) -> Color {
        switch answered {
        case true?:  return .green
        case false?: return .red
        case nil:    return .primary.opacity(0.1)
        }
    }
}
```

`Sources/View/Components.swift`, apply this diff:

```diff
@@ -27,8 +27,8 @@ struct BarView: View {
 
 /// A centred small-caps caption sitting *on* a hairline separator (the "INTERFACE" / "ADDRESS"
 /// look), used to title a section. An optional trailing control (e.g. a show-more toggle) is
-/// overlaid at the right end of the same line. Shared by the Battery and Network popovers so their
-/// section headers match.
+/// overlaid at the right end of the same line. The Battery and Disk popovers' and the
+/// hub's; the four popovers laid out like Stats use PopoverCaption.
 struct SectionCaption<Trailing: View>: View {
     private let text: String
     private let trailing: Trailing
@@ -148,27 +148,8 @@ struct InfoRow: View {
     }
 }
 
-/// A colour-keyed legend row: a small rounded square tying the row to its chart segment, the label in
-/// white, and a right-aligned value. Shared by the CPU DETAIL rows and the Memory legend so the two
-/// popovers read identically — it was copy-pasted as CPUStatRow / MemoryLegendRow before.
-struct LegendRow: View {
-    let color: Color
-    let label: String
-    let value: String
-
-    var body: some View {
-        HStack {
-            RoundedRectangle(cornerRadius: 2).fill(color)
-                .frame(width: 9, height: 9)
-            Text(label).foregroundStyle(.primary)
-            Spacer()
-            ValueText(value: value)
-        }
-        .font(.system(size: 12))
-    }
-}
-
-// MARK: - TOP PROCESSES table (shared by the CPU and RAM popovers)
+// MARK: - TOP PROCESSES table (the Disk popover's; ProcessIcon is shared with StatProcessRow, which the
+// four popovers laid out like Stats use)
 
 /// A process's app icon, or a generic placeholder glyph for the daemons/helpers that own none.
 struct ProcessIcon: View {
@@ -192,9 +173,9 @@ struct ProcessIcon: View {
 }
 
 /// One row of a TOP PROCESSES table: the app icon, the (truncating) process name, and a
-/// right-aligned value — a CPU % on the CPU tab, a memory size on the RAM tab. The Disk tab has two,
-/// read and write, in columns of a fixed width so they line up. Right-clicking a row
-/// that belongs to a GUI app offers to quit it, which is usually what you came to the list to do.
+/// right-aligned value. The Disk tab has two, read and write, in columns of a fixed width so they line
+/// up. Right-clicking a row that belongs to a GUI app offers to quit it, which is usually what you came
+/// to the list to do.
 struct ProcessRow: View {
     let pid: Int
     let icon: NSImage?
@@ -239,77 +220,54 @@ struct ProcessRow: View {
     }
 }
 
-/// The "Process / Usage" header above a TOP PROCESSES table, indented so the labels line up past
-/// the icon column.
-struct ProcessTableHeader: View {
-    var valueLabel: String = "Usage"
-
-    var body: some View {
-        HStack {
-            Text("Process")
-            Spacer()
-            Text(valueLabel)
-        }
-        .font(.system(size: 10, weight: .semibold))
-        .tracking(0.5)
-        .foregroundStyle(.secondary)
-        .padding(.leading, ProcessRow.iconSize + 8)   // align the header with the names, past the icons
-    }
-}
-
-/// The USAGE HISTORY panel: a filled area chart of recent readings on a faint rounded plate, newest
-/// at the right edge. The geometry is not computed here — UsageHistory.plotPoints owns it, and the
-/// header of that file argues why (a chart drawn wrong looks like a design choice, so its arithmetic
-/// has to be somewhere a test can reach it).
+/// A filled area chart of recent readings, newest at the right edge. The geometry is not computed here —
+/// UsageHistory.plotPoints owns it, and the header of that file argues why (a chart drawn wrong looks
+/// like a design choice, so its arithmetic has to be somewhere a test can reach it).
 ///
-/// A series shorter than two points draws the plate alone. That is not an edge case to tolerate but
-/// the normal first second after launch, and a single point has no line to stroke and no area to
-/// close; drawing the empty plate says "collecting" without the chart lurching as the second sample
-/// lands.
+/// A series shorter than two points draws nothing, which is the normal first second after launch: a
+/// single point has no line to stroke and no area to close.
 struct HistoryChart: View {
     /// The chart's name, spoken only. VoiceOver hears one summary, not the individual samples.
     let label: String
     let history: UsageHistory
     let color: Color
-    /// Top of the y axis, in the samples' own units. Percentages are the only current caller, hence
-    /// the default, but the axis is a parameter so a future byte-rate series doesn't have to
-    /// pre-scale itself into one.
+    /// Top of the y axis, in the samples' own units.
     var maximum: Double = 100
-    var height: CGFloat = 52
+    var height: CGFloat = 90
+    /// How VoiceOver reads a sample.
+    var format: (Double) -> String = { "\(roundedInt($0))%" }
 
     var body: some View {
         GeometryReader { geo in
             let points = history.plotPoints(width: geo.size.width, height: geo.size.height,
                                             maximum: maximum)
-            ZStack {
-                RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.07))
-                if points.count > 1 {
-                    area(points, in: geo.size).fill(color.opacity(0.35))
-                    line(points).stroke(color, style: StrokeStyle(lineWidth: 1.4, lineJoin: .round))
-                }
+            if points.count > 1 {
+                chartArea(points, baseline: geo.size.height)
+                    .fill(LinearGradient(colors: [color, color.opacity(0.5)], startPoint: .top, endPoint: .bottom))
+                chartLine(points).stroke(color, style: StrokeStyle(lineWidth: 1, lineJoin: .round))
             }
         }
         .frame(height: height)
         .accessibilityElement(children: .ignore)
         .accessibilityLabel(label)
-        .accessibilityValue(history.spokenSummary)
+        .accessibilityValue(history.spokenSummary(format: format))
     }
+}
 
-    private func line(_ points: [CGPoint]) -> Path {
-        var path = Path()
-        path.move(to: points[0])
-        for p in points.dropFirst() { path.addLine(to: p) }
-        return path
-    }
+func chartLine(_ points: [CGPoint]) -> Path {
+    var path = Path()
+    path.addLines(points)
+    return path
+}
 
-    /// The same polyline closed down to the baseline, so the fill sits under the curve. Closing via
-    /// the two bottom corners of the *plotted span* rather than of the whole plate is what keeps a
-    /// half-full window from painting a block across the empty left half.
-    private func area(_ points: [CGPoint], in size: CGSize) -> Path {
-        var path = line(points)
-        path.addLine(to: CGPoint(x: points[points.count - 1].x, y: size.height))
-        path.addLine(to: CGPoint(x: points[0].x, y: size.height))
-        path.closeSubpath()
-        return path
-    }
+/// The same polyline closed to `baseline`, so the fill sits between the two. Closing at the ends of the
+/// *plotted span* rather than of the whole chart is what keeps a half-full window from painting a block
+/// across the empty left half.
+func chartArea(_ points: [CGPoint], baseline: CGFloat) -> Path {
+    guard let first = points.first, let last = points.last else { return Path() }
+    var path = chartLine(points)
+    path.addLine(to: CGPoint(x: last.x, y: baseline))
+    path.addLine(to: CGPoint(x: first.x, y: baseline))
+    path.closeSubpath()
+    return path
 }
```

- [ ] Replace the four popovers:

`Sources/View/CPUSection.swift` (new file, or replace the whole file):

```swift
// CPUSection.swift — the CPU menu-bar item's popover, laid out like Stats' CPU popup: the usage ring with
// temperature, frequency and uptime beside it, the usage history over one column per core, then Details,
// Frequency, Average load and Top processes. What only StatsBar reads sits in the section it belongs to:
// each core's die temperature above its column, the chip and thermal pressure in Details, the load per
// core under the raw figure.
//
// Its own menu-bar item and popover (like Network), so it never shares space with the battery
// panel. The window-visibility reporter tells CPUReader when to switch to its 1 Hz "live" cadence
// and read temperature; the lighter load sample keeps running while closed so the menu-bar
// percentage stays current.

import SwiftUI
import AppKit

/// Colour key shared by the ring, the core columns and the detail rows. Stats' defaults.
enum CPUPalette {
    static let system = Color.red
    static let user = Color.blue
    static let idle = Color.gray.opacity(0.5)
    static let efficiency = Color.teal
    static let performance = Color.indigo
    static let superCore = Color.orange
}

struct CPUDetailView: View {
    @ObservedObject var reader: CPUReader
    let actions: PopoverActions

    private var info: CPUInfo { reader.info }

    var body: some View {
        MetricPopover(title: "CPU", activityMonitorTab: 0, actions: actions,
                      onVisibilityChange: { reader.setPanelOpen($0) }) {
            dashboard
            PopoverCaption("Usage history")
            HistoryChart(label: "CPU usage history", history: info.history, color: popoverChartColor, height: 70)
            cores
            details
            frequency
            averageLoad
            topProcesses
        }
    }

    // MARK: Dashboard

    private var dashboard: some View {
        Dashboard(figures: [
            .init(symbol: "thermometer.medium", value: info.temperatureC.map { "\(roundedInt($0))°C" } ?? "—",
                  caption: "Temperature"),
            .init(symbol: "waveform.path.ecg", value: info.allFrequencyMHz.map(fmtGHz) ?? "—", caption: "Frequency"),
            .init(symbol: "clock", value: fmtUptime(info.uptimeSeconds), caption: "Uptime"),
        ]) {
            UsageRing(label: "CPU usage", percent: info.usagePercent, segments: [
                (info.systemPercent / 100, CPUPalette.system),
                (info.userPercent / 100, CPUPalette.user),
            ])
        }
    }

    private func tempColor(_ c: Double?) -> Color {
        guard let c else { return CPUPalette.idle }
        // Apple-Silicon performance-core die runs hot: idle ~45–55 °C, sustained load ~85–95 °C.
        return c < 75 ? .green : (c < 90 ? .orange : .red)
    }

    // MARK: Cores

    /// One column per logical core: two cluster averages can't tell a single pegged core apart from every
    /// core at a third. Colour carries the cluster (matching the detail rows). At most sixteen to a line,
    /// below which a temperature no longer fits over its column; an Ultra gets a second line.
    ///
    /// The die temperature sits above each bar, pairing zone i with core i. That pairing is a
    /// CONVENTION, not something the SMC states, and on this chip it is provably imperfect: the die
    /// has ten thermal zones and eight live cores (max_cpus=10 with cpu-ids 5 and 9 absent from the
    /// device tree — two fused-off sites), and loading the six performance cores heated zones 0, 1, 3,
    /// 5, 6 and 8, which is neither the contiguous run that core order predicts nor the one that
    /// physical cpu-id order predicts. So a given cell may be showing a sibling core's zone. What
    /// bounds the damage is that the whole signal is small: the six live performance zones sat within
    /// 2.6 °C of each other at idle and 3.1 °C under load, so a mis-paired cell is off by about as
    /// much as the feature's entire range. Displaying nothing would cost more than that.
    @ViewBuilder
    private var cores: some View {
        if !info.perCoreBusy.isEmpty {
            let temps = info.coreTemperaturesC
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2),
                                     count: min(info.perCoreBusy.count, 16)), spacing: 4) {
                ForEach(Array(info.perCoreBusy.enumerated()), id: \.offset) { idx, busy in
                    VStack(spacing: 1) {
                        if idx < temps.count {
                            Text("\(roundedInt(temps[idx]))°")
                                .font(.system(size: 8))
                                .monospacedDigit()
                                .foregroundStyle(coreTempColor(temps[idx]))
                                .fixedSize()
                        }
                        CoreColumn(percent: busy, color: coreColor(idx))
                        Text("\(roundedInt(busy))%")
                            .font(.system(size: 8))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .help(coreName(idx))
                    // One element per core, or VoiceOver reads a grid of unnamed figures.
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(coreName(idx))
                    .accessibilityValue("\(roundedInt(busy))%"
                        + (idx < temps.count ? ", \(roundedInt(temps[idx])) degrees" : ""))
                }
            }
            .padding(.top, 4)
            if temps.count > info.perCoreBusy.count {
                // Say so rather than quietly dropping them: the hottest zone on the die may be one
                // of the ones with no column, and that is the number a throttling machine is
                // throttling on.
                Text("\(temps.count) die zones · hottest \(roundedInt(temps.max() ?? 0))°")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .padding(.top, 3)
            }
        }
    }

    /// Quiet until it matters. A die at 57 °C is not news, so the per-core figure reads as secondary
    /// text and only takes on the temperature ring's warning colours once the core is genuinely warm.
    private func coreTempColor(_ c: Double) -> Color { c < 75 ? .secondary : tempColor(c) }

    /// The core's number and cluster: the grid shows the cluster by colour alone.
    private func coreName(_ idx: Int) -> String {
        let name = "Core \(idx + 1)"
        switch info.clusters.tier(ofCore: idx) {
        case .efficiency:  return "\(name), efficiency"
        case .performance: return "\(name), performance"
        case .superCore:   return "\(name), super"
        case nil:          return name
        }
    }

    /// Which indices belong to which cluster is CPUClusters' to say, since that order is not the
    /// speed order. A chip that reports no cluster split (Intel) gets one flat colour
    /// rather than a misleading teal/purple division.
    private func coreColor(_ idx: Int) -> Color {
        switch info.clusters.tier(ofCore: idx) {
        case .efficiency:  return CPUPalette.efficiency
        case .performance: return CPUPalette.performance
        case .superCore:   return CPUPalette.superCore
        case nil:          return CPUPalette.user
        }
    }

    // MARK: Details

    @ViewBuilder
    private var details: some View {
        PopoverCaption("Details")
        StatRow(color: CPUPalette.system, label: "System", value: pct(info.systemPercent))
        StatRow(color: CPUPalette.user, label: "User", value: pct(info.userPercent))
        StatRow(color: CPUPalette.idle, label: "Idle", value: pct(info.idlePercent))
        if let eff = info.efficiencyPercent {
            StatRow(color: CPUPalette.efficiency, label: "Efficiency cores", value: pct(eff))
        }
        if let perf = info.performancePercent {
            StatRow(color: CPUPalette.performance, label: "Performance cores", value: pct(perf))
        }
        if let sup = info.superPercent {
            StatRow(color: CPUPalette.superCore, label: "Super cores", value: pct(sup))
        }
        StatRow(color: thermalColor(info.thermalState), label: "Thermal", value: thermalText(info.thermalState))
        if info.lowPowerMode {
            StatRow(label: "Low Power Mode", value: "On")
        }
        if let chip = chipText {
            StatRow(label: "Chip", value: chip)
        }
    }

    /// The marketing name plus the core split, e.g. "Apple M1 Pro (2E/6P)". The split only appears on
    /// chips that report more than one cluster (Apple Silicon).
    private var chipText: String? {
        guard let name = info.chipName, !name.isEmpty else { return nil }
        return info.clusters.splitLabel.map { "\(name) (\($0))" } ?? name
    }

    private func pct(_ v: Double) -> String { "\(roundedInt(v))%" }

    private func thermalText(_ s: ProcessInfo.ThermalState) -> String {
        switch s {
        case .nominal:    return "Nominal"
        case .fair:       return "Fair"
        case .serious:    return "Serious"
        case .critical:   return "Critical"
        @unknown default: return "Unknown"
        }
    }

    /// Deliberately a popover row rather than a menu-bar tint: the CPU glyph is rendered as a
    /// template image (see MenuBar.symbolPercentMenuBarImage), which macOS recolours monochrome, so
    /// "turn the glyph orange" would mean abandoning template rendering and folding appearance into
    /// the glyph cache key — a rewrite far out of proportion to the signal.
    private func thermalColor(_ s: ProcessInfo.ThermalState) -> Color {
        switch s {
        case .nominal:    return .green
        case .fair:       return .yellow
        case .serious:    return .orange
        case .critical:   return .red
        @unknown default: return CPUPalette.idle
        }
    }

    // MARK: Frequency

    @ViewBuilder
    private var frequency: some View {
        // Only render when IOReport gave us a reading (nil on Intel / unsupported macOS).
        if let all = info.allFrequencyMHz {
            PopoverCaption("Frequency")
            StatRow(label: "All cores", value: mhz(all))
            if let eff = info.efficiencyFrequencyMHz {
                StatRow(color: CPUPalette.efficiency, label: "Efficiency cores", value: mhz(eff))
            }
            if let perf = info.performanceFrequencyMHz {
                StatRow(color: CPUPalette.performance, label: "Performance cores", value: mhz(perf))
            }
            if let sup = info.superFrequencyMHz {
                StatRow(color: CPUPalette.superCore, label: "Super cores", value: mhz(sup))
            }
        }
    }

    private func mhz(_ v: Double) -> String { "\(roundedInt(v)) MHz" }

    // MARK: Average load

    @ViewBuilder
    private var averageLoad: some View {
        if let load = info.loadAverages {
            PopoverCaption("Average load")
            HStack(spacing: 0) {
                ForEach(Array(zip(["1 minute", "5 minutes", "15 minutes"],
                                  zip(load.raw, load.perCore)).enumerated()), id: \.offset) { _, item in
                    VStack(spacing: 1) {
                        Text(item.0).font(.system(size: 10)).foregroundStyle(.secondary)
                        Text(String(format: "%.2f", item.1.0)).font(.system(size: 15, weight: .semibold))
                            .monospacedDigit()
                        // "per core" is load-bearing: unlabelled, this figure would disagree with
                        // `uptime` and Activity Monitor by a factor of the core count.
                        Text(String(format: "%.2f per core", item.1.1)).font(.system(size: 9))
                            .monospacedDigit().foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    // MARK: Top processes

    @ViewBuilder
    private var topProcesses: some View {
        PopoverCaption("Top processes")
        if info.topProcesses.isEmpty {
            ProcessTablePlaceholder(text: "Reading…")
        } else {
            StatProcessTableHeader(columns: [.text("Usage")])
            ForEach(info.topProcesses) { p in
                StatProcessRow(pid: p.pid, icon: p.icon, name: p.name,
                               figures: [.init(text: String(format: "%.1f%%", p.cpuPercent))])
            }
        }
    }
}

/// One core's share as a column filled from the bottom.
private struct CoreColumn: View {
    let percent: Double
    let color: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                Rectangle().fill(Color.primary.opacity(0.12))
                Rectangle().fill(color.gradient)
                    .frame(height: geo.size.height * min(max(percent, 0), 100) / 100)
            }
        }
        .frame(height: 46)
        .clipShape(RoundedRectangle(cornerRadius: 3))
    }
}
```

`Sources/View/MemorySection.swift` (new file, or replace the whole file):

```swift
// MemorySection.swift — the Memory menu-bar item's popover, laid out like Stats' RAM popup: a ring split
// into App / Wired / Compressed with usage, pressure and swap beside it, the usage history, then Details
// and Top processes. Cached files, the RAM the firmware keeps and the installed size are StatsBar's own,
// and Free is what the kernel reports as free: Stats prints everything that is not used, cache included.
//
// Its own menu-bar item and popover (like CPU / Network / Bluetooth), so it never shares space with
// the battery panel. The window-visibility reporter tells MemoryReader when to poll at its faster
// "live" cadence; the lighter sample keeps running while closed so the menu-bar percentage stays
// current.

import SwiftUI
import AppKit

struct MemoryDetailView: View {
    @ObservedObject var reader: MemoryReader
    let actions: PopoverActions

    private var info: MemoryInfo { reader.info }

    // Stats' default colours, shared by the ring, the bar and the rows. Cached has none there.
    static let appColor        = Color.blue
    static let wiredColor      = Color.orange
    static let compressedColor = Color.pink
    static let cachedColor     = Color.teal.opacity(0.6)
    static let freeColor       = Color.gray.opacity(0.45)

    var body: some View {
        MetricPopover(title: "RAM", activityMonitorTab: 1, actions: actions,
                      onVisibilityChange: { reader.setPanelOpen($0) }) {
            dashboard
            PopoverCaption("Usage history")
            HistoryChart(label: "Memory usage history", history: info.history, color: popoverChartColor)
            details
            topProcesses
        }
    }

    private var dashboard: some View {
        Dashboard(figures: [
            .init(symbol: "memorychip", value: fmtGB(info.used), caption: "Usage"),
            // The share of RAM that cannot be reclaimed (wired and compressed). Whether that is a problem
            // is the kernel's verdict, in Details.
            .init(symbol: "waveform.path.ecg", value: "\(roundedInt(info.pressureFraction * 100))%",
                  caption: "Memory pressure"),
            .init(symbol: "arrow.left.arrow.right", value: fmtGB(info.swapUsed), caption: "Swap"),
        ]) {
            UsageRing(label: "Memory usage", percent: info.usagePercent, segments: [
                (info.appFraction, Self.appColor),
                (info.wiredFraction, Self.wiredColor),
                (info.compressedFraction, Self.compressedColor),
            ])
        }
    }

    private func pressureColor(_ p: MemoryPressure) -> Color {
        switch p {
        case .normal:   return .green
        case .warning:  return .orange
        case .critical: return .red
        }
    }

    // MARK: Details

    @ViewBuilder
    private var details: some View {
        PopoverCaption("Details")
        // Used is more than the bar's first three segments: it also counts purgeable (drawn within Cached)
        // and Reserved.
        StatRow(label: "Used", value: fmtGB(info.used))
        MemoryBar(mem: info)
        StatRow(color: Self.appColor, label: "App", value: fmtGB(info.app))
        StatRow(color: Self.wiredColor, label: "Wired", value: fmtGB(info.wired))
        StatRow(color: Self.compressedColor, label: "Compressed", value: fmtGB(info.compressed))
        StatRow(color: Self.cachedColor, label: "Cached files", value: fmtGB(info.cached))
        StatRow(color: Self.freeColor, label: "Free", value: fmtGB(info.free))
        // No colour, because it is not a segment of the bar: the bar tiles the RAM the VM manages, and
        // this is the part it does not. Listed all the same so the rows add up to Installed — otherwise a
        // reader who checks the arithmetic finds 0.6 GB missing and no explanation.
        if info.reserved > 0 {
            StatRow(label: "Reserved", value: fmtGB(info.reserved))
        }
        if info.installed > 0 {
            StatRow(label: "Installed", value: totalText)
        }
        StatRow(color: pressureColor(info.pressure), label: "Memory pressure", value: info.pressure.label)
    }

    /// Total installed RAM, e.g. "16 GB" — macOS ships exact power-of-two-GiB modules, so the rounded
    /// whole number is accurate.
    ///
    /// `installed`, not `total`: this is the one place the nameplate is displayed (`usedFraction` divides
    /// by it too), because it is the number on the spec sheet and the one a reader can check. `total` is
    /// smaller by the firmware carveout — showing it here would announce a 16 GB Mac as a 15 GB one,
    /// which is the trade the two-field split exists to avoid. The carveout is listed above it, as
    /// Reserved.
    private var totalText: String {
        String(format: "%.0f GB", Double(info.installed) / 1_073_741_824)
    }

    // MARK: Top processes

    @ViewBuilder
    private var topProcesses: some View {
        PopoverCaption("Top processes")
        if info.topProcesses.isEmpty {
            ProcessTablePlaceholder(text: "Reading…")
        } else {
            StatProcessTableHeader(columns: [.text("Usage")])
            ForEach(info.topProcesses) { p in
                StatProcessRow(pid: p.pid, icon: p.icon, name: p.name, figures: [.init(text: fmtProcessMemory(p.bytes))])
            }
        }
    }
}

/// The proportional App | Wired | Compressed | Cached | Free bar. The whole track is painted the
/// Free colour, then the other segments overlay from the left — so sub-pixel rounding never leaves
/// a transparent gap at the right edge.
private struct MemoryBar: View {
    let mem: MemoryInfo

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            // Clamp the segments cumulatively so they can never exceed the track: if the fractions
            // ever sum past 1 (a wired page double-counted in App, or a non-atomic read), the last
            // segment would otherwise spill past the edge and get silently clipped.
            let appW  = min(w * mem.appFraction, w)
            let wiredW = min(w * mem.wiredFraction, w - appW)
            let compW  = min(w * mem.compressedFraction, w - appW - wiredW)
            let cachedW = min(w * mem.cachedFraction, w - appW - wiredW - compW)
            ZStack(alignment: .leading) {
                Rectangle().fill(MemoryDetailView.freeColor)
                HStack(spacing: 0) {
                    Rectangle().fill(MemoryDetailView.appColor).frame(width: appW)
                    Rectangle().fill(MemoryDetailView.wiredColor).frame(width: wiredW)
                    Rectangle().fill(MemoryDetailView.compressedColor).frame(width: compW)
                    Rectangle().fill(MemoryDetailView.cachedColor).frame(width: cachedW)
                    Spacer(minLength: 0)
                }
            }
        }
        .frame(height: 10)
        .clipShape(RoundedRectangle(cornerRadius: 3))
    }
}
```

`Sources/View/NetworkSection.swift` (new file, or replace the whole file):

```swift
// NetworkSection.swift — the Network menu-bar item's popover, laid out like Stats' Network popup: the live
// rates with connection state, latency and jitter beside them, a two-way usage history, the grid of ping
// results, then Details, Interface, Address and Top processes. All fields come from a single
// NetworkReader; anything not yet read is simply omitted rather than shown blank.
//
// Separate from the battery popover — its own menu-bar item, its own window — so the two panels never
// share space. The window-visibility reporter tells NetworkReader when to run its heavier work (ping +
// public-IP lookup); the light throughput read keeps running regardless so the menu-bar rate stays live
// even while this popover is closed.

import SwiftUI
import AppKit

/// Colour key of the rates, the chart, the totals and the process columns. Stats' defaults.
enum NetworkPalette {
    static let upload = Color.red
    static let download = Color.blue
}

struct NetworkDetailView: View {
    @ObservedObject var reader: NetworkReader
    let actions: PopoverActions

    @AppStorage("showPublicIP") private var showPublicIP = true
    /// The radio and DNS rows. On by default: they were always shown before there was a button to fold
    /// them away.
    @AppStorage("showNetworkInterfaceDetails") private var showInterfaceDetails = true

    private var info: NetworkInfo { reader.info }

    var body: some View {
        MetricPopover(title: "Network", activityMonitorTab: 4, actions: actions,
                      onVisibilityChange: { reader.setPanelOpen($0) }) {
            if info.interfaceName == nil {
                Text("No active network connection.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 12)
            } else {
                dashboard
                PopoverCaption("Usage history")
                RateHistoryChart(history: info.history, uploadColor: NetworkPalette.upload,
                                 downloadColor: NetworkPalette.download)
                PopoverCaption("Connectivity history")
                ConnectivityGrid(history: info.connectivity)
                totals
                interfaceBlock
                addressBlock
                processBlock
            }
        }
    }

    // MARK: Dashboard

    private var dashboard: some View {
        Dashboard(figures: [
            .init(symbol: "globe", value: info.connectivity.statusText, caption: "Internet connection"),
            .init(symbol: "timer", value: milliseconds(info.latencyMs), caption: "Latency"),
            .init(symbol: "waveform.path.ecg", value: milliseconds(info.jitterMs), caption: "Jitter"),
        ]) {
            VStack(alignment: .leading, spacing: 10) {
                NetRate(symbol: "arrow.up", label: "Upload", rate: info.uploadRate, color: NetworkPalette.upload)
                NetRate(symbol: "arrow.down", label: "Download", rate: info.downloadRate,
                        color: NetworkPalette.download)
            }
        }
    }

    private func milliseconds(_ value: Double?) -> String {
        value.map { String(format: "%.2f ms", $0) } ?? "—"
    }

    // MARK: Totals

    @ViewBuilder
    private var totals: some View {
        PopoverCaption("Details") {
            CaptionButton(symbol: "arrow.clockwise", name: "Reset totals") { reader.resetTotals() }
        }
        StatRow(color: NetworkPalette.upload, label: "Total upload", value: fmtBytes(info.uploadTotal))
        StatRow(color: NetworkPalette.download, label: "Total download", value: fmtBytes(info.downloadTotal))
    }

    // MARK: Interface block

    @ViewBuilder
    private var interfaceBlock: some View {
        PopoverCaption("Interface") {
            CaptionButton(symbol: "slider.horizontal.3",
                          name: showInterfaceDetails ? "Hide interface details" : "Show interface details") {
                showInterfaceDetails.toggle()
            }
        }
        if info.isWiFi { networkNameRow }
        StatRow(label: "Interface", value: interfaceValue)
        StatRow(label: "Status", value: info.isUp ? "Up" : "Down")
        if let mac = info.macAddress {
            StatRow(label: "Physical address", value: mac)
        }
        if showInterfaceDetails {
            if info.isWiFi {
                if let phy = info.phyMode { StatRow(label: "Standard", value: phy) }
                if let ch = channelValue { StatRow(label: "Channel", value: ch) }
                if let tx = info.txRate { StatRow(label: "Speed", value: String(format: "%.0f Mbps", tx)) }
            }
            if !info.dnsServers.isEmpty {
                NetDNSRow(servers: info.dnsServers)
            }
        }
    }

    private var interfaceValue: String {
        switch (info.serviceName, info.interfaceName) {
        case let (svc?, bsd?): return "\(svc) (\(bsd))"
        case let (svc?, nil):  return svc
        case let (nil, bsd?):  return bsd
        default:               return "—"
        }
    }

    private var channelValue: String? {
        guard let n = info.channelNumber else { return nil }
        let extras = [info.channelBand, info.channelWidth].compactMap { $0 }.joined(separator: ", ")
        return extras.isEmpty ? "\(n)" : "\(n) (\(extras))"
    }

    /// "Lupin (-43)" when the SSID is readable; just the signal when only RSSI is available; and a
    /// tap-to-grant prompt when Location hasn't been authorized (macOS hides the SSID without it).
    @ViewBuilder
    private var networkNameRow: some View {
        if let ssid = info.ssid {
            let rssi = info.rssi.map { " (\($0))" } ?? ""
            StatRow(label: "Network", value: ssid + rssi)
        } else if needsLocationForSSID {
            let decided = reader.locationStatus != .notDetermined  // already asked once
            HStack {
                Text("Network:")
                Spacer()
                Button {
                    if decided {
                        // The OS only prompts once; once the user has decided, re-requesting is a
                        // no-op, so send them to System Settings to flip it on instead.
                        openLocationSettings()
                    } else {
                        reader.requestLocationForSSID()   // the single system prompt
                    }
                } label: {
                    Text(decided ? "Enable in Settings ›" : "Show name (allow Location)")
                        .font(.system(size: 11))
                }
                .controlSize(.small)
            }
            .font(.system(size: 13))
            .padding(.horizontal, 3)
            .frame(height: PopoverMetrics.rowHeight)
        } else if let rssi = info.rssi {
            StatRow(label: "Network", value: "signal \(rssi) dBm")
        }
    }

    private var needsLocationForSSID: Bool {
        reader.locationStatus != .authorized && reader.locationStatus != .authorizedAlways
    }

    private func openLocationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Address block

    @ViewBuilder
    private var addressBlock: some View {
        PopoverCaption("Address") {
            CaptionButton(symbol: "arrow.clockwise", name: "Refresh addresses") { reader.refresh() }
        }
        if let v4 = info.localIPv4 { StatRow(label: "Local IP", value: v4) }
        if let v6 = info.localIPv6 { StatRow(label: "Local IPv6", value: v6) }
        if showPublicIP {
            let flag = info.countryCode.map { " " + flagEmoji($0) } ?? ""
            if let p4 = info.publicIPv4 { StatRow(label: "Public IP", value: p4 + flag) }
            if let p6 = info.publicIPv6 { StatRow(label: "Public IPv6", value: p6 + flag) }
            if info.publicIPv4 == nil && info.publicIPv6 == nil {
                StatRow(label: "Public IP", value: info.publicIPError ? "unavailable" : "looking up…")
            }
        }
        // No explicit onChange: NetworkReader re-reads this toggle on its ~1 Hz tick, so flipping it
        // fetches (or clears) the public IP within a second while the popover is open.
        Toggle(isOn: $showPublicIP) {
            Text("Show public IP (uses an online lookup)").frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 11))
        .toggleStyle(.switch)
        .controlSize(.mini)
        .padding(.horizontal, 3)
        .frame(height: PopoverMetrics.rowHeight)
    }

    // MARK: Top processes

    /// Who is actually using the link. The other tables' StatProcessRow, with a right-click "Quit"
    /// for rows that resolve to a running application.
    ///
    /// Ranked on download and upload combined (see ProcessNetworkRate), shown apart. A VPN
    /// or proxy daemon carrying other processes' traffic appears as its own row and counts those bytes
    /// a second time — that is what nettop reports and the table does not second-guess it, so on a
    /// tunnelled machine expect the daemon at the top with roughly the sum of everything below it.
    @ViewBuilder
    private var processBlock: some View {
        PopoverCaption("Top processes")
        if let status = info.processStatus {
            ProcessTablePlaceholder(text: status)
        } else if info.topProcesses.isEmpty {
            // Every rate needs two samples, so the first sweep after the popover opens has nothing to
            // show yet; NetworkReader takes the second one ~0.3 s later, so this is brief.
            // Distinguished from the quiet-network case by NetworkReader, which fills in
            // processStatus once a measurement has actually happened.
            ProcessTablePlaceholder(text: "Measuring…")
        } else {
            StatProcessTableHeader(columns: [.color(NetworkPalette.download, name: "Download"),
                                             .color(NetworkPalette.upload, name: "Upload")])
            ForEach(info.topProcesses) { p in
                StatProcessRow(pid: p.pid, icon: p.icon, name: p.name,
                               figures: [.init(text: fmtRate(p.downloadPerSec), name: "Download"),
                                         .init(text: fmtRate(p.uploadPerSec), name: "Upload")])
            }
        }
    }
}

// MARK: - Small building blocks

/// One direction's live rate: an arrow tile, the figure and its unit in the direction's colour.
private struct NetRate: View {
    let symbol: String
    let label: String
    let rate: Double
    let color: Color

    var body: some View {
        let parts = fmtRateParts(rate)
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(color)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 5).fill(color.opacity(0.18)))
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(parts.value).font(.system(size: 20, weight: .semibold)).monospacedDigit()
                    Text(parts.unit).font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(color)
                .lineLimit(1)
                Text(label).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            // A fixed width, so the tile does not move as the figure gains and loses digits.
            .frame(width: 88, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue("\(parts.value) \(parts.unit)")
    }
}

/// The DNS row: label + first server on the top line, any further resolvers stacked right-aligned
/// below (a machine on a VPN or dual-stack link commonly has several).
private struct NetDNSRow: View {
    let servers: [String]
    var body: some View {
        HStack(alignment: .top) {
            Text("DNS server:")
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                // Index-stable id: ServerAddresses can list the same resolver twice (VPN + base
                // service pushing identical IPs), and id: \.self would collide on the duplicate.
                ForEach(Array(servers.enumerated()), id: \.offset) { _, s in
                    ValueText(value: s)
                }
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 3)
        .padding(.vertical, 3)
    }
}
```

`Sources/View/GPUSection.swift` (new file, or replace the whole file):

```swift
// GPUSection.swift — the GPU menu-bar item's popover, laid out like Stats' GPU popup: the usage ring with
// the Neural Engine, memory and frames per second beside it, a usage and a memory history, and the
// processes using the GPU. Details is StatsBar's own: the render and tiler shares, which answer a
// question the headline cannot (GPUStatistics' header has the measurement), power, temperature and the
// model.
//
// A figure the machine does not publish is left out, not shown as zero. That matters most for the Neural
// Engine: an M6 has no energy channel for it, so there the row is absent (see GPUActivity, which also
// says why the figure is only an estimate where there is one).

import SwiftUI
import AppKit

/// Colour key of the ring and the detail rows, in the order the pipeline runs.
enum GPUPalette {
    static let device = Color.blue
    static let renderer = Color.indigo
    static let tiler = Color.teal
}

struct GPUDetailView: View {
    @ObservedObject var reader: GPUReader
    let actions: PopoverActions

    private var info: GPUInfo { reader.info }

    var body: some View {
        MetricPopover(title: "GPU", activityMonitorTab: nil, actions: actions,
                      onVisibilityChange: { reader.setPanelOpen($0) }) {
            if let gpu = info.primary {
                dashboard(gpu.stats)
                PopoverCaption("Usage history")
                HistoryChart(label: "GPU usage history", history: info.history, color: popoverChartColor)
                if gpu.stats.inUseMemory != nil {
                    PopoverCaption("Memory usage history")
                    // Against its own peak: this is system RAM, so there is no pool size to measure it by.
                    HistoryChart(label: "GPU memory history", history: info.memoryHistory, color: popoverChartColor,
                                 maximum: info.memoryHistory.peak, height: 45,
                                 format: { fmtBytes(UInt64(max(0, roundedInt($0)))) })
                }
                details(gpu)
                topProcesses
            } else {
                // Said rather than drawn as zeroes. Every Mac has an accelerator, so an empty list
                // means the read failed, and a ring at 0 % would report an idle GPU instead.
                Text("No GPU reported by the IOKit registry.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 12)
            }
        }
    }

    // MARK: Dashboard

    private func dashboard(_ stats: GPUStatistics) -> some View {
        var figures: [Dashboard<UsageRing>.Figure] = []
        if let ane = info.neuralEnginePercent {
            figures.append(.init(symbol: "cpu", value: "\(roundedInt(ane))%", caption: "ANE (estimate)",
                                 help: "Estimated from the Neural Engine's power draw. macOS publishes no usage figure."))
        }
        if let used = stats.inUseMemory {
            figures.append(.init(symbol: "memorychip", value: fmtBytes(used), caption: "Memory usage"))
        }
        if info.hasFrameCounter {
            figures.append(.init(symbol: "waveform.path.ecg",
                                 value: info.framesPerSecond.map { "\(roundedInt($0))" } ?? "—", caption: "FPS",
                                 help: "New frames shown per second, all displays together."))
        }
        return Dashboard(figures: figures) {
            UsageRing(label: "GPU usage", percent: info.usagePercent,
                      segments: [(info.usagePercent / 100, GPUPalette.device)])
        }
    }

    // MARK: Details

    @ViewBuilder
    private func details(_ gpu: GPUDevice) -> some View {
        PopoverCaption("Details")
        StatRow(label: "Model", value: gpu.name)
        if let cores = gpu.coreCount {
            StatRow(label: "Cores", value: "\(cores)")
        }
        if let v = gpu.stats.rendererUtilization {
            StatRow(color: GPUPalette.renderer, label: "Render utilization", value: "\(roundedInt(v))%")
        }
        if let v = gpu.stats.tilerUtilization {
            StatRow(color: GPUPalette.tiler, label: "Tiler utilization", value: "\(roundedInt(v))%")
        }
        if let w = info.powerWatts {
            // Two decimals for the low single digits — a lightly loaded GPU sits there, and
            // whole watts would round most of that band to the same number. It is NOT to save the
            // idle reading: an Apple GPU power-gates to a measured 0.0004 W, so "0.00 W" is the
            // honest rendering of an idle GPU rather than a rounding casualty.
            StatRow(label: "Power", value: String(format: "%.2f W", w))
        }
        if let alloc = gpu.stats.allocatedMemory {
            // "Allocated" and not "Total" or "VRAM": on Apple Silicon this is system RAM the
            // driver has taken, not a dedicated pool, so naming it as a capacity would invent
            // a ceiling the hardware does not have.
            StatRow(label: "Memory allocated", value: fmtBytes(alloc))
        }
        if let temp = gpu.temperatureC {
            StatRow(label: "Temperature", value: String(format: "%.1f°C", temp))
        }
        // A second accelerator is real on the dual-GPU Intel Macs. The ring above describes the
        // first one; the rest get a row each rather than being dropped, because "which GPU is
        // this reading from" is otherwise unanswerable from the panel.
        ForEach(info.devices.dropFirst()) { other in
            StatRow(label: other.name,
                    value: other.stats.deviceUtilization.map { "\(roundedInt($0))%" } ?? "—")
        }
    }

    // MARK: Top processes

    /// Absent, title included, once a measurement has come back empty: that is a driver which keeps no
    /// per-process time, not a quiet moment, since idle processes are listed too.
    @ViewBuilder
    private var topProcesses: some View {
        if info.topProcesses?.isEmpty != true {
            PopoverCaption("Top processes")
            if let processes = info.topProcesses {
                StatProcessTableHeader(columns: [.text("Usage")])
                ForEach(processes) { p in
                    StatProcessRow(pid: p.pid, icon: p.icon, name: p.name, figures: [.init(text: String(format: "%.1f%%", p.percent))])
                }
            } else {
                ProcessTablePlaceholder(text: "Measuring…")
            }
        }
    }
}
```

- [ ] Wire the header buttons:

`Sources/App/StatsBarApp.swift`, apply this diff:

```diff
@@ -257,24 +257,30 @@ final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
         // Network → Disk → Memory → GPU → CPU → Battery → Main). Each pairs its reader-typed detail
         // view with the glyph builder refreshLabels rebuilds each tick; the Bluetooth glyph is static,
         // so it's passed as a one-shot image with no live builder.
+        let actions = PopoverActions(
+            openHub: { [weak self] in
+                guard let self else { return }
+                self.present(self.controlCenterPopover, from: self.controlCenterSegment)
+            },
+            close: { [weak self] in self?.closeAll() })
         addMetric(.battery, key: "showBatteryItem",
                   root: BatteryDetailView(reader: batteryReader, iosReader: iosReader, androidReader: androidReader,
                                           fanController: fanController),
                   glyph: { [weak self] in self?.batteryGlyph() })
         addMetric(.cpu, key: "showCPUItem",
-                  root: CPUDetailView(reader: cpuReader),
+                  root: CPUDetailView(reader: cpuReader, actions: actions),
                   glyph: { [weak self] in self.map { s in
                       let pct = roundedInt(s.cpuReader.info.usagePercent)
                       return ("\(pct)", { symbolPercentMenuBarImage(symbol: "cpu", percent: pct) })
                   } })
         addMetric(.gpu, key: "showGPUItem",
-                  root: GPUDetailView(reader: gpuReader),
+                  root: GPUDetailView(reader: gpuReader, actions: actions),
                   glyph: { [weak self] in self.map { s in
                       let pct = roundedInt(s.gpuReader.info.usagePercent)
                       return ("\(pct)", { symbolPercentMenuBarImage(symbol: gpuMenuBarSymbol, percent: pct) })
                   } })
         addMetric(.memory, key: "showMemoryItem",
-                  root: MemoryDetailView(reader: memoryReader),
+                  root: MemoryDetailView(reader: memoryReader, actions: actions),
                   glyph: { [weak self] in self.map { s in
                       let pct = roundedInt(s.memoryReader.info.usagePercent)
                       return ("\(pct)", { symbolPercentMenuBarImage(symbol: "memorychip", percent: pct) })
@@ -286,7 +292,7 @@ final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
                       return (item.key, item.render)
                   } })
         addMetric(.network, key: "showNetworkItem",
-                  root: NetworkDetailView(reader: networkReader),
+                  root: NetworkDetailView(reader: networkReader, actions: actions),
                   glyph: { [weak self] in self.map { s in
                       let up = s.networkReader.info.uploadRate, down = s.networkReader.info.downloadRate
                       // The network glyph bakes its text colour (it can't be a template), so fold the
```

- [ ] Run TYPECHECK, then the same with `-target x86_64-apple-macos13`. Expect no output from either.
- [ ] Run HARNESS, then `mkdir -p "$H/out" && "$H/h" "$H/out"` (12 s; it probes captive.apple.com (before PR 4 it pinged 1.1.1.1) and turns the public-IP lookup off for itself). Expect: `fps Optional(<number>) frameCounter true`; `watts Optional(<number>)`; on an M6, `ane nil`; `gpu top` with 8 rows, usually WindowServer among them; `hist` with four counts of at least 10; `conn` with at least 2 results; `net top` with 8 rows, idle ones at 0 last; `disk top true` and no row with both rates 0; `load` with raw values equal to `uptime`'s within the last minute's change.
- [ ] Look at the six PNGs (one is light mode) in `$H/out` (in a subagent, returning text). Expect the order and look of Stats: title between two icons, ring and figures, history, sections; no text cut off at the sides; the CPU image, taller than the screen allows, keeps its side margins. An idle core has no fill to judge, so take the CPU image from a run with every core busy: `pids=(); for i in $(seq $(sysctl -n hw.logicalcpu)); do yes > /dev/null & pids+=($!); done; "$H/h" "$H/out"; kill "${pids[@]}"`, in one command, so that only these processes are stopped. On an M6, core columns 1-6 are teal, 7-8 orange (Super) and 9-12 indigo (Performance). The Disk image keeps the layout it has on `main`: its own 300 pt layout, Refresh and Quit at the foot, two rate columns.
- [ ] Ready to commit: the files above — "feat(popover): lay out the CPU, RAM, Network and GPU popovers like Stats"

### Task 6: Verification & Docs

**Type:** docs · RED: n/a — no executable behavior, checked by the commands below
**Files:** modify `README.md`

- [ ] Update the README:

`README.md`, apply this diff:

```diff
@@ -74,24 +74,35 @@ Seven further menu-bar items are optional, each with its own popover:
   speeds are pinned above it, each shown against its own floor and ceiling rather than as a bare RPM.
   With the optional fan helper they can also be set, to Max or by hand; the manual setting ends by itself
   when macOS reports serious or critical thermal pressure.
-- **CPU** — per-logical-core usage with that core's die temperature, frequency, thermal pressure, Low Power
-  Mode, load average divided by core count, and the top processes (right-click one to quit it).
-- **GPU** — device, render and tiler utilisation as three rings over a usage-history chart, plus the
-  model, shader-core count, power draw and the memory the driver has mapped. The three utilisation
-  figures are kept separate because they answer different questions: a Metal compute kernel pegs the
-  device while leaving both pipeline stages at zero, so together they say whether the load is graphics
-  or compute. No ANE utilisation and no FPS — neither exists to read (see `Sources/View/GPUSection.swift`).
-- **Memory** — App / Wired / Compressed / Cached Files / Free, with the same per-process list.
+- **CPU** — usage history, per-logical-core usage with that core's die temperature, frequency, thermal
+  pressure, Low Power Mode, load average (raw and per core), and the top processes (right-click one to
+  quit it).
+- **GPU** — usage and memory history, frames per second, render and tiler utilisation, model, shader-core
+  count, power draw, temperature, and the processes using the GPU (Apple silicon only). Device, render and
+  tiler are kept separate because they answer different questions: a Metal compute kernel pegs the device
+  while leaving both pipeline stages at zero, so together they say whether the load is graphics or compute.
+  Frames per second counts new frames reaching all displays together, not the refresh rate. On chips that
+  publish the Neural Engine's energy, its load is shown as an estimate once the engine has been used;
+  others, the M6 among them, show no such row (see `Sources/Core/GPUActivity.swift`).
+- **Memory** — usage history, App / Wired / Compressed / Cached files / Free, with the same per-process list.
 - **Disk** — the startup disk: free space as Finder counts it, live read and write rates over a history
   chart, bytes moved since startup, file system and connection, and the processes behind the traffic. An
   NVMe drive adds its SMART record: temperature, remaining endurance, lifetime totals, power cycles and
   hours, spare blocks and any critical warning. macOS reports disk use only for your own processes, so a
   system daemon such as Spotlight's indexer does not appear there.
-- **Network** — interface, addresses, DNS resolvers, Wi-Fi name and signal, public IP with country flag,
-  live throughput and session totals.
+- **Network** — two-way throughput history, whether recent pings were answered, interface, addresses, DNS
+  resolvers, Wi-Fi name and signal, public IP with country flag, live throughput and session totals, and
+  the processes moving data, download and upload apart.
 - **Bluetooth** — connected accessories and their battery levels, including BLE devices that
   `system_profiler` does not report.
 
+The layout of the CPU, GPU, Memory and Network popovers follows
+[Stats](https://github.com/exelban/stats) by Serhiy Mytrovtsiy; the code is StatsBar's own. In each, the
+button at the top left opens Activity Monitor and the one at the top right opens the hub, where Quit is.
+History is kept only while StatsBar runs. It is sampled every second with a popover open and more slowly
+otherwise, so its points are not evenly spaced in time, and pings are sent only while the Network
+popover is open.
+
 **Attached displays** are listed in the StatsBar hub rather than getting an item of their own — they're
 event-driven, so there is nothing to poll: name, the resolution System Settings shows, the panel's real
 pixel grid beneath it, refresh rate and diagonal. **iPhone / iPad and Android** batteries appear in the
```

- [ ] `./run_tests.sh` passes. CI runs the same script, so the new tests run there.
- [ ] `./build_app.sh --no-launch` succeeds with no new warnings.
- [ ] `grep -rnE 'LegendRow|NetworkSection\(|\bProcessTableHeader' Sources; grep -n historyCapacity Sources/Model/GPUInfo.swift Sources/Reader/GPUReader.swift` prints nothing. (`DiskActivity` has its own `historyCapacity`, which stays.)
- [ ] Disk is untouched: `git diff --stat $(git merge-base origin/main HEAD) -- $(git ls-files | grep -E '(/Disk|/ProcessDisk|/NVMeHealthLog)')` prints nothing.
- [ ] Cost, without the core load of Task 5: run `top -l 11 -s 1 -stats pid,command,cpu` while the harness of Task 5 runs, and report its CPU share over the last 5 samples. It has the four popovers and Disk open at once, so it is an upper bound. Above 15 % of one core, stop and find the cause before going on.
- [ ] In the real app, which the harness cannot cover (the status item, `NSPopover` and app activation need a running app). Ask the user before launching the build. Evidence for each: open every popover from its menu-bar item, Disk included, which looks and behaves as before; left button closes the popover and opens Activity Monitor on the CPU, Memory and Network tabs; right button closes the popover and opens the Control Center, also when the popover was opened from a hub row of a hidden item; Reset totals goes to 0 and counts on; with VoiceOver or Accessibility Inspector, a row of the Network table reads "Download" and its rate, then "Upload" and its rate, and a row of the Disk table still reads "Read" and "Write"; the interface-details button hides and shows Standard, Channel, Speed and DNS; Quit works from the Control Center; the CPU popover scrolls to its last row on a small screen.
- [ ] Run the final gate of `~/.claude/CLAUDE.md` ("Before reporting done").
- [ ] Report these gaps: the ANE estimate was never seen with real data, and nothing was run on Intel.
- [ ] Ready to commit: `README.md`, this plan — "docs: describe the Stats-style popovers"
