// MemoryBucketsTests.swift — the RAM arithmetic, which is the only part of this repo with THREE
// shipped bugs in its history (62cf4f1, 827d7e7, and the carveout this file was extended for). All
// three printed believable gigabytes while being wrong, so the cases below are written to reproduce
// each one specifically rather than to describe the code.
//
// The first and third were the same mistake twice: Free was a REMAINDER, so it silently absorbed
// whatever the other buckets failed to name — the file cache the first time, macOS's firmware carveout
// the second. That is why the central assertion here is no longer "the buckets sum to the total", which
// was an algebraic identity of the remainder formula and could not fail for any input. It is that Free
// does not depend on the total at all.
//
// Two fixtures. `pages` is a synthetic machine whose page counts tile its installed RAM exactly, so
// every figure is a whole number of 16 KiB pages against a power-of-two total and the literals are
// exact. `m1Pro` is the machine the bug was reported on, page for page from vm_stat.

import Testing
@testable import StatsBarCore

@Suite("Memory buckets")
struct MemoryBucketsTests {

    static let sixteenGiB: UInt64 = 17_179_869_184
    static let kernelPage: UInt64 = 16_384   // Apple Silicon

    /// A plausible mid-session snapshot whose counts account for every page of the installed RAM —
    /// 418,576 + 100,000 + 50,000 + 300,000 + 180,000 = 1,048,576 = 16 GiB / 16 KiB. Chosen that way so
    /// `reserved` is zero here and the carveout cases below have to use a machine where it is not.
    static let pages = VMPageCounts(free: 418_576,
                                    speculative: 0,
                                    wired: 100_000,
                                    compressed: 50_000,
                                    internalPages: 300_000,
                                    purgeable: 20_000,
                                    external: 180_000)

    /// The reported 16 GiB M1 Pro, from its vm_stat. `free` is free_count, so it is the 3,747 pages
    /// vm_stat prints as free PLUS the 3,703 speculative ones the kernel folds into that field.
    static let m1Pro = VMPageCounts(free: 7_450,
                                    speculative: 3_703,
                                    wired: 155_882,
                                    compressed: 388_319,
                                    internalPages: 332_502,
                                    purgeable: 40,
                                    external: 128_499)

    static func snapshot(pageSize: UInt64 = kernelPage, swapUsed: UInt64 = 0) -> MemoryBuckets {
        MemoryBuckets.fromPages(installed: sixteenGiB, pages: pages,
                                pageSize: pageSize, swapUsed: swapUsed)
    }

    static var reported: MemoryBuckets {
        MemoryBuckets.fromPages(installed: sixteenGiB, pages: m1Pro, pageSize: kernelPage)
    }

    // MARK: The three bugs this file exists for

    @Test("reclaimable file pages land in Cached, not in Free — the 3.2 GB over-report")
    func cachedFilesAreNotCountedAsFree() {
        let b = Self.snapshot()
        // What 62cf4f1 did: subtract only `used` from the total, leaving every reclaimable file page
        // sitting in Free. The gap between that and the truth is the whole Cached bucket — 3.28 GB
        // here, the same order as the 3.2 GB measured on the real machine.
        // "Used" is spelled out rather than read from `used`, so this stays the bug's own arithmetic.
        let freeAsTheBugComputedIt = Self.sixteenGiB - (b.app + b.wired + b.compressed)
        #expect(b.free == 6_857_949_184)
        #expect(freeAsTheBugComputedIt - b.free == b.cached)
        #expect(b.cached == 3_276_800_000)
    }

    @Test("bucket sizes scale with the page size they are given")
    func pageSizeIsLoadBearing() {
        // 827d7e7: host_statistics64 counts KERNEL pages, but the code sized them with the PROCESS
        // page size. The two agree natively and differ 4× in a translated process, which under-reported
        // every bucket by 4× — visible only as "my Mac says it's using 2 GB".
        let kernel = Self.snapshot(pageSize: 16_384)
        let process = Self.snapshot(pageSize: 4_096)
        #expect(kernel.app == process.app * 4)
        #expect(kernel.wired == process.wired * 4)
        #expect(kernel.compressed == process.compressed * 4)
        #expect(kernel.cached == process.cached * 4)
        #expect(kernel.free == process.free * 4)
    }

    @Test("Free is a property of the page counts, never of the total it is compared against")
    func freeDoesNotDependOnInstalled() {
        // THE DEFECT, in one line. Free used to be `installed − used − cached`, so every byte of
        // hw.memsize that the VM does not account for landed in it. The page counts say the same thing
        // whichever total you hold them against, so Free must too — what changes instead is Reserved.
        // A scaling relation rather than a literal, the analogue of pageSizeIsLoadBearing.
        let onNameplate = MemoryBuckets.fromPages(installed: 17_179_869_184, pages: Self.m1Pro,
                                                  pageSize: Self.kernelPage)
        let onUsable = MemoryBuckets.fromPages(installed: 16_535_273_472, pages: Self.m1Pro,
                                               pageSize: Self.kernelPage)
        #expect(onNameplate.free == onUsable.free)
        #expect(onNameplate.total == onUsable.total)
        #expect(onNameplate.reserved - onUsable.reserved == 644_595_712)
    }

    @Test("the carveout is Reserved, not Free — the panel that read 0.66 GB free while swapping")
    func theCarveoutIsNotBankedInFree() {
        let b = Self.reported
        #expect(b.free == 61_390_848)          // 3,747 pages: 0.06 GB
        // What the panel printed for the same machine, and why the report said 0.66: the old formula,
        // reproduced here so the regression has a number attached rather than a description.
        let asShipped = b.installed - (b.app + b.wired + b.compressed) - b.cached
        #expect(asShipped == 710_639_616)      // 0.66 GB — 11.6x the truth
        #expect(asShipped - b.free == b.reserved)

        // Two-sided, not a literal difference: hw.memsize − hw.memsize_usable is 644,595,712 on this
        // machine, and a few hundred pages caught between queues during a non-atomic read land here
        // too — 284 of them, 4.4 MB, in this sample.
        #expect(b.reserved > 644_595_712)
        #expect(b.reserved < 644_595_712 + 16_777_216)
        #expect(b.app + b.wired + b.compressed + b.cached + b.free + b.reserved == b.installed)
        #expect(b.installed == Self.sixteenGiB)   // the headline still reads "16 GB"
    }

    @Test("speculative pages are counted once — in Cached Files, not also in Free")
    func speculativeIsNotDoubleCounted() {
        // The trap inside the fix. host_statistics64 reports free_count as vm_page_free_count +
        // speculative_count, and those same pages sit inside external_page_count. Taking free_count raw
        // would count them in both Free and Cached Files — 62cf4f1's shape, arrived at by a new route.
        // It is also why vm_stat and a naive reader disagree: vm_stat prints the subtraction already
        // done.
        let counts = VMPageCounts(free: 1_000, speculative: 400, external: 400)
        let b = MemoryBuckets.fromPages(installed: 1 << 30, pages: counts, pageSize: 4_096)
        #expect(b.free == 600 * 4_096)
        #expect(b.cached == 400 * 4_096)      // the speculative pages, here and only here
        #expect(Self.reported.free == UInt64(7_450 - 3_703) * Self.kernelPage)
    }

    // MARK: Used and Free, as Stats computes them

    @Test("Used is App + Wired + Compressed, as in Stats — no purgeable, no carveout")
    func usedIsAppWiredCompressed() {
        // The reported machine has both a carveout and purgeable pages, so a `used` that counted either
        // would miss these literals. 332,462 + 155,882 + 388,319 = 876,663 pages.
        let b = Self.reported
        #expect(b.used == 14_363_246_592)
        #expect(abs(b.usagePercent - 83.6051) < 0.0001)
        #expect(Self.snapshot().used == 7_045_120_000)   // 430,000 pages, purgeable left out
    }

    @Test("Free is everything Used is not — the cache and the carveout included")
    func availableIsInstalledMinusUsed() {
        #expect(Self.snapshot().available == 10_134_749_184)
        #expect(Self.reported.available == 2_816_622_592)
        for b in [Self.snapshot(), Self.reported] {
            #expect(b.used + b.available == b.installed)
            // What the ring's tooltip lists: the three parts that make up the Free row.
            #expect(b.available == b.cached + b.free + b.reserved)
        }
    }

    // MARK: Activity Monitor's Memory Used

    /// A 24 GiB Apple Silicon Mac, built from a vm_stat line recorded in the same second as an Activity
    /// Monitor screenshot. Arguments are GiB to two decimals, the precision they were logged at. `app`
    /// excludes purgeable and `free` excludes speculative, as vm_stat and the panel print them; the
    /// kernel's own fields include both, so they are added back here.
    static func matched24GiB(app: Double, wired: Double, compressed: Double, fileBacked: Double,
                             purgeable: Double, free: Double, speculative: Double) -> MemoryBuckets {
        func count(_ gib: Double) -> UInt32 { UInt32((gib * 1_073_741_824 / Double(kernelPage)).rounded()) }
        let counts = VMPageCounts(free: count(free) + count(speculative),
                                  speculative: count(speculative),
                                  wired: count(wired),
                                  compressed: count(compressed),
                                  internalPages: count(app) + count(purgeable),
                                  purgeable: count(purgeable),
                                  external: count(fileBacked))
        return MemoryBuckets.fromPages(installed: 25_769_803_776, pages: counts, pageSize: kernelPage)
    }

    @Test("Activity Monitor's Used matches its window — the panel that read 0.7 GB low")
    func activityMonitorUsedMatchesItsWindow() {
        // THE DEFECT: the figure labelled as Activity Monitor's was App + Wired + Compressed, which
        // leaves out the purgeable pages and the Reserved carveout. Activity Monitor counts both as
        // used: its figure is installed RAM minus file-backed minus free. The expected values are read
        // off its window, not derived here, and the percentage is that figure over the 24 GiB installed.
        //
        // The tolerance absorbs the two-decimal rounding of the inputs (0.04 GiB, or 0.17 points of 24
        // GiB) and is far below the 0.7 GiB being guarded against.
        let gib = 1_073_741_824.0

        let first = Self.matched24GiB(app: 10.07, wired: 3.34, compressed: 3.05, fileBacked: 4.70,
                                      purgeable: 0.20, free: 2.07, speculative: 0.01)
        #expect(abs(Double(first.activityMonitorUsed) / gib - 17.23) <= 0.04)
        #expect(abs(Double(first.activityMonitorUsed) / Double(first.installed) * 100 - 71.79) <= 0.17)

        let second = Self.matched24GiB(app: 9.68, wired: 3.51, compressed: 3.04, fileBacked: 4.62,
                                       purgeable: 0.13, free: 2.45, speculative: 0.03)
        #expect(abs(Double(second.activityMonitorUsed) / gib - 16.93) <= 0.04)
        #expect(abs(Double(second.activityMonitorUsed) / Double(second.installed) * 100 - 70.54) <= 0.17)
    }

    // MARK: Page counts → bytes

    @Test("each bucket is its page count times the page size")
    func bucketsConvertPagesToBytes() {
        let b = Self.snapshot()
        #expect(b.installed == Self.sixteenGiB)
        #expect(b.total == Self.sixteenGiB)      // this fixture's pages tile it exactly
        #expect(b.reserved == 0)
        #expect(b.wired == 1_638_400_000)        // 100_000 pages
        #expect(b.compressed == 819_200_000)     //  50_000 pages
        #expect(b.app == 4_587_520_000)          // 280_000 pages: internal minus purgeable
        #expect(b.cached == 3_276_800_000)       // 180_000 external + 20_000 purgeable
        #expect(b.free == 6_857_949_184)         // 418_576 pages, none of them speculative
        #expect(b.purgeable == 327_680_000)      //  20_000 pages
    }

    @Test("purgeable pages are counted exactly once — out of App, into Cached")
    func purgeableIsNotDoubleCounted() {
        // The subtlety that makes this arithmetic worth testing: purgeable is a SUBSET of internal, so
        // it must leave App Memory and reappear in Cached. App + Cached therefore accounts for internal
        // + external with nothing counted twice and nothing lost.
        let counts = VMPageCounts(free: 0, speculative: 0, internalPages: 100, purgeable: 40, external: 60)
        let b = MemoryBuckets.fromPages(installed: 1 << 30, pages: counts, pageSize: 4_096)
        #expect(b.app == 60 * 4_096)                          // 100 internal − 40 purgeable
        #expect(b.cached == (60 + 40) * 4_096)                // 60 external + the 40 purgeable
        #expect(b.app + b.cached == (100 + 60) * 4_096)
    }

    @Test("Activity Monitor's Used, file-backed and Free tile the installed RAM")
    func purgeableIsInBothUsedAndCached() {
        // Activity Monitor's overlap: adding its Used to all of Cached Files would count purgeable twice.
        for b in [Self.snapshot(), Self.reported] {
            #expect(b.activityMonitorUsed + (b.cached - b.purgeable) + b.free == b.installed)
        }
    }

    @Test("swap is carried through untouched")
    func swapPassesThrough() {
        #expect(Self.snapshot(swapUsed: 1_073_741_824).swapUsed == 1_073_741_824)
        #expect(Self.snapshot().swapUsed == 0)
    }

    // MARK: The subtractions that would trap

    @Test("App Memory clamps at zero rather than trapping when purgeable exceeds internal")
    func appMemoryDoesNotUnderflow() {
        // The counts aren't one atomic snapshot, so purgeable CAN briefly read higher than internal.
        // Unsigned `-` traps in Swift, so the unguarded subtraction is a crash rather than the 68 TB
        // App Memory figure ~4 billion wrapped pages would print.
        let counts = VMPageCounts(free: 0, speculative: 0, internalPages: 10, purgeable: 50)
        let b = MemoryBuckets.fromPages(installed: 1 << 30, pages: counts, pageSize: 4_096)
        #expect(b.app == 0)
        #expect(b.cached == 50 * 4_096)   // the purgeable pages still count as reclaimable
    }

    @Test("Free clamps at zero rather than trapping when speculative exceeds free_count")
    func freeDoesNotUnderflow() {
        // Same torn-read argument one bucket over, and new with this rewrite: speculative is a subset of
        // free_count within a single consistent snapshot, but the struct is not filled under a lock.
        let b = MemoryBuckets.fromPages(installed: 1 << 30,
                                        pages: VMPageCounts(free: 10, speculative: 50), pageSize: 4_096)
        #expect(b.free == 0)
    }

    @Test("Reserved clamps at zero when the buckets overlap past the nameplate")
    func reservedDoesNotUnderflow() {
        // A wired anonymous page is counted in both `wired` and `app`, so the buckets can edge past
        // installed. This is where the old Free clamp lived; the subtraction moved, the hazard did not.
        let b = MemoryBuckets(installed: 1000, app: 800, wired: 300, compressed: 0, cached: 100, free: 0)
        #expect(b.used == 1100)
        #expect(b.total == 1200)
        #expect(b.reserved == 0)
        #expect(b.usedFraction == 1)        // 1100 of 1000 installed, capped
        #expect(b.usagePercent == 100)
        #expect(b.available == 0)           // unsigned `-` would trap here
        // The boundary a weaker guard would also pass, which CLAUDE.md names as the untested case: a
        // machine with no carveout at all must leave nothing Reserved, not one byte of it.
        let exact = MemoryBuckets(installed: 1200, app: 800, wired: 300, compressed: 0, cached: 100, free: 0)
        #expect(exact.reserved == 0)
        #expect(exact.total == exact.installed)
        #expect(exact.available == 100)
    }

    // MARK: Fractions

    @Test("the ring's and the bar's fractions are shares of installed RAM")
    func fractionsAreShares() {
        let b = Self.snapshot()
        // Independent literals, not the code's own expression. `appFraction == Double(app)/Double(installed)`
        // is a tautology: it holds whatever `fraction(_:)` divides by, so it would also pass if every
        // fraction read the wrong bucket. All three segments are drawn by MemorySection from these, and
        // they are far enough apart (26.7 / 9.5 / 4.8 %) that a copy-paste picking the wrong field
        // fails loudly rather than shifting a band by a hair.
        #expect(abs(b.appFraction - 0.267029) < 1e-6)
        #expect(abs(b.wiredFraction - 0.095367) < 1e-6)
        #expect(abs(b.compressedFraction - 0.047684) < 1e-6)
        #expect(abs(b.usedFraction - 0.410080) < 1e-6)      // 430,000 of 1,048,576 pages
        #expect(abs(b.usagePercent - 41.0080) < 0.0001)
        // The ring's segments add up to the percentage in its middle. The reported machine, not the
        // fixture above: only a carveout tells the installed denominator from the managed one.
        let r = Self.reported
        #expect(abs(r.appFraction - 0.317060) < 1e-6)       // 332,462 of 1,048,576, not of 1,008,949
        #expect(abs(r.appFraction + r.wiredFraction + r.compressedFraction - r.usedFraction) < 1e-12)
    }

    @Test("the carveout is in Activity Monitor's Used, so there a machine with nothing left is full")
    func carveoutDoesNotCapActivityMonitorUsed() {
        // Leaving the carveout out of this figure while holding it against the nameplate capped it at
        // 96%. The usage percentage follows Stats now, which does leave it out: the carveout shows up
        // as part of Free there, and an exhausted 16 GiB machine reads 96% again. Every page the VM
        // manages is in use here, so that only the carveout is Reserved.
        let exhausted = MemoryBuckets.fromPages(
            installed: Self.sixteenGiB,
            pages: VMPageCounts(free: 0, speculative: 0, wired: 155_882, compressed: 388_319,
                                internalPages: 465_032, purgeable: 40, external: 0),
            pageSize: Self.kernelPage)
        #expect(exhausted.reserved == 644_595_712)    // the carveout and nothing else
        #expect(exhausted.activityMonitorUsed == exhausted.installed)
        #expect(abs(exhausted.usagePercent - 96.2441) < 0.0001)

        // The reported machine: 1,048,576 installed − 128,499 file-backed − 3,747 free = 916,330 pages.
        #expect(Self.reported.activityMonitorUsed == 15_013_150_720)
    }

    @Test("an unread machine yields zeroes instead of dividing by zero")
    func emptySnapshotIsSafe() {
        // installed == 0 is what a failed host_statistics64 leaves behind, and the views draw the ring
        // from these fractions before the first successful read lands.
        let b = MemoryBuckets()
        #expect(b.total == 0)
        #expect(b.reserved == 0)
        #expect(b.free == 0)
        #expect(b.available == 0)
        #expect(b.activityMonitorUsed == 0)
        #expect(b.usedFraction == 0)
        #expect(b.usagePercent == 0)
        #expect(b.appFraction == 0)
    }

    // MARK: The kernel's pressure figure

    @Test("memory pressure is 100 minus the kernel's free level, and absent without a sane one",
          arguments: [(nil, nil), (-1, nil), (0, 100), (84, 16), (100, 0), (101, nil)] as [(Int?, Int?)])
    func pressurePercentFromKernelLevel(level: Int?, percent: Int?) {
        #expect(memoryPressurePercent(freeLevel: level) == percent)
    }
}
