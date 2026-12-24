# Project review — backlog (2026-12-23)

Findings of a whole-project review of `main` at **af623ab** (v2.15.0 plus three
fixes): correctness, security, architecture, performance, features and docs. One
reviewer read the app, the fan helper, the release scripts and the workflows, then
reopened the code for each finding to disprove it. Ten candidates were dropped.
Nothing was run against the fan helper, the SMC, the network or the release
scripts.

**Next up:** nothing. Every item is fixed or closed.

**State:** the review found 0 High, 8 Medium and 18 Low; work on them turned up 22
more, all Low. Fixed: 43. Closed without a fix: 5 (SB-11, SB-15, SB-30, SB-42, SB-48).
Open: 0. SB-19 and SB-29 were fixed without being seen in the running app.

Line numbers refer to af623ab, to 50afb95 for SB-27 to SB-31, to f530b8e for SB-32 to
SB-38, to 2b0fbad for SB-39 to SB-46, to 47d9d87 for SB-47, and to fa399b6 for SB-48.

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
| 1 | Fan helper: root and fan safety | Medium | S-M | 11 | 11 |
| 2 | Work and requests nobody asked for | Medium | S-M | 5 | 5 |
| 3 | Updates and release | Medium | S-M | 6 | 6 |
| 4 | Wrong or missing readings | Medium | S-M | 10 | 10 |
| 5 | Interface | Low | S-M | 5 | 5 |
| 6 | Docs, scripts and structure | Low | S-M | 11 | 11 |

## Decisions

- [x] **D1** — SB-03: may Manual hold a fan at its minimum while the Mac is hot? No:
  back to Auto when `ProcessInfo.thermalState` is serious or critical, with the
  reason under the control. Max is not limited. Curves stay out of scope.
- [x] **D2** — SB-13: how should a background check announce an update? With a dot on
  the hub icon and a row in the hub. The window opens only on click and has "Skip
  this version".
- [x] **D3** — SB-09: when may `adb` run? Only while its result is visible, without a
  setting.
- [x] **D4** — SB-15: accept the missing hardened runtime, or sign with
  `--options runtime` and a library-validation exception for Sparkle? Accept it for
  now. The effect on the Location and Bluetooth grants cannot be checked on the
  development Mac, which has no `StatsBar Local` identity.
- [x] **D5** — SB-11: close it, now that the cost is measured? Yes: each read is shorter
  than one frame.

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
- [x] **SB-34** (Low, S, unconfirmed) — Manual could set only some of the fans, because
  the list of fans stops at the first one that cannot be read. Fixed in #43: Manual is
  refused, with a line under the control, when a fan has neither a reading nor a speed
  chosen earlier, or when the number of fans cannot be read. Reproduced with stand-ins
  for the SMC only; no failed read was seen on a real Mac.
- [x] **SB-42** (Low, S, unconfirmed) — Closed without a fix, not needed. Max skips a fan
  whose limits cannot be read and the control still shows Max. The approved design says
  that Max skips a fan without usable limits (`docs/specs/2026-10-25-fan-control-design.md`),
  and refusing Max would leave a Mac with one such fan with less cooling.
- [x] **SB-43** (Low, S, unconfirmed) — If the first fan could not be read, the whole Fans
  section went, with the way back to Auto. Fixed in #55: it stays while the Mac says it has
  fans, the mode is not Auto, or there is a message. Manual without any fan to send to is
  refused. Reproduced with stand-ins for the SMC only. When the number of fans cannot be
  read either, choosing Auto still hides the section until the helper has answered.

## 2. Work and requests nobody asked for

- [x] **SB-08** (Medium, S, code) — Every open of the hub or the Network popover sent
  three HTTPS requests and a ping burst, past the 5-minute limit. Fixed in #16: only
  the open Network popover asks, only its Refresh button skips the limit, and the
  address counts only for the network it was looked up on.
- [x] **SB-09** (Medium, S, code) — `adb` ran every 10 s all day, also with no phone
  and nothing on screen that shows one. Fixed in #14, see D3. The iPhone reader could
  also stop when its glyph and its alert are both off
  (`Sources/Reader/IOSDeviceReader.swift:36-51`); that is not done.
- [x] **SB-10** (Low, M, run) — The hub ran every reader at full detail to show one line
  per metric. Fixed in #48: CPU, memory and network read their details, with `ps` and
  `nettop`, only while their own popover is open. Measured on an M6 Mac mini with the real
  readers outside the app, Bluetooth not included: from 41-48 to 4-5 ms of CPU time per
  second with the hub open. A detail opened from the hub can show old values, or none,
  until its first read lands. Not tried in the app, nor on a Mac with a battery.
- [x] **SB-11** (Low, S, run) — Closed without a fix, see D5. The full SMC key list is
  read on the main thread twice, at launch (`CPUReader.swift:81, 293-297`) and on the
  first GPU or hub open (`GPUReader.swift:31`). Measured on 2026-12-24 on an M6 Mac mini:
  4 to 9 ms for 2,066 keys, less than one frame. Not measured right after a restart or on
  an Intel Mac; reopen it if either turns out slow.
- [x] **SB-47** (Low, M, run) — A popover that was opened once was drawn again on every
  reading after it was closed. Fixed in #50: its view leaves the window on close and comes
  back on open. In a test harness on an M6 Mac mini, seven popovers opened and closed cost
  6 ms of CPU time per second instead of 28 to 30. Not measured in the app.

## 3. Updates and release

- [x] **SB-12** (Medium, S, code) — Sparkle was downloaded without a checksum. Fixed
  in #12: a SHA-256 is pinned beside the version and checked before unpacking, also
  before `update_appcast.sh` uses the signing tools.
- [x] **SB-13** (Medium, S, code) — A background update check opened a window in the
  middle of the screen every 6 h. Fixed in #11, see D2.
- [x] **SB-14** (Low, S, code) — The build still said 2.15.0 after that release.
  Fixed in #25: 2.16.0-SNAPSHOT.
- [x] **SB-15** (Low, M, code) — Closed without a fix, see D4. The app is signed without the
  hardened runtime, so another process of the same user can load a library into it and use
  its grants, or its access to the fan helper. Tried on 2026-12-24 with a small ad-hoc signed
  program: with the hardened runtime Sparkle loads only with the library-validation
  exception, and a library injected through the environment is then ignored. To reopen it,
  test a build signed with `StatsBar Local` on a Mac that has granted Location and
  Bluetooth.
- [x] **SB-30** (Low, S, code) — Closed, not a defect: Sparkle 2.9.4 calls
  `showUpdaterError` only once an update was shown (`SPUScheduledUpdateDriver.m:104`),
  so an error in a background check does not reach it.
- [x] **SB-33** (Low, S, run) — An Intel Mac with a self-built copy was offered releases
  that cannot start there. Confirmed with the bundled Sparkle on a simulated Intel Mac.
  Fixed in #42: all 21 items of the feed require Apple silicon, `update_appcast.sh`
  writes that for new ones, and the update window says why a newer version cannot be
  installed. Not checked on a real Intel Mac.

## 4. Wrong or missing readings

- [x] **SB-16** (Medium, M, run) — The network counters wrap at 4 GiB, which set the
  session totals back. Confirmed by a run: one interface had passed 8 GiB and the app
  read about 4. Fixed in #10: the counters come from `IFMIB_IFDATA`.
- [x] **SB-17** (Low, S, run) — The text of an error page could be shown as the
  public IP. Fixed in #24; the other half, an old address after a change of network,
  went with #16.
- [x] **SB-18** (Low, S, code) — Core clusters were named by position. Fixed in #30:
  the system's names are used. Not checked on a chip with Super and one other cluster.
- [x] **SB-19** (Low, S, unconfirmed) — With several displays, a click on the menu bar of
  another display could open the wrong popover. Fixed in #56: such a click opens the Control
  Center. Never tried with two displays. With two displays of the same width stacked in
  line, such a click could open the right popover by luck; it no longer does.
- [x] **SB-28** (Low, S, run) — The session total could be wrong after an interface
  restarted its counters while nothing was polled. Fixed in #33.
- [x] **SB-29** (Low, S, unconfirmed) — A GPU, battery or Bluetooth popover opened from the
  hub could stop refreshing at its live rate. Fixed in #56: the readers keep the hub and the
  popover apart, as the others do. In a harness with the real readers, polling stopped too
  early in four of six orders of opening and closing before, and in none after. Which order
  macOS produces is still not known.
- [x] **SB-39** (Low, S, run) — A phone that `adb` may not open was shown as "Device is no".
  Fixed in #53: the card says that adb is not allowed to open the device, and what to try.
  Not checked with a real phone; the state is probably rare on macOS.
- [x] **SB-40** (Low, S, run) — A huge battery `level` from `dumpsys` stopped the app. Fixed
  in #51: a level outside the scale counts as missing. Not seen from a real phone.
- [x] **SB-41** (Low, S, run) — With two keys that mention "cycle" in `dumpsys battery`, the
  cycle count changed from run to run. Fixed in #53: a key that also mentions "count" comes
  first, then alphabetical order. Not seen from a real phone.
- [x] **SB-48** (Low, S, run) — Closed without a fix, not needed. Found while fixing SB-40:
  the byte counts of two `nettop` rows with one pid would overflow and stop the app
  (`Sources/Core/NettopOutput.swift:75-76`). It takes more than 18 billion GB, and `nettop`
  prints one row per process.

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
- [x] **SB-26** (Low, M, code) — The parsers for `dumpsys` output and the frequency
  average were out of reach of the tests, and IOReport was loaded in two places. Fixed in
  #44: both are in `Sources/Core`, with one loader for IOReport. Old and new code gave the
  same results on generated and recorded input. Not checked with a real Android phone.
- [x] **SB-27** (Low, S, code) — The release script tests did not check `mktemp -d`.
  Fixed in #28.
- [x] **SB-31** (Low, S, run) — Two log lines used variable text as the format
  string. Fixed in #21.
- [x] **SB-35** (Low, S, run) — `cocobat.py --ios` ended in a traceback when
  `idevicediagnostics` succeeded with cut off or invalid output. Fixed in #38.
- [x] **SB-38** (Low, S, run) — `cocobat.py --ios` ended in a traceback when a readable
  reply held a value of the wrong type. Fixed in #45: such a value counts as missing.
- [x] **SB-44** (Low, S, run) — `cocobat.py` for the Mac's own battery ended in a traceback on
  a value of the wrong type from `ioreg`. Fixed in #54, as in SB-38. Not seen on a real Mac.
- [x] **SB-45** (Low, S, code) — The Python tests ran neither in CI nor in `run_tests.sh`.
  Fixed in #52: they are a step of CI. Requiring CI's checks on `main` was left out on
  purpose: PRs here are merged after local tests.
- [x] **SB-46** (Low, S, code) — Stale statements in `build_dmg.sh`, `CLAUDE.md` and
  `README.md`. Fixed in #52. The setting that lets GitHub Actions create pull requests was
  still off on 2026-12-24; the Appcast workflow needs it for the next release.
- [x] **SB-36** (Low, S, run) — `screeninfo.swift` printed a height cap the app no
  longer used. Fixed in #39: 0.9 of each screen.

## Ideas, not scheduled

- Show every connected iPhone or iPad; the card shows the first one on purpose
  (`BatteryDetailView.swift:345-348`).
- Fan speeds on Intel Macs: the older `fpe2` format is not decoded
  (`Sources/Reader/SMC.swift:144-151`).
- An Android battery temperature alert, since the value is already read.
- An Android phone without a serial number: adb prints "(no serial number)" and the card
  reads "Device is serial" (`Sources/Core/AndroidDumpsys.swift`).
- A minimum interval between two GPU power samples: a tick just after opening can show a
  wrong figure for up to a second (`Sources/Reader/GPUPowerMeter.swift`).
- `cocobat.py` on a Mac without a battery says "only works on macOS" when `ioreg` prints
  nothing, and does not correct a negative battery temperature.
- Print `lipo`'s own error when `update_appcast.sh` cannot read the architecture of a
  build.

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
| 2026-12-24 | SB-33 | #42 |
| 2026-12-24 | SB-34 | #43 |
| 2026-12-24 | SB-26 | #44 |
| 2026-12-24 | SB-38 | #45 |
| 2026-12-24 | SB-11 | closed, cost too small to matter |
| 2026-12-24 | SB-10 | #48 |
| 2026-12-24 | SB-47 | #50 |
| 2026-12-24 | SB-40 | #51 |
| 2026-12-24 | SB-45, SB-46 | #52 |
| 2026-12-24 | SB-39, SB-41 | #53 |
| 2026-12-24 | SB-44 | #54 |
| 2026-12-24 | SB-43 | #55 |
| 2026-12-24 | SB-19, SB-29 | #56 |
| 2026-12-24 | SB-15 | closed, see D4 |
| 2026-12-24 | SB-42 | closed, the design asks for it |
| 2026-12-24 | SB-48 | closed, cannot happen in practice |

The first eight were checked together on the merged tree: 410 unit tests, 72 release
script tests, a build without warnings, and probes of the real readers and fan logic with
stand-ins for the network, `adb` and the SMC. No app, helper or fan was driven.

SB-04 to SB-31 were checked again on the merged tree at f530b8e: 460 unit tests, 72
release script tests, a build without warnings, and 14 acceptance criteria with the
same kind of stand-ins. SB-32 was checked on top of them: 465 unit tests and the fan
probes. SB-35 to SB-37 were checked at 3a1563b: 469 unit tests and 5 acceptance
criteria. No app, installed helper or fan was driven.

SB-26, SB-33, SB-34 and SB-38 were checked together at 2b0fbad: 512 unit tests, 76
release script tests, 11 Python tests, a type check of the whole tree and a build without
warnings, all on a local Mac because CI had not run yet. Their flows were run with
stand-ins on each branch before the merge. No installed helper, fan or phone was driven.

SB-10 was checked at 47d9d87: 517 unit tests, 76 release script tests, 11 Python tests and
a build without warnings, on a local Mac because CI had not run yet. Eight orders of opening
and closing the hub and the popovers were run with the real readers before the merge.

The changes of #53 to #56 were tested together: 540 unit tests, 26 Python tests, the release
script tests and a build without warnings, on a local Mac and without waiting for CI. The
flows were run with stand-ins for `adb`, `ioreg` and the SMC, and with the real GPU and
battery readers. The app itself was not opened, and no phone, installed helper or fan was
driven.
