import Testing
@testable import StatsBarCore

@Suite struct LoginItemNoticeTests {
    @Test func approvalShowsWhenAskedFor() {
        #expect(LoginItemNotice(requested: true, isEnabled: false, needsApproval: true) == .needsApproval)
    }

    /// Approval is also pending after the user turned the item off in System Settings on purpose, so
    /// nothing is wrong unless they ask for it on.
    @Test(arguments: [nil, false] as [Bool?])
    func approvalNotAskedForSaysNothing(requested: Bool?) {
        #expect(LoginItemNotice(requested: requested, isEnabled: false, needsApproval: true) == nil)
    }

    /// The switch snapping back is the failure the user saw with no explanation, in either direction.
    @Test(arguments: [true, false])
    func requestThatDidNotTakeShows(requested: Bool) {
        #expect(LoginItemNotice(requested: requested, isEnabled: !requested, needsApproval: false) == .failed)
    }

    /// Includes an error thrown for a change that happened anyway, and an approval given later.
    @Test(arguments: [true, false])
    func requestThatTookSaysNothing(requested: Bool) {
        #expect(LoginItemNotice(requested: requested, isEnabled: requested, needsApproval: false) == nil)
    }

    @Test(arguments: [true, false])
    func nothingAskedSaysNothing(isEnabled: Bool) {
        #expect(LoginItemNotice(requested: nil, isEnabled: isEnabled, needsApproval: false) == nil)
    }
}
