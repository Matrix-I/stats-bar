// PublicIPReply.swift — what the public-IP lookup believes of a service's answer. The services are
// plain-text, so an error page, a rate-limit notice or the sign-in page of a hotel network arrives as
// a body like any other, and was shown as this Mac's address.

import Darwin
import Foundation

enum PublicIPReply {

    static func ipv4(status: Int?, body: Data?) -> String? { address(status, body, family: AF_INET) }
    static func ipv6(status: Int?, body: Data?) -> String? { address(status, body, family: AF_INET6) }

    static func countryCode(status: Int?, body: Data?) -> String? {
        guard let code = text(status, body)?.uppercased(),
              code.count == 2, code.allSatisfy({ $0.isASCII && $0.isLetter }) else { return nil }
        return code
    }

    private static func address(_ status: Int?, _ body: Data?, family: Int32) -> String? {
        // The characters first: inet_pton reads a C string, so it stops at a NUL, and Darwin's takes
        // an IPv6 zone ("%en0"), which names a link of one machine and no public address has.
        guard let candidate = text(status, body),
              candidate.allSatisfy({ $0.isHexDigit || $0 == "." || $0 == ":" }) else { return nil }
        var parsed = in6_addr()     // room for either family
        return inet_pton(family, candidate, &parsed) == 1 ? candidate : nil
    }

    /// The body without surrounding whitespace, from a successful answer only.
    private static func text(_ status: Int?, _ body: Data?) -> String? {
        guard status == 200, let body, let s = String(data: body, encoding: .utf8) else { return nil }
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
