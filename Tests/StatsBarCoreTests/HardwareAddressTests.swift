// HardwareAddressTests.swift — which of the two readings of an interface's address is shown. macOS answers
// getifaddrs with 02:00:00:00:00:00 in place of the real one, and that must never appear as an address.

import Testing
@testable import StatsBarCore

@Suite("Hardware address")
struct HardwareAddressTests {

    @Test("the system configuration's address wins, the link one stands in, the placeholder never shows",
          arguments: [
        (String?("aa:bb:cc:00:11:22"), String?("02:00:00:00:00:00"), String?("aa:bb:cc:00:11:22")),
        ("aa:bb:cc:00:11:22", "aa:bb:cc:99:99:99", "aa:bb:cc:00:11:22"),
        (nil, "aa:bb:cc:99:99:99", "aa:bb:cc:99:99:99"),
        ("", "aa:bb:cc:99:99:99", "aa:bb:cc:99:99:99"),
        ("02:00:00:00:00:00", "aa:bb:cc:99:99:99", "aa:bb:cc:99:99:99"),
        ("02:00:00:00:00:00", "02:00:00:00:00:00", nil),
        (nil, "02:00:00:00:00:00", nil),
        (nil, nil, nil),
    ])
    func choice(system: String?, link: String?, expected: String?) {
        #expect(hardwareAddress(system: system, link: link) == expected)
    }
}
