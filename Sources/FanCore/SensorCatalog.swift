import Foundation

public enum SensorGroup: String, Codable, CaseIterable, Sendable {
    case performance, efficiency, gpu, memory, storage, battery, airflow, enclosure, wireless, power, other
    public var isCPU: Bool { self == .performance || self == .efficiency }
}

/// One line of the sensor list. Several keys can describe one core; its temperature is their average.
public struct Sensor: Equatable, Identifiable, Sendable {
    /// The first key; it is what a rule remembers.
    public var id: String { keys[0] }
    public var keys: [String]
    public var group: SensorGroup
    /// Position within its group, from 1.
    public var number: Int
    public init(keys: [String], group: SensorGroup, number: Int) { self.keys = keys; self.group = group; self.number = number }
}

/// Apple documents none of these names. The groups are those several open projects agree on; anything else is listed under its own key.
public enum SensorCatalog {
    private static let digits = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz")
    private static let values = Dictionary(uniqueKeysWithValues: digits.enumerated().map { ($1, $0) })
    private static let efficiencyM1: Set<String> = ["Tp08", "Tp09", "Tp0A", "Tp0S", "Tp0T", "Tp0U", "Tp28", "Tp29", "Tp2A", "Tp2S", "Tp2T", "Tp2U"]
    private static let efficiencyM2: Set<String> = ["Tp1g", "Tp1h", "Tp1i", "Tp1k", "Tp1l", "Tp1m", "Tp1o", "Tp1p", "Tp1q", "Tp1s", "Tp1t", "Tp1u"]

    /// `chip` is the name macOS gives, such as "Apple M3 Max".
    public static func group(_ key: String, chip: String) -> SensorGroup? {
        guard key.utf8.count == 4, key.hasPrefix("T") else { return nil }
        // Set points of the controller, not temperatures: they never change.
        if key.hasPrefix("Tf") { return key.hasSuffix("6") ? nil : .other }
        // No cores: the power supply of an M1 Ultra, which stays cool, and copies of the highest values of a whole cluster.
        if ["TpD", "Tpx", "Tex"].contains(key.prefix(3)) { return .other }
        switch key.prefix(2) {
        case "Tp":
            if chip.contains("M1"), efficiencyM1.contains(key) { return .efficiency }
            if chip.contains("M2"), efficiencyM2.contains(key) { return .efficiency }
            return .performance
        case "Te": return .efficiency
        case "Tg": return .gpu
        // On these two they warm up with the performance cores, not with the memory.
        case "Tm": return chip.contains("M5 Pro") || chip.contains("M5 Max") ? .other : .memory
        case "TH": return .storage
        case "TB": return .battery
        case "TW": return .wireless
        case "Ta": return key == "TaLP" || key == "TaRF" ? .airflow : .other
        case "Ts": return key == "Ts0P" || key == "Ts1P" ? .enclosure : .other
        case "TC": return key == "TCHP" ? .power : .other
        case "TP": return key == "TPSP" || key == "TPSD" ? .power : .other
        default: return .other
        }
    }
    private static func value(_ key: String) -> Int? {
        let tail = Array(key.suffix(2))
        guard let high = values[tail[0]], let low = values[tail[1]] else { return nil }
        return high * digits.count + low
    }

    /// Keys that belong together, by group and in order.
    static func parts(keys: [String], chip: String) -> [SensorGroup: [[String]]] {
        var found: [SensorGroup: [String]] = [:]
        for key in Set(keys) { if let group = group(key, chip: chip) { found[group, default: []].append(key) } }
        return Dictionary(uniqueKeysWithValues: found.map { group, keys in
            let sorted = keys.sorted { (value($0) ?? .max, $0) < (value($1) ?? .max, $1) }
            // The first chip names a point by its third character and has four values for each.
            if group.isCPU, sorted.allSatisfy({ "abxz".contains($0.suffix(1)) }) { return (group, Dictionary(grouping: sorted) { $0.prefix(3) }.values.sorted { $0[0] < $1[0] }) }
            // The numbers of these two leave gaps in the middle of a core.
            if group == .performance, chip.contains("M4 Pro") || chip.contains("M4 Max"), sorted.count % 3 == 0 { return (group, stride(from: 0, to: sorted.count, by: 3).map { Array(sorted[$0..<$0 + 3]) }) }
            return (group, group.isCPU || group == .gpu ? runs(sorted) : sorted.map { [$0] })
        })
    }
    public static func sensors(keys: [String], chip: String) -> [Sensor] {
        var parts = parts(keys: keys, chip: chip)
        // Only where it has been measured; any other chip shows its points as they are.
        for group in [SensorGroup.performance, .efficiency] where chip.contains("M3") {
            guard let runs = parts[group] else { continue }
            let (cores, rest) = cores(runs, paired: group == .performance)
            parts[group] = cores
            if !rest.isEmpty { parts[.other, default: []] += rest.flatMap { $0 }.map { [$0] } }
        }
        return SensorGroup.allCases.flatMap { group in (parts[group] ?? []).enumerated().map { Sensor(keys: $1, group: group, number: $0 + 1) } }
    }
    /// Newer chips give each measuring point two or three neighbouring keys ("Tp04", "Tp05", "Tp06"), older ones a single one.
    private static func runs(_ keys: [String]) -> [[String]] {
        var runs: [[String]] = []
        for key in keys {
            if let last = runs.last?.last, let before = value(last), let now = value(key), now == before + 1 { runs[runs.count - 1].append(key) } else { runs.append([key]) }
        }
        return runs.flatMap { run -> [[String]] in
            let size = run.count % 3 == 0 ? 3 : run.count == 2 ? 2 : 1
            return stride(from: 0, to: run.count, by: size).map { Array(run[$0..<min(run.count, $0 + size)]) }
        }
    }
    /// The cores among the measuring points, and what is none, as measured on an M3 Max. Beside groups of three, a group of two only
    /// repeats the highest values of a whole cluster. `paired` cores have two points each, which warm up together: those of up to four
    /// cores, their second points, two of the cluster itself, then the remaining cores in the same order.
    private static func cores(_ runs: [[String]], paired: Bool) -> (cores: [[String]], rest: [[String]]) {
        let points = runs.filter { $0.count == 3 }, summaries = runs.filter { $0.count != 3 }
        guard !points.isEmpty else { return (runs, []) }
        guard paired, let size = [6, 4].first(where: { points.count % (2 * $0 + 2) == 0 }) else { return (points, summaries) }
        var cores: [[String]] = [], rest = summaries
        for start in stride(from: 0, to: points.count, by: 2 * size + 2) {
            for index in 0..<4 { cores.append(points[start + index] + points[start + 4 + index]) }
            rest += [points[start + 8], points[start + 9]]
            for index in 0..<(size - 4) { cores.append(points[start + 10 + index] + points[start + 10 + size - 4 + index]) }
        }
        return (cores, rest)
    }

    /// A part of the chip that is switched off reports a few degrees around zero or exactly 40; both say "asleep", not a temperature.
    /// Everything else in a Mac can be that cold, or 40 degrees warm, and says 0 when it is not there.
    public static func isAsleep(_ celsius: Double, _ group: SensorGroup) -> Bool { isChip(group) ? (-20..<10).contains(celsius) || celsius == 40 : celsius == 0 }
    public static func isPlausible(_ celsius: Double, _ group: SensorGroup) -> Bool { ((isChip(group) ? 10 : -40)..<130).contains(celsius) }
    private static func isChip(_ group: SensorGroup) -> Bool { group.isCPU || group == .gpu || group == .other }
}

/// Reads all sensors and fans. Not for the main thread: a few hundred answers take some milliseconds.
public final class ClimateReader {
    public struct Snapshot: Equatable, Sendable {
        public var fans: [Fan] = []
        /// The flag that keeps macOS from reacting to heat is set. Without a fan taken it helps nobody.
        public var flag = false
        /// Celsius by sensor id. A sleeping sensor counts as cold and reads 0; one that does not answer is missing.
        public var sensors: [String: Double] = [:]
        public var climate = Climate()
        /// Sensors with an impossible value.
        public var broken: Set<String> = []
        public init() {}
    }
    public let sensors: [Sensor]
    private let smc: SMCAccess
    /// Sensors nobody knows the meaning of; "any sensor" leaves them out.
    private let vague: Set<String>
    /// Every measuring point of the processor, also those that are no core: they all count for its average.
    private let processor: [[String]]

    /// `groups` limits the work to some kinds.
    public init(smc: SMCAccess, chip: String = ClimateReader.chip, groups: Set<SensorGroup> = Set(SensorGroup.allCases)) {
        self.smc = smc
        let numeric: Set<String> = ["flt ", "ioft", "sp78"]
        let readable = smc.keys().filter { key in key.hasPrefix("T") && smc.read(key).map { numeric.contains($0.type) } == true }
        // A core this Mac does not have reads as asleep for ever; nothing tells it from a resting one, so it is only shown once it has been awake.
        sensors = SensorCatalog.sensors(keys: readable, chip: chip).filter { groups.contains($0.group) }
        vague = Set(sensors.filter { $0.group == .other }.map(\.id))
        let parts = SensorCatalog.parts(keys: readable, chip: chip)
        processor = [SensorGroup.performance, .efficiency].filter(groups.contains).flatMap { parts[$0] ?? [] }
    }
    public static var chip: String { SystemText.read("machdep.cpu.brand_string") ?? "" }

    private static func average(_ values: [Double]) -> Double? { values.isEmpty ? nil : values.reduce(0, +) / Double(values.count) }

    /// Without `everything` the sensors of unknown meaning are left out, more than half of all keys.
    public func read(everything: Bool = true) -> Snapshot {
        var next = Snapshot(), known: [String: Double?] = [:]
        func number(_ key: String) -> Double? {
            if let found = known[key] { return found }
            let answer = smc.read(key)?.number; known[key] = .some(answer); return answer
        }
        func good(_ values: [Double], _ group: SensorGroup) -> [Double] { values.filter { !SensorCatalog.isAsleep($0, group) && SensorCatalog.isPlausible($0, group) } }
        next.fans = FanController.fans(smc); next.flag = smc.read(FanController.flag)?.number == 1
        for sensor in sensors where everything || !vague.contains(sensor.id) {
            let answers = sensor.keys.compactMap(number)
            guard !answers.isEmpty else { continue }
            if let average = Self.average(good(answers, sensor.group)) { next.sensors[sensor.id] = average }
            else if answers.allSatisfy({ SensorCatalog.isAsleep($0, sensor.group) }) { next.sensors[sensor.id] = 0 } else if !vague.contains(sensor.id) { next.broken.insert(sensor.id) }
        }
        func values(_ belongs: (SensorGroup) -> Bool) -> [Double] { sensors.filter { belongs($0.group) }.compactMap { next.sensors[$0.id] }.filter { $0 > 0 } }
        next.climate = Climate(sensors: next.sensors.filter { !vague.contains($0.key) },
                               averageCPU: Self.average(processor.compactMap { Self.average(good($0.compactMap(number), .performance)) }), highestCPU: values(\.isCPU).max(),
                               averageGPU: Self.average(values { $0 == .gpu }))
        return next
    }
}
