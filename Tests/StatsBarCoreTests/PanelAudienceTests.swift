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
