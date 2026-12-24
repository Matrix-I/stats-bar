// UpdateAnnouncementTests.swift — a scheduled check must never put a window up by itself. Before this
// policy existed it opened a floating, focus-taking window with Install as the default button every
// six hours, so a Return typed into another app could install and relaunch.

import Testing
@testable import StatsBarCore

@Suite("Update announcement")
struct UpdateAnnouncementTests {
    private let old = AnnouncedUpdate(version: "v2.16.0", isCritical: false)
    private let new = AnnouncedUpdate(version: "v2.17.0", isCritical: false)
    private let critical = AnnouncedUpdate(version: "v2.17.0", isCritical: true)

    private func found(_ update: AnnouncedUpdate, informationOnly: Bool = false) -> UpdateCheckResult {
        .found(update, informationOnly: informationOnly)
    }

    @Test("A background find is announced quietly, critical or not")
    func backgroundFind() {
        #expect(updatePresentation(of: found(new), userInitiated: false) == .quiet)
        #expect(updatePresentation(of: found(critical), userInitiated: false) == .quiet)
    }

    @Test("A check the user started shows its result in the window")
    func userCheck() {
        #expect(updatePresentation(of: found(new), userInitiated: true) == .window)
        #expect(updatePresentation(of: .notFound, userInitiated: true) == .window)
    }

    @Test("A background check with nothing new shows nothing")
    func backgroundNothing() {
        #expect(updatePresentation(of: .notFound, userInitiated: false) == .nothing)
    }

    @Test("An information-only item opens its page only when the user asked")
    func informationOnly() {
        #expect(updatePresentation(of: found(new, informationOnly: true), userInitiated: true) == .infoPage)
        #expect(updatePresentation(of: found(new, informationOnly: true), userInitiated: false) == .nothing)
    }

    @Test("A background find sets the mark, and a newer one replaces it")
    func markFromBackground() {
        #expect(announcedUpdate(after: found(old), userInitiated: false, current: nil) == old)
        #expect(announcedUpdate(after: found(new), userInitiated: false, current: old) == new)
    }

    @Test("A user check refreshes a mark but never creates one by itself")
    func markFromUserCheck() {
        #expect(announcedUpdate(after: found(new), userInitiated: true, current: nil) == nil)
        #expect(announcedUpdate(after: found(new), userInitiated: true, current: old) == new)
    }

    @Test("A scheduled check that finds nothing removes the mark of a withdrawn update")
    func markWithdrawn() {
        #expect(announcedUpdate(after: .notFound, userInitiated: false, current: old) == nil)
    }

    @Test("The mark goes once there is nothing installable to offer")
    func markCleared() {
        #expect(announcedUpdate(after: .notFound, userInitiated: true, current: old) == nil)
        #expect(announcedUpdate(after: found(new, informationOnly: true),
                                userInitiated: false, current: old) == nil)
    }

    @Test("A critical update cannot be skipped")
    func criticalSkip() {
        #expect(new.allowsSkip)
        #expect(!critical.allowsSkip)
    }
}

// Sparkle answers "no update found" both for a current copy and for a Mac the newest release rules
// out, and the window used to say "You're up to date" for both.
@Suite("Blocked update")
struct BlockedUpdateTests {
    private func blocked(_ reason: BlockedUpdate.Reason) -> BlockedUpdate {
        BlockedUpdate(version: "v2.16.0", reason: reason)
    }

    @Test("Names the newer version and never claims to be up to date", arguments: BlockedUpdate.Reason.allCases)
    func namesVersion(_ reason: BlockedUpdate.Reason) {
        let update = blocked(reason)
        #expect(update.headline == "New version not available for this Mac")
        #expect(update.message.contains("StatsBar v2.16.0"))
        let text = (update.headline + " " + update.message).lowercased()
        #expect(!text.contains("up to date"))
        #expect(!text.contains("latest version"))
    }

    @Test("Each reason says why, in its own words")
    func reasonsDiffer() {
        #expect(blocked(.needsAppleSilicon).message.contains("Apple silicon"))
        #expect(blocked(.systemTooOld).message.contains("needs a newer version of macOS"))
        #expect(blocked(.systemTooNew).message.contains("as new as the one this Mac is running"))
        #expect(Set(BlockedUpdate.Reason.allCases.map { blocked($0).message }).count == 3)
    }

    @Test("An Intel Mac is told to build from source")
    func buildFromSource() {
        #expect(blocked(.needsAppleSilicon).message.contains("build it from source"))
    }
}
