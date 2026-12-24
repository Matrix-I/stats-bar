// AndroidDumpsys.swift — what `adb` printed, turned into values. A String in, numbers out; no I/O, so
// the parsing can be pinned.
//
// All of it used to sit beside the subprocess calls in AndroidDeviceReader, where no test could reach
// it, and it is the kind of code that fails quietly: a key read under the wrong name or a unit divided
// by the wrong power of ten gives a row that is missing or a figure that looks plausible. Running adb
// stays in the reader; each function here takes the text one command returned.

import Foundation

enum AndroidDumpsys {
    /// The rows of `adb devices -l`. The serial is the first word and the state the next one; the
    /// details after it are dropped. "no permissions" is the one state adb spells with a space, so it
    /// is matched by both of its words. Without a reason in brackets, a semicolon follows the second.
    static func deviceList(_ output: String) -> [(serial: String, state: String)] {
        output.split(whereSeparator: \.isNewline)
            .map(String.init)
            .filter { $0 != "List of devices attached" }
            .compactMap { line in
                let parts = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
                guard parts.count == 2 else { return nil }
                let words = parts[1].split(separator: " ")
                let notPermitted = words.count > 1 && words[0] == "no"
                    && words[1].trimmingCharacters(in: CharacterSet(charactersIn: ";")) == "permissions"
                return (serial: String(parts[0]),
                        state: notPermitted ? "no permissions" : words.first.map(String.init) ?? "")
            }
    }

    /// What a device's card says when `deviceList` gave it a state other than "device", so that there
    /// is nothing to read from it.
    static func stateMessage(_ state: String) -> String {
        switch state {
        case "unauthorized":
            return "Unlock the phone and tap Allow on the \"Allow USB debugging?\" prompt."
        case "no permissions":
            // The adb server holds on to what it could not open, hence the restart.
            return "adb is not allowed to open the device — reconnect the cable, then run adb kill-server."
        default:
            return "Device is \(state) — reconnect the cable."
        }
    }

    /// The "key: value" lines of `dumpsys battery`, or nil when there is not one. Split at the first
    /// colon, so a value may hold colons of its own.
    static func batteryFields(_ output: String) -> [String: String]? {
        var out: [String: String] = [:]
        for line in output.split(whereSeparator: \.isNewline) {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[line.startIndex..<colon].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            out[key] = value
        }
        return out.isEmpty ? nil : out
    }

    /// The learned full-charge and the rated capacity, in mAh, from the two kinds of line the reader
    /// greps out of `dumpsys batterystats`. The first line that parses wins for each.
    static func capacity(_ output: String) -> (max: Int?, design: Int?) {
        var maxCap: Int?
        var designCap: Int?
        for line in output.split(whereSeparator: \.isNewline) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if maxCap == nil, t.hasPrefix("Estimated battery capacity:") {
                let rest = t.dropFirst("Estimated battery capacity:".count)
                    .replacingOccurrences(of: "mAh", with: "")
                maxCap = Int(rest.trimmingCharacters(in: .whitespaces))
            } else if designCap == nil, t.hasPrefix("Capacity:") {
                let rest = t.dropFirst("Capacity:".count)
                if let comma = rest.firstIndex(of: ",") {
                    designCap = Int(rest[rest.startIndex..<comma].trimmingCharacters(in: .whitespaces))
                }
            }
            if maxCap != nil && designCap != nil { break }
        }
        return (maxCap, designCap)
    }

    /// A cycle count some OEM builds print in `dumpsys battery` itself, under a name of their own.
    /// A dictionary's order changes from run to run, so among several such keys that hold a number
    /// above zero the choice is made by name: one that also mentions "count" first, then alphabetical
    /// order whatever the case, then the key as written.
    static func cycleCount(fields: [String: String]) -> Int? {
        let found = fields.compactMap { key, value -> (rank: Int, name: String, key: String, count: Int)? in
            let name = key.lowercased()
            guard name.contains("cycle"),
                  let count = Int(value.trimmingCharacters(in: .whitespaces)), count > 0 else { return nil }
            return (name.contains("count") ? 0 : 1, name, key, count)
        }
        return found.min { ($0.rank, $0.name, $0.key) < ($1.rank, $1.name, $1.key) }?.count
    }

    /// The `android.os.extra.CYCLE_COUNT=<n>` line the reader greps out of `dumpsys activity broadcasts`.
    static func broadcastCycleCount(_ output: String) -> Int? {
        guard let eq = output.firstIndex(of: "="),
              let n = Int(output[output.index(after: eq)...].trimmingCharacters(in: .whitespacesAndNewlines)),
              n > 0 else { return nil }
        return n
    }

    /// The contents of the kernel gas gauge's `cycle_count` file.
    static func sysfsCycleCount(_ output: String) -> Int? {
        guard let n = Int(output.trimmingCharacters(in: .whitespacesAndNewlines)), n > 0 else { return nil }
        return n
    }
}

/// The live figures of one `dumpsys battery` reply. A field is nil (or empty) when the phone did not
/// print it, so its row can stay hidden rather than show a zero.
struct AndroidBatteryReading: Equatable {
    var levelPercent: Int?
    var currentCapacity: Int?   // mAh
    var voltageV: Double?
    var temperatureC: Double?
    var technology: String
    var isCharging: Bool
    var fullyCharged: Bool
    var healthText: String?
    var maxChargingWatts: Double?
    var cycleCount: Int?
    var externalConnected: Bool

    init(fields bat: [String: String]) {
        let level = Int(bat["level"] ?? "")
        let scale = Int(bat["scale"] ?? "") ?? 100
        // Both figures are whatever the phone printed. A level outside the scale is not a share of it, so
        // it counts as missing; one inside it can still be too large for `level * 100`, which would trap,
        // so the product is taken at full width. The quotient is at most 100.
        if let level, scale > 0, (0...scale).contains(level) {
            levelPercent = scale.dividingFullWidth(level.multipliedFullWidth(by: 100)).quotient
        }
        if let counterUah = Int(bat["Charge counter"] ?? ""), counterUah > 0 {
            currentCapacity = counterUah / 1000   // µAh → mAh
        }
        if let v = Int(bat["voltage"] ?? "") { voltageV = Double(v) / 1000.0 }
        if let t = Int(bat["temperature"] ?? "") { temperatureC = Double(t) / 10.0 }
        technology = bat["technology"] ?? ""
        // BatteryManager's status codes: 2 is charging, 5 is full.
        let status = Int(bat["status"] ?? "")
        isCharging = status == 2
        fullyCharged = status == 5
        healthText = Self.healthText(Int(bat["health"] ?? ""))
        if let mc = Int(bat["Max charging current"] ?? ""), let mv = Int(bat["Max charging voltage"] ?? ""),
           mc > 0, mv > 0 {
            maxChargingWatts = (Double(mc) / 1_000_000.0) * (Double(mv) / 1_000_000.0)
        }
        cycleCount = AndroidDumpsys.cycleCount(fields: bat)
        externalConnected = ["AC powered", "USB powered", "Wireless powered"]
            .contains { bat[$0] == "true" }
    }

    private static func healthText(_ code: Int?) -> String? {
        switch code {
        case 2: return "Good"
        case 3: return "Overheat"
        case 4: return "Dead"
        case 5: return "Over voltage"
        case 6: return "Unspecified failure"
        case 7: return "Cold"
        default: return nil   // 1 (unknown) or missing — not worth showing
        }
    }
}
