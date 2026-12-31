import AppKit
import BStoeqCore
import FanCore
import SwiftUI

/// Temperatures, fans, their rules, alerts and the log. It measures only while the page shows it or a setting needs it.
@MainActor final class ClimateTool: ObservableObject {
    static let storageKey = "climate", helperKey = "climateHelper", helperNoticeKey = "climateHelperNotice", buildKey = "climateSystemBuild"
    enum Tab: String, CaseIterable { case overview = "Genel bakış", alerts = "Uyarılar ve kayıt", health = "Tanılama", options = "Seçenekler" }
    struct Report: Equatable { let battery: BatteryHealth?; let shutdown: LastShutdown }

    @Published var settings: ClimateSettings { didSet { if settings != oldValue { changed(from: oldValue) } } }
    @Published private(set) var snapshot = ClimateReader.Snapshot()
    @Published private(set) var drives: [DriveTemperature] = []
    @Published private(set) var sensors: [Sensor] = []
    /// The highest value of each sensor since the start or the last reset.
    @Published private(set) var peaks: [String: Double] = [:]
    @Published private(set) var measured = false
    @Published private(set) var fanState = FanController.State.idle
    @Published private(set) var overheated = false
    @Published private(set) var installation = FanInstallation.missing
    /// The helper is installed but does not answer.
    @Published private(set) var silent = false
    @Published private(set) var installing = false
    @Published private(set) var activeRules: Set<UUID> = []
    @Published private(set) var onBattery = false
    @Published private(set) var report: Report?
    @Published private(set) var logFailed = false
    /// The part of the page that is open; the menu bar opens one of them, too.
    @Published var tab = Tab.overview
    var onChange: (() -> Void)?
    /// Asks macOS about the battery and the last shutdown; it gets the build of macOS that ran the last time.
    var examination: (String?) async -> Report = { build in
        let output = try? await SystemTool.run("/usr/sbin/system_profiler", ["SPPowerDataType", "-json"])
        let shutdown = await Task.detached { LastShutdown.now(version: build) }.value
        return Report(battery: output.flatMap { BatteryHealth.parse(Data($0.text.utf8)) }, shutdown: shutdown)
    }

    unowned let box: Toolbox
    private let defaults: UserDefaults
    private let driver: FanDriving
    /// Called on the measuring queue only.
    private nonisolated(unsafe) let source: () -> SMCAccess?
    private let queue = DispatchQueue(label: "local.barlet.climate", qos: .utility)
    /// Only used on `queue`.
    nonisolated(unsafe) private var reader: ClimateReader?
    private var timer: Timer?, interval: TimeInterval = 0
    private var viewers = 0
    /// A closed window keeps its page, which then never says that it disappeared.
    @Published var windowHidden = false { didSet { if windowHidden != oldValue { if !windowHidden { refreshInstallation() }; lookedAgain(!windowHidden) } } }
    /// The open menu shows live values as well.
    var menuOpen = false { didSet { if menuOpen != oldValue { lookedAgain(menuOpen) } } }
    private var watched: Bool { menuOpen || viewers > 0 && !windowHidden }
    /// The system monitor shows the processor's temperature and the fans, too.
    var monitored = false { didSet { if monitored != oldValue { schedule() } } }
    private var measuredAt = Date.distantPast
    /// Whether the last measurement still says something about now.
    var current: Bool { measured && Steady.now.timeIntervalSince(measuredAt) < max(15, settings.interval * 3) }
    private var started = false, reading = false, asleep = false
    /// Another account is in front of the Mac: its BStoeq decides about the fans, or macOS.
    private var away = false
    /// Readings right after waking up are nonsense.
    private var settled = Date.distantPast
    private var engine = FanRuleEngine(), ramps: [Int: FanRamp] = [:], policy = ClimateAlertPolicy()
    private var asking = false, takeOver = false, holding = false
    /// Something changed while the helper had not answered yet.
    private var missed = false
    private var retry = Date.distantPast
    /// When BStoeq last gave the fans back.
    private var gaveBack = Date.distantPast
    /// Since when no fan is taken but the flag that keeps macOS from reacting to heat is set, by the time of the measurements.
    private var flagLeftSince: Date?
    /// The helper is kept running for that flag alone, and when it is asked next.
    private var visiting = false, nextVisit = Date.distantPast
    private var log: ClimateLog?, lastLog = Date.distantPast, lastDrives = Date.distantPast
    private var observers: [NSObjectProtocol] = []
    private var activity: NSObjectProtocol?

    init(box: Toolbox, defaults: UserDefaults, driver: FanDriving? = nil, source: @escaping () -> SMCAccess? = { SMC() }) {
        self.box = box; self.defaults = defaults; self.driver = driver ?? FanClient(); self.source = source
        settings = defaults.data(forKey: Self.storageKey).flatMap { try? JSONDecoder().decode(ClimateSettings.self, from: $0) } ?? ClimateSettings()
    }

    // MARK: Life

    func start() {
        guard !started else { return }
        started = true
        let center = NSWorkspace.shared.notificationCenter
        away = (CGSessionCopyCurrentDictionary() as? [String: Any])?[kCGSessionOnConsoleKey as String] as? Bool == false
        observers = [center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.fallAsleep() } },
                     center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.wake() } },
                     center.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.away = true; self?.letGo() } },
                     center.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.away = false } }]
        refreshInstallation(); schedule()
        missHelper()
        if settings.mail.on, ClimateMail.hasPassword { ClimateMail.prepare() }
        if settings.alerts.shutdown || settings.alerts.battery || settings.log.on && settings.log.health { Task { await examine(); announceReport() } }
    }
    func stop() {
        guard started else { return }
        started = false
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver); observers = []
        timer?.invalidate(); timer = nil; interval = 0; letGo()
    }
    var measuring: Bool { timer != nil }
    func appear() { viewers += 1; refreshInstallation(); lookedAgain(true) }
    func disappear() { viewers = max(0, viewers - 1); schedule() }

    private func changed(from old: ClimateSettings) {
        if let data = try? JSONEncoder().encode(settings) { defaults.set(data, forKey: Self.storageKey) }
        if !old.fans.linked, settings.fans.linked { level() }
        if old.fans.mode != settings.fans.mode { policy.forgetRules(); ramps = [:]; retry = .distantPast; if settings.fans.mode == .system { letGo() } }
        if (old.log.folder, old.log.rotation, old.log.on, old.log.isoDates) != (settings.log.folder, settings.log.rotation, settings.log.on, settings.log.isoDates) { log = nil; logFailed = false }
        if settings.log.on, settings.log.health, !old.log.on || !old.log.health, started, report == nil { Task { await examine() } }
        if old.drives != settings.drives { drives = []; lastDrives = .distantPast }
        schedule(); onChange?()
        // A slider should be felt at once, not at the next beat.
        if started, old.fans != settings.fans, current { control(at: Steady.now) }
    }
    /// Only for somebody who has used it, and once for each reason: until then nobody misses the helper, and nagging does not bring it back.
    private func missHelper() {
        let reason = installation == .disabled ? "disabled" : installation == .outdated ? "outdated" : "missing"
        guard installation != .ready, settings.fans.mode != .system, installation != .missing || defaults.bool(forKey: Self.helperKey), defaults.string(forKey: Self.helperNoticeKey) != reason else { return }
        defaults.set(reason, forKey: Self.helperNoticeKey)
        tell("fan", "Fanlar macOS’ta", installation == .disabled ? "Yardımcı program Sistem Ayarları’nda kapatılmış: Genel → Oturum Açma Öğeleri ve Genişletmeler." : "Fan denetimi için yardımcı programın yeniden kurulması gerekiyor.")
    }
    /// One slider for all: it must not hide that a fan still runs at another speed.
    private func level() {
        let all = Set(snapshot.fans.map(\.id)).union(settings.fans.manual.keys)
        guard !settings.fans.manual.isEmpty, let highest = all.map({ settings.fans.manual[$0] ?? 100 }).max() else { return }
        settings.fans.manual = Dictionary(uniqueKeysWithValues: all.map { ($0, highest) })
    }
    /// The speed the user wants for a fan, or for all of them.
    func wish(_ id: Int) -> Binding<Double> {
        Binding(get: { [weak self] in self?.settings.fans.percent(id) ?? 100 }, set: { [weak self] value in
            guard let self else { return }
            var next = settings.fans.manual
            for fan in settings.fans.linked ? snapshot.fans.map(\.id) : [id] { next[fan] = value.rounded() }
            if next != settings.fans.manual { settings.fans.manual = next }
        })
    }
    /// Somebody opened the page or the menu: what only they need is missing, and the rest may be old.
    private func lookedAgain(_ now: Bool) { schedule(); if now, watched, started { sample() } }
    private func schedule() {
        guard started else { return }
        let watches = settings.watches(fansInReach: installation == .ready), needed = watched || monitored || watches
        // The helper gives the fans back when nobody asks for some seconds, and the log wants its rows on time.
        let regular = min(settings.interval, settings.log.on ? settings.log.interval : settings.interval)
        let wanted = !needed ? 0 : settings.fans.mode == .system || installation != .ready ? regular : min(2, regular)
        if watches, activity == nil { activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Fans and temperatures") }
        else if !watches, let activity { ProcessInfo.processInfo.endActivity(activity); self.activity = nil }
        guard wanted != interval else { return }
        interval = wanted; timer?.invalidate(); timer = nil
        guard wanted > 0 else { return }
        sample()
        let timer = Timer(timeInterval: wanted, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.sample() } }
        timer.tolerance = wanted / 10
        RunLoop.main.add(timer, forMode: .common); self.timer = timer
    }
    /// What was measured before says nothing after it.
    private func fallAsleep() { asleep = true; measuredAt = .distantPast; letGo(); onChange?() }
    private func wake() { asleep = false; settled = Steady.now.addingTimeInterval(8); ramps = [:]; retry = settled }

    // MARK: Measuring

    /// Tests feed it themselves.
    var measures = true
    func sample() {
        guard measures, !reading, !asleep, Steady.now >= settled else { return }
        reading = true
        let withDrives = settings.drives && Steady.now.timeIntervalSince(lastDrives) > 30
        if withDrives { lastDrives = Steady.now }
        // The sensors nobody knows are more than half of the work: once, to learn which of them speak at all, and while they are shown.
        let everything = sensors.isEmpty || watched && !settings.hidden.contains(.other)
        queue.async { [weak self] in
            guard let self else { return }
            // One made in a moment without answers knows no sensors.
            if self.reader?.sensors.isEmpty != false, let smc = self.source() { self.reader = ClimateReader(smc: smc) }
            let list = self.reader?.sensors ?? [], result = self.reader?.read(everything: everything) ?? .init(), battery = BatteryStatus.now()?.onBattery ?? false
            let found = withDrives ? DriveTemperature.now() : nil
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.reading = false
                    guard !self.asleep, self.started || self.watched else { return }
                    self.show(list)
                    if let found, self.settings.drives { self.drives = found }
                    self.onBattery = battery; self.take(result, at: Steady.now)
                }
            }
        }
    }
    /// What this Mac has.
    func show(_ list: [Sensor]) { if sensors != list { sensors = list } }
    func take(_ result: ClimateReader.Snapshot, at now: Date) {
        var next = result
        for drive in drives { next.sensors[drive.id] = drive.celsius; next.climate.sensors[drive.id] = drive.celsius }
        if snapshot != next { snapshot = next }
        measuredAt = now; if !measured { measured = true }
        for (id, value) in next.sensors where value > 0 && value > (peaks[id] ?? 0) { peaks[id] = value }
        control(at: now); record(at: now); announce(at: now); onChange?()
    }
    /// One that sleeps now begins with nothing, but keeps its place in the list.
    func resetPeaks() { for (id, value) in snapshot.sensors where peaks[id] != nil { peaks[id] = value } }
    /// Sensors that have ever said something; a core this Mac does not have never does.
    func visible(_ group: SensorGroup) -> [Sensor] { sensors.filter { $0.group == group && (peaks[$0.id] != nil || snapshot.broken.contains($0.id)) } }

    // MARK: Fans

    /// What another program is probably behind it, when the fans are taken but not by us.
    static let rivals = ["com.tunabellysoftware.tgpro": "TG Pro", "com.crystalidea.macsfancontrol": "Macs Fan Control", "eu.exelban.Stats": "Stats", "com.bjango.istatmenus": "iStat Menus"]
    static var rival: String? { NSWorkspace.shared.runningApplications.lazy.compactMap { $0.bundleIdentifier.flatMap { rivals[$0] } }.first }

    /// Somebody else has the fans: they are still taken when macOS, which needs up to three seconds, has long had the time to take them back from BStoeq. A helper that does not answer may have them as well.
    var takenByOthers: Bool { fanState == .idle && !silent && current && measuredAt.timeIntervalSince(gaveBack) > 5 && snapshot.fans.contains(where: \.forced) }

    /// `holding` only means that the helper was asked. If it answered that it cannot have the fans, nothing goes back.
    private func giveBack(at now: Date) { driver.release(); holding = false; if fanState != .busy, fanState != .refused { gaveBack = now } }
    private func letGo() {
        engine.reset(); activeRules = []; ramps = [:]
        if holding { giveBack(at: Steady.now) } else if visiting { driver.release() }
        visiting = false; flagLeftSince = nil
        takeOver = false; fanState = .idle; overheated = false; silent = false
    }
    private func control(at now: Date) {
        let fans = snapshot.fans
        guard started, !asleep, !away, !fans.isEmpty else { return }
        // The helper reports it as busy while the app asks for the fans: macOS counts as not having them.
        let flagLeft = current && !fans.contains(where: \.forced) && (snapshot.flag || fanState == .busy)
        if !flagLeft { flagLeftSince = nil } else if flagLeftSince == nil { flagLeftSince = now }
        let wanted = settings.fans.wanted(fans: fans.map(\.id), climate: snapshot.climate, onBattery: onBattery, engine: &engine, at: now)
        if activeRules != engine.active { activeRules = engine.active }
        guard !wanted.isEmpty else {
            if holding { giveBack(at: now) }
            ramps = [:]; takeOver = false
            // Without a wish there is nothing the helper could fail to answer.
            if fanState != .idle { fanState = .idle }; if overheated { overheated = false }; if silent { silent = false }
            visit(at: now)
            return
        }
        guard installation == .ready, !installing, now >= retry else { return }
        guard !asking else { missed = true; return }
        var speeds = [Double](repeating: -1, count: (fans.map(\.id).max() ?? 0) + 1)
        // Whoever moves a slider wants to hear it.
        let over = settings.fans.mode == .manual ? 0 : settings.fans.gradual
        // macOS needs some seconds to let go. Until then no fan moves, and the time to the new speed does not run.
        if fanState != .holding { ramps = [:] }
        for fan in fans { if let percent = wanted[fan.id] {
            speeds[fan.id] = fan.speed(percent: ramps[fan.id, default: FanRamp()].speed(for: percent, current: fan.percent(speed: fan.speed), over: over, at: now))
        } }
        // From now on the requests for the fans keep the helper running, on the same connection.
        asking = true; missed = false; holding = true; visiting = false
        let force = takeOver
        Task {
            let answer = await driver.hold(speeds, force: force)
            asking = false
            // Switched back to macOS while the answer was on its way.
            guard holding else { giveBack(at: Steady.now); return }
            answered(answer, forced: force, at: Steady.now)
            if missed { control(at: Steady.now) }
        }
    }
    private func answered(_ answer: (state: FanController.State, overheated: Bool)?, forced: Bool, at now: Date) {
        defer { onChange?() }
        guard let answer else {
            silent = true; fanState = .idle; overheated = false; retry = now.addingTimeInterval(5); refreshInstallation(); return
        }
        silent = false; fanState = answer.state; overheated = answer.overheated
        guard [.holding, .busy, .refused].contains(answer.state) else { return }
        // The user asked for it while an earlier request was on its way: that one says nothing about it.
        if takeOver, !forced { return }
        takeOver = false
        // The helper itself waits before it tries again; some Macs refuse for minutes after waking up.
        if answer.state != .holding { retry = now.addingTimeInterval(answer.state == .busy ? 10 : 5) }
    }
    /// Only the helper can undo the flag, and only while it runs; without a wish nothing else starts it. It is asked for no fan,
    /// it only looks, and after some minutes in vain it may end, as it would on its own.
    private func visit(at now: Date) {
        let alone = flagLeftSince.map { now.timeIntervalSince($0) } ?? -1
        guard snapshot.flag, installation == .ready, !installing, (Self.flagGrace..<Self.flagGiveUp).contains(alone) else {
            if visiting { visiting = false; driver.release() }
            return
        }
        guard !visiting || now >= nextVisit else { return }
        // Asked again now and then: a helper that ended in between is started once more.
        visiting = true; nextVisit = now.addingTimeInterval(20)
        Task { _ = await driver.look() }
    }
    /// Another program setting the flag takes the fans within seconds; the helper waits a minute on top of that.
    static let flagGrace: TimeInterval = 10, flagGiveUp: TimeInterval = 300
    /// The flag stays although the helper had the time to undo it: no promise about it may be made any more.
    var flagStuck: Bool { flagLeftSince.map { measuredAt.timeIntervalSince($0) > FanController.strayPatience * 2 } ?? false }
    /// After another program left the fans taken.
    func forceTakeOver() { takeOver = true; retry = .distantPast; control(at: Steady.now) }

    func refreshInstallation() {
        let now = driver.installation
        if now == .ready {
            if !defaults.bool(forKey: Self.helperKey) { defaults.set(true, forKey: Self.helperKey) }
            // Renewed: the next update is news again.
            if defaults.object(forKey: Self.helperNoticeKey) != nil { defaults.removeObject(forKey: Self.helperNoticeKey) }
        }
        guard now != installation else { return }
        installation = now; if now != .ready { letGo() }; schedule()
    }
    func installHelper() { letGo(); change("Yardımcı program kuruldu.") { try await self.driver.install() } }
    /// Whoever thinks better of it in the password dialog keeps the helper and the way the fans run.
    func removeHelper() { letGo(); change("Yardımcı program kaldırıldı.") { try await self.driver.remove(); self.defaults.removeObject(forKey: Self.helperKey); self.settings.fans.mode = .system } }
    private func change(_ done: String, _ work: @escaping () async throws -> Void) {
        guard !installing else { return }
        installing = true
        Task {
            await box.attempt { try await work(); box.say(done) }
            installing = false; silent = false; retry = .distantPast; refreshInstallation()
        }
    }

    // MARK: Alerts and log

    func name(_ sensor: Sensor) -> String {
        switch (sensor.group, sensor.id) {
        case (_, "TaLP"): box.L("Hava akışı, sol")
        case (_, "TaRF"): box.L("Hava akışı, sağ")
        case (_, "TCHP"): box.L("Şarj devresi")
        case (_, "TPSP"), (_, "TPSD"): box.L("Güç kaynağı")
        case (.performance, _): box.L("Performans %d", sensor.number)
        case (.efficiency, _): box.L("Verimlilik %d", sensor.number)
        case (.gpu, _): box.L("Grafik %d", sensor.number)
        case (.memory, _): box.L("Bellek %d", sensor.number)
        case (.storage, _): "SSD \(sensor.number)"
        case (.battery, _): box.L("Pil %d", sensor.number)
        case (.enclosure, _): box.L("Kasa %d", sensor.number)
        case (.wireless, _): box.L("Kablosuz %d", sensor.number)
        default: sensor.id
        }
    }
    func percent(_ value: Double) -> String { (value / 100).formatted(.percent.precision(.fractionLength(0)).locale(Locale(identifier: box.localizer.language.rawValue))) }
    func name(_ id: String) -> String { sensors.first { $0.id == id }.map(name) ?? drives.first { $0.id == id }?.name ?? (id.hasPrefix("drive-") ? box.L("Disk") : id) }
    func name(fan id: Int) -> String {
        guard snapshot.fans.count == 2 else { return snapshot.fans.count == 1 ? box.L("Fan") : box.L("Fan %d", id + 1) }
        return box.L(id == 0 ? "Sol fan" : "Sağ fan")
    }

    private func name(_ rule: FanRule) -> String { name(rule.trigger) + (rule.trigger == .always ? "" : " ≥ " + settings.degrees(rule.threshold)) }

    private func announce(at now: Date) {
        for alert in policy.check(settings.alerts, climate: snapshot.climate, rulesActive: activeRules.isEmpty ? false : fanState == .holding ? true : nil, at: now) + policy.stuck(snapshot.fans, held: fanState == .holding, at: now) {
            switch alert {
            case .sensor(let id, let value): tell("thermometer.high", "Mac çok sıcak", "%1$@: %2$@", name(id), settings.degrees(value), topic: "sensor")
            case .processor(let value): tell("thermometer.high", "Mac çok sıcak", "%1$@: %2$@", box.L("En sıcak işlemci çekirdeği"), settings.degrees(value), topic: "processor")
            case .rulesOn: if let rule = settings.fans.rules(onBattery: onBattery).first(where: { $0.id == engine.leading }) { tell("fan", "Fan kuralı devrede", "%1$@: %2$@", name(rule), percent(settings.fans.mode == .rulesFull ? 100 : rule.percent), brief: true) }
            case .rulesOff: tell("fan", "Fan kuralı bitti", "Şu an tutan kural yok.", brief: true)
            case .fan(let id): tell("exclamationmark.triangle", "Fan dönmüyor", "%@ istenen hıza çıkmıyor. Mac’i kapatıp servise danış.", name(fan: id), topic: "fan\(id)")
            }
        }
    }
    private func tell(_ symbol: String, _ titleKey: String, _ key: String, _ arguments: String..., topic: String = "", brief: Bool = false) {
        let text = box.localizer.text(key, arguments: arguments)
        if settings.alerts.onScreen {
            box.time.raise(ToolAlert(symbol: symbol, titleKey: titleKey, name: text, brief: brief, sound: settings.alerts.sound ? settings.alerts.soundName : nil, topic: topic, choices: [.init(titleKey: "Sıcaklık sayfasını aç") { [weak self] in self?.box.openLink?("climate") }]))
        }
        if settings.log.on, settings.log.alerts { currentLog.alert(text, at: Date()) }
        guard settings.mail.on else { return }
        let title = "BStoeq: " + box.L(titleKey), moment = Date().formatted(Date.FormatStyle(date: .long, time: .shortened, locale: Locale(identifier: box.localizer.language.rawValue)))
        Task { await send(title, text + "\n\n" + moment) }
    }
    /// After a power failure the Mac is up again before the router is.
    private func send(_ subject: String, _ body: String) async {
        for pause in [60.0, 300, 900] {
            do { try await deliver(settings.mail, subject, body); return }
            catch ToolError.message(ClimateMail.unreachable, _) { try? await Task.sleep(for: .seconds(pause * patience)) }
            catch { box.report(error); return }
            guard settings.mail.on else { return }
        }
        await box.attempt { try await deliver(settings.mail, subject, body) }
    }
    /// Replaced in tests, like the length of the pauses.
    var deliver: (MailSettings, String, String) async throws -> Void = { try await ClimateMail.send($0, subject: $1, body: $2) }
    var patience = 1.0
    func sendTestMail() {
        let mail = settings.mail, subject = "BStoeq: " + box.L("Deneme e-postası"), body = box.L("Uyarılar bu adrese gelecek.")
        Task { await box.attempt { try await deliver(mail, subject, body); box.say("Deneme e-postası gönderildi.") } }
    }

    var logFolder: URL {
        settings.log.folder.isEmpty ? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("BStoeq Climate") : URL(fileURLWithPath: settings.log.folder)
    }
    private var currentLog: ClimateLog {
        let log = log ?? ClimateLog(folder: logFolder, rotation: settings.log.rotation, isoDates: settings.log.isoDates)
        log.titles = (box.L("Tarih"), box.L("Uyarı")); self.log = log; return log
    }
    private func record(at now: Date) {
        let interval = settings.log.interval, passed = now.timeIntervalSince(lastLog)
        guard settings.log.on, settings.log.sensors || settings.log.fans || settings.log.health, passed >= interval - 0.5 else { return }
        // The beat does not always meet the interval: a late row must not delay all that follow.
        lastLog = passed < 2 * interval ? lastLog.addingTimeInterval(interval) : now
        var values: [(name: String, value: Double?)] = []
        if settings.log.sensors {
            values += [(box.L("İşlemci, ortalama"), snapshot.climate.averageCPU), (box.L("En sıcak işlemci çekirdeği"), snapshot.climate.highestCPU), (box.L("Grafik, ortalama"), snapshot.climate.averageGPU)]
            // The name the page shows, and the key macOS knows it by.
            values += sensors.filter { $0.group != .other }.map { sensor in ("\(name(sensor)) (\(sensor.id))", snapshot.sensors[sensor.id].flatMap { $0 > 0 ? $0 : nil }) } + drives.map { ($0.name, $0.celsius) }
            values = values.map { ($0.name + " °C", $0.value) }
        }
        if settings.log.fans { values += snapshot.fans.map { (name(fan: $0.id) + " rpm", $0.speed) } }
        // Columns even before macOS has answered, or a second header would follow at once.
        if settings.log.health, sensors.contains(where: { $0.group == .battery }) { values += [(box.L("Pil kapasitesi") + " %", report?.battery?.capacity.map(Double.init)), (box.L("Pil çevrimi"), report?.battery.map { Double($0.cycles) })] }
        currentLog.add(values, alert: settings.log.alerts ? tooHot : nil, at: Date())
        if logFailed != currentLog.failed { logFailed = currentLog.failed }
    }

    /// Every sensor above the limit, not only the first one that raised the alarm.
    private var tooHot: String {
        guard settings.alerts.anySensor else { return "" }
        let list = snapshot.climate.sensors.filter { $0.value >= settings.alerts.anyLimit }.sorted { ($0.value, $1.key) > ($1.value, $0.key) }
        return list.map { "\(name($0.key)): \(settings.degrees($0.value))" }.joined(separator: "; ")
    }

    // MARK: Diagnostics

    /// The build of macOS at the last start of BStoeq. Every look needs it: macOS writes down an update only some minutes after the start.
    private lazy var lastBuild = defaults.string(forKey: Self.buildKey)
    func examine() async { report = await examination(lastBuild); defaults.set(LastShutdown.build, forKey: Self.buildKey) }
    private func announceReport() {
        guard started, let report else { return }
        // Judged once per start of the Mac, not per start of BStoeq: later nobody could tell an update from a crash.
        if settings.alerts.shutdown, let began = report.shutdown.started, abs(defaults.double(forKey: "climateReportedStart") - began.timeIntervalSince1970) > 600 {
            defaults.set(began.timeIntervalSince1970, forKey: "climateReportedStart")
            if report.shutdown.orderly == false { tell("power", "Son kapanış kayıtlı değil", "Elektrik kesilmiş, güç düğmesine uzun basılmış ya da sistem çökmüş olabilir.") }
        }
        // A battery stays weak: once a week is enough.
        if settings.alerts.battery, let battery = report.battery, battery.needsService, Date().timeIntervalSince1970 - defaults.double(forKey: "climateReportedBattery") > 7 * 86400 {
            defaults.set(Date().timeIntervalSince1970, forKey: "climateReportedBattery")
            tell("battery.25percent", "Pilin servise ihtiyacı var", "macOS pil için servis öneriyor. Kalan kapasite: %@", battery.capacity.map { percent(Double($0)) } ?? "—")
        }
    }
}
