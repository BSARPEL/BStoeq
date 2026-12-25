import AppKit
import ArchiveCore
import Combine
import CoreGraphics
import FanCore
import SwiftUI
import BStoeqCore

struct ToolNotice: Equatable {
    var message: UserMessage
    var problem: Bool
    /// The privacy pane of System Settings that helps.
    var pane: String?
    /// What has just been made, to be shown in the Finder.
    var file: URL?
}

/// The toolbox: its settings, its switches and the parts that do the work.
@MainActor final class Toolbox: ObservableObject {
    static let storageKey = "toolbox"

    @Published var settings: ToolboxSettings { didSet { if settings != oldValue { changed(from: oldValue) } } }
    /// The open tool; nil shows all of them.
    @Published var page: ToolKind?
    @Published var notice: ToolNotice?
    @Published private(set) var on: Set<ToolKind> = []
    @Published private(set) var working: Set<ToolKind> = []
    @Published private(set) var awakeUntil: Date?
    @Published private(set) var presentationBegan: Date?
    /// A closed window keeps its page, which would go on drawing and show old things when it opens again.
    @Published var windowHidden = false { didSet { climate.windowHidden = windowHidden } }

    let switches: SystemSwitching
    private(set) lazy var time = TimeTools(box: self)
    private(set) lazy var windows = WindowTools(box: self)
    private(set) lazy var capture = CaptureTools(box: self)
    private(set) lazy var camera = CameraTool(box: self)
    private(set) lazy var monitor = MonitorTool(box: self)
    private(set) lazy var display = DisplayTool(box: self)
    private(set) lazy var climate = ClimateTool(box: self, defaults: defaults, driver: fanDriver, source: smc)
    let clipboard: ClipboardMonitor

    /// Opens one of BStoeq's own pages.
    var openLink: ((String) -> Void)?
    /// The tools for video and music share one page, which has to open with what the tile promised.
    var chooseDownload: ((MediaKind) -> Void)?
    /// Opens the window on the toolbox page.
    var openPage: (() -> Void)?
    /// Hides the window before something is captured and says whether it was open.
    var hideWindow: (() -> Bool)?
    var showWindow: (() -> Void)?
    var requestAccessibility: (() -> Void)?
    /// Opens the menu of the temperature item.
    var openClimateMenu: (() -> Void)?
    /// The app's own shortcuts, which the toolbox must not take.
    var reservedShortcuts: () -> [Shortcut] = { [] }
    /// Whether a message on the page can be seen right now.
    var windowVisible: () -> Bool = { true }
    /// Asks before something that disturbs other apps: title, text and button as localization keys.
    var confirm: (_ title: String, _ text: String, _ button: String) -> Bool = { _, _, _ in true }
    var onChange: (() -> Void)?
    /// The window went away; pages do not notice that by themselves.
    let windowGone = PassthroughSubject<Void, Never>()
    /// Files being encrypted or decrypted, one job at a time. Quitting has to end this properly, or half a file stays behind.
    @Published var vaultJob: (control: JobControl, task: Task<Void, Never>)?

    private let defaults: UserDefaults
    private let fanDriver: FanDriving?
    private let smc: () -> SMCAccess?
    private let localize: () -> Localizer
    private let hotKeys = ToolHotKeys()
    private var screenObserver: NSObjectProtocol?, screenTimer: Timer?
    /// How many external displays there are, and how many there were when the presentation began.
    private var displays = 0, displaysBefore = 0
    private var noticeTimer: Timer?
    private var started = false
    /// What the user wants by now, while the shortcut for the opposite is still running.
    private var silenceWanted: Bool?

    init(defaults: UserDefaults = .standard, localize: @escaping () -> Localizer, switches: SystemSwitching? = nil, clipboard: ClipboardMonitor? = nil,
         fanDriver: FanDriving? = nil, smc: @escaping () -> SMCAccess? = { SMC() }) {
        self.fanDriver = fanDriver; self.smc = smc
        self.defaults = defaults; self.localize = localize; self.switches = switches ?? SystemSwitches()
        settings = defaults.data(forKey: Self.storageKey).flatMap { try? JSONDecoder().decode(ToolboxSettings.self, from: $0) } ?? ToolboxSettings()
        self.clipboard = clipboard ?? ClipboardMonitor(folder: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("BStoeq/Clipboard"))
    }

    var localizer: Localizer { localize() }
    func L(_ key: String, _ arguments: CVarArg...) -> String { localizer.text(key, arguments: arguments) }

    // MARK: Life

    func start() {
        guard !started else { return }
        started = true
        // The dates of an earlier build have been read by today's time zone, and the next start may be in another one.
        changed(from: settings)
        switches.onMicrophoneLive = { [weak self] others in
            self?.refreshSwitches()
            if let others { self?.report("Sessize alınamadı, hâlâ açık: %@", detail: others) } else { self?.report("Mikrofon sessize alınamıyor. Şu an açık.") }
        }
        switches.recover()
        windows.start(); time.start(); monitor.schedule(); climate.start()
        clipboard.apply(enabled: settings.clipboardEnabled, days: settings.clipboardDays, excluded: settings.clipboardExcluded)
        registerHotKeys(); windows.setSnapping(settings.windowSnapping)
        if settings.desktopHidden { attempt { try switches.setDesktopHidden(true) } }
        // BStoeq went away in the middle of a presentation, perhaps while the shortcut that silences was still running.
        if settings.presentationSet.contains(.doNotDisturb) { settings.silenced = true }
        refreshSwitches()
        if !settings.presentationSet.isEmpty { endPresentation() }
        displays = Self.externalDisplays
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensChanged() }
        }
    }
    /// Gives back what must not outlive the app: a muted microphone nobody could explain, dimmed screens, hidden files on the desktop.
    func stop() {
        guard started else { return }
        started = false
        // The shortcut that is running finishes without BStoeq.
        if working.contains(.doNotDisturb) { settings.silenced = !on.contains(.doNotDisturb) }
        if on.contains(.presentation) {
            // There is no time left to wait for a shortcut.
            if settings.presentationSet.remove(.doNotDisturb) != nil, !settings.focusOffShortcut.isEmpty { switches.launchShortcut(settings.focusOffShortcut); settings.silenced = false }
            endPresentation()
        }
        // Remembered for the next start, unless somebody else has shown the files in the meantime.
        if settings.desktopHidden { settings.desktopHidden = switches.desktopHidden; try? switches.setDesktopHidden(false) }
        display.revert()
        try? switches.setMicrophoneMuted(false); try? switches.preventSleep(false)
        screenTimer?.invalidate(); noticeTimer?.invalidate()
        windows.stop(); time.stop(); monitor.stop(); climate.stop(); clipboard.stop(); camera.stop(); hotKeys.stop()
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
    }

    private func changed(from old: ToolboxSettings) {
        if let data = try? JSONEncoder().encode(settings) { defaults.set(data, forKey: Self.storageKey) }
        guard started else { return }
        if (old.clipboardEnabled, old.clipboardDays) != (settings.clipboardEnabled, settings.clipboardDays) || old.clipboardExcluded != settings.clipboardExcluded {
            clipboard.apply(enabled: settings.clipboardEnabled, days: settings.clipboardDays, excluded: settings.clipboardExcluded)
        }
        if (old.windowShortcuts, old.clipboardShortcutActive) != (settings.windowShortcuts, settings.clipboardShortcutActive)
            || (old.climateMenuShortcut, old.climatePageShortcut) != (settings.climateMenuShortcut, settings.climatePageShortcut) { registerHotKeys() }
        if old.windowSnapping != settings.windowSnapping { windows.setSnapping(settings.windowSnapping) }
        // Without the permission nothing would happen, and nobody would know why.
        if !old.windowSnapping && settings.windowSnapping || !old.windowShortcuts && settings.windowShortcuts, !AXIsProcessTrusted() {
            report("Pencereleri yerleştirmek için Erişilebilirlik izni gerekiyor.", accessibility: true)
        }
        if old.focusDim != settings.focusDim { windows.updateDimmers(force: true) }
        if old.readouts != settings.readouts || old.networkTracking != settings.networkTracking { monitor.schedule(); onChange?() }
        if old.alarms != settings.alarms || old.timer != settings.timer || old.readouts != settings.readouts { time.schedule() }
    }

    /// Stops while the user records another shortcut.
    func suspendHotKeys() { hotKeys.unregister() }
    func registerHotKeys() {
        guard started else { return }
        var keys: [(code: UInt32, modifiers: UInt32, action: () -> Void)] = []
        if settings.windowShortcuts { keys += WindowRegion.allCases.map { region in (region.key.code, 4096 | 2048, { [weak self] in self?.windows.place(region) }) } }
        // Control, Command and V.
        if settings.clipboardShortcutActive { keys.append((9, 4096 | 256, { [weak self] in self?.open(.clipboard) })) }
        if let shortcut = settings.climateMenuShortcut { keys.append((shortcut.keyCode, shortcut.modifiers, { [weak self] in self?.openClimateMenu?() })) }
        if let shortcut = settings.climatePageShortcut { keys.append((shortcut.keyCode, shortcut.modifiers, { [weak self] in self?.climate.tab = .overview; self?.openLink?("climate") })) }
        let conflict = "Bazı kısayollar BStoeq’in diğer kısayollarıyla aynı. Kısayollar sayfasında ya da Sıcaklık ve fan → Seçenekler bölümünde değiştirebilirsin."
        if hotKeys.register(keys) > 0 { report(conflict) } else if notice?.message.key == conflict { notice = nil }
    }

    /// Whether BStoeq itself already uses this combination, apart from the one that is being changed.
    func isTaken(_ shortcut: Shortcut, besides key: KeyPath<ToolboxSettings, Shortcut?>) -> Bool {
        let climate = [\ToolboxSettings.climateMenuShortcut, \.climatePageShortcut].filter { $0 != key }.compactMap { settings[keyPath: $0] }
        let windows = settings.windowShortcuts ? WindowRegion.allCases.map { Shortcut(keyCode: $0.key.code, modifiers: 4096 | 2048, label: "") } : []
        let clipboard = settings.clipboardShortcutActive ? [Shortcut(keyCode: 9, modifiers: 4096 | 256, label: "")] : []
        return (reservedShortcuts() + climate + windows + clipboard).contains { $0.matches(shortcut) }
    }

    // MARK: Messages

    func say(_ key: String, detail: String? = nil, file: URL? = nil) { show(ToolNotice(message: UserMessage(key, detail: detail), problem: false, file: file)) }
    func report(_ key: String, detail: String? = nil, settings pane: String? = nil, accessibility: Bool = false) {
        show(ToolNotice(message: UserMessage(key, detail: detail), problem: true, pane: accessibility ? "Privacy_Accessibility" : pane))
    }
    private func show(_ notice: ToolNotice) {
        self.notice = notice; noticeTimer?.invalidate()
        // A tool started from the menu bar has no page to answer on. A moment later, because a window hidden for a picture comes back first.
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard let self, self.started, self.notice == notice, !self.windowVisible() else { return }
            // One button beside "OK" is all that fits.
            let choice: ToolAlert.Choice? = if let file = notice.file { .init(titleKey: "Finder’da göster") { NSWorkspace.shared.activateFileViewerSelecting([file]) } }
                else if let pane = notice.pane { .init(titleKey: "Sistem Ayarlarını aç") { [weak self] in self?.openSettings(pane) } }
                else if notice.problem { .init(titleKey: "Araç kutusunu aç") { [weak self] in self?.openPage?() } } else { nil }
            self.time.raise(ToolAlert(symbol: notice.problem ? "exclamationmark.triangle" : "checkmark.circle", titleKey: notice.problem ? "Bir sorun oldu" : "Araç kutusu", message: notice.message, brief: !notice.problem, choices: choice.map { [$0] } ?? []))
        }
        guard !notice.problem else { return }
        noticeTimer = Timer.scheduledTimer(withTimeInterval: 6, repeats: false) { [weak self] _ in MainActor.assumeIsolated { if self?.notice == notice { self?.notice = nil } } }
    }
    /// The privacy pane that a message is about.
    func openSettings(_ pane: String) {
        if pane == "Privacy_Accessibility", let request = requestAccessibility { return request() }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + pane) { NSWorkspace.shared.open(url) }
    }
    func report(_ error: Error) {
        switch error {
        case ToolError.cancelled, is CancellationError: break
        case ToolError.message(let key, let detail): report(key, detail: detail)
        default: report("İşlem tamamlanamadı: %@", detail: error.localizedDescription)
        }
    }
    func attempt(_ work: () throws -> Void) { do { try work() } catch { report(error) } }
    func attempt(_ work: () async throws -> Void) async { do { try await work() } catch { report(error) } }
    func copy(_ text: String) {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string); say("Kopyalandı")
    }

    // MARK: Switches

    func open(_ tool: ToolKind) { page = tool; openPage?() }
    func toggleFavorite(_ tool: ToolKind) {
        if let index = settings.favorites.firstIndex(of: tool) { settings.favorites.remove(at: index) } else { settings.favorites.append(tool) }
    }

    /// A click on a tile or a menu entry.
    func activate(_ tool: ToolKind) {
        switch tool.behavior {
        case .link(let id):
            if tool == .downloadVideo || tool == .downloadAudio { chooseDownload?(tool == .downloadVideo ? .video : .audio) }
            openLink?(id)
        case .page: open(tool)
        case .action:
            if tool == .lockScreen { attempt { try switches.lockScreen() } } else { capture.screenshot(tool) }
        case .toggle: toggle(tool)
        }
    }

    func toggle(_ tool: ToolKind) {
        guard !working.contains(tool) else { return }
        let wanted = !on.contains(tool)
        if tool == .hiddenFiles, !confirm("Finder yeniden başlatılsın mı?", "Finder bu ayarı yalnızca açılırken okur. Pencerelerin kapanıp yeniden açılır.", "Yeniden başlat") { return }
        if tool == .airplane, wanted, settings.airplaneBluetooth,
           !confirm("Uçak modu açılsın mı?", "Wi-Fi ve Bluetooth kapanır. Bluetooth klavye ya da fare kullanıyorsan bağlantısı kesilir; geri açmak için dahili klavye ve izleme dörtgeni ya da kablolu bir aygıt gerekir.", "Aç") { return }
        switch tool {
        case .stayAwake: setAwake(wanted)
        case .muteMicrophone: attempt { try switches.setMicrophoneMuted(wanted) }
        case .hideDesktop: attempt { try switches.setDesktopHidden(wanted); settings.desktopHidden = wanted }
        case .dimOthers: windows.setFocusing(wanted)
        case .showDesktop: windows.toggleDesktop()
        case .presentation: if wanted { beginPresentation(byHand: true) } else { endPresentation() }
        case .airplane: run(tool) { try await self.setAirplane(wanted) }
        case .hiddenFiles: run(tool) { try await self.switches.setHiddenFilesShown(wanted) }
        case .doNotDisturb: setSilent(wanted)
        default: return
        }
        refreshSwitches()
    }
    private func run(_ tool: ToolKind, _ work: @escaping () async throws -> Void) {
        working.insert(tool)
        Task {
            // Refreshed while it still counts as working: right after a change the radios may answer with their old state.
            await attempt(work); refreshSwitches(); working.remove(tool)
            if tool == .doNotDisturb, let wanted = silenceWanted { silenceWanted = nil; if wanted != on.contains(tool) { setSilent(wanted) } }
        }
    }

    /// Reads what others can change, too; the rest is only ours.
    func refreshSwitches() {
        var next = on.intersection([.stayAwake, .presentation])
        if switches.microphoneMuted { next.insert(.muteMicrophone) }
        if switches.desktopHidden { next.insert(.hideDesktop) }
        if switches.hiddenFilesShown { next.insert(.hiddenFiles) }
        if windows.focusing { next.insert(.dimOthers) }
        if windows.showingDesktop { next.insert(.showDesktop) }
        if settings.silenced { next.insert(.doNotDisturb) }
        if let saved = settings.airplaneSaved { next.insert(.airplane); checkAirplane(saved) }
        if next != on { on = next; onChange?() }
    }

    private func setAwake(_ wanted: Bool) {
        attempt { try switches.preventSleep(wanted); if wanted { on.insert(.stayAwake) } else { on.remove(.stayAwake) } }
        // A presentation has no time limit.
        let limited = on.contains(.stayAwake) && !on.contains(.presentation) && settings.doNotSleepMinutes > 0
        awakeUntil = limited ? Date().addingTimeInterval(Double(settings.doNotSleepMinutes) * 60) : nil
        time.schedule()
    }

    /// Whether notifications are silent as soon as the shortcuts have finished.
    private var willBeSilent: Bool { silenceWanted ?? (on.contains(.doNotDisturb) != working.contains(.doNotDisturb)) }
    private func setSilent(_ wanted: Bool) {
        guard !working.contains(.doNotDisturb) else { silenceWanted = wanted; return }
        let name = wanted ? settings.focusOnShortcut : settings.focusOffShortcut
        guard !name.isEmpty, !settings.focusOffShortcut.isEmpty else {
            // Silence nobody can end would go unnoticed.
            report("Önce Odak’ı açan ve kapatan kestirmeleri seç."); open(.doNotDisturb)
            return
        }
        run(.doNotDisturb) { [self] in
            try await switches.runShortcut(name)
            settings.silenced = wanted
        }
    }

    private func setAirplane(_ wanted: Bool) async throws {
        if wanted {
            var saved: [String: Bool] = [:]
            if settings.airplaneBluetooth { saved["bluetooth"] = await switches.bluetoothOn }
            saved["wifi"] = switches.wifiOn
            guard !saved.isEmpty else { throw ToolError.message("Kablosuz donanım bulunamadı.") }
            if saved["wifi"] == true { try switches.setWiFi(false) }
            settings.airplaneSaved = saved
            if saved["bluetooth"] == true { await switches.setBluetooth(false) }
        } else {
            let saved = settings.airplaneSaved ?? [:]
            // Only what was on before comes back. If Wi-Fi does not, it is not forgotten, and the next click tries again.
            if saved["bluetooth"] == true { await switches.setBluetooth(true) }
            if saved["wifi"] == true { try switches.setWiFi(true) }
            settings.airplaneSaved = nil
        }
    }
    /// The mode is over, too, when everything that was on has been switched on again elsewhere.
    private func checkAirplane(_ saved: [String: Bool]) {
        guard !working.contains(.airplane), saved["wifi"] != true || switches.wifiOn == true else { return }
        Task {
            let bluetooth = await saved["bluetooth"] == true ? switches.bluetoothOn : nil
            guard settings.airplaneSaved == saved, !working.contains(.airplane), saved["bluetooth"] != true || bluetooth == true, bluetooth == true || switches.wifiOn == true else { return }
            settings.airplaneSaved = nil; refreshSwitches()
        }
    }

    // MARK: Presentation

    private func beginPresentation(byHand: Bool) {
        on.insert(.presentation); presentationBegan = Date(); awakeUntil = nil; displaysBefore = displays
        func add(_ tool: ToolKind) { if !on.contains(tool) { toggle(tool); settings.presentationSet.insert(tool) } }
        add(.stayAwake)
        if settings.presentationHidesDesktop { add(.hideDesktop) }
        guard settings.presentationSilences, !willBeSilent else { return }
        if settings.focusOnShortcut.isEmpty || settings.focusOffShortcut.isEmpty {
            // With every projector it would come again, perhaps for all to see. The page says it, too.
            if byHand { report("Bildirimler susturulmadı. Önce Rahatsız etme aracında kestirmeleri seç.") }
        }
        else { setSilent(true); settings.presentationSet.insert(.doNotDisturb) }
    }
    private func endPresentation() {
        let ours = settings.presentationSet
        settings.presentationSet = []; on.remove(.presentation); presentationBegan = nil
        // The user's own "do not sleep" goes on, with its time limit from here.
        if !ours.contains(.stayAwake), on.contains(.stayAwake) { setAwake(true) }
        for tool in ours where tool != .doNotDisturb && on.contains(tool) { toggle(tool) }
        if ours.contains(.doNotDisturb), willBeSilent { setSilent(false) }
    }
    /// The window went away without its page noticing: nothing may keep the camera or the sensors running.
    func windowClosed() {
        windowGone.send(); windowHidden = true
        if [.takePhoto, .takeVideo, .readBarcode].contains(page) { camera.stop() }
        switch page {
        case .takePhoto, .takeVideo, .readBarcode, .systemMonitor, .networkActivity, .freeMemory: page = nil
        default: break
        }
    }
    /// Also those that mirror another one.
    static var externalDisplays: Int {
        var found = [CGDirectDisplayID](repeating: 0, count: 32), count = UInt32(0)
        guard CGGetOnlineDisplayList(UInt32(found.count), &found, &count) == .success else { return 0 }
        return found.prefix(Int(count)).filter { CGDisplayIsBuiltin($0) == 0 }.count
    }
    private func screensChanged() {
        windows.updateDimmers(force: true)
        if page == .resolution { display.refresh() }
        // Monitors that sleep may be gone and come back one by one. That is nobody plugging in a projector.
        screenTimer?.invalidate()
        screenTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { if CGDisplayIsAsleep(CGMainDisplayID()) == 0 { self?.displaysChanged(Self.externalDisplays) } }
        }
    }
    /// Only plugging in and unplugging count: a screen that is always there does not start a presentation.
    func displaysChanged(_ count: Int) {
        let added = count > displays, removed = count < displays
        // Only at the end, because a presentation that begins here notes how many there were before.
        defer { displays = count }
        guard settings.presentationAutomatic else { return }
        if on.contains(.presentation) { if removed && count <= displaysBefore { toggle(.presentation) } }
        else if added { beginPresentation(byHand: false); refreshSwitches() }
    }
}
