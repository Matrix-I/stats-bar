// PublicIP.swift — looks up the machine's public-facing IP addresses and country by asking a couple
// of small public "what is my IP" endpoints. This is the ONE part of the Network tab that reaches
// out to third-party servers, so it only runs when the user has left the "Show public IP" toggle on
// (see NetworkReader) — everything else in the tab is read locally.
//
// Endpoints (all plain-text, no API key):
//   • https://api.ipify.org   → IPv4 (A-only host)
//   • https://api6.ipify.org  → IPv6 (AAAA-only host; simply fails on IPv4-only links)
//   • https://ipinfo.io/country → ISO country code for the flag
// Each is independent, so a link with no IPv6 still shows the IPv4 + country.

import Foundation

enum PublicIP {

    struct Result: Sendable {
        var ipv4: String?
        var ipv6: String?
        var countryCode: String?
        var failed: Bool          // no address came back at all (offline / endpoints unreachable)
    }

    /// Fetches all three values concurrently and calls back on a background queue. `timeout` bounds
    /// each request so a hung endpoint can't wedge the reader.
    static func fetch(timeout: TimeInterval = 5, completion: @Sendable @escaping (Result) -> Void) {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config)

        final class IPResults: @unchecked Sendable {
            var ipv4: String?
            var ipv6: String?
            var country: String?
        }
        let res = IPResults()

        let group = DispatchGroup()

        // Each answer goes through PublicIPReply, which turns everything but a usable one into nil.
        func ask(_ url: String, _ store: @Sendable @escaping (_ status: Int?, _ body: Data?) -> Void) {
            guard let u = URL(string: url) else { return }
            group.enter()
            session.dataTask(with: u) { data, response, _ in
                defer { group.leave() }
                store((response as? HTTPURLResponse)?.statusCode, data)
            }.resume()
        }

        ask("https://api.ipify.org") { res.ipv4 = PublicIPReply.ipv4(status: $0, body: $1) }
        ask("https://api6.ipify.org") { res.ipv6 = PublicIPReply.ipv6(status: $0, body: $1) }
        ask("https://ipinfo.io/country") { res.country = PublicIPReply.countryCode(status: $0, body: $1) }

        // Let the three tasks finish, then tear the session down. Not strictly a leak (a
        // completion-handler session with no delegate is reclaimed by ARC once its tasks end), but
        // invalidating is the documented lifecycle and makes explicit that this per-fetch session,
        // built fresh each call, is never reused.
        session.finishTasksAndInvalidate()

        group.notify(queue: .global(qos: .utility)) {
            completion(Result(ipv4: res.ipv4, ipv6: res.ipv6, countryCode: res.country,
                              failed: res.ipv4 == nil && res.ipv6 == nil))
        }
    }
}
