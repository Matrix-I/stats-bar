// CPUFrequencyAverage.swift — residency histograms in, average clock speed out. IOReport says how long
// each core or cluster sat in each performance state; this turns that into MHz per tier. The calls that
// fetch the histograms stay in Reader/CPUFrequency, so the arithmetic can be pinned without the hardware.
//
// Per tier it is the active-residency-weighted average: of the time spent in a DVFS state, the mean of
// those states' frequencies weighted by how long each was held. Idle time does not pull it down.
//
// Three-tier chips are the exception for Performance and Super. Their core channels say when a tier was
// running, but not how fast: on an M6 one busy thread read 4788 MHz from them while cycle counters on
// that core read 4506–4510 (six threads: 4788 against 4476; four utility threads: 4574 against
// 4451–4456). The complex's "PACC0_CPM" channel read 4511, 4476 and 4449. The likely reading is that the
// core channels hold the state each core requested and CPM the state the complex was granted; that is
// inferred from these measurements, since Apple documents neither. So both tiers, which share the one
// complex, take their clock from CPM, and the core channels still decide which tier was active and how
// much it counts in the overall figure. The efficiency clock is unchanged: with six busy threads
// it was within 2 % of the counters (2926–2940 against 2877–2939), but under background load it read
// 1311 against 1233, which has not been investigated.

import Foundation

struct CPUFrequencyReading: Equatable {
    let allMHz: Double
    let efficiencyMHz: Double
    let performanceMHz: Double
    /// nil on chips without a Super tier.
    let superMHz: Double?
}

struct CPUFrequencyAverage {
    private let eTable: [Double]   // efficiency-cluster DVFS frequencies (MHz), index-aligned
    private let pTable: [Double]   // performance-cluster DVFS frequencies (MHz)
    /// Three-tier chips (M6: Super PCPU + Performance MCPU cores sharing one PACC cluster) can't be
    /// told apart from the per-cluster channels, so they're read from the per-core group instead,
    /// where the channel name carries the tier (EACC_ECPU0, PACC0_PCPU0, PACC0_MCPU2).
    private let perCore: Bool

    private var effWeighted = 0.0, effActive = 0.0
    private var perfWeighted = 0.0, perfActive = 0.0
    private var superWeighted = 0.0, superActive = 0.0
    private var cpmWeighted = 0.0, cpmActive = 0.0   // the performance complex, per-core mode only
    private var cpmName: String?
    private var severalComplexes = false

    init(efficiencyTable: [Double], performanceTable: [Double], perCore: Bool) {
        eTable = efficiencyTable
        pTable = performanceTable
        self.perCore = perCore
    }

    /// Adds one channel. The states come as calls rather than an array because each one is an IOReport
    /// call: a channel of no tier is asked nothing, and residency is read only for DVFS states.
    mutating func add(channel name: String, stateCount: () -> Int32,
                      stateName: (Int32) -> String, residency: (Int32) -> Int64) {
        // Activity comes from the channels that track IDLE: the "*CPU" ones. The "*CPM" complex variants
        // are not counted as activity (per cluster they report IDLE = 0 and a different distribution);
        // the one exception is the performance complex's CPM in per-core mode, read for its clock only.
        // Per-core names: Efficiency = ECPU, Performance = MCPU, Super = PCPU. The per-cluster
        // names (older chips) are plain ECPU* / PCPU*, where PCPU is the Performance tier.
        let isEff = perCore ? name.contains("ECPU") : name.hasPrefix("ECPU")
        let isSuper = perCore && name.contains("PCPU")
        let isPerf = perCore ? name.contains("MCPU") : name.hasPrefix("PCPU")
        // "PACC0_CPM", not the efficiency complex's "EACC_CPM" nor "PACC0_CPM_IDLE".
        let isCPM = perCore && name.hasPrefix("PACC") && name.hasSuffix("_CPM")
        guard isEff || isPerf || isSuper || isCPM else { return }
        // Which tier sits on which complex isn't known from these names, so with two complexes one average
        // could be a clock neither ran at, written over both tiers. Noted from the name alone, idle or not,
        // so the source of the figures doesn't switch from one sample to the next.
        if isCPM {
            if let cpmName, cpmName != name { severalComplexes = true }
            cpmName = name
        }
        let table = isEff ? eTable : pTable
        // max(0,) because the count comes from a private symbol dlsym'd out of libIOReport, declared in
        // no header, and it is a SIGNED Int32 — which is how a C API says "I can fail". Handing a
        // negative straight to `0..<count` fails Range's lowerBound <= upperBound precondition, and
        // that precondition is a trap: the app dies rather than skipping the channel. The reader is
        // already written on the premise that this interface may withdraw at any macOS release — every
        // symbol is optional and every miss degrades to nil — so accepting this return value
        // unexamined would be the one place that premise was not honoured.
        let count = max(0, stateCount())
        for i in 0..<count {
            guard let idx = Self.dvfsIndex(stateName(i)), idx < table.count else { continue }  // skips IDLE/OFF/DOWN
            let r = Double(residency(i))
            if isCPM { cpmWeighted += r * table[idx]; cpmActive += r }
            else if isEff { effWeighted += r * table[idx]; effActive += r }
            else if isSuper { superWeighted += r * table[idx]; superActive += r }
            else     { perfWeighted += r * table[idx]; perfActive += r }
        }
    }

    /// The averages over every channel added so far. A tier with no active time reads 0; the Super
    /// tier is nil instead where the chip has none. Without any active CPM time (two-tier chips, or a
    /// macOS that no longer offers the channel), or with more than one performance complex, Performance
    /// and Super keep their core-channel averages.
    var reading: CPUFrequencyReading {
        // Weighting the CPM clock by the tier's own core time keeps an idle tier at 0 and gives the
        // overall average the same shares as before.
        let delivered: Double? = !severalComplexes && cpmActive > 0 ? cpmWeighted / cpmActive : nil
        let perfSum = delivered.map { $0 * perfActive } ?? perfWeighted
        let superSum = delivered.map { $0 * superActive } ?? superWeighted
        let eff = effActive > 0 ? effWeighted / effActive : 0
        let perf = perfActive > 0 ? perfSum / perfActive : 0
        let sup: Double? = superActive > 0 ? superSum / superActive : (perCore ? 0 : nil)
        let totalActive = effActive + perfActive + superActive
        let all = totalActive > 0 ? (effWeighted + perfSum + superSum) / totalActive : 0
        return CPUFrequencyReading(allMHz: all, efficiencyMHz: eff, performanceMHz: perf, superMHz: sup)
    }

    /// DVFS state names look like "V<n>P<m>"; n is the index into the voltage-states table. Non-DVFS
    /// states ("IDLE", "OFF", "DOWN") don't start with a "V<digit>" and return nil, so they're
    /// excluded from the active-frequency average.
    static func dvfsIndex(_ name: String) -> Int? {
        guard name.hasPrefix("V"), let second = name.dropFirst().first, second.isNumber else { return nil }
        var digits = ""
        for c in name.dropFirst() {
            if c.isNumber { digits.append(c) } else { break }
        }
        return Int(digits)
    }
}
