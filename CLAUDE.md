# StatsBar — notes for working in this repo

## Build and test

```bash
./build_app.sh              # compile + bundle + sign + relaunch StatsBar.app
./build_app.sh --no-launch  # same, without relaunching (what CI runs)
./run_tests.sh              # unit tests — use this, NOT a bare `swift test`
python3 -m unittest discover -s Tests/cocobat   # cocobat.py's tests; run_tests.sh does not run them
```

There is no Xcode project and no SwiftPM app target. `build_app.sh` runs `swiftc -O` over every `.swift`
file under `Sources/` as a single module and links Sparkle. Only the Command Line Tools are needed; a full
Xcode install is not. `run_tests.sh` exists because SwiftPM cannot locate swift-testing under the CLT by
itself — its header explains the three flags. `Package.swift` is for tests only and `build_app.sh` never
reads it.

**Both scripts now work around macro plugins the CLT does not ship where the compiler looks.** The macOS
27 SDK makes `@State` and its siblings macros, and the plugin that expands them (`SwiftUIMacros`) comes
only with full Xcode — so on CLT 27 every file in `Sources/View` fails to compile, and so does a two-line
SwiftUI probe. `build_app.sh` detects that by compiling such a probe and falls back to the newest
installed SDK that can build one, which is why its output may say it is building against `MacOSX26.5.sdk`.
The same release moved `TestingMacros` into a `plugins/testing/` subdirectory the compiler does not
search, which broke `@Suite` and `@Test` in every test file; `run_tests.sh` names that directory when it
exists. Neither workaround is this repo's to remove — delete them when the CLT ships the plugins, not
before.

Tests use swift-testing (`import Testing`, `@Suite`, `@Test`, `#expect`), not XCTest — the CLT ships the
former and not the latter.

## Where new code goes

`Sources/` is split by layer: `Core` `Model` `Reader` `Support` `View` `App`.

**`Sources/Core` is the pure layer, and the only directory the tests compile.** No I/O and no live
objects: no SMC, IOKit, Mach or sysctl reads, no subprocesses, no `ObservableObject`. `run_tests.sh` greps
for violations and fails the run, so this is enforced rather than merely documented. SwiftUI value types
(`Color`) are fine.

New behaviour follows the memory path as its worked example:

1. `Reader/MemoryStats.swift` gathers the raw numbers (one `host_statistics64` call).
2. `Core/MemoryBuckets.swift` does the arithmetic on them — page counts in, buckets and fractions out.
3. `Model/MemoryInfo.swift` holds that value and adds read-only forwards, so ~20 call sites keep reading
   `info.free` rather than `info.buckets.free`.
4. `Tests/StatsBarCoreTests/MemoryBucketsTests.swift` pins it.

Arithmetic left inside a reader or a view cannot be reached by any test. Both of this repo's shipped
memory bugs lived in code shaped that way, and both printed believable gigabytes — nothing but a test
catches that class of defect. A new file in `Sources/Core` needs no manifest edit: the target is the
directory, not a file list.

## Conventions

- **Comments explain why, not what**, and at length where the reason isn't recoverable from the code —
  several files open with a header arguing for their own existence, and tests state the failure they
  guard against. Match that density; don't strip it.
- **Commit subjects** are `type(scope): imperative summary`; bodies are prose paragraphs wrapped at 94
  columns. No bullet lists or ASCII tables in commit bodies.
- **The app version lives only in `build_app.sh`** — bump both `CFBundleShortVersionString` and
  `CFBundleVersion`. Between releases the short version carries a `-SNAPSHOT` suffix; `CFBundleVersion`
  stays a plain numeric triple, because Sparkle compares that key against the appcast. Everything
  downstream now *derives* from those two lines rather than restating them: `build_dmg.sh` reads the
  bundle to name `StatsBar-v<version>.dmg`, and `update_appcast.sh` reads the DMG to fill in the appcast
  item. Don't reintroduce a second place to type a version.
- **Unsigned `-` traps in Swift; only `&-` wraps.** The app ships `-O`, not `-Ounchecked`, so those checks
  are in the release binary: guard any subtraction that could go negative, and don't describe the failure
  as "wrapping to a huge number" — it is a crash.
- **`Frameworks/` holds a signed Sparkle bundle.** It is gitignored and fetched by `fetch_sparkle.sh`.
  Don't `cd` into it (that breaks codesign paths) and don't commit it.

## Verifying a change

`./run_tests.sh` covers roughly one line in four — about 3,900 of the 14,100 under `Sources/` — so a green
suite says something about the arithmetic and nothing about the rest. Deliberately approximate:
the exact pair written here before ("541 of 8,139") was falsified two commits later by a new file in
`Sources/Core`, and shipped that way. Recount rather than trust it:

```bash
find Sources/Core -name '*.swift' -exec cat {} + | wc -l   # and the same over Sources/
```

For anything touching a reader, a view or the app shell, also compile the whole tree the way CI's build
job does. On a machine whose default SDK needs the SwiftUIMacros plugin — see the build note above — pass
the SDK `build_app.sh` reports falling back to, or this fails on `@State` in files you did not touch:

```bash
# A machine whose default SDK still works:
swiftc -parse-as-library -target "$(uname -m)-apple-macos13" -typecheck $(find Sources -name '*.swift') -F Frameworks
# CLT 27, where it does not — same command, naming the SDK build_app.sh falls back to:
swiftc -parse-as-library -target "$(uname -m)-apple-macos13" -sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk -typecheck $(find Sources -name '*.swift') -F Frameworks
```

When a change is *meant* to preserve behaviour, prove it rather than asserting it: copy the previous
implementation out of git into a throwaway file and run both against the same inputs — live readings for
the hardware paths, generated sequences for the stateful ones. That is how the `Sources/Core` extraction
was checked, and it is a different claim from "the tests still pass".

Two guards deserve a mutant before you trust a test of them: change the code so the guard no longer fires
and confirm the suite goes red. A guard tested only with inputs a weaker guard would also reject is not
tested.

## Cutting a release

`appcast.xml` is the one artifact that reaches every installed copy with nothing in front of it — CI
checks only that it parses and that the items up to v2.15.0 still require Apple silicon, not whether a
newly added item is right, no tag covers the commit that adds an item, and `SUFeedURL` serves it raw from
`main`. So the checks live in the scripts rather than in whoever is running them — now in
`scripts/release/` and in the two workflows that call them — and the order below is the order they expect.
Every change to `main` goes through a merged PR, the version bumps included:

1. Open a PR that sets both version keys in `build_app.sh` to the release number, and nothing else, then
   merge it. Only the short version ever carries the `-SNAPSHOT` suffix, so that is the only one losing
   anything.
2. Tag the merged commit on `main`: `git tag v<version> <sha> && git push origin v<version>`. The
   **Release** workflow (`.github/workflows/release.yml`) runs once you approve the `release`
   environment. It refuses a tag that `main` does not contain or that `build_app.sh` disagrees with
   (`check_release_tag.sh`). It then imports the signing identity, runs `build_dmg.sh`, compares the
   designated requirement with the last published release, and creates a **draft** release with the DMG.
3. Edit the draft's body, then Publish. The body is both the page the appcast's Changelog button opens and
   the item's `<description>`, so it must not be empty and must not contain `]]>`.
4. The **Appcast** workflow (`.github/workflows/appcast.yml`) runs on publish, once you approve the
   environment. It repeats the identity check, signs with the Sparkle key (checked against
   `SUPublicEDKey`), and opens PR `release/appcast-v<version>`. Merging that PR is what reaches users;
   until then the feed is untouched. One appcast PR at a time: merge or close the open one before
   publishing the next release, or the workflow refuses (two would splice the same line and conflict).
5. Open a PR that reopens the next `-SNAPSHOT`, and merge it.

**Secrets and environment.** The signing material lives as three secrets on the `release` environment, not
on any machine: `SIGN_CERT_P12_BASE64` (the `.p12`, exported with its private key from the machine holding
`StatsBar Local`, then base64-encoded), `SIGN_CERT_PASSWORD` (that `.p12`'s password), and `SPARKLE_ED_KEY`
(the contents of the file written by `.sparkle-tools/generate_keys -x <file>`). The environment needs a
required reviewer and deployment refs limited to tags `v*` and branch `main`; without those, any branch's
workflow on this public repository can read the secrets, so check both before trusting it. Add a tag
ruleset restricting who may create `v*` tags as well: GitHub runs the `release.yml` found at the tag, so a
`v*` tag on an unmerged commit can carry a copy with the workflow's own guards deleted, and the reviewer is
then the only thing in the way. The Appcast workflow opens its PR with the workflow token, so it needs the
repository setting "Allow GitHub Actions to create and approve pull requests" to be on. It was found off on
2026-12-24, so check it before a release: `gh api repos/{owner}/{repo}/actions/permissions/workflow` must
report `can_approve_pull_request_reviews` as `true`. The same switch also lets any workflow approve PRs,
which is the price of that. `gh workflow run release.yml --ref main` is the dry run: it builds, signs and
checks the identity without creating a release, and so proves the two code-signing secrets
(`SIGN_CERT_P12_BASE64`, `SIGN_CERT_PASSWORD`). It does not read `SPARKLE_ED_KEY` — that secret is first
used by `appcast.yml` after a release is published — so confirm its format (`sparkle_public_key.sh` accepts
only the single base64 line, not PEM) before the first real cut. To rerun after a failure, first delete what
the failed run left: the draft release, or the `release/appcast-v<version>` branch. The local
`./build_dmg.sh` still works for building and testing a DMG, but releases go through the workflows, so the
appcast is never spliced by hand.

**Keep signing with the stable identity.** Read off the shipped DMGs: v2.9.0, v2.9.1, v2.10.0 and v2.11.0
are `Signature=adhoc`; **v2.11.1 and v2.12.0 are `Authority=StatsBar Local`**. So the switch happened at
v2.11.1 and nobody recorded it. The identity *is* the TCC designated requirement, so reverting to ad-hoc
would reset Location and Bluetooth grants for everyone on either of those two releases. Which identity you
get is decided by whatever `security find-identity -p codesigning` matches for
`${STATSBAR_SIGN_IDENTITY:-StatsBar Local}` at build time — nothing in the repo pins it, which is why it
moved unnoticed, helped along by `build_dmg.sh` asserting "ad-hoc signed" unconditionally. It now reports
what it actually used. Both workflows now enforce this: `check_signing_continuity.sh` refuses any build
whose designated requirement differs from the last published release, which also catches a re-created
certificate with the same name.

**The version number is a judgement call, not a formula.** `-SNAPSHOT` names the next *planned* release, not
a commitment: `ee29c9a` dropped `2.12.0-SNAPSHOT` straight to `2.11.1` when the content turned out to be
fixes, and reopened the snapshot afterwards. Fixes-only ranges should do the same.
