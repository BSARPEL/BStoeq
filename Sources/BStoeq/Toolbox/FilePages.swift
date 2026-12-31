import AppKit
import AVKit
import SwiftUI
import UniformTypeIdentifiers
import ArchiveCore
import BStoeqCore

struct ChecksumPage: View {
    @ObservedObject var box: Toolbox
    @State private var file: URL?
    @State private var digests: [ChecksumAlgorithm: String] = [:]
    @State private var expected = ""
    @State private var progress: Double?
    @State private var job: Task<Void, Never>?
    var body: some View {
        ToolCard {
            DropZone(text: box.L("Dosyayı buraya bırak"), choose: box.L("ya da seçmek için tıkla")) { start($0[0]) }
            if let progress { HStack { ProgressView(value: progress); Button(box.L("Vazgeç")) { job?.cancel() }.controlSize(.small) } }
        }.onDisappear { job?.cancel() }
        if let file, !digests.isEmpty {
            ToolCard(title: file.lastPathComponent) {
                ForEach(ChecksumAlgorithm.allCases, id: \.self) { algorithm in
                    HStack(alignment: .top, spacing: 12) {
                        Text(algorithm.rawValue).fontWeight(.medium).frame(width: 66, alignment: .leading)
                        Text(digests[algorithm] ?? "").font(.system(size: 11, design: .monospaced)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button { box.copy(digests[algorithm] ?? "") } label: { Image(systemName: "doc.on.doc").contentShape(Rectangle()) }.buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel(box.L("Kopyala") + ", " + algorithm.rawValue)
                    }
                }
                Divider()
                TextField(box.L("Karşılaştırmak için yayımlanan özeti yapıştır"), text: $expected).textFieldStyle(.roundedBorder)
                if expected.contains(where: { !$0.isWhitespace }) {
                    if let match = Checksum.match(expected, in: digests) { Label(box.L("Eşleşiyor: %@", match.rawValue), systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                    else { Label(box.L("Eşleşmiyor. Dosya farklı veya bozuk olabilir."), systemImage: "xmark.circle.fill").foregroundStyle(.red) }
                }
            }
        }
    }
    private func start(_ url: URL) {
        box.notice = nil
        // An app is a folder, too, although the open panel offers it like a file.
        var isFolder: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder), isFolder.boolValue { box.report("Klasörlerin ve uygulamaların özeti hesaplanamaz. Tek bir dosya seç."); return }
        job?.cancel(); file = url; digests = [:]; progress = 0
        job = Task {
            await box.attempt {
                let (updates, continuation) = AsyncStream.makeStream(of: Double.self, bufferingPolicy: .bufferingNewest(1))
                let work = Task.detached { () throws -> [ChecksumAlgorithm: String] in
                    defer { continuation.finish() }
                    return try Checksum.file(url, progress: { continuation.yield($0) }, isCancelled: { Task.isCancelled })
                }
                let found = try await withTaskCancellationHandler {
                    for await value in updates where file == url { progress = value }
                    return try await work.value
                } onCancel: { work.cancel() }
                if file == url { digests = found }
            }
            if file == url { progress = nil }
        }
    }
}

struct EncryptPage: View {
    @ObservedObject var box: Toolbox
    var engine = Bundle.main.resourceURL?.appendingPathComponent("Tools/7zz")
    @State private var files: [URL] = []
    @State private var password = ""
    @State private var again = ""
    @State private var remember = false
    /// The user wants to encrypt the archive itself.
    @State private var wraps = false
    /// One archive means open it, anything else means close it.
    private var isArchive: Bool { files.count == 1 && ["7z", "zip"].contains(files[0].pathExtension.lowercased()) }
    private var decrypting: Bool { isArchive && !wraps }
    /// Kept in the toolbox, because the page forgets everything when the user leaves it and the job goes on.
    private var busy: Bool { box.vaultJob != nil }
    private var ready: Bool { !busy && !password.isEmpty && (decrypting || password == again) }
    var body: some View {
        ToolCard {
            DropZone(text: box.L("Şifrelenecek veya çözülecek dosyaları bırak"), choose: box.L("ya da seçmek için tıkla"), folders: true, multiple: true) { urls in
                for url in urls where !files.contains(url) { files.append(url) }
            }
            ForEach(files, id: \.self) { file in
                HStack { Image(nsImage: NSWorkspace.shared.icon(forFile: file.path)).resizable().frame(width: 20, height: 20); Text(file.lastPathComponent); Spacer()
                    Button { files.removeAll { $0 == file } } label: { Image(systemName: "xmark").contentShape(Rectangle()) }.buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel(box.L("Kaldır") + ", " + file.lastPathComponent) }
            }
            if !files.isEmpty {
                if isArchive { Picker(box.L("İşlem"), selection: $wraps) { Text(box.L("Çöz")).tag(false); Text(box.L("Şifrele")).tag(true) }.pickerStyle(.segmented).labelsHidden().fixedSize() }
                SecureField(box.L("Parola"), text: $password).textFieldStyle(.roundedBorder)
                if !decrypting {
                    SecureField(box.L("Parola (yeniden)"), text: $again).textFieldStyle(.roundedBorder)
                    Toggle(box.L("Parolayı Anahtar Zinciri’nde sakla"), isOn: $remember).toggleStyle(.checkbox)
                } else if FileVault.hasPassword(for: files[0]) { Button(box.L("Kayıtlı parolayı kullan")) { useSaved() }.controlSize(.small) }
            }
            if !files.isEmpty || busy {
                HStack {
                    if files.isEmpty { Text(box.L("Dosya şifrelemesi sürüyor")) }
                    else { Button(box.L(decrypting ? "Çöz" : "Şifrele"), action: run).buttonStyle(.borderedProminent).disabled(!ready) }
                    if busy { ProgressView().controlSize(.small); Button(box.L("Vazgeç")) { box.vaultJob?.control.cancel() } }
                    if !decrypting, !again.isEmpty, password != again { Text(box.L("Parolalar aynı değil.")).foregroundStyle(.orange) }
                }
            }
        }
        .onSubmit(run)
        .onChange(of: files) { if !isArchive { wraps = false } }
        ToolHint(box.L("AES-256 ile şifrelenmiş bir 7z dosyası oluşur; dosya adları da gizlenir ve Windows’ta 7-Zip ile açılır. Özgün dosyaların yerinde kalır. Parolayı unutursan dosya açılamaz."))
    }
    private func useSaved() {
        let archive = files[0]
        Task { await box.attempt { if let saved = try await FileVault.savedPassword(for: archive, reason: box.L("şifreli dosyanın parolasını kullanmak")) { password = saved } } }
    }
    private func run() {
        guard ready, let engine else { return }
        let files = files, password = password, decrypting = decrypting, control = JobControl(), turkish = box.localizer.language == .turkish
        box.vaultJob = (control, Task {
            do {
                let made = decrypting ? try await FileVault.decrypt(files[0], password: password, tool: engine, control: control, turkish: turkish) : try await FileVault.encrypt(files, password: password, tool: engine, control: control)
                box.capture.finished(made)
                if !decrypting, remember, !FileVault.remember(password, for: made) { box.report("Dosya şifrelendi, ama parola Anahtar Zinciri’ne kaydedilemedi. Parolayı kendin not et.") }
                // What was added meanwhile is still waiting, for the same password.
                self.files.removeAll(where: files.contains)
                if self.files.isEmpty { self.password = ""; again = "" }
            } catch ArchiveError.cancelled {} catch let error as ToolError { box.report(error) } catch {
                box.report(FileVault.reason(error, beside: files[0]) ?? .message(decrypting ? "Dosya çözülemedi. Parola yanlış veya dosya bozuk olabilir." : "Dosya şifrelenemedi."))
            }
            box.vaultJob = nil
        })
    }
}

struct GIFPage: View {
    @ObservedObject var box: Toolbox
    @State var source: URL?
    @State private var player = AVPlayer()
    @State private var duration = 0.0
    @State private var start = 0.0
    @State private var end = 0.0
    @State private var caption = ""
    @State private var progress: Double?
    @State private var job: Task<Void, Never>?
    var body: some View {
        ToolCard {
            if source == nil { DropZone(text: box.L("Videoyu buraya bırak"), choose: box.L("ya da seçmek için tıkla"), types: [.movie, .video]) { load($0[0]) } }
            else {
                VideoPlayer(player: player).frame(height: 280).clipShape(RoundedRectangle(cornerRadius: 10))
                time(box.L("Başlangıç"), $start, 0...max(0.1, duration)); time(box.L("Bitiş"), $end, 0...max(0.1, duration))
                HStack(spacing: 18) {
                    Stepper(box.L("Genişlik: %d px", box.settings.gifWidth), value: $box.settings.gifWidth, in: 160...1920, step: 80)
                    Stepper(box.L("Saniyede %d kare", box.settings.gifFrames), value: $box.settings.gifFrames, in: 5...30, step: 5)
                    Toggle(box.L("Sürekli yinele"), isOn: $box.settings.gifLoops).toggleStyle(.checkbox)
                }
                TextField(box.L("Üzerine yazı (isteğe bağlı)"), text: $caption).textFieldStyle(.roundedBorder)
                HStack {
                    Button(box.L("GIF yap"), action: make).buttonStyle(.borderedProminent).disabled(progress != nil || end - start < 0.1)
                    if let progress { ProgressView(value: progress).frame(width: 160); Button(box.L("Vazgeç")) { job?.cancel() } }
                    Spacer(); Button(box.L("Başka video")) { player.pause(); source = nil }.disabled(progress != nil)
                }
                if GIFPlan(start: start, end: end, framesPerSecond: box.settings.gifFrames, duration: duration).times.count == GIFPlan.maximumFrames { ToolHint(box.L("En çok %d kare alınır; daha uzun bölümlerin sonu kesilir.", GIFPlan.maximumFrames)) }
            }
        }.onDisappear { player.pause(); job?.cancel() }
            .onReceive(box.windowGone) { player.pause() }
    }
    private func time(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        HStack {
            Text(title).frame(width: 80, alignment: .leading)
            Slider(value: Binding(get: { value.wrappedValue }, set: { new in
                value.wrappedValue = new
                if start > end { if title == box.L("Başlangıç") { end = start } else { start = end } }
                player.pause(); player.seek(to: CMTime(seconds: new, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            }), in: range).accessibilityLabel(title).accessibilityValue(ClockText.duration(value.wrappedValue, tenths: true))
            Text(ClockText.duration(value.wrappedValue, tenths: true)).monospacedDigit().frame(width: 70, alignment: .trailing)
        }
    }
    private func load(_ url: URL) {
        Task {
            await box.attempt {
                let asset = AVURLAsset(url: url)
                duration = try await GIFJob.open(asset).duration; start = 0; end = min(duration, 5)
                player.replaceCurrentItem(with: AVPlayerItem(asset: asset)); source = url
            }
        }
    }
    private func make() {
        guard let source else { return }
        let work = GIFJob(source: source, start: start, end: end, framesPerSecond: box.settings.gifFrames, width: box.settings.gifWidth, caption: caption, loops: box.settings.gifLoops)
        progress = 0
        job = Task { await box.attempt { box.capture.finished(try await work.run { value in Task { @MainActor in if progress != nil { progress = value } } }) }; progress = nil }
    }
}

struct CaptureFolderRow: View {
    @ObservedObject var box: Toolbox
    var body: some View {
        HStack {
            Text(box.L("Kayıt klasörü")); Spacer()
            Text(FileManager.default.displayName(atPath: box.capture.folder.path)).foregroundStyle(.secondary)
            Button(box.L("Seç…")) {
                let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true; panel.directoryURL = box.capture.folder
                if panel.runModal() == .OK, let url = panel.url { box.settings.captureFolder = url.path }
            }.controlSize(.small)
        }
    }
}

struct ScreenshotPage: View {
    @ObservedObject var box: Toolbox
    let tool: ToolKind
    var body: some View {
        ToolCard { Button { box.activate(tool) } label: { Label(box.L("Görüntü al"), systemImage: tool.symbol) }.buttonStyle(.borderedProminent) }
        ToolCard(title: box.L("Üç görüntü aracı için ortak ayarlar")) {
            Picker(box.L("Biçim"), selection: $box.settings.captureFormat) { ForEach(CaptureFormat.allCases, id: \.self) { Text($0.rawValue.uppercased()).tag($0) } }.pickerStyle(.segmented).fixedSize().disabled(box.settings.captureToClipboard)
            CaptureFolderRow(box: box).disabled(box.settings.captureToClipboard)
            ToolSwitch(title: box.L("Dosya yerine panoya kopyala"), isOn: $box.settings.captureToClipboard)
            ToolSwitch(title: box.L("Pencere gölgesini dahil et"), isOn: $box.settings.captureShadow)
            Stepper(box.L("Ekran görüntüsünden önce bekle: %d sn", box.settings.captureDelay), value: $box.settings.captureDelay, in: 0...60)
        }
    }
}

struct RecordPage: View {
    @ObservedObject var box: Toolbox
    @ObservedObject var capture: CaptureTools
    let tool: ToolKind
    @State private var screen: CGDirectDisplayID = CGMainDisplayID()
    @State private var window: CGWindowID = 0
    private var screens: [(id: CGDirectDisplayID, name: String)] { NSScreen.screens.compactMap { screen in (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID).map { ($0, screen.localizedName) } } }
    var body: some View {
        ToolCard {
            if capture.recording != nil, let started = capture.startedAt {
                HStack(spacing: 14) {
                    Image(systemName: "record.circle.fill").font(.system(size: 22)).foregroundStyle(.red)
                    TimelineView(.periodic(from: started, by: 1)) { context in Text(ClockText.duration(context.date.timeIntervalSince(started))).font(.system(size: 26, weight: .medium)).monospacedDigit() }
                    if capture.recording == .audio { TimelineView(.periodic(from: started, by: 0.15)) { _ in ProgressView(value: capture.audioLevel).frame(width: 160) } }
                    Spacer(); Button(box.L("Durdur ve kaydet")) { capture.stop() }.buttonStyle(.borderedProminent)
                }
            } else {
                if tool == .recordScreen, screens.count > 1 { Picker(box.L("Ekran"), selection: Binding(get: { RecordPlan.display(screen, among: screens.map(\.id), main: CGMainDisplayID()) ?? screen }, set: { screen = $0 })) { ForEach(screens, id: \.id) { Text($0.name).tag($0.id) } }.fixedSize() }
                if tool == .recordWindow {
                    HStack {
                        Picker(box.L("Pencere"), selection: $window) { Text(box.L("Seçilmedi")).tag(CGWindowID(0)); ForEach(capture.windows) { Text($0.title).tag($0.id) } }
                        Button(box.L("Listeyi yenile")) { Task { await capture.loadWindows(); if !capture.windows.contains(where: { $0.id == window }) { window = 0 } } }
                    }.task { await capture.loadWindows() }
                }
                Button {
                    switch tool {
                    case .recordScreen: capture.recordScreen(screen)
                    case .recordWindow: capture.recordWindow(window)
                    case .recordArea: capture.recordArea()
                    default: capture.recordAudio()
                    }
                } label: { Label(box.L("Kaydı başlat"), systemImage: "record.circle") }.buttonStyle(.borderedProminent).disabled(capture.busy || capture.finishing != nil || (tool == .recordWindow && window == 0))
            }
        }
        ToolCard {
            CaptureFolderRow(box: box)
            if tool != .recordAudio {
                ToolSwitch(title: box.L("Mac’in sesini kaydet"), isOn: $box.settings.recordSystemAudio); ToolSwitch(title: box.L("Mikrofonu kaydet"), isOn: $box.settings.recordMicrophone)
                ToolSwitch(title: box.L("Tıklamaları göster"), isOn: $box.settings.recordClicks)
            }
        }.disabled(capture.recording != nil)
        ToolHint(box.L("Kayıt sürerken BStoeq’in menü çubuğundaki simgesi kırmızıya döner; durdurmak için ona tıkla."))
    }
}

struct WebCapturePage: View {
    @ObservedObject var box: Toolbox
    @State private var address = ""
    @State private var job: Task<Void, Never>?
    var body: some View {
        ToolCard {
            TextField(box.L("Sayfanın adresi: ornek.com"), text: $address).textFieldStyle(.roundedBorder).onSubmit(start)
            HStack(spacing: 18) {
                Picker(box.L("Biçim"), selection: $box.settings.captureFormat) { ForEach(CaptureFormat.allCases, id: \.self) { Text($0.rawValue.uppercased()).tag($0) } }.pickerStyle(.segmented).fixedSize()
                Picker(box.L("Genişlik"), selection: $box.settings.pageWidth) { ForEach(ToolboxSettings.pageWidths, id: \.self) { Text(verbatim: "\($0) px").tag($0) } }.fixedSize()
            }
            CaptureFolderRow(box: box)
            HStack {
                Button(box.L("Görüntü al"), action: start).buttonStyle(.borderedProminent).disabled(job != nil || address.isEmpty)
                if job != nil { ProgressView().controlSize(.small); Button(box.L("Vazgeç")) { job?.cancel() } }
            }
        }
        ToolHint(box.L("Sayfa oturum açılmamış olarak yüklenir; yalnızca herkese açık içerik görünür."))
    }
    private func start() {
        guard job == nil else { return }
        guard let url = PageCapture.url(typed: address) else { box.report("Bu bir web adresi değil."); return }
        let format = box.settings.captureFormat, width = CGFloat(box.settings.pageWidth)
        job = Task {
            await box.attempt {
                try box.capture.checkFolder()
                let result = try await PageCapture().capture(url, width: width, format: format)
                let target = ScreenshotPlan.freeURL(in: box.capture.folder, name: url.host ?? "web", extension: format.rawValue)
                try result.data.write(to: target, options: .withoutOverwriting)
                if result.cut { box.say("Kaydedildi: %@. Sayfa çok uzun olduğu için sonu kesildi.", detail: target.lastPathComponent, file: target) } else { box.capture.finished(target) }
            }
            job = nil
        }
    }
}

struct CameraPage: View {
    @ObservedObject var box: Toolbox
    @ObservedObject var camera: CameraTool
    let film: Bool
    private var tool: ToolKind { film ? .takeVideo : .takePhoto }
    var body: some View {
        ToolCard {
            // The preview is black in the light appearance, too.
            ZStack {
                CameraPreview(session: camera.session).frame(height: 360).clipShape(RoundedRectangle(cornerRadius: 10))
                if camera.failed { Button { Task { await camera.start(for: tool) } } label: { Label(box.L("Yeniden dene"), systemImage: "arrow.clockwise") } }
                else if !camera.running { ProgressView() }
            }.environment(\.colorScheme, .dark)
            HStack(spacing: 14) {
                if film {
                    Button { camera.toggleFilm() } label: { Label(box.L(camera.filming ? "Durdur ve kaydet" : "Kaydı başlat"), systemImage: camera.filming ? "stop.circle" : "record.circle") }.buttonStyle(.borderedProminent).disabled(!camera.running)
                    if let start = camera.filmStart { TimelineView(.periodic(from: start, by: 1)) { context in Text(ClockText.duration(context.date.timeIntervalSince(start))).monospacedDigit() } }
                } else { Button { camera.takePhoto() } label: { Label(box.L("Fotoğraf çek"), systemImage: "camera") }.buttonStyle(.borderedProminent).disabled(!camera.running) }
                Spacer()
                if camera.devices.count > 1 { Picker(box.L("Kamera"), selection: $camera.deviceID) { ForEach(camera.devices) { Text($0.name).tag($0.id) } }.fixedSize().disabled(camera.filming) }
            }
            CaptureFolderRow(box: box).disabled(camera.filming)
        }
        .task { await camera.start(for: tool) }
        .onDisappear { camera.stop(for: tool) }
    }
}
