# Hub summary polling (SB-10) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: subagent-driven-strict or executing-plans-strict. Tasks are `### Task N: <name>`; steps use `- [ ]`.

**Goal:** While only the Control Center is open, the CPU, Memory and Network readers stop paying for what only their own popover shows.
**Architecture:** Each of the three readers keeps "my popover is open" and "the hub is open" apart in one pure value, `PanelAudience`. Either one selects the fast cadence; only the popover selects the detail reads.
**Tech Stack:** Swift, SwiftUI app built by `build_app.sh`, swift-testing through `./run_tests.sh`.
**Branch:** `fix/hub-summary-polling`, from `origin/main` at a77e541.

**Plan review:** one round, 3 Important, all fixed in this plan; the fixes were not re-reviewed; rejected: none

## Confirmed Requirements

- The user approved the measured recommendation ("Làm fix SB-10"): CPU, Memory and Network only; Battery, GPU and Bluetooth unchanged.
- The user was told the trade-off: opening a detail popover from the hub may show an old or empty top-process table for a moment, as opening it from the menu bar already does.

## Decision Log

none (no ticket system; the backlog item is SB-10 in `docs/plans/2026-12-23-project-review-backlog.md`)

## Scope Map

Invariant: while the Control Center is open and a reader's own popover is not, that reader starts no subprocess and does no sensor, frequency or full-detail read. (The syscalls behind uptime, load average and memory pressure stay on the light path.)

| Path | Verdict |
|---|---|
| `CPUReader`: `ps` top processes, core temperatures, IOReport frequency | in (Task 2) |
| `MemoryReader`: `ps` + `proc_pid_rusage` top processes | in (Task 2) |
| `NetworkReader`: full interface/DNS/Wi-Fi read, `nettop`, quick second sweep, re-read on Location change | in (Task 3) |
| `NetworkReader`: ping, public-IP lookup | none: `NetworkProbePolicy` already takes `popoverOpen` |
| `NetworkReader`: a pending `forcePublicIP`, which only a full read clears | in (Task 3): cleared when the popover closes |
| `NetworkReader`: `pendingFull` re-fire after the popover closes | out (at most one full read, already in flight) |
| `GPUReader`: temperature, power | out (user-approved: about 0.7 ms CPU/s) |
| `BatteryReader`: SMC rails, fans, `system_profiler` health | out (user-approved: not measurable on this Mac mini) |
| `BluetoothReader` | out (user-approved: the hub shows the device count, which needs `system_profiler`) |

## Impact Map

| Changed symbol | Caller | Before → after | Verdict |
|---|---|---|---|
| `CPUReader.setHubOpen` (was the protocol default) | `ControlCenterView.setPanelOpen` | 1 Hz with detail → 1 Hz without detail | intended (Task 2, harness) |
| `MemoryReader.setHubOpen` (was the protocol default) | same | same | intended (Task 2, harness) |
| `NetworkReader` full read while hub open | `ControlCenterView` rows use `downloadRate`, `uploadRate` only | full → light; both rates still published | intended (Task 3, harness) |
| `refresh` of the three readers | hub "Refresh" button | detail reads → figures only | intended: the hub shows figures only (Task 4, harness) |
| `refreshLabels` in `StatsBarApp.swift` | reads `usagePercent`, rates | unchanged: both come from the light path | unchanged |

## Existing Data & States

| State | Behavior |
|---|---|
| Popover opened from the hub: top list, CPU frequency, and Network address, DNS and Wi-Fi rows are from the last popover visit, or empty | filled by the read the open starts, as when opened from the menu bar (Task 4, harness); told to the user in the report |
| Public-IP Refresh pressed, popover closed before the read lands | the request is dropped with the popover (Task 3, harness) |
| Hub closes after the popover has opened, or before | detail stays on: two separate flags (Task 1, test) |
| Menu-bar item hidden, hub open | reader still polls: `isWatched` covers the hub (Task 1, test) |

## Global Constraints

- Project rules: `CLAUDE.md` (pure logic in `Sources/Core`; comments explain why).
- Never start, stop or replace the running StatsBar app or its fan helper; `./build_app.sh --no-launch` only.
- Verification: `./run_tests.sh`, `./build_app.sh --no-launch`.
- Commit allowed on the branch; no push without the user's yes.

## Technical Defaults

- `PanelAudience` as a struct in `Sources/Core` — the two-flag rule is the part a test can reach; the readers are not compiled by the tests.

## Risks & Rollback

A detail gate left on the wrong flag would leave a popover without its table or a hub still spawning `ps`. Mitigation: the harness run in Task 4 counts subprocesses in every open/close order. Rollback: revert the commit; no persisted data, API or format changes.

### Task 1: PanelAudience

**Type:** feature · **Test level:** unit
**Files:** create `Sources/Core/PanelAudience.swift`, create `Tests/StatsBarCoreTests/PanelAudienceTests.swift`
**Interfaces:** Produces `struct PanelAudience: Equatable { var popover: Bool; var hub: Bool; var isWatched: Bool; var wantsDetail: Bool }`

- [x] Write the failing test:

```swift
import Testing
@testable import StatsBarCore

@Suite("Panel audience")
struct PanelAudienceTests {
    @Test("nobody looking asks for neither the fast cadence nor the detail")
    func nobody() {
        let audience = PanelAudience()
        #expect(!audience.isWatched)
        #expect(!audience.wantsDetail)
    }

    // The hub shows one line per metric. Treating it as the popover is what ran ps and nettop for it.
    @Test("the hub alone is watching but wants no detail")
    func hubOnly() {
        let audience = PanelAudience(hub: true)
        #expect(audience.isWatched)
        #expect(!audience.wantsDetail)
    }

    @Test("the reader's own popover wants the detail")
    func popoverOnly() {
        let audience = PanelAudience(popover: true)
        #expect(audience.isWatched)
        #expect(audience.wantsDetail)
    }

    // Opening a detail from the hub closes the hub, and the two reports come in no fixed order. With
    // one shared flag the hub's "closed" arriving last would blank the popover that had just opened.
    @Test("the hub closing does not take the popover's detail away")
    func hubClosesAfterPopoverOpened() {
        var audience = PanelAudience(hub: true)
        audience.popover = true
        audience.hub = false
        #expect(audience.wantsDetail)
    }

    @Test("the popover closing under an open hub drops the detail and keeps watching")
    func popoverClosesUnderHub() {
        var audience = PanelAudience(popover: true, hub: true)
        audience.popover = false
        #expect(audience.isWatched)
        #expect(!audience.wantsDetail)
    }
}
```

- [x] Run `./run_tests.sh`; expect FAIL: `cannot find 'PanelAudience' in scope`.
- [x] Implement `Sources/Core/PanelAudience.swift`:

```swift
// PanelAudience.swift — who is looking at a reader's values: its own popover, the Control Center, or
// both. The two are kept apart because they want different things. The Control Center shows one line
// per metric, so it needs that number to stay live and nothing else; the top-process tables, the
// sensors and the interface detail are drawn only by the metric's own popover. While the hub counted
// as that popover, opening it ran two `ps` and a `nettop` every couple of seconds for rows nobody
// could see.

struct PanelAudience: Equatable {
    var popover = false
    var hub = false

    /// Somebody can see this reader's numbers: poll at the live cadence.
    var isWatched: Bool { popover || hub }

    /// Read what only the popover draws.
    var wantsDetail: Bool { popover }
}
```

- [x] Run `./run_tests.sh`; expect PASS.
- [x] Commit with Task 2 and 3: `perf(hub): skip the detail reads while only the Control Center is open`.

### Task 2: CPU and Memory readers

**RED first (covers Tasks 2 and 3):** the harness lives outside the repo, in the session scratchpad, `chk/`. It copies `Sources/{Core,Model,Reader}` plus `Support/Sysctl.swift` and `IOKitValues.swift` (minus the fan and phone readers), opens private members, logs each subprocess in `DeviceTool.run`, and builds with `swiftc -O -target arm64-apple-macos13`. Run it on the unchanged code and expect hub-only to FAIL with `ps` and `nettop` spawned. Re-run it after Tasks 2 and 3.

**Type:** feature · **Test level:** e2e (harness, Task 4; readers are not compiled by the test target)
**Files:** modify `Sources/Reader/CPUReader.swift:27-31,94-175`, `Sources/Reader/MemoryReader.swift:18-22,39-72`
**Interfaces:** Consumes `PanelAudience`. Produces `CPUReader.setHubOpen(_:)`, `MemoryReader.setHubOpen(_:)`.

- [x] In both readers replace `private var panelOpen = false` with `private var audience = PanelAudience()`.
- [x] In both readers replace `setPanelOpen` with the pair below (`CPUReader` keeps `frequency.resetBaseline()` inside `if open` of `setPanelOpen`, before `refresh()`):

```swift
    func setPanelOpen(_ open: Bool) {
        audience.popover = open
        applyCadence()
        if open { refresh() }
    }

    /// Called by the Control Center, which shows the usage figure and nothing else from this reader.
    func setHubOpen(_ open: Bool) {
        audience.hub = open
        applyCadence()
        if open { refresh() }
    }
```

- [x] In `setItemVisible`, `applyCadence` and the `refresh` guard use `audience.isWatched` where `panelOpen` was.
- [x] Gate temperatures, top processes and frequency (CPU) and top processes (Memory) on `audience.wantsDetail`.
- [x] Update the comments that say "panel" where they now mean the popover alone.

### Task 3: Network reader

**Type:** feature · **Test level:** e2e (harness; RED is described in Task 2)
**Files:** modify `Sources/Reader/NetworkReader.swift:1-4,36-44,104-113,138-194,338,376,385,410,465`
**Interfaces:** Consumes `PanelAudience`.

- [x] Replace `popoverOpen`, `hubOpen` and `panelOpen` with `private var audience = PanelAudience()`; `setPanelOpen` sets `audience.popover`, `setHubOpen` sets `audience.hub`.
- [x] `setPanelOpen(false)` also sets `forcePublicIP = false`: no later full read may arrive to clear it.
- [x] `applyCadence`: `audience.isWatched || itemVisible`.
- [x] `reread`: `fastRefresh(full: audience.wantsDetail)` and `if audience.wantsDetail {` around the process read.
- [x] `tick`: `fastRefresh(full: audience.wantsDetail)` then `guard audience.wantsDetail else { return }`.
- [x] Quick-sweep scheduling, its guard, and the Location re-read use `audience.wantsDetail`; `maybePing`, `maybePublicIP` and `refresh` use `audience.popover`.
- [x] Update the header and property comments: the Control Center counts for the rate only.

### Task 4: Verification & Docs

**Type:** docs · RED: n/a — no executable behavior, checked by the commands below

- [x] `./run_tests.sh` passes.
- [x] `./build_app.sh --no-launch` succeeds with no new warnings.
- [x] Harness (run with `-showPublicIP NO`), events in the order written:
  - hub opens: no subprocess; no CPU temperature or frequency, no service name or DNS published.
  - hub opens, hub Refresh every second: no subprocess.
  - popover opens: `ps` twice over and `nettop` run; tables, temperature, frequency, interface detail published.
  - hub opens, popover opens, hub closes: as popover.
  - hub opens, hub closes, popover opens: as popover.
  - popover and hub open, popover closes: no subprocess, no temperature.
  - both open, both close: no subprocess.
  - popover opens, Refresh, popover closes before the read lands: `forcePublicIP` is false.
  - every case publishes usage figures and keeps counting traffic.
- [x] Re-measure hub CPU time and report before/after. The backlog is ticked after merge, not here.
