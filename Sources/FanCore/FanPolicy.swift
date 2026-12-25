import Foundation

public enum FanMode: String, Codable, CaseIterable, Sendable {
    /// macOS decides; BStoeq only watches.
    case system
    case manual, maximum
    /// Rules decide: every matching rule runs its fan at full speed, or at the speed the rule names.
    case rulesFull, rulesGradual
}

public enum FanTrigger: Codable, Hashable, Sendable {
    case always, anySensor, averageCPU, highestCPU, sensor(String)
}

public struct FanRule: Codable, Equatable, Identifiable, Sendable {
    public static let limits = 40.0...110.0
    public var id = UUID()
    /// nil means every fan.
    public var fan: Int?
    /// Share of the way from the fan's lowest to its highest speed, 0...100.
    public var percent: Double
    public var trigger: FanTrigger
    /// Degrees Celsius, whatever unit is shown.
    public var threshold: Double
    public init(fan: Int? = nil, percent: Double = 50, trigger: FanTrigger = .highestCPU, threshold: Double = 80) {
        self.fan = fan; self.percent = percent; self.trigger = trigger; self.threshold = threshold
    }
    public var normalized: FanRule {
        var rule = self
        rule.percent = percent.isFinite ? min(100, max(0, percent)) : 100
        rule.threshold = threshold.isFinite ? min(Self.limits.upperBound, max(Self.limits.lowerBound, threshold)) : 80
        if let fan, !(0..<FanLimits.most).contains(fan) { rule.fan = nil }
        return rule
    }
}

public enum FanLimits {
    /// More fans than any Mac has.
    public static let most = 8
    /// The helper gives the fans back when the app has not spoken for this long.
    public static let lease: TimeInterval = 12
    /// From here on the helper runs held fans at full speed, whatever it was asked for, until it is this much cooler.
    /// It looks at averages: a single busy core reaches 110 degrees and more without any harm.
    public static let danger = 95.0, relief = 8.0
    /// A rule that is active stays so until the temperature is this far below its threshold.
    public static let hysteresis = 3.0
    /// And it has to stay cooler for this long. The temperature of a processor jumps, but giving the fans back and taking them again takes many seconds.
    /// The step down to a slower rule waits as long, or the fans would swing with every burst of work.
    public static let linger: TimeInterval = 15
    /// An active rule survives without an answer from its sensor for this long.
    public static let silence: TimeInterval = 60
}

public struct Fan: Equatable, Sendable, Identifiable {
    public var id: Int
    public var speed: Double, lowest: Double, highest: Double
    /// Somebody, not necessarily BStoeq, has taken this fan from macOS.
    public var forced: Bool
    /// The speed the controller aims at.
    public var target: Double?
    public init(id: Int, speed: Double, lowest: Double, highest: Double, forced: Bool = false, target: Double? = nil) {
        self.id = id; self.speed = speed; self.lowest = lowest; self.highest = highest; self.forced = forced; self.target = target
    }
    public func speed(percent: Double) -> Double { lowest + (highest - lowest) * min(100, max(0, percent)) / 100 }
    public func percent(speed: Double) -> Double { highest > lowest ? min(100, max(0, (speed - lowest) / (highest - lowest) * 100)) : 0 }
}

/// The temperatures the rules look at.
public struct Climate: Equatable, Sendable {
    /// By sensor key, Celsius.
    public var sensors: [String: Double]
    public var averageCPU: Double?, highestCPU: Double?, averageGPU: Double?
    public init(sensors: [String: Double] = [:], averageCPU: Double? = nil, highestCPU: Double? = nil, averageGPU: Double? = nil) {
        self.sensors = sensors; self.averageCPU = averageCPU; self.highestCPU = highestCPU; self.averageGPU = averageGPU
    }
    /// What decides whether held fans are too slow.
    public var strain: Double? { [averageCPU, averageGPU].compactMap { $0 }.max() }
    public func value(_ trigger: FanTrigger) -> Double? {
        switch trigger {
        case .always: nil
        case .anySensor: sensors.values.max()
        case .averageCPU: averageCPU
        case .highestCPU: highestCPU
        case .sensor(let key): sensors[key]
        }
    }
}

/// Decides which rules hold. It remembers the active ones, so that a temperature at the threshold does not switch the fans on and off.
public struct FanRuleEngine: Sendable {
    public private(set) var active: Set<UUID> = []
    /// The one behind the highest speed that counts right now.
    public private(set) var leading: UUID?
    /// Since when an active rule has been below its threshold.
    private var below: [UUID: Date] = [:]
    /// Since when an active rule has been cool enough to end.
    private var cooling: [UUID: Date] = [:]
    /// Since when the sensor of an active rule has been silent.
    private var missing: [UUID: Date] = [:]
    public init() {}

    /// Percent by fan; a fan no rule claims is missing and stays with macOS. The strongest rule wins.
    /// For the first seconds below its threshold an active rule counts like before. After that it only keeps the fan from macOS until it ends:
    /// as soon as another one matches, that one names the speed.
    public mutating func decide(_ rules: [FanRule], fans: [Int], climate: Climate, fullSpeed: Bool, at now: Date) -> [Int: Double] {
        var next = Set<UUID>(), below: [UUID: Date] = [:], cooling: [UUID: Date] = [:], missing: [UUID: Date] = [:], wanted: [Int: (percent: Double, rule: UUID)] = [:], late = wanted
        for rule in rules.map(\.normalized) {
            let goesOn = active.contains(rule.id)
            var ends = false
            if rule.trigger != .always {
                if let value = climate.value(rule.trigger) {
                    if value < rule.threshold {
                        guard goesOn else { continue }
                        let since = self.below[rule.id] ?? now
                        below[rule.id] = since; ends = now.timeIntervalSince(since) >= FanLimits.linger
                        if value < rule.threshold - FanLimits.hysteresis {
                            let since = self.cooling[rule.id] ?? now
                            guard now.timeIntervalSince(since) < FanLimits.linger else { continue }
                            cooling[rule.id] = since
                        }
                    }
                }
                // A sensor that skips some answers must not let a hot Mac's fans go; one that is gone, such as an unplugged drive, must.
                else {
                    let since = self.missing[rule.id] ?? now
                    guard goesOn, now.timeIntervalSince(since) < FanLimits.silence else { continue }
                    missing[rule.id] = since
                }
            }
            next.insert(rule.id)
            let percent = fullSpeed ? 100 : rule.percent
            for fan in fans where rule.fan == nil || rule.fan == fan {
                if ends { if percent < late[fan]?.percent ?? .infinity { late[fan] = (percent, rule.id) } }
                else if percent > wanted[fan]?.percent ?? -1 { wanted[fan] = (percent, rule.id) }
            }
        }
        active = next; self.below = below; self.cooling = cooling; self.missing = missing
        let result = wanted.merging(late) { matching, _ in matching }
        leading = result.values.max { $0.percent < $1.percent }?.rule
        return result.mapValues(\.percent)
    }
    public mutating func reset() { active = []; leading = nil; below = [:]; cooling = [:]; missing = [:] }
}

/// Moves a fan to a new speed evenly over the chosen time.
public struct FanRamp: Equatable, Sendable {
    private var from = 0.0, to = 0.0, began = Date.distantPast
    public init() {}
    public mutating func speed(for target: Double, current: Double, over seconds: Double, at now: Date) -> Double {
        if target != to || began == .distantPast {
            from = began == .distantPast ? current : value(over: seconds, at: now)
            to = target; began = now
        }
        return value(over: seconds, at: now)
    }
    private func value(over seconds: Double, at now: Date) -> Double {
        guard seconds > 0 else { return to }
        let share = min(1, max(0, now.timeIntervalSince(began) / seconds))
        return from + (to - from) * share
    }
}

/// Everything the page remembers about fans. A field that cannot be read falls back alone.
public struct FanSettings: Codable, Equatable, Sendable {
    /// Counts from the moment the helper is installed; until then macOS has the fans.
    public var mode = FanMode.rulesGradual
    /// Percent by fan number. One that was never set runs at full speed: too loud is better than too hot.
    public var manual: [Int: Double] = [:]
    public var linked = true
    /// Which of the two each place offers.
    public var manualInsteadOfMaximum = true, gradualInsteadOfFull = true
    public var adapterRules = FanSettings.curve
    public var batteryRules = FanSettings.curve
    public var gradual = 10.0
    public init() {}

    /// The fans follow the average of the processor in steps of five degrees.
    public static var curve: [FanRule] {
        [(45, 25), (50, 30), (55, 45), (60, 60), (65, 70), (70, 80), (75, 90), (80, 100)].map { FanRule(percent: $0.1, trigger: .averageCPU, threshold: $0.0) }
    }

    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        c.read(.mode, into: &mode); c.read(.manual, into: &manual); c.read(.linked, into: &linked); c.read(.adapterRules, into: &adapterRules); c.read(.batteryRules, into: &batteryRules)
        c.read(.manualInsteadOfMaximum, into: &manualInsteadOfMaximum); c.read(.gradualInsteadOfFull, into: &gradualInsteadOfFull); c.read(.gradual, into: &gradual)
        normalize()
    }
    public mutating func normalize() {
        manual = manual.filter { (0..<FanLimits.most).contains($0.key) && $0.value.isFinite }.mapValues { min(100, max(0, $0)) }
        // One slider can only show one speed.
        if linked, let highest = manual.values.max() { manual = manual.mapValues { _ in highest } }
        adapterRules = adapterRules.prefix(50).map(\.normalized); batteryRules = batteryRules.prefix(50).map(\.normalized)
        gradual = gradual.isFinite ? min(120, max(1, gradual)) : 10
    }
    public func rules(onBattery: Bool) -> [FanRule] { onBattery ? batteryRules : adapterRules }
    /// One slider for all shows the highest of them, also for a fan that this Mac has and the one before did not.
    public func percent(_ fan: Int) -> Double { (linked ? manual.values.max() : manual[fan]) ?? 100 }

    /// The three ways to choose from. The one in use is always among them.
    public var modes: [FanMode] {
        [.system, mode == .maximum || mode != .manual && !manualInsteadOfMaximum ? .maximum : .manual,
         mode == .rulesFull || mode != .rulesGradual && !gradualInsteadOfFull ? .rulesFull : .rulesGradual]
    }
    /// Changes what is offered, and with it the way in use.
    public mutating func offer(manual: Bool) {
        manualInsteadOfMaximum = manual
        if mode == .manual || mode == .maximum { mode = manual ? .manual : .maximum }
    }
    public mutating func offer(gradual: Bool) {
        gradualInsteadOfFull = gradual
        if mode == .rulesGradual || mode == .rulesFull { mode = gradual ? .rulesGradual : .rulesFull }
    }

    /// Percent by fan for the current mode; empty means macOS keeps all of them.
    public func wanted(fans: [Int], climate: Climate, onBattery: Bool, engine: inout FanRuleEngine, at now: Date) -> [Int: Double] {
        switch mode {
        case .system: engine.reset(); return [:]
        case .maximum: engine.reset(); return Dictionary(uniqueKeysWithValues: fans.map { ($0, 100) })
        case .manual: engine.reset(); return Dictionary(uniqueKeysWithValues: fans.map { ($0, percent($0)) })
        case .rulesFull, .rulesGradual: return engine.decide(rules(onBattery: onBattery), fans: fans, climate: climate, fullSpeed: mode == .rulesFull, at: now)
        }
    }
}
