import Testing
@testable import StatsBarCore

@Suite("BatteryGlyphChoice")
struct BatteryGlyphChoiceTests {
    private let iphone = PhoneReading(percent: 57, charging: false)
    private let android = PhoneReading(percent: 80, charging: true)

    private func choose(hasBattery: Bool, showIPhone: Bool = false, ios: PhoneReading? = nil,
                        showAndroid: Bool = false, android: PhoneReading? = nil) -> BatteryGlyphChoice {
        BatteryGlyphChoice.choose(hasBattery: hasBattery, showIPhone: showIPhone, iPhone: ios,
                                  showAndroid: showAndroid, android: android)
    }

    @Test("No battery, iPhone on and readable: bolt plus the iPhone (the reported bug)")
    func noBatteryIPhoneShown() {
        // Guards against the v2.15.0 regression: the no-battery early return ran before the phone
        // branch, so a Mac mini with "Show iPhone in menu bar" on drew only a bolt.
        #expect(choose(hasBattery: false, showIPhone: true, ios: iphone)
                == .boltWithPhone(kind: .iPhone, reading: iphone))
    }

    @Test("No battery, iPhone toggle off: lone bolt")
    func noBatteryToggleOff() {
        // Guards against showing a phone the user switched off.
        #expect(choose(hasBattery: false, showIPhone: false, ios: iphone) == .boltOnly)
    }

    @Test("No battery, iPhone on but no readable device: lone bolt")
    func noBatteryNoDevice() {
        // Guards against a phantom phone glyph (or a "0%") when nothing is connected.
        #expect(choose(hasBattery: false, showIPhone: true, ios: nil) == .boltOnly)
    }

    @Test("No battery, Android on and readable: bolt plus Android")
    func noBatteryAndroid() {
        // Guards against the Android branch staying hidden behind the no-battery return.
        #expect(choose(hasBattery: false, showAndroid: true, android: android)
                == .boltWithPhone(kind: .android, reading: android))
    }

    @Test("No battery, both on: iPhone wins")
    func noBatteryBothIPhoneWins() {
        // Guards against a third glyph, and against Android displacing the iPhone.
        #expect(choose(hasBattery: false, showIPhone: true, ios: iphone, showAndroid: true, android: android)
                == .boltWithPhone(kind: .iPhone, reading: iphone))
    }

    @Test("No battery, iPhone unreadable but Android on: Android shows")
    func noBatteryIPhoneUnreadableFallsToAndroid() {
        #expect(choose(hasBattery: false, showIPhone: true, ios: nil, showAndroid: true, android: android)
                == .boltWithPhone(kind: .android, reading: android))
    }

    @Test("No battery, nothing on: lone bolt, never a Mac battery")
    func noBatteryNothing() {
        // Guards 5d47473's intent: no "0%" and no battery outline on a desktop Mac.
        #expect(choose(hasBattery: false) == .boltOnly)
    }

    @Test("Battery Mac with iPhone: dual glyph")
    func batteryDualIPhone() {
        #expect(choose(hasBattery: true, showIPhone: true, ios: iphone)
                == .macWithPhone(kind: .iPhone, reading: iphone))
    }

    @Test("Battery Mac with Android: dual glyph")
    func batteryDualAndroid() {
        #expect(choose(hasBattery: true, showAndroid: true, android: android)
                == .macWithPhone(kind: .android, reading: android))
    }

    @Test("Battery Mac, both on: iPhone wins")
    func batteryBothIPhoneWins() {
        #expect(choose(hasBattery: true, showIPhone: true, ios: iphone, showAndroid: true, android: android)
                == .macWithPhone(kind: .iPhone, reading: iphone))
    }

    @Test("Battery Mac, no phone: Mac only")
    func batteryMacOnly() {
        #expect(choose(hasBattery: true) == .macOnly)
        #expect(choose(hasBattery: true, showIPhone: false, ios: iphone) == .macOnly)
    }
}
