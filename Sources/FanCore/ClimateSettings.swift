import Foundation

extension KeyedDecodingContainer {
    /// A field that is missing or cannot be read keeps its default, and none of the others is lost with it.
    func read<T: Decodable>(_ key: Key, into value: inout T) { if let found = try? decodeIfPresent(T.self, forKey: key) { value = found } }
}

/// The fan speed the menu bar shows.
public enum MenuFan: Codable, Hashable, Sendable { case hidden, fastest, average, fan(Int) }

/// BStoeq's second item in the menu bar and the menu below it.
public struct ClimateBarSettings: Codable, Equatable, Sendable {
    public static let most = 2
    public var on = true
    public var temperatures: [FanTrigger] = [.anySensor, .averageCPU]
    public var fan = MenuFan.average
    /// Two short lines in small type: the temperatures above, the fans below. Otherwise all of it in one line.
    public var stacked = true
    /// Smaller type on the single line.
    public var small = true
    /// Numbers without their units.
    public var short = false
    /// Hot values in orange and red.
    public var colors = true
    /// The sign that BStoeq holds the fans in red.
    public var redMark = true
    public var icon = true
    /// Says so when the menu bar has no room for the item.
    public var tellsWhenHidden = true
    /// Where the menu has the fans and the links: above the temperatures or below them.
    public var fansFirst = true, linksFirst = false
    public init() {}
    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        c.read(.on, into: &on); c.read(.temperatures, into: &temperatures); c.read(.fan, into: &fan); c.read(.stacked, into: &stacked); c.read(.small, into: &small); c.read(.short, into: &short)
        c.read(.colors, into: &colors); c.read(.redMark, into: &redMark); c.read(.icon, into: &icon); c.read(.tellsWhenHidden, into: &tellsWhenHidden); c.read(.fansFirst, into: &fansFirst); c.read(.linksFirst, into: &linksFirst)
    }
    public var showsSomething: Bool { on && !(temperatures.isEmpty && fan == .hidden) }
}

public struct ClimateAlertSettings: Codable, Equatable, Sendable {
    public static let limits = 40.0...120.0
    public var anySensor = true, anyLimit = 100.0
    public var processor = false, processorLimit = 100.0
    public var rules = false, shutdown = true, battery = true
    /// As a card on the screen; by mail is up to MailSettings.
    public var onScreen = true
    public var sound = false, soundName = "Basso"
    public init() {}
    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        c.read(.anySensor, into: &anySensor); c.read(.anyLimit, into: &anyLimit); c.read(.processor, into: &processor); c.read(.processorLimit, into: &processorLimit)
        c.read(.rules, into: &rules); c.read(.shutdown, into: &shutdown); c.read(.battery, into: &battery); c.read(.onScreen, into: &onScreen); c.read(.sound, into: &sound); c.read(.soundName, into: &soundName)
    }
    /// Whether temperatures have to be measured for it all the time.
    public var watches: Bool { anySensor || processor || rules }
}

public struct ClimateLogSettings: Codable, Equatable, Sendable {
    public enum Rotation: String, Codable, CaseIterable, Sendable { case never, start, daily }
    public var on = false, sensors = true, fans = true, alerts = true
    /// The battery's capacity and cycles.
    public var health = true
    /// Dates as in ISO 8601, with the time zone.
    public var isoDates = true
    public var interval = 2.0
    public var rotation = Rotation.start
    /// Empty means the usual folder.
    public var folder = ""
    public init() {}
    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        c.read(.on, into: &on); c.read(.sensors, into: &sensors); c.read(.fans, into: &fans); c.read(.alerts, into: &alerts); c.read(.health, into: &health)
        c.read(.isoDates, into: &isoDates); c.read(.interval, into: &interval); c.read(.rotation, into: &rotation); c.read(.folder, into: &folder)
    }
}

/// Everything the temperature page remembers. A field that cannot be read falls back alone.
public struct ClimateSettings: Codable, Equatable, Sendable {
    public var fans = FanSettings()
    public var fahrenheit = false
    public var interval = 2.0
    public var drives = false
    public var hidden: Set<SensorGroup> = [.other]
    public var bar = ClimateBarSettings()
    public var alerts = ClimateAlertSettings()
    public var log = ClimateLogSettings()
    public var mail = MailSettings()
    public init() {}

    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        c.read(.fans, into: &fans); c.read(.fahrenheit, into: &fahrenheit); c.read(.interval, into: &interval); c.read(.drives, into: &drives); c.read(.hidden, into: &hidden)
        c.read(.bar, into: &bar); c.read(.alerts, into: &alerts); c.read(.log, into: &log); c.read(.mail, into: &mail)
        normalize()
    }
    public mutating func normalize() {
        fans.normalize()
        interval = interval.isFinite ? min(60, max(1, interval)) : 2
        bar.temperatures = Array(bar.temperatures.filter { $0 != .always }.prefix(ClimateBarSettings.most))
        if case .fan(let id) = bar.fan, !(0..<FanLimits.most).contains(id) { bar.fan = .average }
        alerts.anyLimit = Self.limit(alerts.anyLimit); alerts.processorLimit = Self.limit(alerts.processorLimit)
        log.interval = log.interval.isFinite ? min(60, max(1, log.interval)) : 2
        if !(1...65535).contains(mail.port) { mail.port = 465 }
    }
    private static func limit(_ value: Double) -> Double {
        value.isFinite ? min(ClimateAlertSettings.limits.upperBound, max(ClimateAlertSettings.limits.lowerBound, value)) : 100
    }
    /// Whether something needs the temperatures although nobody looks at the page. The rules only do when the fans can be reached.
    public func watches(fansInReach: Bool) -> Bool { fansInReach && fans.mode != .system || alerts.watches || log.on || bar.showsSomething }

    public var unit: String { fahrenheit ? "°F" : "°C" }
    /// In the chosen unit, rounded as it is shown.
    public func number(_ celsius: Double) -> Int { Int((fahrenheit ? celsius * 9 / 5 + 32 : celsius).rounded()) }
    public func degrees(_ celsius: Double) -> String { "\(number(celsius)) \(unit)" }
}

public enum ClimateAlert: Equatable, Sendable {
    case sensor(id: String, celsius: Double), processor(celsius: Double)
    case rulesOn, rulesOff
    /// Not regulated by anybody: a held fan that does not turn.
    case fan(Int)
}

/// Decides what is worth a message. The same thing is not said again within ten minutes; heat that stays is.
public struct ClimateAlertPolicy: Sendable {
    public static let pause: TimeInterval = 600
    private var last: [String: Date] = [:]
    /// The user knows that a rule is running.
    private var rulesTold = false
    private var stuckSince: [Int: Date] = [:]
    public init() {}

    /// `rulesActive` is nil while a rule matches but somebody else has the fans.
    public mutating func check(_ settings: ClimateAlertSettings, climate: Climate, rulesActive: Bool?, at now: Date) -> [ClimateAlert] {
        var found: [ClimateAlert] = []
        if settings.anySensor, let hottest = climate.sensors.max(by: { $0.value < $1.value }) {
            if crossed("any", hottest.value, settings.anyLimit, now) { found.append(.sensor(id: hottest.key, celsius: hottest.value)) }
        }
        if settings.processor, let value = climate.highestCPU, crossed("cpu", value, settings.processorLimit, now) { found.append(.processor(celsius: value)) }
        // Bursts of work switch a rule on and off all the time: say it once, and its end only if the beginning was said.
        if !settings.rules { rulesTold = false }
        else if rulesActive == true, !rulesTold, !paused("rules", now) { rulesTold = true; last["rules"] = now; found.append(.rulesOn) }
        else if rulesActive == false, rulesTold { rulesTold = false; found.append(.rulesOff) }
        return found
    }
    /// The user chose another way to run the fans.
    public mutating func forgetRules() { rulesTold = false }
    private func paused(_ key: String, _ now: Date) -> Bool { last[key].map { now.timeIntervalSince($0) < Self.pause } ?? false }
    private mutating func crossed(_ key: String, _ value: Double, _ limit: Double, _ now: Date) -> Bool {
        guard value >= limit, !paused(key, now) else { return false }
        last[key] = now; return true
    }
    /// Fans that BStoeq holds and that should turn but have not for a while.
    public mutating func stuck(_ fans: [Fan], held: Bool, at now: Date) -> [ClimateAlert] {
        guard held else { stuckSince = [:]; return [] }
        var found: [ClimateAlert] = []
        for fan in fans {
            guard fan.forced, let target = fan.target, target >= fan.lowest, fan.speed < fan.lowest / 2 else { stuckSince[fan.id] = nil; continue }
            let since = stuckSince[fan.id] ?? now
            stuckSince[fan.id] = since
            guard now.timeIntervalSince(since) > 30 else { continue }
            if paused("fan\(fan.id)", now) { continue }
            last["fan\(fan.id)"] = now; found.append(.fan(fan.id))
        }
        return found
    }
}
