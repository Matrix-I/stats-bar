// AndroidDumpsysTests.swift — the text `adb` prints, parsed.
//
// The `adb devices -l` output with nothing attached is a real capture (adb 37.0.3); the rest is written
// by hand in the shape AOSP prints, since no Android device was at hand. What these pin is the parsing
// as the app has always done it, including its choices about bad input: a figure that cannot be read is
// left out, because a 0 in its place would print as a measurement.

import Testing
@testable import StatsBarCore

@Suite("adb device list")
struct AndroidDeviceListTests {

    static func rows(_ output: String) -> [[String]] {
        AndroidDumpsys.deviceList(output).map { [$0.serial, $0.state] }
    }

    @Test("Serial and state are read past the padding and the trailing details")
    func normal() {
        let output = """
            List of devices attached
            R58M123ABC             device usb:1-1 product:o1s model:SM_G991B transport_id:1
            emulator-5554          offline transport_id:2
            ZY22                   unauthorized usb:2

            """
        #expect(Self.rows(output) == [["R58M123ABC", "device"], ["emulator-5554", "offline"], ["ZY22", "unauthorized"]])
    }

    // The one state adb spells with a space. Cut after "no", the card read "Device is no — reconnect the
    // cable." and the cause, that adb may not open the device, was lost.
    @Test("A device adb may not open keeps the whole state",
          arguments: ["XYZ                    no permissions (user in plugdev group; are your udev rules wrong?); see [http://developer.android.com/tools/device.html] usb:1-1 transport_id:1",
                      "XYZ                    no permissions; see [http://developer.android.com/tools/device.html] usb:1-1 transport_id:1"])
    func noPermissions(line: String) {
        #expect(Self.rows(line) == [["XYZ", "no permissions"]])
    }

    @Test("A state that only looks like it keeps its first word",
          arguments: [("XYZ no", "no"), ("XYZ no device (permissions)", "no"), ("XYZ nobody permissions", "nobody")])
    func nearlyNoPermissions(line: String, state: String) {
        #expect(Self.rows(line) == [["XYZ", state]])
    }

    @Test("A card says what to do about its state",
          arguments: [("unauthorized", "Unlock the phone and tap Allow on the \"Allow USB debugging?\" prompt."),
                      ("no permissions",
                       "adb is not allowed to open the device — reconnect the cable, then run adb kill-server."),
                      ("offline", "Device is offline — reconnect the cable."),
                      ("recovery", "Device is recovery — reconnect the cable.")])
    func message(state: String, text: String) {
        #expect(AndroidDumpsys.stateMessage(state) == text)
    }

    @Test("Lines that do not hold two words are dropped")
    func malformed() {
        #expect(Self.rows("onlyserial\nSER3 \n   \nABC\tdevice") == [])
    }

    @Test("Nothing attached, and no output at all, give no rows")
    func empty() {
        #expect(Self.rows("List of devices attached\n\n") == [])
        #expect(Self.rows("") == [])
    }
}

@Suite("dumpsys battery")
struct AndroidBatteryDumpTests {

    static let charging = """
        Current Battery Service state:
          AC powered: false
          USB powered: true
          Wireless powered: false
          Max charging current: 1500000
          Max charging voltage: 5000000
          Charge counter: 3650000
          status: 2
          health: 2
          present: true
          level: 85
          scale: 100
          voltage: 4123
          temperature: 291
          technology: Li-ion
        """

    static func reading(_ fields: [String: String]) -> AndroidBatteryReading {
        AndroidBatteryReading(fields: fields)
    }

    @Test("A full reply fills every field in its unit")
    func normal() throws {
        let fields = try #require(AndroidDumpsys.batteryFields(Self.charging))
        let r = Self.reading(fields)
        #expect(r.levelPercent == 85)
        #expect(r.currentCapacity == 3650)
        #expect(r.voltageV == 4.123)
        #expect(r.temperatureC == 29.1)
        #expect(r.technology == "Li-ion")
        #expect(r.isCharging)
        #expect(!r.fullyCharged)
        #expect(r.healthText == "Good")
        #expect(r.maxChargingWatts == 7.5)
        #expect(r.cycleCount == nil)
        #expect(r.externalConnected)
    }

    @Test("A key ends at the first colon and both sides are trimmed")
    func splitting() {
        #expect(AndroidDumpsys.batteryFields("  a : b: c \r\nnot a pair\r\nd:\r\n") == ["a": "b: c", "d": ""])
    }

    @Test("Text with no key and value pair is no reading", arguments: ["", "\n\n", "error closed", "   "])
    func nothing(output: String) {
        #expect(AndroidDumpsys.batteryFields(output) == nil)
    }

    @Test("Values that are not numbers leave their fields out")
    func malformed() {
        let r = Self.reading(["level": "abc", "scale": "x", "Charge counter": "12.5", "voltage": "",
                              "temperature": "warm", "status": "charging", "health": "ok",
                              "Max charging current": "1,000", "Max charging voltage": "5000000",
                              "AC powered": "yes"])
        #expect(r == Self.reading([:]))
    }

    @Test("Missing keys give nil, empty and false, never zero")
    func missing() {
        let r = Self.reading([:])
        #expect(r.levelPercent == nil)
        #expect(r.currentCapacity == nil)
        #expect(r.voltageV == nil)
        #expect(r.temperatureC == nil)
        #expect(r.technology == "")
        #expect(!r.isCharging && !r.fullyCharged && !r.externalConnected)
        #expect(r.healthText == nil)
        #expect(r.maxChargingWatts == nil)
        #expect(r.cycleCount == nil)
    }

    @Test("Level is a share of scale, which is 100 when not printed")
    func scale() {
        #expect(Self.reading(["level": "100", "scale": "200"]).levelPercent == 50)
        #expect(Self.reading(["level": "85"]).levelPercent == 85)
        #expect(Self.reading(["level": "85", "scale": "full"]).levelPercent == 85)
    }

    @Test("A scale that is not positive gives no level rather than dividing by it", arguments: ["0", "-100"])
    func badScale(scale: String) {
        #expect(Self.reading(["level": "85", "scale": scale]).levelPercent == nil)
    }

    // `level * 100` was computed before anything looked at the level, so one absurd figure from a phone
    // overflowed and trapped, taking the whole app down with it.
    @Test("A level too large to be a share of the scale gives no level rather than trapping",
          arguments: ["9223372036854775807", "-9223372036854775808"])
    func hugeLevel(level: String) {
        #expect(Self.reading(["level": level, "scale": "100"]).levelPercent == nil)
    }

    // One step past either end. On a scale of 200 such a level still truncates to a percentage inside
    // 0...100, so those rows catch a check made on the result instead of on the level.
    @Test("A level outside the scale is treated as missing",
          arguments: [("101", "100"), ("-1", "100"), ("201", "200"), ("-1", "200")])
    func outsideScale(level: String, scale: String) {
        #expect(Self.reading(["level": level, "scale": scale]).levelPercent == nil)
    }

    @Test("Both ends of the scale are inside it",
          arguments: [("0", "100", 0), ("100", "100", 100), ("0", "200", 0), ("200", "200", 100)])
    func scaleEnds(level: String, scale: String, percent: Int) {
        #expect(Self.reading(["level": level, "scale": scale]).levelPercent == percent)
    }

    // Inside the scale is not enough to make `level * 100` fit an Int. The one-short-of-full case also
    // pins the exact truncation, which a detour through Double would round up to 100.
    @Test("A huge level inside a huge scale gives its exact share",
          arguments: [("9223372036854775807", 100), ("9223372036854775806", 99),
                      ("4611686018427387903", 49)])
    func hugeScale(level: String, percent: Int) {
        #expect(Self.reading(["level": level, "scale": "9223372036854775807"]).levelPercent == percent)
    }

    @Test("A charge counter of zero or less is not a capacity", arguments: ["0", "-3000"])
    func chargeCounter(value: String) {
        #expect(Self.reading(["Charge counter": value]).currentCapacity == nil)
    }

    @Test("Charging wattage needs both ceilings, both above zero",
          arguments: [["Max charging current": "1500000"], ["Max charging voltage": "5000000"],
                      ["Max charging current": "0", "Max charging voltage": "5000000"],
                      ["Max charging current": "1500000", "Max charging voltage": "0"]])
    func wattage(fields: [String: String]) {
        #expect(Self.reading(fields).maxChargingWatts == nil)
    }

    @Test("Status 2 is charging and 5 is full", arguments: [("1", false, false), ("2", true, false),
                                                          ("4", false, false), ("5", false, true)])
    func status(code: String, charging: Bool, full: Bool) {
        let r = Self.reading(["status": code])
        #expect(r.isCharging == charging)
        #expect(r.fullyCharged == full)
    }

    @Test("Health codes worth showing have a name",
          arguments: zip(["1", "2", "3", "4", "5", "6", "7", "8"],
                         [nil, "Good", "Overheat", "Dead", "Over voltage", "Unspecified failure", "Cold", nil] as [String?]))
    func health(code: String, text: String?) {
        #expect(Self.reading(["health": code]).healthText == text)
    }

    @Test("Any of the three sources counts as external power",
          arguments: ["AC powered", "USB powered", "Wireless powered"])
    func power(key: String) {
        #expect(Self.reading([key: "true"]).externalConnected)
        #expect(!Self.reading([key: "false"]).externalConnected)
    }
}

@Suite("dumpsys batterystats capacity")
struct AndroidCapacityTests {

    static func capacity(_ output: String) -> [Int?] {
        let c = AndroidDumpsys.capacity(output)
        return [c.max, c.design]
    }

    @Test("The learned and the rated capacity are read from their own lines")
    func normal() {
        let output = """
              Estimated battery capacity: 4523 mAh
              Capacity: 5000, Computed drain: 12.3, actual drain: 0
            """
        #expect(Self.capacity(output) == [4523, 5000])
    }

    @Test("The first line that parses wins")
    func firstWins() {
        let output = """
            Estimated battery capacity: mAh
            Estimated battery capacity: 4000mAh
            Estimated battery capacity: 3000 mAh
            Capacity: 5000, x
            Capacity: 6000, x
            """
        #expect(Self.capacity(output) == [4000, 5000])
    }

    @Test("A decimal figure, or a rated capacity with no comma after it, is not read")
    func malformed() {
        #expect(Self.capacity("Estimated battery capacity: 45.2 mAh\nCapacity: 5000") == [nil, nil])
        #expect(Self.capacity("Capacity: 4855.5, Computed drain: 1\nCapacity: , x") == [nil, nil])
        #expect(Self.capacity("Min learned battery capacity: 4400 mAh") == [nil, nil])
    }

    @Test("No output gives neither")
    func empty() {
        #expect(Self.capacity("") == [nil, nil])
    }
}

@Suite("Android cycle count")
struct AndroidCycleCountTests {

    @Test("A dumpsys key that mentions cycles, in any case, is read")
    func dumpsysKey() {
        #expect(AndroidDumpsys.cycleCount(fields: ["level": "85", "Battery Cycle Count": "312"]) == 312)
        #expect(AndroidBatteryReading(fields: ["mCycle": "7"]).cycleCount == 7)
    }

    @Test("A dumpsys count that is not a number above zero is skipped", arguments: ["0", "-1", "", "n/a"])
    func dumpsysBad(value: String) {
        #expect(AndroidDumpsys.cycleCount(fields: ["cycle count": value]) == nil)
    }

    // The choice between two cycle keys followed the dictionary's order, which changes from run to run and
    // from one dictionary to the next, so the card's figure jumped. One pair comes out right by luck half of
    // the time; each test asks about 64 differently named pairs, so luck has one chance in 2^64.
    static func wrongPicks(_ preferred: (Int) -> String, over other: (Int) -> String) -> Int {
        (0..<64).filter { AndroidDumpsys.cycleCount(fields: [preferred($0): "100", other($0): "200"]) != 100 }.count
    }

    @Test("A key that also mentions a count wins, though it sorts later")
    func countKeyFirst() {
        #expect(Self.wrongPicks({ "Cycle COUNT \($0)" }, over: { "battery cycle \($0)" }) == 0)
    }

    @Test("Otherwise the first key in alphabetical order wins, whatever its case")
    func alphabetical() {
        #expect(Self.wrongPicks({ "a cycle \($0)" }, over: { "B cycle \($0)" }) == 0)
        #expect(Self.wrongPicks({ "cycle count a\($0)" }, over: { "cycle count b\($0)" }) == 0)
    }

    @Test("Keys that differ only in case are ordered by the key itself")
    func caseTie() {
        #expect(Self.wrongPicks({ "Cycle \($0)" }, over: { "cycle \($0)" }) == 0)
    }

    // The preference is among counts that can be shown: a preferred key with none must not hide one.
    @Test("A preferred key without a number above zero gives way to the next", arguments: ["0", "-1", "n/a"])
    func preferredKeyEmpty(value: String) {
        #expect(AndroidDumpsys.cycleCount(fields: ["cycle count": value, "battery cycle": "200"]) == 200)
    }

    @Test("No key about cycles gives no count")
    func dumpsysAbsent() {
        #expect(AndroidDumpsys.cycleCount(fields: ["level": "85"]) == nil)
        #expect(AndroidDumpsys.cycleCount(fields: [:]) == nil)
    }

    @Test("The broadcast extra is the number after the equals sign")
    func broadcast() {
        #expect(AndroidDumpsys.broadcastCycleCount("android.os.extra.CYCLE_COUNT=312\n") == 312)
    }

    @Test("A broadcast line without a number above zero is no count",
          arguments: ["", "garbage", "android.os.extra.CYCLE_COUNT=", "android.os.extra.CYCLE_COUNT=0", "a=-4", "a=1=2"])
    func broadcastBad(output: String) {
        #expect(AndroidDumpsys.broadcastCycleCount(output) == nil)
    }

    @Test("The sysfs file is a bare number")
    func sysfs() {
        #expect(AndroidDumpsys.sysfsCycleCount(" 90 \n") == 90)
    }

    @Test("A sysfs file without a number above zero is no count", arguments: ["", "0", "-1", "n/a", "12 34"])
    func sysfsBad(output: String) {
        #expect(AndroidDumpsys.sysfsCycleCount(output) == nil)
    }
}
