import Foundation

public struct Alarm: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var name = ""
    public var hour = 8
    public var minute = 0
    /// 1 is Sunday, as in `Calendar`. Empty means once, at the next such time.
    public var weekdays: Set<Int> = []
    public var sound = "Glass"
    public var enabled = true { didSet { if !enabled { snoozedUntil = nil } } }
    public private(set) var snoozedUntil: Date?
    public init() {}

    /// The first time after `date` this alarm rings. A snooze that ended while nobody could hear it is still due.
    public func nextFire(after date: Date, calendar: Calendar = .current) -> Date? {
        guard enabled, (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        if weekdays.isEmpty, let snoozedUntil { return snoozedUntil }
        let days = weekdays.isEmpty ? [nil] : weekdays.map(Optional.some)
        let next = days.compactMap { day in
            calendar.nextDate(after: date, matching: DateComponents(hour: hour, minute: minute, second: 0, weekday: day), matchingPolicy: .nextTime)
        }.min()
        // When the clocks go back, an hour comes twice: a repeating alarm rang the first time.
        if !weekdays.isEmpty, let next, let first = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: next), first < next { return nextFire(after: next, calendar: calendar) }
        return [next, snoozedUntil].compactMap { $0 }.min()
    }
    /// An alarm without weekdays has switched itself off by ringing and is on again until then.
    public mutating func snooze(until date: Date) {
        if weekdays.isEmpty { enabled = true }
        if enabled { snoozedUntil = date }
    }
    public mutating func rang() { snoozedUntil = nil; if weekdays.isEmpty { enabled = false } }
}

public struct Stopwatch: Codable, Equatable, Sendable {
    public private(set) var startedAt: Date?
    public private(set) var accumulated: TimeInterval = 0
    /// Total time at each lap.
    public private(set) var laps: [TimeInterval] = []
    public init() {}
    public var running: Bool { startedAt != nil }
    public func elapsed(at now: Date = Date()) -> TimeInterval { accumulated + (startedAt.map { max(0, now.timeIntervalSince($0)) } ?? 0) }
    public mutating func start(at now: Date = Date()) { if startedAt == nil { startedAt = now } }
    public mutating func pause(at now: Date = Date()) { accumulated = elapsed(at: now); startedAt = nil }
    public mutating func lap(at now: Date = Date()) { if running { laps.append(elapsed(at: now)) } }
    public mutating func reset() { self = Stopwatch() }
}

/// A countdown that survives a restart: it stores when it ends, not how much is left.
public struct Countdown: Codable, Equatable, Sendable {
    public private(set) var duration: TimeInterval
    public private(set) var endsAt: Date?
    public private(set) var pausedRemaining: TimeInterval?
    /// How long the run takes since it was extended.
    private var extended: TimeInterval?
    public init(duration: TimeInterval) { self.duration = max(0, duration) }
    public var running: Bool { endsAt != nil }
    public var active: Bool { endsAt != nil || pausedRemaining != nil }
    public func remaining(at now: Date = Date()) -> TimeInterval { endsAt.map { max(0, $0.timeIntervalSince(now)) } ?? pausedRemaining ?? duration }
    public func progress(at now: Date = Date()) -> Double { min(1, max(0, 1 - remaining(at: now) / (extended ?? duration))) }
    public func finished(at now: Date = Date()) -> Bool { endsAt.map { $0 <= now } ?? false }
    public mutating func start(at now: Date = Date()) { endsAt = now.addingTimeInterval(pausedRemaining ?? duration); pausedRemaining = nil }
    public mutating func pause(at now: Date = Date()) { if endsAt != nil { pausedRemaining = max(1, remaining(at: now)); endsAt = nil } }
    public mutating func reset() { endsAt = nil; pausedRemaining = nil; extended = nil }
    public mutating func extend(by seconds: TimeInterval, at now: Date = Date()) { endsAt = max(now, endsAt ?? now).addingTimeInterval(seconds); extended = remaining(at: now) }
}

public struct DateCountdown: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    /// Noon GMT of the chosen day, which stays the same day wherever the Mac goes.
    public private(set) var date: Date
    public init(name: String, date: Date, calendar: Calendar = .current) { self.name = name; self.date = Self.day(of: date, calendar) }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id); name = try c.decode(String.self, forKey: .name); date = try c.decode(Date.self, forKey: .date)
        // An earlier build stored a moment of that day, by the clock of this Mac.
        if date.timeIntervalSinceReferenceDate.remainder(dividingBy: 86400).magnitude != 43200 { date = Self.day(of: date, .current) }
    }
    /// Whole days by the calendar: tomorrow is 1 even when it is minutes away; the past is negative.
    public func days(from now: Date = Date(), calendar: Calendar = .current) -> Int { Int((date.timeIntervalSince(Self.day(of: now, calendar)) / 86400).rounded()) }
    private static func day(of moment: Date, _ calendar: Calendar) -> Date {
        let local = moment.timeIntervalSinceReferenceDate + Double(calendar.timeZone.secondsFromGMT(for: moment))
        return Date(timeIntervalSinceReferenceDate: (local / 86400).rounded(.down) * 86400 + 43200)
    }
}

/// Work and rest in turns.
public struct BreakPlan: Codable, Equatable, Sendable {
    public enum Phase: String, Codable, Sendable { case work, rest }
    public var workMinutes: Int
    public var restMinutes: Int
    public private(set) var phase = Phase.work
    public private(set) var phaseEnds: Date
    public init(workMinutes: Int, restMinutes: Int, now: Date = Date()) {
        self.workMinutes = min(240, max(1, workMinutes)); self.restMinutes = min(120, max(1, restMinutes))
        phaseEnds = now.addingTimeInterval(Double(self.workMinutes) * 60)
    }
    public func remaining(at now: Date = Date()) -> TimeInterval { max(0, phaseEnds.timeIntervalSince(now)) }
    /// The phase that begins now, or nil when nothing changes. A Mac that slept through several phases
    /// starts a fresh stretch of work: it has had its rest.
    public mutating func advance(at now: Date = Date()) -> Phase? {
        guard now >= phaseEnds else { return nil }
        if phase == .rest || now.timeIntervalSince(phaseEnds) > Double(restMinutes) * 60 { begin(.work, at: now) } else { begin(.rest, at: now) }
        return phase
    }
    public mutating func begin(_ next: Phase, at now: Date = Date()) {
        phase = next
        phaseEnds = now.addingTimeInterval(Double(next == .work ? workMinutes : restMinutes) * 60)
    }
    public mutating func postpone(minutes: Int, at now: Date = Date()) { phase = .work; phaseEnds = now.addingTimeInterval(Double(max(1, minutes)) * 60) }
}

public enum ClockText {
    /// "1:02:03", "02:03"; with `tenths` "02:03,4" in the way of the locale. Remaining time is rounded up so
    /// that a timer shows 1 until it is over.
    public static func duration(_ seconds: TimeInterval, tenths: Bool = false, roundUp: Bool = false, separator: String = ".") -> String {
        let value = seconds.isFinite ? min(max(0, seconds), 3_599_999) : 0
        let whole = Int(roundUp ? value.rounded(.up) : value.rounded(.down))
        let clock = whole >= 3600 ? String(format: "%d:%02d:%02d", whole / 3600, whole / 60 % 60, whole % 60) : String(format: "%02d:%02d", whole / 60, whole % 60)
        return tenths ? clock + separator + String(Int(value * 10) % 10) : clock
    }
}

public struct WorldClock: Codable, Equatable, Identifiable, Sendable {
    public var id: String { zone }
    /// Time zone identifier.
    public var zone: String
    public init(zone: String) { self.zone = zone }

    /// What the app's languages call the cities. macOS names some after a larger one with the same time, Montreal after
    /// Toronto; those are left out and keep their own name.
    private static let names: [String: [String: String]] = {
        let zones = TimeZone.knownTimeZoneIdentifiers.filter { $0.contains("/") }, formatter = DateFormatter(); formatter.dateFormat = "VVV"
        let all = Dictionary(uniqueKeysWithValues: AppLanguage.allCases.filter { $0 != .system }.map { language in
            formatter.locale = Locale(identifier: language.rawValue)
            return (language.rawValue, Dictionary(uniqueKeysWithValues: zones.map { formatter.timeZone = TimeZone(identifier: $0); return ($0, formatter.string(from: Date())) }))
        })
        let english = all["en"] ?? [:], bearers = Dictionary(grouping: english.values) { $0 }.mapValues(\.count)
        return all.mapValues { $0.filter { zone, _ in bearers[english[zone, default: ""]] == 1 || english[zone, default: ""].matchesSearch(city(zone)) } }
    }()
    /// "America/New_York" → "New York".
    private static func city(_ zone: String) -> String {
        (zone.split(separator: "/").last.map(String.init) ?? zone).replacingOccurrences(of: "_", with: " ")
    }
    /// "Europe/London" → "Londra" in Turkish.
    public static func city(_ zone: String, locale: Locale) -> String { names[locale.language.languageCode?.identifier ?? ""]?[zone] ?? city(zone) }
    /// Hours the place is ahead of `home` at that moment.
    public static func difference(_ zone: String, home: TimeZone = .current, at date: Date) -> Double? {
        TimeZone(identifier: zone).map { Double($0.secondsFromGMT(for: date) - home.secondsFromGMT(for: date)) / 3600 }
    }
    public static func isDaytime(_ zone: String, at date: Date) -> Bool {
        guard let zone = TimeZone(identifier: zone) else { return true }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
        return (6..<19).contains(calendar.component(.hour, from: date))
    }
    /// "+3", "−5:30", "0".
    public static func differenceText(_ hours: Double) -> String {
        let minutes = Int((abs(hours) * 60).rounded())
        guard minutes > 0 else { return "0" }
        return (hours < 0 ? "−" : "+") + (minutes % 60 == 0 ? "\(minutes / 60)" : String(format: "%d:%02d", minutes / 60, minutes % 60))
    }
    /// Zones of real places whose city, region or localized name holds the text, every city once.
    public static func search(_ text: String, locale: Locale) -> [String] {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return [] }
        var seen = Set<String>()
        return TimeZone.knownTimeZoneIdentifiers.filter { $0.contains("/") }.map { ($0, city($0, locale: locale)) }.filter { id, city in
            city.matchesSearch(text) || id.replacingOccurrences(of: "_", with: " ").matchesSearch(text) ||
                (TimeZone(identifier: id)?.localizedName(for: .generic, locale: locale)?.matchesSearch(text) ?? false)
        }.sorted { a, b in
            func starts(_ city: String) -> Bool { city.range(of: text, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) != nil }
            return starts(a.1) != starts(b.1) ? starts(a.1) : a.1.compare(b.1, locale: locale) == .orderedAscending
        }.filter { seen.insert($0.1).inserted }.map(\.0)
    }
}
