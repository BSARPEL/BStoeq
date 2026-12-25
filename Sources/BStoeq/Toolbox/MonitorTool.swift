import AppKit
import BStoeqCore

/// What the Mac is doing right now. It measures only while a page or the menu bar item shows it.
@MainActor final class MonitorTool: ObservableObject {
    struct Heat: Equatable { let average: Double, hottest: Double }
    struct Reading: Equatable {
        /// Loads and speeds need two measurements to compare; nil until then.
        var cpu: Double?
        var memory: MemoryUsage?
        var temperature: Heat?
        var fans: [Int] = []
        /// Whether the sensors had answered by then. Without that a missing temperature says nothing about this Mac.
        var sensed = false
        var down: Double?, up: Double?
        /// false when this Mac does not count what arrives.
        var countsDown = true
        var diskFree: Int64 = 0, diskTotal: Int64 = 0
        var battery: BatteryStatus?
    }
    struct AppMemory: Identifiable { var id: pid_t { app.processIdentifier }; let app: NSRunningApplication; let name: String; let bytes: Int64 }
    @Published private(set) var reading = Reading()
    @Published private(set) var apps: [AppMemory] = []
    /// Asks the network interfaces. Tests put their own numbers here.
    var counters: () -> [String: NetworkTotals]? = NetworkTotals.now

    private unowned let box: Toolbox
    private var timer: Timer?
    private var viewers = 0
    private var interval: TimeInterval = 0
    private var ticks: CPUTicks?
    private var network: (totals: [String: NetworkTotals], date: Date)?
    private var pending = NetworkTotals()
    private var lastSave = Date.distantPast
    private var measuring = false

    init(box: Toolbox) { self.box = box }

    func appear() { viewers += 1; schedule() }
    func disappear() { viewers = max(0, viewers - 1); schedule() }
    private var measured: Bool { viewers > 0 || box.settings.readouts.contains { [.cpu, .memory, .temperature, .network].contains($0) } }

    func schedule() {
        box.climate.monitored = viewers > 0 || box.settings.readouts.contains(.temperature)
        let wanted: TimeInterval = measured ? 2 : box.settings.networkTracking ? 60 : 0
        guard wanted != interval else { return }
        interval = wanted; timer?.invalidate(); timer = nil
        sample()
        // What was compared with a look long ago says nothing about now. The next one follows at once.
        reading.cpu = nil; reading.down = nil; reading.up = nil
        guard wanted > 0 else { saveNetwork(); network = nil; ticks = nil; return }
        let timer = Timer(fire: Date().addingTimeInterval(0.3), interval: wanted, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.sample() } }
        timer.tolerance = wanted / 10
        RunLoop.main.add(timer, forMode: .common); self.timer = timer
    }
    func stop() {
        timer?.invalidate(); timer = nil; interval = 0
        if network != nil { countNetwork(&reading) }
        saveNetwork(); network = nil; ticks = nil
    }

    private func countNetwork(_ next: inout Reading) {
        guard let totals = counters() else { return }
        let now = Date()
        if let network {
            let added = NetworkTotals.added(totals, since: network.totals), seconds = max(0.1, now.timeIntervalSince(network.date))
            next.down = Double(added.received) / seconds; next.up = Double(added.sent) / seconds
            pending.received += added.received; pending.sent += added.sent
        }
        network = (totals, now); next.countsDown = NetworkTotals.countsReceived(totals)
    }
    func sample() {
        var next = reading
        countNetwork(&next)
        if Date().timeIntervalSince(lastSave) > 60 { saveNetwork() }
        guard measured else { return }
        if let current = CPUTicks.now() { if let ticks { next.cpu = current.load(since: ticks) }; ticks = current }
        next.memory = MemoryUsage.now(); next.battery = BatteryStatus.now()
        next.sensed = box.climate.current
        let now = next.sensed ? box.climate.snapshot : .init()
        next.temperature = nil; next.fans = now.fans.map { Int($0.speed.rounded()) }
        if let average = now.climate.averageCPU, let hottest = now.climate.highestCPU { next.temperature = Heat(average: average, hottest: hottest) }
        if next != reading { reading = next }
        // The disk and the processes answer slowly enough to be asked elsewhere.
        guard !measuring else { return }
        measuring = true
        let listed = viewers > 0 ? NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular } : []
        let bundles = listed.map { (pid: $0.processIdentifier, path: $0.bundleURL?.path) }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let disk = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
            let sizes = ProcessMemory.apps(bundles)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.measuring = false
                    var next = self.reading
                    next.diskTotal = Int64(disk?.volumeTotalCapacity ?? 0); next.diskFree = disk?.volumeAvailableCapacityForImportantUsage ?? 0
                    if next != self.reading { self.reading = next }
                    guard !listed.isEmpty else { return }
                    self.apps = zip(listed, sizes).compactMap { app, bytes in bytes.map { AppMemory(app: app, name: app.localizedName ?? "?", bytes: $0) } }
                        .sorted { $0.bytes > $1.bytes }
                }
            }
        }
    }
    private func saveNetwork() {
        lastSave = Date()
        guard pending.received > 0 || pending.sent > 0 else { return }
        box.settings.network.add(pending); pending = NetworkTotals()
    }
    /// Today including what is not saved yet.
    var today: NetworkTotals {
        let saved = box.settings.network.total()
        return NetworkTotals(received: saved.received + pending.received, sent: saved.sent + pending.sent)
    }
    /// The last two weeks; without what arrived on a day when this Mac did not count it.
    var recent: [(day: String, received: UInt64?, sent: UInt64)] {
        box.settings.network.recent.prefix(14).map { day, saved in
            let isToday = day == NetworkDiary.key(Date()), totals = isToday ? today : saved
            return (day, (isToday ? reading.countsDown : totals.received > totals.sent / 1000) ? totals.received : nil, totals.sent)
        }
    }
}
