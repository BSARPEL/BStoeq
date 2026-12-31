import Darwin
import Foundation
import IOKit.ps

public struct CPUTicks: Equatable, Sendable {
    public var busy: UInt64, total: UInt64
    public init(busy: UInt64, total: UInt64) { self.busy = busy; self.total = total }
    /// 0...1 between two readings.
    public func load(since earlier: CPUTicks) -> Double {
        guard total > earlier.total, busy >= earlier.busy else { return 0 }
        return min(1, Double(busy - earlier.busy) / Double(total - earlier.total))
    }
    public static func now() -> CPUTicks? {
        var info = host_cpu_load_info(), count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self(); defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count) } }
        guard result == KERN_SUCCESS else { return nil }
        let user = UInt64(info.cpu_ticks.0), system = UInt64(info.cpu_ticks.1), idle = UInt64(info.cpu_ticks.2), nice = UInt64(info.cpu_ticks.3)
        return CPUTicks(busy: user + system + nice, total: user + system + idle + nice)
    }
}

public struct MemoryUsage: Equatable, Sendable {
    public var total: Int64, app: Int64, wired: Int64, compressed: Int64, cached: Int64
    /// What Activity Monitor calls "memory used".
    public var used: Int64 { min(total, app + wired + compressed) }
    public var free: Int64 { max(0, total - used) }
    public init(total: Int64, app: Int64, wired: Int64, compressed: Int64, cached: Int64) {
        self.total = total; self.app = app; self.wired = wired; self.compressed = compressed; self.cached = cached
    }
    public static func now() -> MemoryUsage? {
        var info = vm_statistics64(), count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self(); defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(host, HOST_VM_INFO64, $0, &count) } }
        guard result == KERN_SUCCESS else { return nil }
        let page = Int64(getpagesize())
        return MemoryUsage(total: Int64(ProcessInfo.processInfo.physicalMemory),
                           app: max(0, Int64(info.internal_page_count) - Int64(info.purgeable_count)) * page, wired: Int64(info.wire_count) * page,
                           compressed: Int64(info.compressor_page_count) * page, cached: (Int64(info.external_page_count) + Int64(info.purgeable_count)) * page)
    }
}

public struct NetworkTotals: Codable, Equatable, Sendable {
    public var received: UInt64, sent: UInt64
    public init(received: UInt64 = 0, sent: UInt64 = 0) { self.received = received; self.sent = sent }

    /// Bytes since the Mac started on each of the real interfaces ("en0", "pdp_ip0"). A VPN's or a bridge's traffic
    /// passes through one of them as well and would count twice.
    public static func now() -> [String: NetworkTotals]? {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0], length = 0
        guard sysctl(&mib, 6, nil, &length, nil, 0) == 0, length > 0 else { return nil }
        length += 4096
        var buffer = [UInt8](repeating: 0, count: length)
        guard sysctl(&mib, 6, &buffer, &length, nil, 0) == 0 else { return nil }
        var totals: [String: NetworkTotals] = [:]
        buffer.withUnsafeBytes { raw in
            var offset = 0
            while offset + MemoryLayout<if_msghdr>.size <= length {
                let header = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                guard header.ifm_msglen > 0 else { break }
                if Int32(header.ifm_type) == RTM_IFINFO2, offset + MemoryLayout<if_msghdr2>.size <= length {
                    let message = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                    if if_indextoname(UInt32(message.ifm_index), &name) != nil, isCounted(String(cString: name)) {
                        totals[String(cString: name)] = NetworkTotals(received: message.ifm_data.ifi_ibytes, sent: message.ifm_data.ifi_obytes)
                    }
                }
                offset += Int(header.ifm_msglen)
            }
        }
        return totals
    }
    /// Whether the received bytes are counted at all. With some network filters, such as those of antivirus software,
    /// the interface sees next to nothing arrive although everything works; 0 would be a lie then.
    public static func countsReceived(_ totals: [String: NetworkTotals]) -> Bool {
        let received = totals.values.reduce(UInt64(0)) { $0 &+ $1.received }, sent = totals.values.reduce(UInt64(0)) { $0 &+ $1.sent }
        return sent < 2_000_000 || received > sent / 1000
    }
    static func isCounted(_ name: String) -> Bool { name.hasPrefix("en") || name.hasPrefix("pdp_ip") }

    /// What was added between two readings. An adapter that was just plugged in or whose counter fell adds nothing.
    public static func added(_ now: [String: NetworkTotals], since earlier: [String: NetworkTotals]) -> NetworkTotals {
        now.reduce(into: NetworkTotals()) { sum, entry in
            guard let old = earlier[entry.key] else { return }
            if entry.value.received > old.received { sum.received += entry.value.received - old.received }
            if entry.value.sent > old.sent { sum.sent += entry.value.sent - old.sent }
        }
    }
}

/// A stored "2026-12-24" in the words of the app's language; anything else stays as it is.
public enum DayText {
    public static func format(_ day: String, _ language: AppLanguage) -> String {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = .gmt
        guard parts.count == 3, let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return day }
        var style = Date.FormatStyle(date: .long, time: .omitted, locale: Locale(identifier: language.rawValue)); style.timeZone = .gmt
        return date.formatted(style)
    }
}

/// Bytes per day, for the last month.
public struct NetworkDiary: Codable, Equatable, Sendable {
    public private(set) var days: [String: NetworkTotals] = [:]
    public init() {}
    /// The Mac's region can use another calendar; only its time zone counts, because `DayText` reads the key.
    public static func key(_ date: Date, calendar: Calendar = .current) -> String {
        var gregorian = Calendar(identifier: .gregorian); gregorian.timeZone = calendar.timeZone
        let parts = gregorian.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
    public mutating func add(_ totals: NetworkTotals, on date: Date = Date(), calendar: Calendar = .current) {
        guard totals.received > 0 || totals.sent > 0 else { return }
        days[Self.key(date, calendar: calendar), default: NetworkTotals()].received += totals.received
        days[Self.key(date, calendar: calendar), default: NetworkTotals()].sent += totals.sent
        for old in days.keys.sorted().dropLast(31) { days[old] = nil }
    }
    public func total(on date: Date = Date(), calendar: Calendar = .current) -> NetworkTotals { days[Self.key(date, calendar: calendar)] ?? NetworkTotals() }
    public var recent: [(day: String, totals: NetworkTotals)] { days.sorted { $0.key > $1.key }.map { ($0.key, $0.value) } }
}

public struct BatteryStatus: Equatable, Sendable {
    public var percent: Int, charging: Bool, onBattery: Bool, minutesLeft: Int?
    /// nil on a Mac without a battery.
    public static func now() -> BatteryStatus? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let info = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  info[kIOPSTypeKey] as? String == kIOPSInternalBatteryType, let current = info[kIOPSCurrentCapacityKey] as? Int,
                  let maximum = info[kIOPSMaxCapacityKey] as? Int, maximum > 0 else { continue }
            let charging = info[kIOPSIsChargingKey] as? Bool ?? false
            let minutes = info[charging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey] as? Int
            return BatteryStatus(percent: current * 100 / maximum, charging: charging, onBattery: info[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue,
                                 minutesLeft: minutes.flatMap { $0 > 0 ? $0 : nil })
        }
        return nil
    }
}

/// `pmset -g custom` names a power source and lists its settings below it.
public enum PowerModeReport {
    /// Whether low power mode is on while the Mac runs on battery; nil when the report does not say.
    public static func lowPowerOnBattery(_ report: String) -> Bool? {
        var inBattery = false
        for line in report.split(whereSeparator: \.isNewline) {
            if line.hasSuffix(":") { inBattery = line.hasPrefix("Battery"); continue }
            let words = line.split(separator: " ")
            guard inBattery, words.count == 2, let value = Int(words[1]) else { continue }
            // Newer Macs report one mode (0 automatic, 1 low, 2 high), older ones a switch.
            if words[0] == "powermode" || words[0] == "lowpowermode" { return value == 1 }
        }
        return nil
    }
}

public enum ProcessMemory {
    /// Bytes a process of this user holds, as Activity Monitor counts them.
    public static func footprint(_ pid: pid_t) -> Int64? {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) } }
        return result == 0 ? Int64(clamping: info.ri_phys_footprint) : nil
    }

    /// The process on whose behalf macOS runs another one. Apple does not document this function; nil when it is missing. -2 is RTLD_DEFAULT.
    private static let responsible = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid").map { unsafeBitCast($0, to: (@convention(c) (pid_t) -> pid_t).self) }

    /// The memory of each app with its helpers. Most lie inside its own bundle, but the pages of Safari, for example, belong to WebKit.
    public static func apps(_ apps: [(pid: pid_t, path: String?)]) -> [Int64?] {
        guard !apps.isEmpty else { return [] }
        var ids = [pid_t](repeating: 0, count: Int(max(0, proc_listallpids(nil, 0))) + 64)
        let found = Int(proc_listallpids(&ids, Int32(ids.count * MemoryLayout<pid_t>.size)))
        var programs: [Program] = []
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        for id in ids.prefix(max(0, found)) where id > 0 && proc_pidpath(id, &buffer, UInt32(buffer.count)) > 0 { programs.append((id, String(cString: buffer), responsible?(id))) }
        return sum(apps, programs: programs, footprint: footprint)
    }
    typealias Program = (pid: pid_t, path: String, responsible: pid_t?)
    static func sum(_ apps: [(pid: pid_t, path: String?)], programs: [Program], footprint: (pid_t) -> Int64?) -> [Int64?] {
        // An app inside another one, or started by it, that has a Dock icon of its own is listed by itself.
        let own = Set(apps.map(\.pid)), helpers = programs.filter { !own.contains($0.pid) }
        func lies(_ helper: Program, in app: (pid: pid_t, path: String?)) -> Bool { app.path.map { helper.path.hasPrefix($0 + "/") } ?? false }
        // A helper inside such a nested app lies inside the outer one too, so only the deepest bundle that holds it gets it.
        // Two copies of one app (started with `open -n`) hold it equally deep; then the copy macOS holds responsible gets it.
        func owner(_ helper: Program) -> pid_t? {
            let holders = apps.filter { lies(helper, in: $0) }, depth = holders.map { $0.path?.count ?? 0 }.max()
            let deepest = holders.filter { ($0.path?.count ?? 0) == depth }
            return (deepest.first { $0.pid == helper.responsible } ?? deepest.first)?.pid ?? helper.responsible
        }
        return apps.map { app in
            guard let main = footprint(app.pid) else { return nil }
            return helpers.filter { owner($0) == app.pid }.reduce(main) { $0 + (footprint($1.pid) ?? 0) }
        }
    }
}
