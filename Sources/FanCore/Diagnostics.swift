import Darwin
import DriveSMART
import Foundation

public struct DriveTemperature: Equatable, Sendable, Identifiable {
    public var id: String, name: String, celsius: Double
    /// Share of its planned life the drive has used, percent.
    public var worn: Int
    /// Belongs to the drive itself, not to its place in the list: a rule must not move to another drive when one is unplugged.
    static func identifier(_ name: String, _ serial: String) -> String {
        "drive-" + String((name + "|" + serial).utf8.reduce(UInt64(0xcbf29ce484222325)) { ($0 ^ UInt64($1)) &* 0x100000001b3 }, radix: 16)
    }
    public static func now() -> [DriveTemperature] {
        var readings = [DriveReading](repeating: DriveReading(), count: 16)
        let count = Int(DriveSMARTRead(&readings, 16))
        return readings.prefix(count).enumerated().map { index, reading in
            let name = withUnsafeBytes(of: reading.model) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            let serial = withUnsafeBytes(of: reading.serial) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            return DriveTemperature(id: identifier(name, serial), name: name.isEmpty ? "SSD \(index + 1)" : name, celsius: reading.celsius, worn: Int(reading.percentUsed))
        }
    }
}

public struct BatteryHealth: Equatable, Sendable {
    public var cycles: Int, capacity: Int?, condition: String
    /// Apple's own judgement; anything but "Good" and "Normal" asks for service.
    public var needsService: Bool { !["good", "normal", ""].contains(condition.lowercased()) }
    public init(cycles: Int, capacity: Int?, condition: String) { self.cycles = cycles; self.capacity = capacity; self.condition = condition }

    /// The answer of `system_profiler SPPowerDataType -json`.
    public static func parse(_ data: Data) -> BatteryHealth? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let parts = root["SPPowerDataType"] as? [[String: Any]],
              let health = parts.compactMap({ $0["sppower_battery_health_info"] as? [String: Any] }).first else { return nil }
        let cycles = (health["sppower_battery_cycle_count"] as? NSNumber)?.intValue ?? 0
        let capacity = (health["sppower_battery_health_maximum_capacity"] as? String).flatMap { Int($0.filter(\.isNumber)) }
        return BatteryHealth(cycles: cycles, capacity: capacity, condition: health["sppower_battery_health"] as? String ?? "")
    }
}

/// A text the kernel knows about this Mac.
public enum SystemText {
    public static func read(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var text = [CChar](repeating: 0, count: size)
        return sysctlbyname(name, &text, &size, nil, 0) == 0 ? String(cString: text) : nil
    }
}

/// A clock nobody can set back, for everything that lasts a while. It goes on while the Mac sleeps.
public enum Steady {
    private static let began = (date: Date(), instant: ContinuousClock.now)
    public static var now: Date { began.date.addingTimeInterval(began.instant.duration(to: .now) / .seconds(1)) }
}

/// How the Mac went down the last time.
public struct LastShutdown: Equatable, Sendable {
    /// When the Mac started, and whether it had been shut down in an orderly way before. nil: the records do not say.
    public var started: Date?, orderly: Bool?
    /// Apple's own short note, which is documented nowhere.
    public var note: String
    public init(started: Date?, orderly: Bool?, note: String) { self.started = started; self.orderly = orderly; self.note = note }

    /// The records of macOS come month by month and in no useful order. `boot` is when the kernel says it started.
    /// A restart that installs an update writes no shutdown record either; then `updated` says that nothing was wrong.
    public static func judge(_ records: [(start: Bool, date: Date)], boot: Date? = nil, updated: (Date) -> Bool = { _ in false }, note: String) -> LastShutdown {
        let records = records.sorted { $0.date > $1.date }
        // The clock can have been set since; a start that was not written down is still the start.
        let recorded = records.first { record in record.start && boot.map { abs(record.date.timeIntervalSince($0)) < 600 } ?? true }?.date
        guard let started = recorded ?? boot else { return LastShutdown(started: nil, orderly: nil, note: note) }
        let orderly = records.first { $0.date < started }.map { !$0.start }
        return LastShutdown(started: started, orderly: orderly == false && updated(started) ? nil : orderly, note: note)
    }
    /// macOS writes down an update some minutes after the start that installed it.
    static func installs(_ history: Any?) -> [Date] {
        (history as? [[String: Any]] ?? []).filter { ($0["displayName"] as? String)?.hasPrefix("macOS") == true }.compactMap { $0["date"] as? Date }
    }
    /// `version` is the build of macOS at the last start BStoeq saw: right after an update the list does not know it yet.
    public static func now(version: String? = nil) -> LastShutdown {
        var records: [(start: Bool, date: Date)] = []
        setutxent_wtmp(0)
        while let entry = getutxent_wtmp() {
            let type = Int32(entry.pointee.ut_type)
            guard type == BOOT_TIME || type == SHUTDOWN_TIME else { continue }
            records.append((type == BOOT_TIME, Date(timeIntervalSince1970: Double(entry.pointee.ut_tv.tv_sec))))
        }
        endutxent_wtmp()
        let note = SystemText.read("kern.shutdownreason")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var boot = timeval(), size = MemoryLayout<timeval>.size
        let known = sysctlbyname("kern.boottime", &boot, &size, nil, 0) == 0 && boot.tv_sec > 0
        let history = (try? Data(contentsOf: URL(fileURLWithPath: "/Library/Receipts/InstallHistory.plist"))).flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) }
        return judge(records, boot: known ? Date(timeIntervalSince1970: Double(boot.tv_sec)) : nil, updated: { start in
            version != nil && version != build || installs(history).contains { (0..<3600).contains($0.timeIntervalSince(start)) }
        }, note: note)
    }
    public static var build: String? { SystemText.read("kern.osversion") }
}
