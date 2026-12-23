# Project review — backlog (2026-12-23)

Findings of a whole-project review of `main` at **af623ab** (v2.15.0 plus three
fixes): correctness, security, architecture, performance, features and docs. One
reviewer read the app, the fan helper, the release scripts and the workflows, then
reopened the code for each finding to disprove it. Ten candidates were dropped.
Nothing was run against the fan helper, the SMC, the network or the release
scripts.

**Next up:** SB-33 (updates on Intel Macs), then the improvements SB-10 and SB-11.

**State:** the review found 0 High, 8 Medium and 18 Low; work on them turned up 12
more, all Low. Fixed: 28. Closed as not a defect: 1. Open: 9, of which 4 are not
confirmed (SB-19, SB-29, SB-33, SB-34) and 4 are improvements (SB-10, SB-11, SB-15,
SB-26).

Line numbers refer to af623ab, to 50afb95 for SB-27 to SB-31, and to f530b8e from
SB-32 on.

## How to use

- Work from top to bottom. Tick an item when its fix is merged and verified, and
  add a line to the [Done log](#done-log).
- A bug fix starts with a failing regression test where the code can be tested.
- Reproduce first when the evidence is not **run**; close an item that does not
  reproduce instead of fixing it.
- Items marked **needs decision** wait for [Decisions](#decisions).

Effort: **S** one function or file, **M** several files or a design choice, **L**
cross-module. Severity: High / Medium / Low.
Evidence: **run** = the code or command was run outside the app; **code** = traced
in the source; **unconfirmed** = one link was not checked, and the item names it.

## Progress

| # | Group | Worst | Effort | Items | Done |
| --- | --- | --- | --- | --- | --- |
| 1 | Fan helper: root and fan safety | Medium | S-M | 9 | 8 |
| 2 | Work and requests nobody asked for | Medium | S-M | 4 | 2 |
| 3 | Updates and release | Medium | S-M | 6 | 4 |
| 4 | Wrong or missing readings | Medium | S-M | 6 | 4 |
| 5 | Interface | Low | S-M | 5 | 5 |
| 6 | Docs, scripts and structure | Low | S-M | 8 | 6 |

## Decisions

- [x] **D1** — SB-03: may Manual hold a fan at its minimum while the Mac is hot? No:
  back to Auto when `ProcessInfo.thermalState` is serious or critical, with the
  reason under the control. Max is not limited. Curves stay out of scope.
- [x] **D2** — SB-13: how should a background check announce an update? With a dot on
  the hub icon and a row in the hub. The window opens only on click and has "Skip
  this version".
- [x] **D3** — SB-09: when may `adb` run? Only while its result is visible, without a
  setting.
- [ ] **D4** — SB-15: accept the missing hardened runtime, or sign with
  `--options runtime` and a library-validation exception for Sparkle? Proposed:
  try it on a branch; accept it if Sparkle or the grants break.

## 1. Fan helper: root and fan safety

- [x] **SB-01** (Medium, M, code) — The install of the root helper trusted files that
  any process of the same user can change. Fixed in #15: the approved script carries
  the launchd job and the hash of the helper the app was built with.
- [x] **SB-02** (Medium, S, code) — A failed return to Auto was reported as success,
  and a fan could stay at a fixed speed while the app showed Auto. Fixed in #13: the
  helper retries until every fan is back, and the app says so meanwhile.
- [x] **SB-03** (Medium, M, code) — Manual had no temperature limit, so a fan set to
  its minimum and forgotten stayed there under full load. Fixed in #17, see D1.
- [x] **SB-04** (Low, S, run) — The helper died if the app was gone when it replied,
  and a client that never read could block it. Fixed in #22.
- [x] **SB-05** (Low, S, run) — The watchdog used the wall clock. Fixed in #23 with
  the system uptime.
- [x] **SB-06** (Low, S, run) — A fan mode chosen while another was under way could
  be lost. Fixed in #31: the mode chosen last wins.
- [x] **SB-07** (Low, S, run) — After a helper restart the popover offered to
  reinstall a healthy helper. Fixed in #32: the app connects again and asks once more.
- [x] **SB-32** (Low, S, run) — Manual could stay on screen with only one fan set, when
  a slider was moved right after the helper had gone back to Auto. Fixed in #36: every
  fan is sent each time.
- [ ] **SB-34** (Low, S, unconfirmed) — Manual may set only some of the fans:
  `readFans` stops at the first fan it cannot read (`Sources/Reader/SMC.swift:222`), and
  Manual is sent for the fans in that list. *Unconfirmed*: whether such a read fails on
  a real Mac. Fix: do not offer Manual while a fan is missing.

## 2. Work and requests nobody asked for

- [x] **SB-08** (Medium, S, code) — Every open of the hub or the Network popover sent
  three HTTPS requests and a ping burst, past the 5-minute limit. Fixed in #16: only
  the open Network popover asks, only its Refresh button skips the limit, and the
  address counts only for the network it was looked up on.
- [x] **SB-09** (Medium, S, code) — `adb` ran every 10 s all day, also with no phone
  and nothing on screen that shows one. Fixed in #14, see D3. The iPhone reader could
  also stop when its glyph and its alert are both off
  (`Sources/Reader/IOSDeviceReader.swift:36-51`); that is not done.
- [ ] **SB-10** (Low, M, code, cost not measured) — The hub runs every reader at full
  detail to show one line per metric: `ps` for CPU and memory, `nettop` each second,
  `system_profiler` for Bluetooth every 5 s, all CPU and GPU temperature sensors
  (`ControlCenterView.swift:236-251`, `CPUReader.swift:169-183`,
  `MemoryReader.swift:71`, `GPUReader.swift:99-105`, `NetworkReader.swift:119-120`).
  Measure it in Activity Monitor first. Fix: a third level, "summary", between closed
  and open.
- [ ] **SB-11** (Low, S, code, cost not measured) — The full SMC key list is read on
  the main thread twice, one IOKit call or more per key: at launch
  (`CPUReader.swift:81, 293-297`) and on the first GPU or hub open
  (`GPUReader.swift:31`). Fix: read it once and share it, off the main thread if it
  takes long.

## 3. Updates and release

- [x] **SB-12** (Medium, S, code) — Sparkle was downloaded without a checksum. Fixed
  in #12: a SHA-256 is pinned beside the version and checked before unpacking, also
  before `update_appcast.sh` uses the signing tools.
- [x] **SB-13** (Medium, S, code) — A background update check opened a window in the
  middle of the screen every 6 h. Fixed in #11, see D2.
- [x] **SB-14** (Low, S, code) — The build still said 2.15.0 after that release.
  Fixed in #25: 2.16.0-SNAPSHOT.
- [ ] **SB-15** (Low, M, code, **needs decision** D4) — The app is signed without the
  hardened runtime (`build_app.sh:206-208`). Another process of the same user can
  load a library into it and use its Location and Bluetooth grants, or its access to
  the fan helper. Fix: see D4.
- [x] **SB-30** (Low, S, code) — Closed, not a defect: Sparkle 2.9.4 calls
  `showUpdaterError` only once an update was shown (`SPUScheduledUpdateDriver.m:104`),
  so an error in a background check does not reach it.
- [ ] **SB-33** (Low, S, unconfirmed) — An Intel Mac with a self-built copy may be
  offered releases that cannot start there: they are for Apple silicon only, and
  `appcast.xml` does not say so. *Unconfirmed*: no Intel Mac was available. Fix: write
  the hardware requirement into the feed, if the Sparkle version in use reads it.

## 4. Wrong or missing readings

- [x] **SB-16** (Medium, M, run) — The network counters wrap at 4 GiB, which set the
  session totals back. Confirmed by a run: one interface had passed 8 GiB and the app
  read about 4. Fixed in #10: the counters come from `IFMIB_IFDATA`.
- [x] **SB-17** (Low, S, run) — The text of an error page could be shown as the
  public IP. Fixed in #24; the other half, an old address after a change of network,
  went with #16.
- [x] **SB-18** (Low, S, code) — Core clusters were named by position. Fixed in #30:
  the system's names are used. Not checked on a chip with Super and one other cluster.
- [ ] **SB-19** (Low, S, unconfirmed) — With several displays, a click on the menu
  bar of another display may open the wrong popover. The cursor position is
  converted through the window of one display
  (`Sources/App/StatsBarApp.swift:339-351`), and a position outside the item is
  clamped to the first or last segment (`Sources/Core/MenuBarLayout.swift:34-42`).
  Check by hand with two displays. Fix: take the window from the click event, or
  open the hub when the position is outside the button.
  Not reproduced on 2026-12-23 with one display. Needed: on two displays, compare the
  cursor position with the frames of the button's window and of the event's window.
- [x] **SB-28** (Low, S, run) — The session total could be wrong after an interface
  restarted its counters while nothing was polled. Fixed in #33.
- [ ] **SB-29** (Low, S, unconfirmed) — A detail popover opened from the hub may
  refresh too slowly. Except for the network reader, the hub's reports go to
  `setPanelOpen` (`Sources/Reader/MetricReader.swift:27`), so a "closed" from the hub
  that arrives after the popover's "open" would switch it off. *Unconfirmed*: the
  order of the two reports. Fix: keep the two states apart, as `NetworkReader` does.
  A probe on 2026-12-23 points to no defect, but could not make a popover the key
  window. To settle it: open the hub, click CPU, and see if the processes keep updating.

## 5. Interface

- [x] **SB-20** (Low, S, run) — "Play a sound with alerts" had no effect on normal
  notifications. Fixed in #20.
- [x] **SB-21** (Low, M, run) — VoiceOver missed much of the interface, and the
  menu-bar label said "charging" whenever the Mac was plugged in. Fixed in #35.
- [x] **SB-22** (Low, S, code) — "Launch at login" failed without a word. Fixed in
  #34: a line gives the reason, with a button to the settings for an approval.
- [x] **SB-23** (Low, S, run) — `cocobat.py --ios` ended in a traceback when the
  phone was locked. Fixed in #26.
- [x] **SB-37** (Low, S, run) — "Lost the connection to the fan helper." stayed under
  the fan control after the helper was ready again. Fixed in #40: it goes when the
  popover closes and the helper answers.

## 6. Docs, scripts and structure

- [x] **SB-24** (Low, S, code) — README was behind the code. Fixed in #29, with the
  fan helper and the outside services described.
- [x] **SB-25** (Low, S, code) — Stale comments. Fixed in #27.
- [ ] **SB-26** (Low, M, code) — Logic that no test reaches, against the rule in
  `CLAUDE.md`: the parsers for `dumpsys` output
  (`AndroidDeviceReader.swift:306-389`) and the frequency average
  (`Sources/Reader/CPUFrequency.swift:131-188`). The code that loads IOReport exists
  twice (`CPUFrequency.swift:70-84`, `GPUPowerMeter.swift:56-67`). Fix: move the
  parsers and the average to `Sources/Core`. The fan helper's state handling moved
  there with #13.
- [x] **SB-27** (Low, S, code) — The release script tests did not check `mktemp -d`.
  Fixed in #28.
- [x] **SB-31** (Low, S, run) — Two log lines used variable text as the format
  string. Fixed in #21.
- [x] **SB-35** (Low, S, run) — `cocobat.py --ios` ended in a traceback when
  `idevicediagnostics` succeeded with cut off or invalid output. Fixed in #38.
- [ ] **SB-38** (Low, S, run) — `cocobat.py --ios` ends in a traceback when a readable
  reply holds a value of the wrong type, for example a capacity sent as text. Not seen
  from a real phone. Fix: treat such a value as missing.
- [x] **SB-36** (Low, S, run) — `screeninfo.swift` printed a height cap the app no
  longer used. Fixed in #39: 0.9 of each screen.

## Ideas, not scheduled

- Show every connected iPhone or iPad; the card shows the first one on purpose
  (`BatteryDetailView.swift:345-348`).
- Fan speeds on Intel Macs: the older `fpe2` format is not decoded
  (`Sources/Reader/SMC.swift:144-151`).
- An Android battery temperature alert, since the value is already read.

## Done log

| Date | What | Result |
| --- | --- | --- |
| 2026-12-23 | SB-16 | #10 |
| 2026-12-23 | SB-13 | #11 |
| 2026-12-23 | SB-12 | #12 |
| 2026-12-23 | SB-02 | #13 |
| 2026-12-23 | SB-09 | #14 |
| 2026-12-23 | SB-01 | #15 |
| 2026-12-23 | SB-08 | #16 |
| 2026-12-23 | SB-03 | #17 |
| 2026-12-23 | SB-20 | #20 |
| 2026-12-23 | SB-31 | #21 |
| 2026-12-23 | SB-04 | #22 |
| 2026-12-23 | SB-05 | #23 |
| 2026-12-23 | SB-17 | #24 |
| 2026-12-23 | SB-14 | #25 |
| 2026-12-23 | SB-23 | #26 |
| 2026-12-23 | SB-25 | #27 |
| 2026-12-23 | SB-27 | #28 |
| 2026-12-23 | SB-24 | #29 |
| 2026-12-23 | SB-18 | #30 |
| 2026-12-23 | SB-06 | #31 |
| 2026-12-23 | SB-07 | #32 |
| 2026-12-23 | SB-28 | #33 |
| 2026-12-23 | SB-22 | #34 |
| 2026-12-23 | SB-21 | #35 |
| 2026-12-23 | SB-32 | #36 |
| 2026-12-23 | SB-30 | closed, not a defect |
| 2026-12-23 | SB-35 | #38 |
| 2026-12-23 | SB-36 | #39 |
| 2026-12-23 | SB-37 | #40 |

The first eight were checked together on the merged tree: 410 unit tests, 72 release
script tests, a build without warnings, and probes of the real readers and fan logic with
stand-ins for the network, `adb` and the SMC. No app, helper or fan was driven.

SB-04 to SB-31 were checked again on the merged tree at f530b8e: 460 unit tests, 72
release script tests, a build without warnings, and 14 acceptance criteria with the
same kind of stand-ins. SB-32 was checked on top of them: 465 unit tests and the fan
probes. SB-35 to SB-37 were checked at 3a1563b: 469 unit tests and 5 acceptance
criteria. No app, installed helper or fan was driven.
