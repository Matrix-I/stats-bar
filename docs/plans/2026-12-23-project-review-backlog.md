# Project review — backlog (2026-12-23)

Findings of a whole-project review of `main` at **af623ab** (v2.15.0 plus three
fixes): correctness, security, architecture, performance, features and docs. One
reviewer read the app, the fan helper, the release scripts and the workflows, then
reopened the code for each finding to disprove it. Ten candidates were dropped.
Nothing was run against the fan helper, the SMC, the network or the release
scripts.

**Next up:** SB-06 (fan mode changes in quick succession), then SB-04 (SIGPIPE).

**State:** the review found 0 High, 8 Medium and 18 Low. All 8 Medium are fixed
(#10 to #17). Work on them turned up 5 more, SB-27 to SB-31. Open: 23 Low.

Line numbers refer to af623ab, and to 50afb95 for SB-27 to SB-31.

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
| 1 | Fan helper: root and fan safety | Medium | S-M | 7 | 3 |
| 2 | Work and requests nobody asked for | Medium | S-M | 4 | 2 |
| 3 | Updates and release | Medium | S-M | 5 | 2 |
| 4 | Wrong or missing readings | Medium | S-M | 6 | 1 |
| 5 | Interface | Low | S-M | 4 | 0 |
| 6 | Docs, scripts and structure | Low | S-M | 5 | 0 |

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
- [ ] **SB-04** (Low, S, run for the signal, code for the helper) — The helper dies
  if the app is gone when it replies. Nothing ignores SIGPIPE and the accepted
  socket has no `SO_NOSIGPIPE` (`Helper/main.swift:87-90, 152-176`); a write to a
  closed local socket ended a test process with signal 13. launchd restarts the
  helper and startup restores Auto, so the effect is a short time with the fans
  still overridden. Fix: `signal(SIGPIPE, SIG_IGN)`, and set a send timeout so that
  a client that stops reading cannot block the queue the watchdog runs on.
- [ ] **SB-05** (Low, S, code) — The watchdog uses the wall clock.
  `Date().timeIntervalSince(lastSeen)` (`Helper/main.swift:52, 82, 185`) grows too
  slowly when the clock is set back, so a hung app can hold the fans longer than
  10 s. Fix: `DispatchTime.now().uptimeNanoseconds`.
- [ ] **SB-06** (Low, S, code) — Clicking Auto while a command is on its way can be
  lost. `setMode` compares with the last confirmed mode
  (`Sources/Reader/FanController.swift:73`), so Auto is ignored while Max is
  pending. While Manual is being sent to two fans, Auto lands between the two `set`
  commands, and the control ends in Manual with fan 0 on Auto (`:129-143, 178-188`).
  A late answer to Manual can also replace a Max chosen after it. Fix: keep the
  requested mode, and drop replies that belong to an older request.
- [ ] **SB-07** (Low, S, code) — After a helper restart, the first popover open
  offers "Reinstall fan helper…" for a healthy helper. The app's old socket fails
  once and is closed, but the command is not sent again
  (`FanController.swift:214-231`; `Sources/View/BatteryDetailView.swift:704-706`).
  Reinstalling asks for an administrator password that is not needed. Fix: reconnect
  and retry `version` once when the socket was already open.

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
- [ ] **SB-14** (Low, S, code) — `build_app.sh:126-127` still says 2.15.0 although
  v2.15.0 is released and three fixes were merged after it (327b3fe, f3985a1,
  af623ab). Step 5 of "Cutting a release" was missed. A local build cannot be told
  from the release, and Sparkle will not offer it the real 2.15.0. Fix: open the
  `-SNAPSHOT` PR, and consider a CI warning when the version equals the newest
  appcast item.
- [ ] **SB-15** (Low, M, code, **needs decision** D4) — The app is signed without the
  hardened runtime (`build_app.sh:206-208`). Another process of the same user can
  load a library into it and use its Location and Bluetooth grants, or its access to
  the fan helper. Fix: see D4.
- [ ] **SB-30** (Low, S, unconfirmed) — An error in a background update check may
  still open the window: `showUpdaterError` does not look at who started the check
  (`Sources/Support/UpdateUserDriver.swift:356-363`). *Unconfirmed*: whether Sparkle
  calls it for scheduled checks. Fix: answer quietly unless the user started it.

## 4. Wrong or missing readings

- [x] **SB-16** (Medium, M, run) — The network counters wrap at 4 GiB, which set the
  session totals back. Confirmed by a run: one interface had passed 8 GiB and the app
  read about 4. Fixed in #10: the counters come from `IFMIB_IFDATA`.
- [ ] **SB-17** (Low, S, code) — The public IP can be wrong. `PublicIP.swift:43-48`
  ignores the HTTP status, so the body of an error page is shown as the address; the
  country has a check (`:64`), the addresses do not. Fix: require status 200 and a
  valid address. The other half, an old address after a change of network, went with
  #16.
- [ ] **SB-18** (Low, S, unconfirmed) — A chip with only Super and Performance cores
  would show them as Performance and Efficiency: two levels always get those names
  (`Sources/Reader/CPUReader.swift:68-79`). The system publishes the names; on this
  M6 `hw.perflevel0.name` is "Super" and `hw.perflevel2.name` is "Efficiency".
  *Unconfirmed*: no two-level Mac with Super cores was available. Fix: map by
  `hw.perflevelN.name`, and fall back to the position.
- [ ] **SB-19** (Low, S, unconfirmed) — With several displays, a click on the menu
  bar of another display may open the wrong popover. The cursor position is
  converted through the window of one display
  (`Sources/App/StatsBarApp.swift:339-351`), and a position outside the item is
  clamped to the first or last segment (`Sources/Core/MenuBarLayout.swift:34-42`).
  Check by hand with two displays. Fix: take the window from the click event, or
  open the hub when the position is outside the button.
- [ ] **SB-28** (Low, S, code) — The session total can be wrong after an interface
  restarts its counters while nothing is polled. A restart is noticed only when a
  counter is below its baseline (`Sources/Core/ThroughputTracker.swift:80-84`); one
  that has already passed it again is not. Fix: compare with the last sample too.
- [ ] **SB-29** (Low, S, unconfirmed) — A detail popover opened from the hub may
  refresh too slowly. Except for the network reader, the hub's reports go to
  `setPanelOpen` (`Sources/Reader/MetricReader.swift:27`), so a "closed" from the hub
  that arrives after the popover's "open" would switch it off. *Unconfirmed*: the
  order of the two reports. Fix: keep the two states apart, as `NetworkReader` does.

## 5. Interface

- [ ] **SB-20** (Low, S, code) — "Play a sound with alerts" has no effect on normal
  notifications: they always use the default sound
  (`Sources/Support/TemperatureAlerter.swift:103`), and only the fallback window
  reads the switch (`:57-62`). A user who turns it off still hears the alert
  (`Sources/View/BatteryDetailView.swift:541-543`). Fix: set `content.sound` from
  the switch.
- [ ] **SB-21** (Low, M, code) — VoiceOver misses much of the interface.
  `Sources/View` has no accessibility label or value: the "show more" button is an
  icon only (`BatteryDetailView.swift:613-633`), and the fan slider (`:748-770`), the
  rings, bars and history chart (`Sources/View/Components.swift:6, 61, 234`) have no
  name or value. The menu-bar label says "charging" whenever the Mac is plugged in,
  also when it is full or on hold (`StatsBarApp.swift:501`). Fix: labels and values
  in the shared components, and use the real charging state.
- [ ] **SB-22** (Low, S, code) — "Launch at login" fails without a word. An error, or
  a login item that needs approval, is only logged and the switch jumps back
  (`Sources/Support/LoginItem.swift:15-33`, `ControlCenterView.swift:84-85`). Fix:
  for `.requiresApproval`, show one line and a button to the Login Items settings.
- [ ] **SB-23** (Low, S, run) — `cocobat.py --ios` ends in a Python traceback when the
  phone is locked. `run()` returns empty bytes instead of raising, so the "unlock the
  device" message is never reached and `plistlib.loads(b"")` raises
  `InvalidFileException` (`cocobat.py:38-44, 212-221`; reproduced with stub
  tools). Fix: check for empty output.

## 6. Docs, scripts and structure

- [ ] **SB-24** (Low, S, code) — README is behind the code:
  - It says no part needs root (`README.md:4`) and does not explain the optional fan
    helper: that it runs as root, asks for a password, and how to remove it. Moving
    the app to the Trash leaves the helper running as root; only "Remove fan
    helper…" removes it.
  - It does not name the outside services: ipify, ipinfo and a ping to 1.1.1.1.
    `NetworkReader.swift:7` calls the public IP "the sole outbound call".
  - It says Android has no temperature (`:87`); the app shows it
    (`Sources/View/AndroidDeviceSection.swift:81-83`).
  - It says the tests cover one line in eight (`:157`); today it is 2,518 of 12,226,
    about one in five, as `CLAUDE.md` says.
  - The `update_appcast.sh` row (`:24`) describes the old keychain flow.
  - Releases are built for the runner's own architecture (`build_app.sh:35`,
    `release.yml:39`), so probably for Apple silicon only; README does not say so.
    *Unconfirmed*: no released DMG was opened.
- [ ] **SB-25** (Low, S, code) — Stale comments: `Sources/Model/MemoryInfo.swift:10`
  says the number comes from `ps rss`; `Sources/View/AppKitBridges.swift:43` and
  `screeninfo.swift:25` say 80% of the screen, but the app uses 0.9
  (`BatteryDetailView.swift:80`).
- [ ] **SB-26** (Low, M, code) — Logic that no test reaches, against the rule in
  `CLAUDE.md`: the parsers for `dumpsys` output
  (`AndroidDeviceReader.swift:306-389`) and the frequency average
  (`Sources/Reader/CPUFrequency.swift:131-188`). The code that loads IOReport exists
  twice (`CPUFrequency.swift:70-84`, `GPUPowerMeter.swift:56-67`). Fix: move the
  parsers and the average to `Sources/Core`. The fan helper's state handling moved
  there with #13.
- [ ] **SB-27** (Low, S, code) — `scripts/release/test.sh:18` does not check
  `mktemp -d`, and the script runs without `set -e`. If it fails, `WORK` is empty and
  the fixtures go to paths at `/`. Fix: stop when it fails.
- [ ] **SB-31** (Low, S, code) — Two log lines use variable text as the format string
  (`Sources/Support/LoginItem.swift:31`, `Sources/Support/Updater.swift:43`), so a
  `%` in it garbles the message. Fix: `NSLog("%@", ...)`.

## Not reviewed or measured

- The running app, also with the fixes: no popover, VoiceOver, display or sleep/wake
  test was made.
- Fan control on real hardware. Nothing was written to the SMC.
- CPU, memory and energy use. `ps` and `nettop` are blocked in the sandbox.
- The release, signing and appcast scripts and workflows: read, not run, apart from
  `scripts/release/test.sh`. The GitHub environment, rulesets and secrets were not
  checked.
- Intel Macs, laptops with fans, chips with two core levels, and macOS 13 to 26.
- Sparkle's own code; its behaviour is taken from its documented contract.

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

All eight were checked together on the merged tree: 410 unit tests, 72 release script
tests, a build without warnings, and probes of the real readers and fan logic with
stand-ins for the network, `adb` and the SMC. No app, helper or fan was driven.
