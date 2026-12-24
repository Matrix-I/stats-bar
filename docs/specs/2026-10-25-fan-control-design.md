# Fan control — design

Status: approved 2026-10-25. Implemented; hardware verification pending (see the last section).

## Goal

Let the user override the SMC's fan controller from the existing **🌀 Fans** section of the battery
popover, with three modes: **Auto**, **Max** and **Manual**. Today that section only reads the fans
(`SMC.readFans()` → `FanInfo` → `FanRow`); this adds the write side without changing what the rows
already show.

Out of scope: temperature → RPM curves, per-fan modes, remembering a manual setting across launches.

## User-facing behaviour

- A segmented control **Auto · Max · Manual** sits at the top of the Fans section and applies to every
  fan at once.
  - **Auto** hands control back to the SMC — the behaviour every Mac has today.
  - **Max** drives every fan to its own ceiling, `F<n>Mx` (5,779 and 6,241 rpm on the M1 Pro this was
    designed on — the two differ, which is why "max" is per fan and not a single number).
  - **Manual** adds a slider to each `FanRow`, ranging over that fan's own `F<n>Mn…F<n>Mx`. A command is
    sent when the slider is released, not on every drag tick. Manual ends when the Mac gets too hot, and
    cannot be chosen until it has cooled down (see "Heat limit"). It is also refused, with a line under
    the control, while a fan the Mac has cannot be read and has no speed chosen for it earlier, and while
    the number of fans cannot be read.
- The existing rows (actual RPM, range bar, percentage, `→ target` while ramping) are unchanged and keep
  reading live values, so the user sees the fan converge on what they asked for. When no fan can be read,
  the section stays with its control while the Mac says that it has fans, the mode is not Auto or there is
  a line under the control, and "The fan speeds cannot be read right now." replaces the rows, unless the
  line under the control says that already.
- Until the helper is installed the segmented control is replaced by an **"Enable fan control…"**
  button; when the installed helper's version differs from the bundled one it reads **"Update fan
  helper…"**. A failed command snaps the control back to Auto and shows a one-line error under it.
- Manual and Max last for the session only. Every launch starts in Auto and nothing is written to
  UserDefaults.

## Why a root daemon

Reading SMC keys needs no privilege, which is why the read-only section works today. Writing them
(`F<n>Md`, `F<n>Tg`, `Ftst`) is refused unless the caller is root. The app is signed with the
self-signed "StatsBar Local" identity, not a Developer ID, so `SMAppService.daemon` and `SMJobBless`
are not available to it. A LaunchDaemon installed once with an administrator prompt is; a setuid CLI
was rejected because nothing would put the fans back in Auto if the app crashed mid-override.

## Components

### 1. `Sources/Core/FanControl.swift` — pure, tested

The single definition of the wire protocol and the arithmetic, compiled into **both** the app and the
helper so the two cannot drift.

- `FanCommand`: `version`, `ping`, `set(fan: Int, rpm: Double)`, `max`, `auto`. `serialize()` produces
  one ASCII line; `parse(_:)` returns nil for anything malformed (unknown verb, wrong arity, negative or
  non-finite numbers, fan index outside `0..<64`).
- `FanReply`: `ok`, `version(String)`, `error(String)`, with the same parse/serialize pair.
- `clampedTarget(rpm:minimum:maximum:) -> Double?`: nil when the limits are unusable (`maximum <=
  minimum`, either non-finite or negative) or the request is non-finite; otherwise `rpm` clamped into
  `[minimum, maximum]`. Both the helper and the slider use it.
- `maxTargets(for:)`: the per-fan `F<n>Mx` list Max mode writes, skipping fans whose limits fail the
  clamp's checks.

### 2. `Helper/` — `local.statsbar.fanhelper`, runs as root

A separate directory so `build_app.sh`'s `find Sources` does not pull it into the app module.
`build_app.sh` gains a second `swiftc -O` over `Helper/*.swift` plus `Sources/Core/FanControl.swift`
and `Sources/Core/Fans.swift` (the helper's own state, in Core so that the tests can reach it), places
the binary in `StatsBar.app/Contents/Resources/`, and signs it with the same identity as the app.

- **SMC access.** Its own small reader/writer (`SMC_CMD_READ_KEYINFO`, `READ_BYTES`, `WRITE_BYTES = 6`).
  The app's `SMC` is `@MainActor`, read-only and tied to the app module, so it is not shared.
- **Write sequence** (Apple Silicon): `Ftst = 1` if the key exists, then `F<n>Md = 1`, then
  `F<n>Tg = rpm` as `flt `. Back to Auto: `F<n>Md = 0` for every fan, then `Ftst = 0`. Each key's
  layout is read with READ_KEYINFO before writing, and a write whose type/size does not match what the
  helper expects, or to a key without the SMC's writable attribute (0x40), is refused rather than
  attempted. Measured read-only on the M1 Pro: `F<n>Md` is `ui8 `/1 with attributes 0xd0, `F<n>Tg` is
  `flt `/4 with 0xd4, `F<n>Mn`/`F<n>Mx` are 0x84/0x85 (not writable), and `Ftst` does not exist.
- **Socket.** `/var/run/statsbar-fan.sock`, `chown`ed to the installing user's uid (passed to the helper
  as a launch argument in the plist) and `chmod 0600`. Every accepted connection is also checked with
  `getpeereid` against that uid, so another account on the Mac cannot drive the fans. One client at a
  time; a second connection is refused.
- **Protocol.** Line-based, one `FanCommand` per line, one `FanReply` per line back. `ping` answers
  `ok` while the helper holds a fan for the app, and otherwise one of two errors: the fixed "fans are
  back under automatic control", or "Still trying to return the fans…" with the reason while a fan
  refuses to go back. The app pings while it shows Max or Manual or knows of such a refusal, and once
  after wake and after each successful `version`.
- **Startup.** The helper restores Auto as soon as it starts, in case a previous instance died with
  fans in manual mode and launchd's `KeepAlive` is restarting it.

### 3. `Sources/Reader/FanController.swift` — app side

An `ObservableObject` owning the socket connection and the current mode (`auto`, `max`,
`manual([Int: Double])`). It sends commands off the main thread and publishes the result. While the
mode is not Auto, or a fan is known to be still going back, it sends `ping` every 2 s; in a plain Auto
it asks once after wake and after each successful `version`. It also exposes the helper state
(`notInstalled`, `outdated`, `ready`) that the view uses to pick the button or the segmented control.

### 4. `Sources/Support/FanHelperInstaller.swift`

Install, update and uninstall via one `osascript -e 'do shell script "…" with administrator
privileges'` each: copy the binary's bytes into a directory only root can enter, verify that copy, then
`launchctl bootout` the old job, move the copy to
`/Library/PrivilegedHelperTools/local.statsbar.fanhelper` and the plist to
`/Library/LaunchDaemons/local.statsbar.fanhelper.plist` (`RunAtLoad`, `KeepAlive`, the uid argument),
and `launchctl bootstrap system` it. The plist travels inside the script, and the copy must have the
code directory hash that `build_app.sh` linked into the app (`__TEXT,__fanhelper`), because any process
of the user can change the files in the bundle. The script and the plist are assembled in
`Sources/Core/FanHelperInstallScript.swift`, where the two layers of quoting between a bundle path and
the root shell are tested.

"Update fan helper…" is offered when the installed helper's **code directory hash** differs from
the one linked into the app, or when it reports a different protocol version. Not a byte comparison: the signature
embeds its signing time, so identical code signed twice differs byte-for-byte (measured: two builds,
different SHA-1, same cdhash).

### 5. View — `BatteryDetailView.swift`

`pinnedFans` gains the mode control (or the enable/update button) under its caption; `FanRow` gains an
optional slider shown only in Manual. The pinned-header height measurement already tracks whatever the
section renders, so the scroll cap needs no change.

## Fail-safe: every path ends in Auto

The helper returns all fans to Auto when any of these happens:

- the client connection closes (app quit, crash or `kill -9` — the kernel closes the socket);
- no command or `ping` arrives for 10 s (app hung with the socket still open);
- system sleep is about to happen (`IORegisterForSystemPower`, `kIOMessageSystemWillSleep`);
- the helper receives `SIGTERM` (uninstall, `launchctl bootout`, shutdown).

The app additionally sends `auto` on `applicationWillTerminate`, but nothing depends on it.

## Heat limit

A fan set to its minimum and forgotten would stay slow under full load: the app is alive, so its pings
keep the watchdog quiet. The app therefore ends Manual when `ProcessInfo.thermalState` is serious or
critical, and says so under the control.

- Max is not limited. It is the strongest cooling, and going back to Auto would make a hot Mac hotter.
- Choosing Manual or moving a slider while the Mac is that hot is refused for the same reason, and so is
  a Manual whose commands are answered only once the Mac is that hot.
- The control stays on Auto once the Mac has cooled down; the user chooses Manual again.
- The state is read on `thermalStateDidChangeNotification`, after wake and with every `ping`. The app
  decides (`Sources/Core/FanHeatLimit.swift`); the helper and the protocol know nothing of it.

## Testing and verification

- `Tests/StatsBarCoreTests/FanHelperInstallScriptTests.swift`: hostile bundle paths (quotes, `$(…)`,
  backticks, `; rm -rf ~;`) survive both quoting layers as inert text; mutant on the quote escape.
- `Tests/StatsBarCoreTests/FanControlTests.swift`: round-trip every command and reply; reject malformed
  lines; clamp below/inside/above range; nil for `max <= min`, NaN and negative limits. The clamp's
  limit guard gets a mutant (guard removed → suite must go red), per the repo convention.
- Whole-tree typecheck as in CLAUDE.md, plus a typecheck of the helper's own source set.
- On this M1 Pro, after the user installs the helper: set fan 1 to 3,000 rpm and watch `F0Ac` converge;
  switch to Max and watch both fans reach their `Mx`; `kill -9` the app and confirm `F0Md` reads 0
  within a few seconds; sleep the Mac in Manual and confirm Auto on wake.
- The install step needs `osascript` and an admin password, which the agent sandbox blocks; the user
  runs it.
