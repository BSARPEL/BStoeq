import AppKit
import AVFoundation
import ScreenCaptureKit
import WebKit
import BStoeqCore

/// Pictures and recordings of the screen, and sound from the microphone.
@MainActor final class CaptureTools: NSObject, ObservableObject {
    enum Recording: Equatable { case screen, audio }
    struct WindowChoice: Identifiable, Hashable { let id: CGWindowID; let title: String }
    @Published private(set) var recording: Recording?
    @Published private(set) var startedAt: Date?
    @Published private(set) var busy = false
    /// The stopped recording whose file is still being completed. Nothing else is recorded meanwhile.
    @Published private(set) var finishing: Task<Void, Never>?
    @Published private(set) var windows: [WindowChoice] = []
    var onRecordingChange: (() -> Void)?
    // The three ways to macOS. Tests put stand-ins here, so that none of them takes a picture or asks for a permission.
    var mayCapture: () -> Bool = { CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() }
    var mayUse: (AVMediaType) async -> Bool = { media in
        switch AVCaptureDevice.authorizationStatus(for: media) {
        case .authorized: true
        case .notDetermined: await AVCaptureDevice.requestAccess(for: media)
        default: false
        }
    }
    var screencapture: ([String]) async throws -> SystemTool.Output = { try await SystemTool.run("/usr/sbin/screencapture", $0) }

    private unowned let box: Toolbox
    /// Where screencapture puts a picture for the clipboard; tests give another one.
    var pasteboard = NSPasteboard.general
    private var stream: SCStream?
    private var output: SCRecordingOutput?
    private var outputEnded: CheckedContinuation<Void, Never>?
    private var outputFailure: Error?
    private var outputDone = false
    private var patience: Task<Void, Never>?
    private var target: URL?
    private var recorder: AVAudioRecorder?
    private var selector: AreaSelector?

    init(box: Toolbox) { self.box = box; super.init() }

    var folder: URL {
        let path = box.settings.captureFolder
        return path.isEmpty ? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop") : URL(fileURLWithPath: path)
    }
    /// Asked before the work begins, because it would be lost without a folder.
    func checkFolder() throws {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue else { throw ToolError.message("Kayıt klasörü bulunamadı: %@", detail: folder.path) }
        try ToolError.check(folder)
    }
    func freshURL(_ titleKey: String, _ ext: String, reserved: Set<String> = []) throws -> URL {
        try checkFolder()
        return ScreenshotPlan.freeURL(in: folder, name: box.L(titleKey), extension: ext, reserved: reserved)
    }
    private func screenAllowed() -> Bool {
        if mayCapture() { return true }
        box.report("Ekranı yakalamak için izin gerekiyor: Sistem Ayarları → Gizlilik ve Güvenlik → Ekran ve Sistem Sesi Kaydı. İzin verdikten sonra BStoeq’i yeniden aç.", settings: "Privacy_ScreenCapture")
        return false
    }
    func finished(_ url: URL) { box.say("Kaydedildi: %@", detail: url.lastPathComponent, file: url) }
    /// Takes BStoeq's window and its short messages off the screen, so that they are not in the picture. Says whether the window was open.
    private func clearScreen() async -> Bool {
        let wasOpen = box.hideWindow?() ?? false, messages = box.time.alerts.filter(\.brief)
        // Without its notice a message that is about to appear stays away, too. A problem has to be seen, even if it ends up in the picture.
        if box.notice?.problem == false { box.notice = nil }
        messages.forEach { box.time.dismiss($0.id) }
        // The window fades out.
        if wasOpen || !messages.isEmpty { try? await Task.sleep(nanoseconds: 350_000_000) }
        return wasOpen
    }

    // MARK: Pictures

    func screenshot(_ tool: ToolKind) {
        guard !busy, screenAllowed() else { return }
        busy = true
        let settings = box.settings
        Task {
            let wasOpen = await clearScreen()
            defer { busy = false; if wasOpen { box.showWindow?() } }
            await box.attempt {
                let kind: ScreenshotPlan.Kind = tool == .captureArea ? .area : tool == .captureWindow ? .window : .screens(NSScreen.screens.count)
                var files: [URL] = []
                if !settings.captureToClipboard {
                    let count = tool == .captureScreen ? max(1, NSScreen.screens.count) : 1
                    for _ in 0..<count { files.append(try freshURL(tool.titleKey, settings.captureFormat.rawValue, reserved: Set(files.map(\.path)))) }
                }
                // screencapture has a delay for the whole screen only. Here it comes before the choice: time to open a menu for the picture.
                if tool != .captureScreen { try await Task.sleep(for: .seconds(settings.captureDelay)) }
                let clipboard = settings.captureToClipboard, before = pasteboard.changeCount
                let result = try await screencapture(ScreenshotPlan.arguments(kind, format: settings.captureFormat, delay: settings.captureDelay,
                    toClipboard: clipboard, shadow: settings.captureShadow, files: files.map(\.path)))
                if clipboard, pasteboard.changeCount != before { box.say("Görüntü panoya kopyalandı.") }
                else if let made = files.first(where: { FileManager.default.fileExists(atPath: $0.path) }) { finished(made) }
                // Escape leaves no picture and is no error; a whole screen at once cannot be cancelled.
                else if (tool == .captureScreen && settings.captureDelay == 0) || result.error.contains("cannot write") || result.error.contains("could not") ||
                            (!clipboard && !FileManager.default.isWritableFile(atPath: folder.path)) {
                    throw ToolError.message(clipboard ? "Görüntü panoya kopyalanamadı." : "Dosya yazılamadı.")
                }
            }
        }
    }

    /// A part of the screen as an image, for text recognition; nil when the user gave up.
    func pickImage() async -> CGImage? {
        guard !busy, screenAllowed() else { return nil }
        busy = true
        let wasOpen = await clearScreen()
        defer { busy = false; if wasOpen { box.showWindow?() } }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("bstoeq-" + UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        _ = try? await screencapture(["-i", "-s", "-x", file.path])
        return ToolImages.load(file)
    }

    // MARK: Screen recordings

    func loadWindows() async {
        guard screenAllowed() else { return }
        await box.attempt {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            windows = content.windows.filter { $0.windowLayer == 0 && $0.frame.width > 80 && $0.frame.height > 80 && $0.owningApplication?.processID != getpid() }.map { window in
                let app = window.owningApplication?.applicationName ?? "", title = window.title ?? ""
                return WindowChoice(id: window.windowID, title: [app, title].filter { !$0.isEmpty }.joined(separator: " — "))
            }.filter { !$0.title.isEmpty }
        }
    }

    func recordScreen(_ display: CGDirectDisplayID) { begin("Ekran kaydı") { try await self.filter(display: display, area: nil, standIn: true) } }
    func recordWindow(_ id: CGWindowID) {
        begin("Pencere kaydı") {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            guard let window = content.windows.first(where: { $0.windowID == id }) else { throw ToolError.message("Pencere artık açık değil.") }
            let filter = SCContentFilter(desktopIndependentWindow: window)
            return (filter, nil, CGFloat(filter.pointPixelScale), window.frame.size)
        }
    }
    func recordArea() {
        // A second selector would take the place of the first, whose windows nobody could close any more.
        guard selector == nil, recording == nil, finishing == nil, !busy, screenAllowed() else { return }
        let wasOpen = box.hideWindow?() ?? false
        let selector = AreaSelector(hint: box.L("Kaydedilecek alanı sürükleyerek seç. Vazgeçmek için Esc."))
        self.selector = selector
        selector.pick { [weak self] picked in
            guard let self else { return }
            self.selector = nil
            guard let picked else { if wasOpen { self.box.showWindow?() }; return }
            self.begin("Alan kaydı") { try await self.filter(display: picked.display, area: picked.area) }
        }
    }

    private typealias Source = (filter: SCContentFilter, area: CGRect?, scale: CGFloat, size: CGSize)
    /// An area belongs to the screen it was drawn on, so only a whole screen may be filmed on another one.
    private func filter(display id: CGDirectDisplayID, area: CGRect?, standIn: Bool = false) async throws -> Source {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let id = standIn ? RecordPlan.display(id, among: content.displays.map(\.displayID), main: CGMainDisplayID()) : id
        guard let display = content.displays.first(where: { $0.displayID == id }) else { throw ToolError.message("Ekran bulunamadı.") }
        let filter = SCContentFilter(display: display, excludingWindows: [])
        return (filter, area, CGFloat(filter.pointPixelScale), area?.size ?? CGSize(width: display.width, height: display.height))
    }
    /// Encoders want even sides, and H.264 ends at 4096 pixels.
    static func pixels(_ size: CGSize, scale: CGFloat) -> (width: Int, height: Int, hevc: Bool) {
        let width = max(2, Int((size.width * scale).rounded()) / 2 * 2), height = max(2, Int((size.height * scale).rounded()) / 2 * 2)
        return (width, height, max(width, height) > 4096)
    }

    private func begin(_ titleKey: String, _ source: @escaping () async throws -> Source) {
        guard recording == nil, finishing == nil, !busy, screenAllowed() else { return }
        busy = true
        let settings = box.settings
        Task {
            defer { busy = false }
            // The window does not come back while the recording runs. Its pages hear that before the wait, during which it can be opened again.
            box.windowClosed(); _ = await clearScreen()
            await box.attempt {
                if settings.recordMicrophone, !(await mayUse(.audio)) { box.report("Mikrofon izni verilmedi.", settings: "Privacy_Microphone"); return }
                let source = try await source(), url = try freshURL(titleKey, "mp4")
                let configuration = SCStreamConfiguration(), pixels = Self.pixels(source.size, scale: source.scale)
                configuration.width = pixels.width; configuration.height = pixels.height
                if let area = source.area { configuration.sourceRect = area }
                configuration.minimumFrameInterval = CMTime(value: 1, timescale: 60)
                configuration.capturesAudio = settings.recordSystemAudio; configuration.excludesCurrentProcessAudio = true
                configuration.captureMicrophone = settings.recordMicrophone; configuration.showMouseClicks = settings.recordClicks
                let recordingSettings = SCRecordingOutputConfiguration()
                recordingSettings.outputURL = url; recordingSettings.outputFileType = .mp4
                recordingSettings.videoCodecType = pixels.hevc ? .hevc : .h264
                let output = SCRecordingOutput(configuration: recordingSettings, delegate: self)
                let stream = SCStream(filter: source.filter, configuration: configuration, delegate: self)
                outputDone = false; outputFailure = nil
                try stream.addRecordingOutput(output)
                // Known before it starts, so that a failure during the start is heard.
                self.stream = stream; self.output = output; target = url
                do {
                    try await stream.startCapture()
                    if let outputFailure { throw outputFailure }
                } catch {
                    try? await stream.stopCapture()
                    self.stream = nil; self.output = nil; target = nil
                    try? FileManager.default.removeItem(at: url)
                    throw error
                }
                recording = .screen; startedAt = Date(); onRecordingChange?()
            }
        }
    }

    // MARK: Sound

    func recordAudio() {
        guard recording == nil, finishing == nil, !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            guard await mayUse(.audio) else {
                box.report("Mikrofon izni verilmedi.", settings: "Privacy_Microphone"); return
            }
            box.attempt {
                let url = try freshURL("Ses kaydı", "m4a")
                let recorder = try AVAudioRecorder(url: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 128_000])
                recorder.isMeteringEnabled = true
                guard recorder.record() else { try? FileManager.default.removeItem(at: url); throw ToolError.message("Ses kaydı başlatılamadı.") }
                self.recorder = recorder; target = url
                recording = .audio; startedAt = Date(); onRecordingChange?()
            }
        }
    }
    /// 0...1 for the meter on the page.
    var audioLevel: Double {
        guard let recorder else { return 0 }
        recorder.updateMeters()
        return min(1, max(0, (Double(recorder.averagePower(forChannel: 0)) + 50) / 50))
    }

    // MARK: Stopping

    func stop() { Task { await finish() } }
    /// Returns once the file is complete, also for a second caller such as quitting.
    func finish() async {
        if let finishing { await finishing.value; return }
        guard let kind = recording else { return }
        recording = nil; startedAt = nil
        let work = Task { await complete(kind); finishing = nil }
        finishing = work; onRecordingChange?()
        await work.value
    }
    private func complete(_ kind: Recording) async {
        if kind == .audio { recorder?.stop(); recorder = nil } else if let stream {
            try? await stream.stopCapture()
            if !outputDone {
                patience = Task { try? await Task.sleep(nanoseconds: 10_000_000_000); if !Task.isCancelled { release() } }
                await withCheckedContinuation { outputEnded = $0 }
                patience?.cancel(); patience = nil
            }
            self.stream = nil; output = nil
        }
        let made = target; target = nil
        // The file itself says whether it can be used: a recording that macOS stopped arrives as an error and is often complete.
        if let made, (try? await AVURLAsset(url: made).load(.isPlayable)) == true { finished(made) } else { box.report("Kayıt tamamlanamadı.") }
    }
    private func release() { let waiting = outputEnded; outputEnded = nil; waiting?.resume() }
    private func ended(_ error: Error?) {
        outputDone = true; if let error { outputFailure = error }
        release(); interrupted()
    }
    /// The display was unplugged, the window closed or macOS stopped the recording: keep what there is.
    private func interrupted() { if recording == .screen { stop() } }
}

extension CaptureTools: SCStreamDelegate, SCRecordingOutputDelegate {
    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) { Task { @MainActor in if self.stream === stream { self.interrupted() } } }
    nonisolated func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) { Task { @MainActor in if self.output === recordingOutput { self.ended(error) } } }
    nonisolated func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) { Task { @MainActor in if self.output === recordingOutput { self.ended(nil) } } }
}

/// Dims every screen and lets the user drag a rectangle on one of them.
@MainActor final class AreaSelector {
    private final class Window: NSWindow { override var canBecomeKey: Bool { true } }
    private var windows: [NSWindow] = []
    private var done: (((display: CGDirectDisplayID, area: CGRect)?) -> Void)?
    private let hint: String
    init(hint: String) { self.hint = hint }

    func pick(_ done: @escaping ((display: CGDirectDisplayID, area: CGRect)?) -> Void) {
        self.done = done
        for screen in NSScreen.screens {
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { continue }
            let window = Window(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.level = .screenSaver; window.isOpaque = false; window.backgroundColor = .clear
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            let view = AreaView(frame: NSRect(origin: .zero, size: screen.frame.size)); view.hint = hint
            view.finish = { [weak self] area in self?.close(area.map { (id, $0) }) }
            window.contentView = view; window.setFrame(screen.frame, display: true)
            window.makeKeyAndOrderFront(nil); window.makeFirstResponder(view); windows.append(window)
        }
        NSApp.activate()
        if windows.isEmpty { close(nil) }
    }
    private func close(_ result: (display: CGDirectDisplayID, area: CGRect)?) {
        windows.forEach { $0.orderOut(nil) }; windows.removeAll()
        let done = done; self.done = nil; done?(result)
    }
}

final class AreaView: NSView {
    var hint = ""
    /// The area in points from the top left corner of the screen.
    var finish: ((CGRect?) -> Void)?
    private var start: NSPoint?
    private(set) var area = CGRect.zero
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.35).setFill(); bounds.fill()
        if area.width > 0 {
            NSColor.clear.set(); area.fill(using: .copy)
            NSColor.white.setStroke(); NSBezierPath(rect: area.insetBy(dx: -0.5, dy: -0.5)).stroke()
        }
        let text = area.width > 0 ? "\(Int(area.width)) × \(Int(area.height))" : hint
        let label = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 14, weight: .medium), .foregroundColor: NSColor.white])
        let size = label.size()
        let origin = area.width > 0 ? NSPoint(x: area.minX, y: area.maxY + 8 + size.height > bounds.height ? area.minY - size.height - 8 : area.maxY + 8)
            : NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2)
        label.draw(at: origin)
    }
    override func mouseDown(with event: NSEvent) { start = convert(event.locationInWindow, from: nil); area = .zero; needsDisplay = true }
    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let point = convert(event.locationInWindow, from: nil)
        area = CGRect(x: min(start.x, point.x), y: min(start.y, point.y), width: abs(point.x - start.x), height: abs(point.y - start.y)).intersection(bounds).integral
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        start = nil
        // A plain click selects nothing; the user can try again.
        if area.width >= 16, area.height >= 16 { finish?(area) } else { area = .zero; needsDisplay = true }
    }
    override func keyDown(with event: NSEvent) { if event.keyCode == 53 { finish?(nil) } else { super.keyDown(with: event) } }
}

/// Loads a page in a window nobody sees and writes it whole.
@MainActor final class PageCapture: NSObject, WKNavigationDelegate, WKUIDelegate {
    /// WebKit asks the window whether the page can be seen, and if not, nothing on it moves or fades in. This one says yes and never gets onto the screen.
    private final class Window: NSWindow {
        override var isVisible: Bool { true }
        override var occlusionState: NSWindow.OcclusionState { .visible }
    }
    static let maximumHeight: CGFloat = 30000
    private static let late = ToolError.message("Sayfa zamanında yüklenmedi."), unmade = ToolError.message("Sayfa görüntüsü oluşturulamadı.")
    /// Seconds for the page, and for each answer it owes after that.
    var patience = (page: 45.0, answer: 30.0)
    private var window: NSWindow?
    /// Pages that have come so far.
    private var arrived = 0
    private var loaded: ((Result<Void, Error>) -> Void)?
    /// Ends the wait of the moment.
    private var stop: ((Error) -> Void)?

    static func url(typed text: String) -> URL? {
        guard let item = LaunchSet.item(typed: text), let url = URL(string: item), ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else { return nil }
        return url
    }

    /// The page's bytes in the format, and whether its end was cut off.
    func capture(_ url: URL, width: CGFloat, format: CaptureFormat) async throws -> (data: Data, cut: Bool) {
        let configuration = WKWebViewConfiguration()
        // No cookies or history are kept.
        configuration.websiteDataStore = .nonPersistent()
        // Nobody would know where a sound comes from.
        configuration.mediaTypesRequiringUserActionForPlayback = .audio
        // Safari has the version of macOS. Without one, sites take the view for an old browser.
        configuration.applicationNameForUserAgent = "Version/\(ProcessInfo.processInfo.operatingSystemVersion.majorVersion).0 Safari/605.1.15"
        // Where scroll bars always show, they would take a strip of the page.
        let bars = "const sheet = new CSSStyleSheet(); sheet.replaceSync('html, body { scrollbar-width: none !important }'); document.adoptedStyleSheets.push(sheet)"
        configuration.userContentController.addUserScript(WKUserScript(source: bars, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient))
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: width, height: 900), configuration: configuration)
        view.navigationDelegate = self; view.uiDelegate = self
        let window = Window(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false; window.contentView = view; self.window = window
        defer { view.stopLoading(); view.navigationDelegate = nil; self.window = nil }
        try await load(view) { view.load(URLRequest(url: url)) }
        for _ in 0..<2 {
            let seen = arrived, made = try await draw(view, format)
            // Some pages send the visitor on only after they were loaded. If that leads nowhere, they are still there.
            if view.isLoading { do { try await load(view) {} } catch is ToolError where arrived == seen {} }
            if arrived == seen { return made }
        }
        return try await draw(view, format)
    }
    private func load(_ view: WKWebView, _ start: () -> Void) async throws {
        do { try await answer(within: patience.page) { loaded = $0; start() } }
        catch let error as ToolError where error == Self.late {
            // One picture that never comes must not cost the page, as long as there is something to see.
            view.stopLoading()
            if try await ask(view, "document.body?.firstChild ? 1 : 0") == 0 { throw error }
        }
    }
    private func draw(_ view: WKWebView, _ format: CaptureFormat) async throws -> (data: Data, cut: Bool) {
        let screen = view.frame.height
        var full = screen, top: CGFloat = 0, waits = 50
        // Pictures further down are often loaded only when they come into view. The view keeps its height, because a part as high as the window would grow with it.
        while top < min(Self.maximumHeight, full) { full = max(screen, try await ask(view, "go(\(top))")); try await Task.sleep(nanoseconds: 60_000_000); top += screen }
        _ = try await ask(view, "go(0)"); try await Task.sleep(nanoseconds: 800_000_000)
        while waits > 0, try await ask(view, "loading()") > 0 { try await Task.sleep(nanoseconds: 100_000_000); waits -= 1 }
        full = max(screen, try await ask(view, "go(0)"))
        if format == .pdf {
            _ = try await ask(view, "tidy()")
            let settings = WKPDFConfiguration(); settings.rect = CGRect(x: 0, y: 0, width: view.frame.width, height: min(Self.maximumHeight, full))
            return (try await answer { view.createPDF(configuration: settings, completionHandler: $0) }, full > Self.maximumHeight)
        }
        let (picture, cut) = try await picture(view)
        // Encoding a long page takes seconds, too long for the main thread.
        let data = await Task.detached { NSBitmapImageRep(cgImage: picture).representation(using: format == .png ? .png : .jpeg, properties: format == .png ? [:] : [.compressionFactor: 0.9]) }.value
        try Task.checkCancellation()
        guard let data else { throw Self.unmade }
        return (data, cut)
    }
    /// WebKit draws no more than the window shows, so one screenful after the other. Meanwhile the page may grow or become shorter.
    private func picture(_ view: WKWebView) async throws -> (CGImage, cut: Bool) {
        let screen = view.frame.height, most = Self.maximumHeight
        var paper: CGContext?, scale: CGFloat = 1, end: CGFloat = 0, full = screen, rounds = 50
        // The longest picture has 34 screenfuls. A page that grows line by line without end would never be done.
        while rounds > 0, end < min(most, full) {
            rounds -= 1; try await Task.sleep(nanoseconds: 60_000_000)
            // The last screenful cannot be scrolled all the way up; the page says where it really stands.
            let place = min(end, try await ask(view, "tidy()")), piece: CGImage = try await answer { give in
                view.takeSnapshot(with: nil) { image, _ in give(image?.cgImage(forProposedRect: nil, context: nil, hints: nil).map { .success($0) } ?? .failure(Self.unmade)) }
            }
            scale = CGFloat(piece.width) / view.frame.width
            // Only the part that is drawn on takes memory.
            if paper == nil {
                paper = CGContext(data: nil, width: piece.width, height: Int(most * scale), bitsPerComponent: 8, bytesPerRow: 0, space: piece.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            }
            // Only what is new, or a dialog over the first screenful would lose its lower half to the next one.
            let new = CGRect(x: 0, y: (end - place) * scale, width: CGFloat(piece.width), height: (place + screen - end) * scale)
            guard new.height >= 1, let part = piece.cropping(to: new) else { break }
            paper?.draw(part, in: CGRect(x: 0, y: (most - place - screen) * scale, width: new.width, height: new.height))
            end = place + screen; full = max(screen, try await ask(view, "go(\(end))"))
        }
        guard let whole = paper?.makeImage()?.cropping(to: CGRect(x: 0, y: 0, width: view.frame.width * scale, height: min(most, end) * scale)) else { throw Self.unmade }
        return (whole, full > most)
    }
    /// Runs beside the page's own scripts, unseen by them.
    private static let script = """
        var places, asked, moved, seam
        function set(e, css) { for (const name in css) e.style?.setProperty(name, css[name], 'important') }
        function every(root) { return [...root.querySelectorAll('*')].flatMap(e => e.shadowRoot ? [e, ...every(e.shadowRoot)] : [e]) }
        // The page scrolls as one sheet, even if a dialog holds it still or it stops only at certain places. Returns its height.
        function go(y) {
            for (const e of [document.documentElement, document.body]) if (e) {
                set(e, { 'overflow': 'visible', 'scrollbar-width': 'none', 'scroll-snap-type': 'none' })
                if (getComputedStyle(e).position == 'fixed') set(e, { 'position': 'static' })
            }
            for (const e of document.images) e.loading = 'eager'
            asked = y; moved ??= 0
            scrollTo({ top: y + moved, behavior: 'instant' })
            return height() - moved
        }
        function height() { return (document.scrollingElement ?? document.documentElement).scrollHeight }
        function loading() { return [...document.images].some(e => !e.complete && e.getClientRects().length) }
        // What moves along is drawn once, where it belongs, and what fades in is there at once. Returns the place of this screenful in the picture.
        function tidy() {
            const all = every(document)
            places ??= new Map(all.map(e => [e, getComputedStyle(e).position]))
            for (const e of all) {
                const style = getComputedStyle(e), place = places.get(e)
                if (style.backgroundAttachment.includes('fixed')) set(e, { 'background-attachment': 'scroll' })
                if (style.position == 'sticky') set(e, { 'position': 'relative', 'inset': 'auto' })
                if (style.position != 'fixed') continue
                if (place && place != 'fixed') set(e, { 'position': place, 'inset': 'auto', 'transform': 'none' })
                // What lies behind everything, down to the end of the window, belongs to every screenful.
                else if (scrollY > 0 && !(style.zIndex < 0 && e.getBoundingClientRect().bottom >= innerHeight)) set(e, { 'display': 'none' })
            }
            for (const a of document.getAnimations()) if (a.timeline == document.timeline && a.playState == 'running') try {
                const time = a.effect.getComputedTiming()
                // A long one may keep the time for the page, and its end would send the page on to its next scene. So it stops just before that.
                if (time.activeDuration <= 3000) a.finish(); else if (time.endTime < Infinity) { a.pause(); a.currentTime = time.endTime - 1 }
            } catch {}
            // A head that shrinks as soon as the page moves pulls up everything below it. Then the page gets shorter by as much, or WebKit has scrolled after it.
            const top = e => e ? e.offsetTop + top(e.offsetParent) : 0, by = [height() - seam?.height, scrollY - asked - moved]
            const step = seam?.parts.map(([e, y]) => top(e) - y).find(step => by.some(by => by && Math.abs(step - by) < 2))
            if (step) { moved += step; go(asked) }
            seam = { height: height(), parts: document.elementsFromPoint(innerWidth / 2, innerHeight - 1).map(e => [e, top(e)]) }
            return scrollY - moved
        }

        """
    private func ask(_ view: WKWebView, _ script: String) async throws -> CGFloat {
        let answer: Any = try await answer { view.evaluateJavaScript(Self.script + script, in: nil, in: .defaultClient, completionHandler: $0) }
        return CGFloat((answer as? NSNumber)?.doubleValue ?? 0)
    }
    /// WebKit's answer, but not at any price: a script that never ends holds it back for ever, and WebKit's async functions would keep the page running with it.
    private func answer<T>(within seconds: Double? = nil, _ ask: (@escaping @MainActor @Sendable (Result<T, Error>) -> Void) -> Void) async throws -> T {
        var limit: Task<Void, Error>?
        defer { limit?.cancel() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (waiting: CheckedContinuation<T, Error>) in
                var waiting: CheckedContinuation<T, Error>? = waiting
                let give: @MainActor @Sendable (Result<T, Error>) -> Void = { waiting?.resume(with: $0.mapError { $0 is ToolError || $0 is CancellationError ? $0 : Self.unmade }); waiting = nil }
                stop = { give(.failure($0)) }
                limit = Task { try await Task.sleep(nanoseconds: UInt64((seconds ?? patience.answer) * 1e9)); give(.failure(Self.late)) }
                ask(give)
            }
        } onCancel: { Task { @MainActor in self.stop?(CancellationError()) } }
    }
    // Left alone, WebKit hands addresses it does not know to other apps, and asks for the camera or the location in front of a window nobody sees.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        action.shouldPerformDownload || !WKWebView.handlesURLScheme(action.request.url?.scheme ?? "") ? .cancel : .allow
    }
    func webView(_ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin, initiatedBy frame: WKFrameInfo, type: WKMediaCaptureType) async -> WKPermissionDecision { .deny }
    func webView(_ webView: WKWebView, requestGeolocationPermissionFor origin: WKSecurityOrigin, initiatedBy frame: WKFrameInfo) async -> WKPermissionDecision { .deny }
    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        let header = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition") ?? ""
        let file = !response.canShowMIMEType || response.isForMainFrame && (response.response.mimeType == "application/pdf" || header.lowercased().hasPrefix("attachment"))
        if file, response.isForMainFrame { loaded?(.failure(ToolError.message("Bu adres bir web sayfasına değil, bir dosyaya götürüyor."))) }
        return file ? .cancel : .allow
    }
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { arrived += 1 }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loaded?(.success(())) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(error) }
    /// WebKit has its texts only in English.
    private func failed(_ error: Error) {
        let error = error as NSError, reason: ToolError
        switch error.domain == NSURLErrorDomain ? error.code : 0 {
        // A page that sends the visitor on while it loads "cancels" itself; the next page is already on its way.
        case NSURLErrorCancelled: return
        case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed: reason = .message("Bu adreste bir site bulunamadı.")
        case NSURLErrorNotConnectedToInternet: reason = .message("İnternet bağlantısı yok.")
        case NSURLErrorTimedOut: reason = Self.late
        default: reason = .message("Sayfa yüklenemedi (hata %@).", detail: "\(error.code)")
        }
        loaded?(.failure(reason))
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { stop?(Self.unmade) }
}
