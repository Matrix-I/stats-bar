import Testing
@testable import StatsBarCore

// Guards the requests that leave the machine. The failure: every popover or hub open forced a ping burst
// and three HTTPS requests, past the 5-minute limit the reader claimed to keep.
@Suite struct NetworkProbePolicyTests {

    private let policy = NetworkProbePolicy()

    private static let home = NetworkIdentity(interface: "en0", localIPv4: "192.168.1.20",
                                              dns: ["192.168.1.1"])!
    private static let office = NetworkIdentity(interface: "en0", localIPv4: "10.0.0.7", dns: ["10.0.0.1"])!
    private static let vpn = NetworkIdentity(interface: "utun4", localIPv4: "10.8.0.2", dns: ["10.8.0.1"])!
    private static let answered = PublicAddresses(ipv4: "192.0.2.1")

    /// A lookup sent from `home` and answered; with `sent` false, one that was never sent.
    private func state(sent: Bool, failed: Bool = false) -> PublicIPLookup {
        var state = PublicIPLookup()
        state.observe(Self.home)
        if sent {
            state.markSent()
            state.receive(failed ? PublicAddresses() : Self.answered)
        }
        return state
    }

    private func action(_ state: PublicIPLookup, popoverOpen: Bool = true,
                        enabled: Bool = true, age: Double?,
                        force: Bool = false) -> NetworkProbePolicy.PublicIPAction {
        policy.publicIP(popoverOpen: popoverOpen, enabled: enabled, lookup: state, sinceLast: age, force: force)
    }

    private func lookup(popoverOpen: Bool = true, enabled: Bool = true,
                        age: Double?, failed: Bool = false,
                        force: Bool = false) -> NetworkProbePolicy.PublicIPAction {
        action(state(sent: age != nil, failed: failed), popoverOpen: popoverOpen, enabled: enabled, age: age, force: force)
    }

    @Test func firstOpenLooksUpAndProbes() {
        #expect(lookup(age: nil) == .fetch)
        #expect(policy.probeDue(popoverOpen: true, sinceLast: nil, force: false))
    }

    @Test func reopenWithinFiveMinutesUsesTheCachedValue() {
        #expect(lookup(age: 10) == .keep)
        #expect(lookup(age: 299) == .keep)
    }

    @Test func reopenAfterSixMinutesLooksUpAgain() {
        #expect(lookup(age: 360) == .fetch)
        #expect(lookup(age: 300) == .fetch)
    }

    @Test func theProbeGoesEverySecond() {
        #expect(!policy.probeDue(popoverOpen: true, sinceLast: 0.5, force: false))
        #expect(policy.probeDue(popoverOpen: true, sinceLast: 1, force: false))
        // The 1 Hz timer can fire a little early; waiting for a whole second would skip that tick.
        #expect(policy.probeDue(popoverOpen: true, sinceLast: 0.95, force: false))
    }

    @Test func nothingIsSentWithoutTheNetworkPopover() {
        // No cached value, a stale one, a failed one and the hub's own Refresh: none may send.
        for age in [nil, 10.0, 360.0] {
            for force in [false, true] {
                #expect(lookup(popoverOpen: false, age: age, force: force) == .keep)
                #expect(lookup(popoverOpen: false, age: age, failed: true, force: force) == .keep)
                #expect(!policy.probeDue(popoverOpen: false, sinceLast: age, force: force))
            }
        }
    }

    @Test func refreshButtonIgnoresTheAgeLimits() {
        #expect(lookup(age: 1, force: true) == .fetch)
        #expect(lookup(age: 1, failed: true, force: true) == .fetch)
        #expect(policy.probeDue(popoverOpen: true, sinceLast: 1, force: true))
    }

    @Test func failedLookupIsRetriedAfterThirtySecondsNotOnEveryOpen() {
        #expect(lookup(age: 10, failed: true) == .keep)
        #expect(lookup(age: 30, failed: true) == .fetch)
    }

    @Test(arguments: [true, false])
    func switchedOffSendsNothingAndDropsTheCache(popoverOpen: Bool) {
        #expect(lookup(popoverOpen: popoverOpen, enabled: false, age: nil) == .clear)
        #expect(lookup(popoverOpen: popoverOpen, enabled: false, age: 360, force: true) == .clear)
    }

    @Test func switchedOnAgainLooksUpAtOnceHoweverRecentTheLastRequest() {
        // The user asked for the value, and switching off forgot it: neither the age limit nor the gap
        // for changed networks applies.
        var state = state(sent: true)
        state.forget()
        #expect(action(state, age: 1) == .fetch)
    }

    // MARK: The network the answer belongs to

    @Test func anotherNetworkIsLookedUpAtOnceAndTheOldAddressIsHidden() {
        for other in [Self.office, Self.vpn] {
            var state = state(sent: true)
            state.observe(other)
            #expect(state.visible == nil)
            #expect(action(state, age: 60) == .fetch)
            #expect(action(state, popoverOpen: false, age: 60) == .keep)     // due on the next open
        }
    }

    @Test func theAddressStaysHiddenWhileTheNewLookupIsOut() {
        var state = state(sent: true)
        state.observe(Self.office)
        state.markSent()
        #expect(state.visible == nil)
        #expect(action(state, age: 1) == .keep)               // one request at a time
        state.receive(PublicAddresses(ipv4: "198.51.100.1"))
        #expect(state.visible?.ipv4 == "198.51.100.1")
    }

    @Test func aRefreshOfTheSameNetworkKeepsShowingTheAddress() {
        var state = state(sent: true)
        state.markSent()
        #expect(state.visible == Self.answered)
    }

    @Test func goingBackToTheNetworkOfTheAnswerNeedsNoRequest() {
        var state = state(sent: true)
        state.observe(Self.office)
        state.observe(Self.home)
        #expect(state.visible == Self.answered)
        #expect(action(state, age: 60) == .keep)
    }

    @Test func offlineSendsNothingNotEvenOnRefresh() {
        var state = state(sent: true)
        state.observe(nil)
        #expect(state.visible == nil)
        #expect(action(state, age: 360) == .keep)
        #expect(action(state, age: 360, force: true) == .keep)
    }

    @Test func comingBackOnlineLooksUpOnceEvenOnTheSameIdentity() {
        var state = state(sent: true)
        state.observe(nil)
        state.observe(Self.home)
        #expect(state.visible == nil)
        #expect(action(state, age: 30) == .fetch)
        state.markSent()
        state.receive(Self.answered)
        #expect(state.visible == Self.answered)
        #expect(action(state, age: 30) == .keep)
    }

    @Test func aFlappingInterfaceSendsAtMostOncePerThirtySeconds() {
        var state = state(sent: true)
        for age in [1.0, 5, 29] {
            state.observe(nil)
            #expect(action(state, age: age) == .keep)
            state.observe(Self.home)
            #expect(action(state, age: age) == .keep)
        }
    }

    @Test(arguments: [NetworkIdentity?.some(office), .none])
    func aReplyThatOutlivedItsNetworkIsDropped(change: NetworkIdentity?) {
        var state = state(sent: false)
        state.markSent()
        state.observe(change)
        state.observe(Self.home)                              // back again before the reply
        let kept = state.receive(Self.answered)
        #expect(!kept)
        #expect(state.visible == nil)
        #expect(action(state, age: 30) == .fetch)
    }

    @Test func aReplyArrivingAfterTheMoveIsDroppedAndTheNewNetworkIsDue() {
        var state = state(sent: false)
        state.markSent()
        state.observe(Self.office)
        let kept = state.receive(Self.answered)
        #expect(!kept)
        #expect(state.visible == nil)
        #expect(action(state, age: 1) == .keep)
        #expect(action(state, age: 10) == .fetch)
    }

    @Test func aReplyArrivingAfterTheSwitchWentOffIsDropped() {
        var state = state(sent: false)
        state.markSent()
        state.forget()
        let kept = state.receive(Self.answered)
        #expect(!kept)
        #expect(state.visible == nil)
    }

    @Test func identityIgnoresResolverOrderAndNeedsSomethingToGoThrough() {
        #expect(NetworkIdentity(interface: "en0", localIPv4: nil, dns: ["b", "a"])
                == NetworkIdentity(interface: "en0", localIPv4: nil, dns: ["a", "b"]))
        #expect(NetworkIdentity(interface: nil, localIPv4: "10.0.0.7", dns: ["10.0.0.1"]) == nil)
        #expect(NetworkIdentity(interface: "en0", localIPv4: nil, dns: []) == nil)
    }

    // MARK: Spacing on a changing network

    @Test func aFlappingVPNSendsNothingInsideTheGap() {
        var state = state(sent: true)
        for age in [1.0, 5, 9] {
            state.observe(Self.vpn)
            #expect(action(state, age: age) == .keep)
            #expect(state.visible == nil)
            state.observe(Self.home)
            #expect(action(state, age: age) == .keep)
        }
        state.observe(Self.vpn)
        #expect(action(state, age: 10) == .fetch)
    }

    @Test func aHalfConfiguredLinkDoesNotSkipTheGap() {
        var state = state(sent: true)
        state.observe(nil)
        state.observe(NetworkIdentity(interface: "en0", localIPv4: nil, dns: ["192.168.1.1"]))
        #expect(action(state, age: 3) == .keep)
        state.observe(Self.home)
        #expect(action(state, age: 4) == .keep)
    }

    @Test func oneCleanChangeAfterAQuietTimeIsLookedUpAtOnce() {
        var state = state(sent: true)
        state.observe(Self.office)
        #expect(action(state, age: 10) == .fetch)
    }

    @Test func refreshIsNotHeldByTheGap() {
        var state = state(sent: true)
        state.observe(Self.office)
        #expect(action(state, age: 1, force: true) == .fetch)
    }

    // MARK: What the row says

    @Test func offlineReadsUnavailableWhateverWasSentBefore() {
        for sent in [false, true] {
            var state = state(sent: sent)
            state.observe(nil)
            #expect(state.status == .unavailable)
        }
        var pending = state(sent: false)
        pending.markSent()
        pending.observeLink(interface: nil)
        #expect(pending.status == .unavailable)
    }

    @Test func lookingUpOnlyWhileALookupIsOutOrDueShortly() {
        #expect(PublicIPLookup().status == .lookingUp)        // not read yet: that is not offline
        var state = state(sent: true)
        state.observe(Self.office)
        #expect(state.status == .lookingUp)
        state.observe(nil)
        state.observeLink(interface: "en0")                   // back, before the next full read
        #expect(state.status == .lookingUp)
    }

    @Test func anAnswerReadsAsItself() {
        #expect(state(sent: true).status == .answered(Self.answered))
        #expect(state(sent: true, failed: true).status == .unavailable)
    }

    // MARK: Light reads

    @Test func aLightReadOnAnotherInterfaceOutdatesTheAnswer() {
        var state = state(sent: false)
        state.markSent()
        state.observeLink(interface: "utun4")
        state.observeLink(interface: "en0")
        let kept = state.receive(Self.answered)
        #expect(!kept)
        #expect(state.visible == nil)
    }

    @Test func aLightReadOnTheSameInterfaceChangesNothing() {
        var state = state(sent: true)
        state.observeLink(interface: "en0")
        #expect(state.visible == Self.answered)
    }
}
