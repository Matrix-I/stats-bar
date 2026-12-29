// NetworkProbePolicy.swift — whether the Network reader may send something off the machine right now:
// the reachability probe, and the public-IP lookup that tells two third-party services this Mac's address.
//
// These were two `force:` calls inside NetworkReader.refresh(), which ran on every popover open and,
// through the Control Center forwarding visibility to every reader, on every hub open too. The forcing
// skipped the 5-minute limit, so each open sent three requests and a probe, the hub's for values it
// does not even show. Nothing there was reachable by a test.

import Foundation

/// What a cached public address is good for: the network it was looked up on. Built from a full local
/// read. Not the IPv6 address, whose temporary part rotates on an unchanged network, and not the Wi-Fi
/// name, which is nil without Location permission and would appear as a change when it is granted.
struct NetworkIdentity: Equatable {
    var interface: String
    var localIPv4: String?
    var dns: [String]

    /// Nil while there is nothing to look up through: no primary interface, or one that has neither
    /// an IPv4 address nor a resolver yet.
    init?(interface: String?, localIPv4: String?, dns: [String]) {
        guard let interface, localIPv4 != nil || !dns.isEmpty else { return nil }
        self.interface = interface
        self.localIPv4 = localIPv4
        self.dns = dns.sorted()     // the same resolvers in another order are the same network
    }
}

/// One answer from the lookup services.
struct PublicAddresses: Equatable {
    var ipv4: String?
    var ipv6: String?
    var countryCode: String?
    var failed: Bool { ipv4 == nil && ipv6 == nil }
}

/// What the public-IP row has to say.
enum PublicIPStatus: Equatable {
    case answered(PublicAddresses)
    /// A request is out, or one follows within the retry interval.
    case lookingUp
    case unavailable
}

/// The last lookup, and whether its answer still describes the network the Mac is on.
struct PublicIPLookup {
    /// The network of the latest full read; nil while offline or before the first one.
    private(set) var current: NetworkIdentity?
    /// Where the last request was sent from; nil before the first and after the switch went off.
    private(set) var sentOn: NetworkIdentity?
    /// The connection has dropped since, or changed while the request was out, so neither the answer
    /// nor a reply still to come is to be trusted even if the same identity comes back: two home
    /// routers often hand out the same address and resolver.
    private(set) var interrupted = false
    private(set) var isPending = false
    private var isOffline = false
    private var answer: PublicAddresses?

    /// What may be shown as this Mac's public address right now.
    var visible: PublicAddresses? { current == sentOn && !interrupted ? answer : nil }

    mutating func observe(_ network: NetworkIdentity?) {
        current = network
        isOffline = network == nil
        guard sentOn != nil else { return }
        if network == nil || (isPending && network != sentOn) { interrupted = true }
    }

    /// A light read knows only which interface carries the default route, if any.
    mutating func observeLink(interface: String?) {
        guard let interface else { return observe(nil) }
        isOffline = false
        if let sentOn, interface != sentOn.interface { interrupted = true }
    }

    var status: PublicIPStatus {
        guard let shown = visible else { return isOffline ? .unavailable : .lookingUp }
        return shown.failed ? .unavailable : .answered(shown)
    }

    mutating func markSent() {
        // An answer that may not be shown now must not reappear while the new one is out.
        if visible == nil { answer = nil }
        sentOn = current
        interrupted = false
        isPending = true
    }

    /// False when the reply must be thrown away.
    @discardableResult
    mutating func receive(_ reply: PublicAddresses) -> Bool {
        isPending = false
        // Sent before the switch went off, or possibly measured from another network. An interrupted
        // request is still remembered, which keeps a flapping link on the retry spacing.
        guard sentOn != nil, !interrupted else { return false }
        answer = reply
        return true
    }

    /// The switch went off.
    mutating func forget() {
        sentOn = nil
        answer = nil
        interrupted = false
    }
}

struct NetworkProbePolicy {

    enum PublicIPAction: Equatable {
        case fetch
        /// Send nothing; whatever is cached stays.
        case keep
        /// Send nothing and drop what is cached: the user switched the lookup off.
        case clear
    }

    var probeInterval: TimeInterval = 1
    /// How early a probe may go. The 1 Hz timer that asks does not fire exactly a second apart, and a
    /// strict limit would skip every tick that came a moment early.
    var probeSlack: TimeInterval = 0.1
    var publicIPInterval: TimeInterval = 300
    /// Least time between two requests when the second is due to a changed identity: a flapping VPN or
    /// a link that shows its resolver before its address would otherwise ask at every step.
    var publicIPChangeGap: TimeInterval = 10
    /// After a lookup that returned no address, and after the connection dropped and came back as the
    /// same identity. Short enough that a link coming back is noticed without the Refresh button, long
    /// enough that neither reopening the popover nor a flapping interface asks each time.
    var publicIPRetryInterval: TimeInterval = 30

    /// `sinceLast` is nil when nothing has been sent yet. `force` is the popover's Refresh button: it
    /// skips the age limits, never the need for the Network popover. On another network than the last
    /// request's, the public-IP lookup waits only the change gap; offline, nothing is due.
    func probeDue(popoverOpen: Bool, sinceLast: TimeInterval?, force: Bool) -> Bool {
        guard popoverOpen else { return false }
        return force || (sinceLast.map { $0 >= probeInterval - probeSlack } ?? true)
    }

    func publicIP(popoverOpen: Bool, enabled: Bool, lookup: PublicIPLookup, sinceLast: TimeInterval?,
                  force: Bool) -> PublicIPAction {
        guard enabled else { return .clear }
        guard popoverOpen, !lookup.isPending, lookup.current != nil else { return .keep }
        // Never asked, or asked and then forgotten because the user switched it off and on: no wait.
        if force || lookup.sentOn == nil { return .fetch }
        let retry = lookup.interrupted || lookup.visible?.failed == true
        let interval = lookup.current != lookup.sentOn ? publicIPChangeGap
            : (retry ? publicIPRetryInterval : publicIPInterval)
        return (sinceLast.map { $0 >= interval } ?? true) ? .fetch : .keep
    }
}
