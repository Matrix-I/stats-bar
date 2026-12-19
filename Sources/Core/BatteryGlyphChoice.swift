// BatteryGlyphChoice.swift — which glyph the battery status item draws.
//
// This decision lived inline in AppDelegate.batteryGlyph(), where no test could reach it. Commit
// 5d47473 added an early return for Macs without a battery ahead of the phone branches, so a Mac
// mini with "Show iPhone in menu bar" on drew a lone bolt and never the phone. Pulling the order out
// as plain values lets a test pin it. The rule: a battery-less Mac never shows a Mac "0%" or a
// battery outline, but a readable phone the user asked for is still shown, next to the bolt.

struct PhoneReading: Equatable {
    let percent: Int
    let charging: Bool
}

enum PhoneKind: Equatable {
    case iPhone
    case android
}

enum BatteryGlyphChoice: Equatable {
    /// Desktop Mac, no phone to show.
    case boltOnly
    /// Desktop Mac: the bolt stands in for the Mac, then the phone and its battery.
    case boltWithPhone(kind: PhoneKind, reading: PhoneReading)
    /// Mac with a battery: laptop + Mac battery, then the phone and its battery.
    case macWithPhone(kind: PhoneKind, reading: PhoneReading)
    case macOnly

    /// A phone is shown only when its toggle is on AND a reading exists. iPhone wins over Android so
    /// the item never grows a third glyph.
    static func choose(hasBattery: Bool,
                       showIPhone: Bool, iPhone: PhoneReading?,
                       showAndroid: Bool, android: PhoneReading?) -> BatteryGlyphChoice {
        var phone: (PhoneKind, PhoneReading)?
        if showIPhone, let r = iPhone {
            phone = (.iPhone, r)
        } else if showAndroid, let r = android {
            phone = (.android, r)
        }
        switch (hasBattery, phone) {
        case (false, nil): return .boltOnly
        case (false, let p?): return .boltWithPhone(kind: p.0, reading: p.1)
        case (true, let p?): return .macWithPhone(kind: p.0, reading: p.1)
        case (true, nil): return .macOnly
        }
    }
}
