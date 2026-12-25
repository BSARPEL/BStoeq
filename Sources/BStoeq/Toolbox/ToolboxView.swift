import AppKit
import SwiftUI
import UniformTypeIdentifiers
import BStoeqCore

struct ToolboxView: View {
    @ObservedObject var box: Toolbox
    @State private var search = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 23) {
            if let tool = box.page { pageHeading(tool) } else { heading }
            if let tool = box.page { ToolPage(box: box, tool: tool).id(tool) } else { grid }
        }
        .onAppear { box.refreshSwitches() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in box.refreshSwitches() }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(box.L("Küçük işler, tek tık.")).font(.system(size: 26, weight: .semibold)).tracking(-0.8)
            Text(box.L("%d araç bir arada. Karta tıkla; aç-kapa araçları hemen çalışır, diğerleri kendi sayfasını açar.", ToolKind.allCases.count))
                .font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }
    private func pageHeading(_ tool: ToolKind) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { box.notice = nil; box.page = nil } label: { Label(box.L("Tüm araçlar"), systemImage: "chevron.left").font(.system(size: 11, weight: .medium)).contentShape(Rectangle()) }
                .buttonStyle(.plain).foregroundStyle(Palette.accent).accessibilityIdentifier("toolbox-back")
            HStack(spacing: 14) {
                Image(systemName: tool.symbol).font(.system(size: 24)).foregroundStyle(Palette.accent).frame(width: 36)
                VStack(alignment: .leading, spacing: 5) {
                    Text(box.L(tool.titleKey)).font(.system(size: 24, weight: .semibold)).tracking(-0.6)
                    Text(box.L(tool.detailKey)).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
                FavoriteStar(box: box, tool: tool)
            }
        }
    }

    private var grid: some View {
        let found = ToolKind.search(search, using: box.localizer)
        return VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(.tertiary)
                TextField(box.L("Araç ara…"), text: $search).textFieldStyle(.plain).accessibilityIdentifier("tool-search")
                if !search.isEmpty { Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(.tertiary).accessibilityLabel(box.L("Temizle")) }
            }.font(.system(size: 12)).padding(10).background(Palette.card, in: RoundedRectangle(cornerRadius: 9)).overlay(RoundedRectangle(cornerRadius: 9).stroke(Palette.line))
            if found.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").font(.system(size: 22)).foregroundStyle(.tertiary)
                    Text(box.L("Bu aramaya uyan araç yok")).font(.system(size: 12, weight: .medium))
                }.frame(maxWidth: .infinity).padding(40)
            }
            if search.isEmpty, !box.settings.favorites.isEmpty { section(box.L("Sık kullanılanlar"), box.settings.favorites) }
            ForEach(ToolCategory.allCases, id: \.self) { category in
                let tools = category.tools(using: box.localizer).filter(found.contains)
                if !tools.isEmpty { section(box.L(category.titleKey), tools) }
            }
        }
    }
    private func section(_ title: String, _ tools: [ToolKind]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).textCase(.uppercase).font(.system(size: 9, weight: .semibold)).tracking(1.2).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 228), spacing: 10)], alignment: .leading, spacing: 10) {
                ForEach(tools, id: \.self) { ToolTile(box: box, tool: $0) }
            }
        }
    }
}

/// Keeps a tool at the top of the page and of the menu.
struct FavoriteStar: View {
    @ObservedObject var box: Toolbox
    let tool: ToolKind
    static func title(_ box: Toolbox, _ tool: ToolKind) -> String { box.L(box.settings.favorites.contains(tool) ? "Sık kullanılanlardan çıkar" : "Sık kullanılanlara ekle") }
    var body: some View {
        Button { box.toggleFavorite(tool) } label: { Image(systemName: box.settings.favorites.contains(tool) ? "star.fill" : "star").contentShape(Rectangle()) }
            .buttonStyle(.plain).foregroundStyle(Palette.accent).help(Self.title(box, tool)).accessibilityLabel(Self.title(box, tool))
    }
}

struct ToolTile: View {
    @ObservedObject var box: Toolbox
    let tool: ToolKind
    @State private var hovering = false
    private var on: Bool { box.on.contains(tool) }
    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button { box.notice = nil; box.activate(tool) } label: {
                HStack(alignment: .top, spacing: 11) {
                    Image(systemName: tool.symbol).font(.system(size: 17)).foregroundStyle(on ? .white : Palette.accent).frame(width: 34, height: 34)
                        .background(on ? Palette.accent : Palette.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 9))
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(box.L(tool.titleKey)).font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.85)
                            if on { Text(box.L("Açık (durum)")).font(.system(size: 9, weight: .semibold)).foregroundStyle(Palette.accent) }
                        }
                        Text(box.L(tool.detailKey)).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.leading)
                    }.padding(.trailing, tool.hasOptions ? 16 : 0)
                }.padding(12).frame(maxWidth: .infinity, minHeight: 68, alignment: .topLeading)
                    .background(on ? Palette.accent.opacity(0.07) : Palette.card, in: RoundedRectangle(cornerRadius: 11))
                    .overlay(RoundedRectangle(cornerRadius: 11).stroke(on ? Palette.accent.opacity(0.45) : Palette.line))
                    .contentShape(RoundedRectangle(cornerRadius: 11))
            }.buttonStyle(.plain).disabled(box.working.contains(tool)).accessibilityIdentifier("tool-\(tool.rawValue)")
                .accessibilityValue(tool.behavior == .toggle ? box.L(on ? "Açık (durum)" : "Kapalı") : "").help(box.L(tool.detailKey))
                .accessibilityAction(named: Text(FavoriteStar.title(box, tool))) { box.toggleFavorite(tool) }
            if box.working.contains(tool) { ProgressView().controlSize(.mini).padding(9) }
            else if tool.hasOptions {
                Button { box.notice = nil; box.page = tool } label: { Image(systemName: "slider.horizontal.3").font(.system(size: 10)).frame(width: 26, height: 26).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).padding(3).help(box.L("Araç ayarları")).accessibilityLabel(box.L(tool.titleKey) + ", " + box.L("Araç ayarları"))
            }
        }
        // Most switches have no page of their own, so the star comes to them.
        .overlay(alignment: .bottomTrailing) {
            if hovering { FavoriteStar(box: box, tool: tool).font(.system(size: 10)).frame(width: 24, height: 24).background(Palette.card, in: Circle()).padding(3) }
        }
        .onHover { hovering = $0 }
        .contextMenu {
            Button(FavoriteStar.title(box, tool)) { box.toggleFavorite(tool) }
            if tool.hasOptions { Button(box.L("Araç ayarları")) { box.notice = nil; box.page = tool } }
        }
    }
}

/// Stays above the scrolling page: the tile or button it answers can be far down.
struct ToolNotices: View {
    @ObservedObject var box: Toolbox
    var body: some View { if let notice = box.notice { NoticeBar(box: box, notice: notice).padding(.horizontal, 30).padding(.top, 14) } }
}

struct NoticeBar: View {
    @ObservedObject var box: Toolbox
    let notice: ToolNotice
    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: notice.problem ? "exclamationmark.triangle" : "checkmark.circle").foregroundStyle(notice.problem ? .orange : .green)
            Text(notice.message.text(using: box.localizer)).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let file = notice.file { Button(box.L("Finder’da göster")) { NSWorkspace.shared.activateFileViewerSelecting([file]) }.controlSize(.small) }
            if let pane = notice.pane { Button(box.L("Sistem Ayarlarını aç")) { box.openSettings(pane) }.controlSize(.small) }
            // A page may show one that stays until its reason is gone.
            if box.notice == notice { Button { box.notice = nil } label: { Image(systemName: "xmark").contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel(box.L("Kapat")) }
        }.padding(12).background((notice.problem ? Color.orange : .green).opacity(0.065), in: RoundedRectangle(cornerRadius: 9)).accessibilityIdentifier("tool-notice")
    }
}

// MARK: Shared parts

struct ToolCard<Content: View>: View {
    var title: String?
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title { Text(title).textCase(.uppercase).font(.system(size: 9, weight: .semibold)).tracking(1.2).foregroundStyle(.secondary) }
            VStack(alignment: .leading, spacing: 14, content: content).padding(17).frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.card, in: RoundedRectangle(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).stroke(Palette.line))
        }.font(.system(size: 12))
    }
}

struct ToolSwitch: View {
    let title: String
    var detail: String?
    @Binding var isOn: Bool
    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 12, weight: .medium))
                if let detail { Text(detail).font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer()
            Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
    }
}

/// A shortcut that may stay empty.
struct ToolShortcutField: View {
    @ObservedObject var box: Toolbox
    let key: WritableKeyPath<ToolboxSettings, Shortcut?>
    @State private var taken = false
    var body: some View {
        HStack(spacing: 8) {
            if taken { Text(box.L("Bu kombinasyon diğer BStoeq kısayoluna atanmış.")).font(.system(size: 10)).foregroundStyle(.orange) }
            ShortcutRecorder(shortcut: box.settings[keyPath: key], language: box.localizer.language) { value in
                taken = box.isTaken(value, besides: key)
                if !taken { box.settings[keyPath: key] = value }
                return !taken
            }.frame(width: 150, height: 26)
            if box.settings[keyPath: key] != nil {
                Button { box.settings[keyPath: key] = nil; taken = false } label: { Image(systemName: "xmark.circle.fill").contentShape(Rectangle()) }.buttonStyle(.plain).foregroundStyle(.tertiary).accessibilityLabel(box.L("Kısayolu kaldır"))
            }
        }
    }
}

struct ToolHint: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "info.circle").foregroundStyle(Palette.accent).accessibilityHidden(true)
            Text(text).font(.system(size: 11)).foregroundStyle(.secondary).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }.padding(12).background(Palette.accent.opacity(0.065), in: RoundedRectangle(cornerRadius: 9))
    }
}

/// Takes files that are dropped on it or chosen after a click.
extension EnvironmentValues {
    /// Where to look for what is being dropped. Tests bring their own: this one goes on holding what the user dragged last.
    @Entry var dragged = DropZone.dragged
}

struct DropZone: View {
    fileprivate static let dragged = NSPasteboard(name: .drag)
    let text: String
    let choose: String
    var types: [UTType] = [.item]
    var folders = false
    var multiple = false
    /// Takes a picture that comes without a file, as one dragged out of a browser does.
    var picture: ((@escaping @Sendable () -> CGImage?) -> Void)?
    let action: ([URL]) -> Void
    @Environment(\.dragged) private var dragged
    @State private var targeted = false
    var body: some View {
        Button(action: pick) {
            VStack(spacing: 9) {
                Image(systemName: "arrow.down.doc").font(.system(size: 24)).foregroundStyle(Palette.accent)
                Text(text).font(.system(size: 12, weight: .medium))
                Text(choose).font(.system(size: 10)).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity).padding(.vertical, 26)
                .background(Palette.accent.opacity(targeted ? 0.13 : 0.035), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.accent.opacity(targeted ? 0.8 : 0.3), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4])))
                .contentShape(RoundedRectangle(cornerRadius: 12))
        }.buttonStyle(.plain)
            .onDrop(of: picture == nil ? [.fileURL] : [.fileURL, .image], isTargeted: $targeted) { take($0, from: dragged) }
    }
    /// SwiftUI mistakes the web address beside a browser's picture for a file and cannot load it, so the pasteboard itself is asked first.
    func take(_ providers: [NSItemProvider], from dragged: NSPasteboard) -> Bool {
        if let files = dragged.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !files.isEmpty {
            action(multiple ? files : [files[0]])
        } else if let load = ToolImages.pasteboard(dragged) {
            picture?(load)
        } else {
            _ = providers.first?.loadDataRepresentation(for: .image) { data, _ in Task { @MainActor in picture? { data.flatMap(ToolImages.load) } } }
        }
        return true
    }
    private func pick() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true; panel.canChooseDirectories = folders; panel.allowsMultipleSelection = multiple
        if types != [.item] { panel.allowedContentTypes = types }
        if panel.runModal() == .OK { action(panel.urls) }
    }
}

struct ToolPage: View {
    @ObservedObject var box: Toolbox
    let tool: ToolKind
    var body: some View {
        switch tool {
        case .alarm: AlarmPage(box: box)
        case .timer: TimerPage(box: box)
        case .stopwatch: StopwatchPage(box: box)
        case .daysUntil: DatePage(box: box)
        case .breaks: BreakPage(box: box, time: box.time)
        case .sleepTimer: SleepTimerPage(box: box, time: box.time)
        case .worldClock: WorldTimePage(box: box)
        case .clipboard: ClipboardPage(box: box, clipboard: box.clipboard)
        case .tidyText: TransformPage(box: box)
        case .units: UnitPage(box: box)
        case .openTogether: LaunchPage(box: box)
        case .textFromPictures: RecognizePage(box: box)
        case .createBarcode: BarcodeMakerPage(box: box)
        case .readBarcode: BarcodeReaderPage(box: box, camera: box.camera)
        case .windowLayouts: WindowPage(box: box)
        case .saveEnergy: EnergyPage(box: box)
        case .systemMonitor, .networkActivity, .freeMemory: MonitorPage(box: box, monitor: box.monitor, tool: tool)
        case .resolution: ResolutionPage(box: box, display: box.display)
        case .makeGIF: GIFPage(box: box)
        case .takePhoto, .takeVideo: CameraPage(box: box, camera: box.camera, film: tool == .takeVideo)
        case .ejectDrives: EjectPage(box: box)
        case .encrypt: EncryptPage(box: box)
        case .checksum: ChecksumPage(box: box)
        case .captureArea, .captureWindow, .captureScreen: ScreenshotPage(box: box, tool: tool)
        case .recordArea, .recordWindow, .recordScreen, .recordAudio: RecordPage(box: box, capture: box.capture, tool: tool)
        case .webPagePicture: WebCapturePage(box: box)
        case .presentation, .doNotDisturb, .stayAwake, .airplane, .dimOthers: SwitchPage(box: box, tool: tool)
        // The rest works with a click on its tile or lives on a page of its own.
        default: Button(box.L(tool.titleKey)) { box.activate(tool) }
        }
    }
}

extension NSEvent {
    /// Whether the second half of a double click led here. The first half has already changed what lies under the pointer.
    static var endsDoubleClick: Bool {
        guard let event = NSApp.currentEvent, event.type == .leftMouseUp || event.type == .leftMouseDown, event.clickCount > 1 else { return false }
        // VoiceOver presses a button without an event; the last one may be an old double click.
        return ProcessInfo.processInfo.systemUptime - event.timestamp < 1
    }
}
