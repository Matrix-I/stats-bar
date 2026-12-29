// NetworkInterface.swift — the low-level system reads behind the Network tab, kept free of any UI
// or CoreWLAN so the CoreWLAN / reachability / public-IP pieces stay independently testable:
//   • primaryInterface()  — which BSD interface the default route uses (SCDynamicStore)
//   • dnsServers()        — resolver addresses the system is actually using (SCDynamicStore)
//   • serviceName()       — the friendly name ("Wi-Fi") for a BSD interface (SCNetworkService)
//   • addresses()         — MAC + IPv4 + IPv6 + up/running flags for one interface (getifaddrs)
//   • counters()          — 64-bit rx/tx byte totals for one interface (sysctl IFMIB_IFDATA)
// None of these need root.

import Foundation
import SystemConfiguration

enum NetworkInterface {

    // MARK: Primary interface + DNS (SCDynamicStore)

    /// The BSD name of the interface carrying the default IPv4 route — i.e. the one actually used to
    /// reach the internet. Falls back to the IPv6 primary interface on an IPv6-only link.
    static func primaryInterface() -> String? {
        guard let store = SCDynamicStoreCreate(nil, "StatsBar.net" as CFString, nil, nil) else { return nil }
        for key in ["State:/Network/Global/IPv4", "State:/Network/Global/IPv6"] {
            if let global = SCDynamicStoreCopyValue(store, key as CFString) as? [String: Any],
               let primary = global["PrimaryInterface"] as? String, !primary.isEmpty {
                return primary
            }
        }
        return nil
    }

    /// Resolver addresses from the live network state (the same list `scutil --dns` reports first),
    /// which reflects DHCP/VPN overrides rather than the static contents of /etc/resolv.conf.
    static func dnsServers() -> [String] {
        guard let store = SCDynamicStoreCreate(nil, "StatsBar.dns" as CFString, nil, nil),
              let dns = SCDynamicStoreCopyValue(store, "State:/Network/Global/DNS" as CFString) as? [String: Any],
              let servers = dns["ServerAddresses"] as? [String] else { return [] }
        return servers
    }

    /// Friendly, user-facing name for a BSD interface ("Wi-Fi", "Ethernet", …) as shown in System
    /// Settings, by matching the BSD name against the configured network services. Reading the
    /// preferences is unprivileged.
    static func serviceName(forBSD bsd: String) -> String? {
        guard let prefs = SCPreferencesCreate(nil, "StatsBar.svc" as CFString, nil),
              let services = SCNetworkServiceCopyAll(prefs) as? [SCNetworkService] else { return nil }
        for svc in services {
            if let iface = SCNetworkServiceGetInterface(svc),
               let name = SCNetworkInterfaceGetBSDName(iface) as String?,
               name == bsd {
                return SCNetworkServiceGetName(svc) as String?
            }
        }
        return nil
    }

    // MARK: Addresses + flags (getifaddrs)

    struct Addresses {
        var mac: String?
        var ipv4: String?
        var ipv6: String?
        var isUp = false
    }

    /// MAC (see hardwareAddress), the first non–link-local IPv4/IPv6, and the up/running flags for
    /// one interface, in a single getifaddrs pass. IPv6 link-local (fe80::) addresses are skipped so
    /// the "Local IP" row shows a routable address rather than the always-present link-local one.
    static func addresses(for bsd: String) -> Addresses {
        var out = Addresses()
        var linkAddress: String?
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0 else { return out }
        defer { freeifaddrs(head) }

        var ptr = head
        while let cur = ptr {
            defer { ptr = cur.pointee.ifa_next }
            let ifa = cur.pointee
            guard String(cString: ifa.ifa_name) == bsd, let sa = ifa.ifa_addr else { continue }

            let flags = Int32(ifa.ifa_flags)
            if flags & IFF_UP != 0 && flags & IFF_RUNNING != 0 { out.isUp = true }

            switch Int32(sa.pointee.sa_family) {
            case AF_LINK:
                if linkAddress == nil { linkAddress = macString(sa) }
            case AF_INET:
                if out.ipv4 == nil { out.ipv4 = ipString(sa, family: AF_INET) }
            case AF_INET6:
                // Skip link-local (fe80::/10) — it's present on every interface and never routable.
                if out.ipv6 == nil, let ip = ipString(sa, family: AF_INET6), !ip.hasPrefix("fe80") {
                    out.ipv6 = ip
                }
            default:
                break
            }
        }
        out.mac = hardwareAddress(system: systemAddress(for: bsd), link: linkAddress)
        return out
    }

    /// The interface's address as the system configuration has it, which is where Stats reads it: macOS
    /// gives getifaddrs a placeholder in its place.
    private static func systemAddress(for bsd: String) -> String? {
        let interfaces = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] ?? []
        let interface = interfaces.first { SCNetworkInterfaceGetBSDName($0) as String? == bsd }
        return interface.flatMap { SCNetworkInterfaceGetHardwareAddressString($0) as String? }
    }

    /// Formats an AF_LINK sockaddr_dl as "c8:89:f3:e3:c8:8e". Returns nil when the link has no
    /// hardware address (e.g. a loopback or tunnel), so callers just omit the row.
    private static func macString(_ sa: UnsafeMutablePointer<sockaddr>) -> String? {
        return sa.withMemoryRebound(to: sockaddr_dl.self, capacity: 1) { dl -> String? in
            let len = Int(dl.pointee.sdl_alen)
            guard len == 6 else { return nil }
            // The MAC bytes live inside the variable-length sockaddr_dl: sdl_nlen bytes into sdl_data,
            // which itself sits at a fixed offset in the struct. Read them from the struct base as raw
            // bytes rather than taking the address of the fixed 12-element sdl_data tuple and indexing
            // past it — those bytes physically exist in the larger block getifaddrs allocated (sdl_len
            // covers name + address), but reading beyond the tuple's own storage is undefined behavior.
            let nlen = Int(dl.pointee.sdl_nlen)
            guard let dataOffset = MemoryLayout<sockaddr_dl>.offset(of: \.sdl_data) else { return nil }
            let start = dataOffset + nlen
            guard start + len <= Int(dl.pointee.sdl_len) else { return nil }
            let base = UnsafeRawPointer(dl)
            return (0..<len)
                .map { String(format: "%02x", base.load(fromByteOffset: start + $0, as: UInt8.self)) }
                .joined(separator: ":")
        }
    }

    /// Numeric presentation form of an AF_INET / AF_INET6 sockaddr via getnameinfo (NI_NUMERICHOST),
    /// which handles both families and strips any IPv6 zone/scope suffix cleanly.
    private static func ipString(_ sa: UnsafeMutablePointer<sockaddr>, family: Int32) -> String? {
        let salen = socklen_t(family == AF_INET ? MemoryLayout<sockaddr_in>.size
                                                : MemoryLayout<sockaddr_in6>.size)
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard getnameinfo(sa, salen, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { return nil }
        let s = String(cString: host)
        // Drop the "%en0" scope suffix getnameinfo appends to link-local v6 (harmless for others).
        return s.split(separator: "%").first.map(String.init) ?? s
    }

    // MARK: Byte counters (sysctl IFMIB_IFDATA → if_data64)

    struct Counters {
        var rxBytes: UInt64
        var txBytes: UInt64
        /// The link's speed in bits per second, 0 where the driver reports none.
        var bitsPerSecond: UInt64
    }

    /// 64-bit cumulative rx/tx byte counters for one interface, from the interface MIB, which is where
    /// `netstat -ib` gets the same figures. Returns nil if the interface isn't found.
    ///
    /// Not from the routing socket's NET_RT_IFLIST2, although it hands out the same `if_data64`:
    /// measured on macOS 27, its byte counts were the real ones modulo 2^32 and rounded to 1 KiB
    /// (en1 read 4188742656 there while IFMIB_IFDATA and netstat read 8483710554). ThroughputTracker
    /// takes a counter that drops for an interface restart: its totals went back to 0 at every 4 GB then,
    /// and would lose the step now. It is not kept as a fallback either: one sample of it among samples
    /// from here is a drop or a multi-gigabyte jump, which is worse than the tick without a sample that
    /// nil gives.
    static func counters(for bsd: String) -> Counters? {
        let index = if_nametoindex(bsd)
        guard index != 0 else { return nil }
        var mib: [Int32] = [CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFDATA, Int32(index), IFDATA_GENERAL]
        var data = ifmibdata()
        var len = MemoryLayout<ifmibdata>.size
        // Fails with ENOENT if the interface went away after the name lookup.
        guard sysctl(&mib, 6, &data, &len, nil, 0) == 0 else { return nil }
        return Counters(rxBytes: data.ifmd_data.ifi_ibytes, txBytes: data.ifmd_data.ifi_obytes,
                        bitsPerSecond: data.ifmd_data.ifi_baudrate)
    }
}
