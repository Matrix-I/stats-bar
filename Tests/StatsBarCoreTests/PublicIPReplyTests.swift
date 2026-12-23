// What the public-IP lookup accepts from a service. The body of an error page was shown as this Mac's
// address: the status was never read and only the country code was checked.

import Foundation
import Testing
@testable import StatsBarCore

@Suite("Public IP reply")
struct PublicIPReplyTests {

    private func body(_ text: String) -> Data { Data(text.utf8) }

    @Test("an address with status 200 is accepted, without the surrounding whitespace")
    func accepted() {
        #expect(PublicIPReply.ipv4(status: 200, body: body("203.0.113.7")) == "203.0.113.7")
        #expect(PublicIPReply.ipv4(status: 200, body: body(" 203.0.113.7\r\n")) == "203.0.113.7")
        #expect(PublicIPReply.countryCode(status: 200, body: body("vn\n")) == "VN")
    }

    @Test("every written form of an IPv6 address is accepted as the service sent it",
          arguments: ["2001:db8::1", "2001:0db8:0000:0000:0000:0000:0000:0001", "2001:DB8::A",
                      "::ffff:203.0.113.7", "::1"])
    func ipv6Forms(address: String) {
        #expect(PublicIPReply.ipv6(status: 200, body: body(address + "\n")) == address)
    }

    @Test("any status but 200 is refused, however good the body looks",
          arguments: [nil, 204, 301, 403, 429, 500, 503] as [Int?])
    func otherStatus(status: Int?) {
        #expect(PublicIPReply.ipv4(status: status, body: body("203.0.113.7")) == nil)
        #expect(PublicIPReply.ipv6(status: status, body: body("2001:db8::1")) == nil)
        #expect(PublicIPReply.countryCode(status: status, body: body("VN")) == nil)
    }

    // A sign-in page of a hotel network answers 200 too.
    @Test("a body that is not an address is refused",
          arguments: ["<html><body>Sign in</body></html>", "", " \n", "rate limit exceeded",
                      "203.0.113", "203.0.113.256", "203.0.113.7 203.0.113.8", "203.0.113.7<br>",
                      "203.0.113.7\u{0}<html>", "2001:db8::1::2", "12345::"])
    func notAnAddress(text: String) {
        #expect(PublicIPReply.ipv4(status: 200, body: body(text)) == nil)
        #expect(PublicIPReply.ipv6(status: 200, body: body(text)) == nil)
    }

    @Test("an address of the other family is refused")
    func wrongFamily() {
        #expect(PublicIPReply.ipv4(status: 200, body: body("2001:db8::1")) == nil)
        #expect(PublicIPReply.ipv6(status: 200, body: body("203.0.113.7")) == nil)
    }

    // A zone names a link of the machine that wrote it; a public address has none.
    @Test("a scoped address is refused", arguments: ["fe80::1%en0", "fe80::1%4", "2001:db8::1%en0"])
    func scoped(address: String) {
        #expect(PublicIPReply.ipv6(status: 200, body: body(address)) == nil)
    }

    @Test("no body and a body that is not text are refused")
    func noBody() {
        for data in [nil, Data([0xff, 0xfe, 0xfd])] as [Data?] {
            #expect(PublicIPReply.ipv4(status: 200, body: data) == nil)
            #expect(PublicIPReply.ipv6(status: 200, body: data) == nil)
            #expect(PublicIPReply.countryCode(status: 200, body: data) == nil)
        }
    }

    @Test("a country code is two ASCII letters", arguments: ["", "V", "VNM", "V1", "<p", "đĐ"])
    func notACountry(text: String) {
        #expect(PublicIPReply.countryCode(status: 200, body: body(text)) == nil)
    }
}
