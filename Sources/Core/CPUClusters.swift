// CPUClusters.swift — how many cores each CPU tier has, and which tier a core belongs to.
//
// The system names its performance levels (hw.perflevelN.name), and the names are what count: two
// levels are Performance and Efficiency on most chips, but a chip can also pair Super with
// Performance, and going by position alone would mislabel both of its clusters.

struct CPUClusters: Equatable {
    var efficiency = 0
    var performance = 0
    var superCores = 0

    /// One `hw.perflevelN`, fastest first. `name` is nil when the system publishes none.
    struct Level {
        let name: String?
        let count: Int
    }

    enum Tier { case efficiency, performance, superCore }

    /// Maps by name. If any level's name is missing, empty or unknown, every level is mapped by its
    /// position instead: mixing the two could put two levels in one tier.
    static func from(levels: [Level]) -> CPUClusters {
        let named = levels.compactMap { level in tier(named: level.name).map { (tier: $0, count: level.count) } }
        let tiers: [(tier: Tier, count: Int)]
        if named.count == levels.count {
            tiers = named
        } else {
            let order: [Tier] = levels.count >= 3 ? [.superCore, .performance, .efficiency]
                                                  : [.performance, .efficiency]
            tiers = zip(order, levels).map { (tier: $0, count: $1.count) }
        }

        var out = CPUClusters()
        for (tier, count) in tiers {
            switch tier {
            case .efficiency:  out.efficiency += count
            case .performance: out.performance += count
            case .superCore:   out.superCores += count
            }
        }
        return out
    }

    private static func tier(named name: String?) -> Tier? {
        switch name {
        case "Efficiency":  return .efficiency
        case "Performance": return .performance
        case "Super":       return .superCore
        default:            return nil
        }
    }

    /// The clock of each cluster row, in MHz; nil means no row.
    struct ClockRows: Equatable {
        let efficiency: Double?
        let performance: Double?
        let superCores: Double?
    }

    /// The rows for one frequency reading. A reading carries 0 for a cluster the chip does not have, and
    /// no row is better than "0 MHz".
    ///
    /// `superMHz` is nil when IOReport shows no middle ("MCPU") tier. `performanceMHz` then holds the
    /// PCPU channels, which are whatever fast cluster the chip has: Super on a chip with no Performance
    /// cores. With both, nothing says which of the two PCPU covers, so neither gets a row rather than
    /// one under the wrong name.
    func clockRows(efficiencyMHz: Double, performanceMHz: Double, superMHz: Double?) -> ClockRows {
        let fastIsNamed = superMHz != nil || superCores == 0 || performance == 0
        return ClockRows(
            efficiency: efficiency > 0 ? efficiencyMHz : nil,
            performance: fastIsNamed && performance > 0 ? performanceMHz : nil,
            superCores: fastIsNamed && superCores > 0 ? superMHz ?? performanceMHz : nil)
    }

    private var isSplit: Bool { [efficiency, performance, superCores].filter { $0 > 0 }.count > 1 }

    /// The tiers from the lowest host_processor_info index upwards: the one place that order is stated.
    ///
    /// It is not the speed order. On an Apple M6 (6 efficiency, 4 performance, 2 super) the device
    /// tree's logical-cpu-id and cluster-type put the Super cores on CPUs 6-7, between efficiency and
    /// performance, and a single busy thread runs mostly on those two. Chips with two tiers keep
    /// efficiency, performance, super. For Super with Performance and no efficiency cores that puts
    /// Performance first, which is an unverified assumption: no such chip has been read.
    private var indexOrder: [Tier] {
        efficiency > 0 && performance > 0 && superCores > 0
            ? [.efficiency, .superCore, .performance]
            : [.efficiency, .performance, .superCore]
    }

    private func count(of tier: Tier) -> Int {
        switch tier {
        case .efficiency:  return efficiency
        case .performance: return performance
        case .superCore:   return superCores
        }
    }

    /// The host_processor_info indices the cores of `tier` occupy, empty when the chip has none. The
    /// range comes from sysctl's counts, so it may run past the cores actually enumerated.
    func coreIndices(of tier: Tier) -> Range<Int> {
        let start = indexOrder.prefix { $0 != tier }.reduce(0) { $0 + count(of: $1) }
        return start..<(start + count(of: tier))
    }

    /// The tier of the core at `index` in host_processor_info order. nil when there is only one cluster
    /// or none to tell apart. A core beyond the counts goes to the last tier present.
    func tier(ofCore index: Int) -> Tier? {
        guard isSplit else { return nil }
        return indexOrder.first { coreIndices(of: $0).contains(index) }
            ?? indexOrder.last { count(of: $0) > 0 }
    }

    /// The core split as shown after the chip's name, e.g. "2E/8P" or "2S/4P/6E".
    var splitLabel: String? {
        guard isSplit else { return nil }
        // Fastest first on a chip with Super cores; the two-tier chips keep their efficiency-first form.
        let parts = superCores > 0 ? [(superCores, "S"), (performance, "P"), (efficiency, "E")]
                                   : [(efficiency, "E"), (performance, "P")]
        return parts.filter { $0.0 > 0 }.map { "\($0.0)\($0.1)" }.joined(separator: "/")
    }
}
