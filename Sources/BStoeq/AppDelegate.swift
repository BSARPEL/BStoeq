import AppKit
import SwiftUI
import BStoeqCore
import ArchiveWorkspace
import ConvertCore

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let model: AppModel
    /// Tests answer in place of the user and of macOS.
    var ask: (NSAlert) -> NSApplication.ModalResponse = { NSApp.activate(); return $0.runModal() }
    var reply: (Bool) -> Void = { NSApp.reply(toApplicationShouldTerminate: $0) }
    private lazy var archives = ArchiveWindowController(languageCode: model.localizer.language.rawValue) { [weak self] code in
        guard let self, let language = AppLanguage(rawValue: code), language != self.model.preferences.language else { return }
        self.model.update { $0.language = language }
    }
    private lazy var services = ServicesProvider(archives: archives) { [weak self] urls in self?.openConverter(urls) }
    private lazy var donut = DonutController(manager: model.converter, model: model)
    private lazy var toolMenu = ToolMenu(box: model.toolbox)
    private lazy var toolAlerts = AlertPanelController(box: model.toolbox)
    private lazy var climateBar = ClimateBar(box: model.toolbox)
    private lazy var cards = ConversionCardsController(manager: model.converter, model: model)
    private var readyForDocuments = false
    private var appliedWatchRules: [WatchRule]?
    private var pendingDocuments: [URL] = []
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var shortcuts: ShortcutManager!
    private var clickMonitor: Any?
    private var localClickMonitor: Any?
    private var localKeyMonitor: Any?
    private var recordingObserver: NSObjectProtocol?
    private var mountObserver: NSObjectProtocol?
    private func L(_ key: String) -> String { model.L(key) }
    private let hoverMonitor = HoverMonitor()
    private let revealPanel = RevealPanelController()
    private let menuAccess = MenuItemAccess()
    private let arrangementPanel = MenuArrangementPanelController()

    init(model: AppModel) { self.model = model; super.init() }
    override convenience init() { self.init(model: AppModel()) }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard checkInstallation() else { return }
        guard NSRunningApplication.runningApplications(withBundleIdentifier: AppModel.bundleID).count <= 1 else {
            NSRunningApplication.runningApplications(withBundleIdentifier: AppModel.bundleID)
                .first(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier })?.activate()
            NSApp.terminate(nil); return
        }
        NSApp.setActivationPolicy(.accessory)
        model.setUpLoginItemOnce()
        NSApp.servicesProvider = services
        NSUpdateDynamicServices()
        installMainMenu(); Self.announceUndo()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        // Keep this identifier stable so macOS retains the user's Command-drag position.
        statusItem.autosaveName = "Barlet.Control"
        // Reordering remains native; dragging out of the bar must not remove our only control.
        statusItem.behavior = []
        statusItem.isVisible = true
        if let button = statusItem.button {
            button.target = self; button.action = #selector(statusClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.setAccessibilityLabel(L("BStoeq — gizli simgeleri göster veya gizle")); button.setAccessibilityIdentifier(ClimateBar.mainIdentifier)
        }
        hoverMonitor.onHover = { [weak self] in
            self?.revealPanel.rememberAnchor(NSEvent.mouseLocation)
            self?.model.revealFromHover()
        }
        revealPanel.onDismiss = { [weak self] in self?.model.hide() }
        model.openSelectedMenu = { [weak self] app, action in self?.menuAccess.open(app, action: action) }
        model.onMenuPermissionNeeded = { [weak self] app in self?.showMenuPermissionHelp(for: app) }
        model.cancelMenuOpening = { [weak self] in self?.menuAccess.cancel() }
        model.shouldKeepRevealed = { [weak self] in
            self?.revealPanel.containsPointer == true || self?.menuAccess.isInteracting == true
        }
        model.menuOpenInApps = { RevealedMenuProbe.isOpen(bundleIDs: $0) }
        model.onReveal = { RevealedMenuProbe.noteWindows() }
        menuAccess.onUnavailable = { [weak self] in
            self?.model.notice = UserMessage("Uygulamanın simgesi üst çubukta gösterildi. Menüsü otomatik açılmıyorsa simgeye tıkla.")
        }
        model.onChange = { [weak self] in self?.updateStatus() }
        model.onLanguageChange = { [weak self] in
            guard let self else { return }
            self.archives.updateLanguage(self.model.localizer.language.rawValue)
            // The pages of the toolbox only follow the toolbox, not the settings of the app.
            self.installMainMenu(); self.climateBar.update(); self.model.toolbox.objectWillChange.send()
            self.registerShortcuts()
        }
        model.openWindow = { [weak self] in self?.showSettings() }
        model.openArchives = { [weak self] in self?.openArchives() }
        model.onBeginMenuBarArrangement = { [weak self] in
            guard let self else { return }
            self.model.menuLayout.stop()
            self.settingsWindow?.orderOut(nil); self.model.toolbox.windowClosed()
            self.arrangementPanel.show(model: self.model)
        }
        model.onFinishMenuBarArrangement = { [weak self] in self?.arrangementPanel.close() }
        shortcuts = ShortcutManager()
        shortcuts.action = { [weak self] id in
            guard let self else { return }
            if self.model.arrangingMenuBar {
                if id == 2 { self.arrangementPanel.show(model: self.model) }
                else if id == 3 { self.model.revealEverything() }
                return
            }
            switch id {
            case 1: self.model.toggle()
            case 2:
                self.model.selection = "menu"
                self.showSettings()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    self.model.searchFocusRequest += 1
                }
            default: self.model.revealEverything()
            }
        }
        model.onShortcutChange = { [weak self] in self?.registerAllShortcuts() }
        registerShortcuts()
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if self.archives.handleKeyEquivalent(event) { return nil }
            if self.model.arrangingMenuBar && event.keyCode == 53 {
                self.model.finishMenuBarArrangement(); return nil
            }
            if event.keyCode == 53 && self.model.panelPresented { self.model.hide(); return nil }
            self.model.panelKeyboardActivity()
            return self.shortcuts.handleLocal(event) ? nil : event
        }
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self else { return event }
            if !self.revealPanel.contains(event), event.window !== self.statusItem?.button?.window, !self.climateBar.owns(event.window) {
                self.model.outsideClick()
            }
            return event
        }
        recordingObserver = NotificationCenter.default.addObserver(forName: .barletRecordingChanged, object: nil, queue: .main) { [weak self] notification in
            MainActor.assumeIsolated {
                guard let self else { return }
                if notification.object as? Bool == true { self.shortcuts.suspend(); self.model.toolbox.suspendHotKeys() }
                else { self.registerAllShortcuts() }
            }
        }
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            if !NSScreen.menuBarContains(NSEvent.mouseLocation) { self?.model.outsideClick() }
        }
        // Partial downloads of a previous run have no row to resume them from.
        model.downloads.discardStaleWorkingFiles()
        // A crash or a forced quit can leave a conversion's private work folder behind.
        model.converter.discardStaleWorkFolders()
        model.converter.onOpenConverter = { [weak self] urls in self?.openConverter(urls) }
        model.converter.onOpenArchive = { [weak self] url in self?.archives.open([url]) }
        model.converter.refreshTools()
        // A watched folder on a disk that comes back is watched again.
        mountObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.model.watch.refreshStates() }
        }
        _ = cards
        // Give the status-item scene its image before applying a menu-bar restriction.
        updateStatus(); model.start()
        startToolbox()
        readyForDocuments = true
        let arguments = CommandLine.arguments.dropFirst()
        let fileArguments = arguments.filter { $0.hasPrefix("/") && FileManager.default.fileExists(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }
        var seen = Set<String>()
        let documents = (pendingDocuments + fileArguments).filter { seen.insert($0.standardizedFileURL.path).inserted }
        pendingDocuments.removeAll()
        if !documents.isEmpty {
            archives.open(documents)
        } else if arguments.contains("--archives") {
            openArchives()
        } else if arguments.contains("--arrange-menu-bar") {
            model.beginMenuBarArrangement()
        } else if !UserDefaults.standard.bool(forKey: "hasLaunched") || ProcessInfo.processInfo.arguments.contains("--settings") {
            showSettings(); UserDefaults.standard.set(true, forKey: "hasLaunched")
        }
    }

    func application(_ sender: NSApplication, open urls: [URL]) {
        guard readyForDocuments else { pendingDocuments.append(contentsOf: urls); return }
        archives.open(urls)
    }

    private func checkInstallation() -> Bool {
        // macOS 27 resolves assessment-mode allowlists through LaunchServices. A copy
        // launched from a build/download folder can lose its own control icon.
        let location = Bundle.main.bundleURL.resolvingSymlinksInPath().standardizedFileURL
        guard !location.path.hasPrefix("/Applications/") || location.pathExtension != "app" else { return true }

        NSApp.setActivationPolicy(.accessory)
        NSApp.activate()
        let installed = URL(fileURLWithPath: "/Applications/BStoeq.app", isDirectory: true)
        let hasInstalledCopy = Bundle(url: installed)?.bundleIdentifier == AppModel.bundleID
        let alert = NSAlert()
        alert.messageText = L("BStoeq’i Uygulamalar klasöründen aç")
        alert.informativeText = L("Menü çubuğu simgesinin görünmesi için BStoeq.app dosyasını Uygulamalar klasörüne taşı ve oradan aç. Kayıtlı ayarların korunur.")
        alert.addButton(withTitle: hasInstalledCopy ? L("Kurulu BStoeq’i aç") : L("Uygulamalar klasörünü aç"))
        alert.addButton(withTitle: L("BStoeq’ten çık"))
        if alert.runModal() == .alertFirstButtonReturn {
            let destination = hasInstalledCopy ? installed : installed.deletingLastPathComponent()
            if !NSWorkspace.shared.open(destination) {
                let failure = NSAlert()
                failure.messageText = L("Uygulamalar klasörü açılamadı. Finder’dan /Applications/BStoeq.app dosyasını aç.")
                failure.runModal()
            }
        }
        NSApp.terminate(nil)
        return false
    }

    private func startToolbox() {
        let box = model.toolbox
        box.openPage = { [weak self] in self?.model.selection = "toolbox"; self?.showSettings() }
        box.openLink = { [weak self] id in
            if id == "archives" { self?.openArchives() } else { self?.model.selection = id; self?.showSettings() }
        }
        box.chooseDownload = { [weak self] kind in self?.model.update { $0.downloadKind = kind } }
        // A window behind those of other apps counts as visible for macOS.
        box.windowVisible = { [weak self] in self?.settingsWindow?.isVisible == true && NSApp.isActive && ["toolbox", "climate"].contains(self?.model.selection) }
        box.hideWindow = { [weak self] in
            guard let window = self?.settingsWindow, window.isVisible else { return false }
            window.orderOut(nil); return true
        }
        box.showWindow = { [weak self] in self?.showSettings() }
        box.requestAccessibility = { [weak self] in self?.model.requestAccessibility() }
        box.confirm = { [weak self] title, text, button in
            guard let self else { return false }
            NSApp.activate()
            let alert = NSAlert()
            alert.messageText = self.L(title); alert.informativeText = self.L(text)
            alert.addButton(withTitle: self.L(button)); alert.addButton(withTitle: self.L("Vazgeç"))
            return alert.runModal() == .alertFirstButtonReturn
        }
        toolMenu.onChange = { [weak self] in self?.updateStatus() }
        box.onChange = { [weak self] in self?.toolMenu.update() }
        box.time.onTick = { [weak self] in self?.toolMenu.update() }
        toolAlerts.scheme = { [weak self] in switch self?.model.preferences.appearance { case "dark": .dark; case "light": .light; default: nil } }
        box.time.onAlerts = { [weak self] in self?.toolAlerts.sync() }
        box.capture.onRecordingChange = { [weak self] in self?.toolMenu.update() }
        box.climate.onChange = { [weak self] in self?.climateBar.update() }
        box.openClimateMenu = { [weak self] in self?.climateBar.openMenu() }
        box.reservedShortcuts = { [weak self] in self.map { [$0.model.preferences.toggleShortcut, $0.model.preferences.settingsShortcut, .recovery] } ?? [] }
        climateBar.openSettings = { [weak self] in self?.showSettings() }
        box.start(); toolMenu.update(); climateBar.update()
    }

    /// As at launch: the app chooses first, and the toolbox takes what is left, also what the app has just given back.
    private func registerAllShortcuts() { model.toolbox.suspendHotKeys(); registerShortcuts(); model.toolbox.registerHotKeys() }
    private func registerShortcuts() {
        model.shortcutError = shortcuts.register(model.preferences)
    }
    private func showMenuPermissionHelp(for app: BarApp) {
        model.hide()
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = L("Uygulama menülerini açmak için izin gerekiyor")
        alert.informativeText = L("BStoeq’in diğer uygulamaların sağ ve sol tık menülerini açabilmesi için Sistem Ayarları → Gizlilik ve Güvenlik → Erişilebilirlik bölümünde BStoeq’i etkinleştir. Bu izin olmadan yalnızca simgeyi üst çubukta gösterebiliriz.")
        alert.addButton(withTitle: L("Sistem Ayarlarını aç"))
        alert.addButton(withTitle: L("Yalnızca üst çubukta göster"))
        alert.addButton(withTitle: L("Vazgeç"))
        switch alert.runModal() {
        case .alertFirstButtonReturn: model.requestAccessibility()
        case .alertSecondButtonReturn: model.selectPanelApp(app, revealOnly: true)
        default: break
        }
    }
    private func updateStatus() {
        hoverMonitor.setEnabled(!model.arrangingMenuBar && model.preferences.revealOnHover && model.trusted)
        let converter = model.preferences.converter
        donut.setEnabled(converter.donutEnabled && !model.arrangingMenuBar, trigger: converter.trigger, finderOnly: converter.finderOnly)
        // Every preference change and every menu-bar toggle comes through here; rules rarely change.
        if converter.watch != appliedWatchRules { appliedWatchRules = converter.watch; model.watch.apply(converter.watch) }
        revealPanel.sync(model: model)
        guard let button = statusItem?.button else { return }
        let symbol = model.arrangingMenuBar ? "arrow.left.and.right" : model.expanded ? (model.panelPresented ? "chevron.up" : "chevron.right") : model.preferences.icon
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "BStoeq")
        button.image?.isTemplate = true
        button.imagePosition = toolMenu.title.isEmpty ? .imageOnly : .imageLeading
        button.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        button.title = toolMenu.title.isEmpty ? "" : " " + toolMenu.title
        if toolMenu.recording {
            button.image = NSImage(systemSymbolName: "stop.circle.fill", accessibilityDescription: L("Durdur ve kaydet"))?
                .withSymbolConfiguration(.init(paletteColors: [.white, .systemRed]))
            button.setAccessibilityLabel(L("Durdur ve kaydet")); button.toolTip = L("Durdur ve kaydet")
            return
        }
        button.setAccessibilityLabel(L("BStoeq — gizli simgeleri göster veya gizle"))
        let action = model.expanded ? L("Simgeleri gizle") : L("Gizlileri göster")
        button.toolTip = "BStoeq · \(action) · \(model.preferences.toggleShortcut.displayLabel(using: model.localizer))\n" + L("Sağ tık: seçenekler · ⌥ tık: tümünü göster") + "\n" + L("⌘ sürükle: simgenin yerini değiştir")
    }

    @objc private func statusClicked() {
        let event = NSApp.currentEvent
        // A click shorter than one hover tick is otherwise never seen by the monitor.
        hoverMonitor.pointerUsed()
        // A native Command-drag release must not toggle hiding or open the reveal panel.
        if event?.type == .leftMouseUp && event?.modifierFlags.contains(.command) == true { return }
        revealPanel.rememberAnchor(NSEvent.mouseLocation)
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            let menu = NSMenu()
            if model.arrangingMenuBar {
                menu.addItem(withTitle: L("Düzenlemeyi bitir"), action: #selector(finishArrangement), keyEquivalent: "")
                menu.addItem(withTitle: L("BStoeq ayarları…"), action: #selector(openSettings), keyEquivalent: "")
                menu.addItem(.separator())
                menu.addItem(withTitle: L("BStoeq’ten çık"), action: #selector(quit), keyEquivalent: "")
                for item in menu.items { item.target = self }
                menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
                return
            }
            menu.addItem(withTitle: L("Menü çubuğunu düzenle…"), action: #selector(beginArrangement), keyEquivalent: "")
            menu.addItem(.separator())
            menu.addItem(withTitle: model.expanded ? L("Gizli simgeleri kapat") : L("Gizli simgeleri göster"), action: #selector(toggleItems), keyEquivalent: "")
            menu.addItem(withTitle: L("Tüm simgeleri geri getir"), action: #selector(showAll), keyEquivalent: "")
            let modeMenu = NSMenu(title: L("Açılma biçimi"))
            for mode in RevealMode.allCases {
                let item = modeMenu.addItem(withTitle: L(mode.title), action: #selector(changeRevealMode(_:)), keyEquivalent: "")
                item.target = self; item.representedObject = mode.rawValue
                item.state = model.preferences.revealMode == mode ? .on : .off
            }
            let modeItem = menu.addItem(withTitle: L("Açılma biçimi"), action: nil, keyEquivalent: "")
            modeItem.submenu = modeMenu
            menu.addItem(.separator())
            menu.addItem(withTitle: L("Araç kutusu"), action: nil, keyEquivalent: "").submenu = toolMenu.submenu()
            menu.addItem(withTitle: L("Sıcaklık ve fan"), action: nil, keyEquivalent: "").submenu = climateBar.submenu()
            menu.addItem(withTitle: L("Video veya müzik indir…"), action: #selector(openDownloads), keyEquivalent: "")
            menu.addItem(withTitle: L("Dosya dönüştür…"), action: #selector(openConverterPage), keyEquivalent: "")
            let dragItem = menu.addItem(withTitle: L("Sürüklerken dönüştür"), action: #selector(toggleDonut), keyEquivalent: "")
            dragItem.state = model.preferences.converter.donutEnabled ? .on : .off
            menu.addItem(withTitle: L("Disk alanını tara…"), action: #selector(openDisk), keyEquivalent: "")
            menu.addItem(withTitle: L("Temizliği aç…"), action: #selector(openCleanup), keyEquivalent: "")
            menu.addItem(withTitle: L("Kopya dosyaları bul…"), action: #selector(openDuplicates), keyEquivalent: "")
            menu.addItem(withTitle: L("Uygulama kaldır…"), action: #selector(openUninstall), keyEquivalent: "")
            menu.addItem(withTitle: L("Arşiv yöneticisini aç…"), action: #selector(openArchives), keyEquivalent: "")
            menu.addItem(withTitle: L("BStoeq ayarları…"), action: #selector(openSettings), keyEquivalent: ",")
            menu.addItem(.separator())
            menu.addItem(withTitle: L("BStoeq’ten çık"), action: #selector(quit), keyEquivalent: "")
            for item in menu.items { item.target = self }
            menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        } else if model.arrangingMenuBar { arrangementPanel.show(model: model) }
        else if toolMenu.recording { model.toolbox.capture.stop() }
        else if event?.modifierFlags.contains(.option) == true { model.revealEverything() }
        else { model.toggle() }
    }
    @objc private func changeRevealMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let mode = RevealMode(rawValue: raw) else { return }
        model.update { $0.revealMode = mode }
    }
    @objc private func beginArrangement() { model.beginMenuBarArrangement() }
    @objc private func finishArrangement() { model.finishMenuBarArrangement() }
    @objc private func toggleItems() { model.toggle() }
    @objc private func showAll() { model.revealEverything() }
    @objc private func openSettings() { showSettings() }
    @objc private func openDownloads() { model.selection = "downloads"; showSettings() }
    @objc private func openConverterPage() { openConverter([]) }
    @objc private func toggleDonut() { model.update { $0.converter.donutEnabled.toggle() } }
    /// The converter page, with these files waiting (the ring's "All", the Finder service, the cards).
    private func openConverter(_ urls: [URL]) {
        model.converter.add(urls)
        model.selection = "converter"
        showSettings()
    }
    @objc private func openDisk() { model.selection = "disk"; showSettings() }
    @objc private func openCleanup() { model.selection = "cache"; showSettings() }
    @objc private func openDuplicates() { model.selection = "duplicates"; showSettings() }
    @objc private func openUninstall() { model.selection = "uninstall"; showSettings() }
    @objc private func openArchives() {
        if model.arrangingMenuBar { model.finishMenuBarArrangement() }
        if model.panelPresented { model.hide() }
        archives.show()
    }
    @objc private func quit() { NSApp.terminate(nil) }

    func showSettings() {
        if model.arrangingMenuBar { model.finishMenuBarArrangement() }
        if model.panelPresented { model.hide() }
        if settingsWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1060, height: 800),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            window.title = "BStoeq"; window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.toolbarStyle = .unified
            window.contentView = NSHostingView(rootView: SettingsView(model: model).padding(.top, 28))
            window.minSize = NSSize(width: 980, height: 822)
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.identifier = AppModel.settingsWindowID
            window.center(); window.setFrameAutosaveName("Barlet.Settings")
            settingsWindow = window
        }
        // Settings remain usable without turning this menu-bar utility into a
        // regular Dock app. Keep the accessory policy for the entire lifetime.
        NSApp.setActivationPolicy(.accessory)
        // First, or the window appears with an empty temperature page.
        model.toolbox.windowHidden = false; settingsWindow?.makeKeyAndOrderFront(nil)
        // A reopened window does not replay onAppear; restart the live editor only
        // when its page is the one on screen. Other pages never read the menu bar.
        if model.selection == "menu" { model.menuLayout.start() }
        model.refreshLoginState()
        NSApp.activate()
    }
    func windowWillClose(_ notification: Notification) {
        if notification.object as? NSWindow === settingsWindow {
            model.finishMenuBarArrangement()
            model.menuLayout.stop()
            model.toolbox.windowClosed()
        }
        NSApp.setActivationPolicy(.accessory)
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings(); return true
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if model.toolbox.time.shutsDown { return endWork() }
        guard archives.canTerminate() else { return .terminateCancel }
        // Work stopped by quitting leaves nothing behind, but the user should know it is lost.
        guard let warning = Self.quitWarning(conversions: model.converter.activities.contains { $0.phase != .finished },
                                             downloads: model.downloads.activeCount > 0)
                ?? (model.toolbox.vaultJob == nil ? nil : ("Dosya şifrelemesi sürüyor", "Şimdi çıkarsan işlem iptal edilir; özgün dosyaların yerinde kalır.")) else { return endWork() }
        let alert = NSAlert()
        alert.messageText = L(warning.title)
        alert.informativeText = L(warning.text)
        alert.addButton(withTitle: L("Yine de çık"))
        alert.addButton(withTitle: L("Vazgeç"))
        return ask(alert) == .alertFirstButtonReturn ? endWork() : .terminateCancel
    }
    /// A recording that is still running is completed first; its file would be unreadable otherwise. Unfinished archives and encrypted files are taken away.
    private func endWork() -> NSApplication.TerminateReply {
        let box = model.toolbox
        guard archives.busy || box.capture.recording != nil || box.capture.finishing != nil || box.camera.filming || box.vaultJob != nil else { return .terminateNow }
        Task {
            await archives.endWork()
            if let job = box.vaultJob { job.control.cancel(); await job.task.value }
            await box.capture.finish(); await box.camera.finishFilm()
            reply(true)
        }
        return .terminateLater
    }
    /// What quitting now would throw away, as localization keys; `nil` when nothing is running.
    nonisolated static func quitWarning(conversions: Bool, downloads: Bool) -> (title: String, text: String)? {
        switch (conversions, downloads) {
        case (false, false): nil
        case (true, false): ("Dönüştürme sürüyor", "Şimdi çıkarsan süren dönüştürmeler iptal edilir.")
        case (false, true): ("İndirme sürüyor", "Şimdi çıkarsan süren ve sıradaki indirmeler iptal edilir.")
        case (true, true): ("Dönüştürme ve indirme sürüyor", "Şimdi çıkarsan süren dönüştürmeler ile süren ve sıradaki indirmeler iptal edilir.")
        }
    }
    func applicationWillTerminate(_ notification: Notification) {
        archives.shutDown()
        model.toolbox.stop(); toolMenu.stop(); climateBar.stop(); toolAlerts.close()
        donut.stop(); cards.stop()
        hoverMonitor.stop(); model.stop(); shortcuts?.stop(); revealPanel.stop(); menuAccess.cancel(); arrangementPanel.close()
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        if let localClickMonitor { NSEvent.removeMonitor(localClickMonitor) }
        if let localKeyMonitor { NSEvent.removeMonitor(localKeyMonitor) }
        if let recordingObserver { NotificationCenter.default.removeObserver(recordingObserver) }
        if let mountObserver { NSWorkspace.shared.notificationCenter.removeObserver(mountObserver) }
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
    }
    private func installMainMenu() {
        let menu = NSMenu()
        let appItem = NSMenuItem(); let appMenu = NSMenu()
        appMenu.addItem(withTitle: L("BStoeq ayarları…"), action: #selector(openSettings), keyEquivalent: ",").target = self
        appMenu.addItem(withTitle: L("Arşiv yöneticisini aç…"), action: #selector(openArchives), keyEquivalent: "").target = self
        appMenu.addItem(withTitle: L("Menü çubuğunu düzenle…"), action: #selector(beginArrangement), keyEquivalent: "").target = self
        // This utility stays in the menu bar when settings close. Keep explicit
        // quit in the status-item menu only, with no accidental Command-Q exit.
        appItem.submenu = appMenu; menu.addItem(appItem)
        let editItem = NSMenuItem(); editItem.submenu = Self.editMenu(L); menu.addItem(editItem)
        let windowItem = NSMenuItem(); let windowMenu = NSMenu(title: L("Pencere"))
        windowMenu.addItem(withTitle: L("Kapat"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = windowMenu; menu.addItem(windowItem)
        NSApp.mainMenu = menu
    }
    static func editMenu(_ L: (String) -> String) -> NSMenu {
        let edit = NSMenu(title: L("Düzen"))
        for (title, selector, key) in [("Geri al", "undo:", "z"), ("Yinele", "redo:", "Z"), ("Kes", "cut:", "x"), ("Kopyala", "copy:", "c"), ("Yapıştır", "paste:", "v"), ("Tümünü seç", "selectAll:", "a")] {
            edit.addItem(withTitle: L(title), action: NSSelectorFromString(selector), keyEquivalent: key)
        }
        return edit
    }
    /// With TextKit 2 a text view keeps quiet about an undo, and SwiftUI would go on with the old text.
    @discardableResult static func announceUndo() -> [NSObjectProtocol] {
        [NSNotification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange].map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { note in
                let manager = note.object as? UndoManager
                MainActor.assumeIsolated {
                    func tell(_ view: NSView) {
                        if let text = view as? NSTextView, text.undoManager === manager { text.didChangeText() }
                        view.subviews.forEach(tell)
                    }
                    NSApp.windows.compactMap(\.contentView).forEach(tell)
                }
            }
        }
    }
}
