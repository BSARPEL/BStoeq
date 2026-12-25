import AppKit
import BStoeqCore

/// Watches the pasteboard while the history is on. macOS tells nobody about a copy, so its counter is read.
@MainActor final class ClipboardMonitor: ObservableObject {
    @Published private(set) var items: [ClipboardItem] = []
    /// macOS asks about every copy or refuses them all, until the user allows it in System Settings.
    @Published private(set) var restricted = false
    /// The last copy was more than the history keeps.
    @Published private(set) var tooLarge = false
    /// Read when the toolbox starts, not when a view merely shows it: tests must not find the history of this account.
    private(set) lazy var store = ClipboardStore(folder: folder)
    private let folder: URL
    private let pasteboard: NSPasteboard
    private let source: () -> (id: String?, name: String?)
    private var timer: Timer?
    private var lastChange = 0
    private var lastPrune = Date.distantPast
    private var excluded: Set<String> = []
    private var days = 30
    /// Goes up when the list is cleared or the history ends. A picture that is still being encoded then is no longer wanted.
    private var generation = 0
    private(set) var running = false
    private var activity: NSObjectProtocol?
    private var leaving: NSObjectProtocol?
    /// The app that was in front until a moment ago; it may write its copy a little late.
    private var left: (id: String, date: Date)?
    private let thumbnails = NSCache<NSUUID, NSImage>()
    private let searchTexts = NSCache<NSUUID, NSString>()

    init(folder: URL, pasteboard: NSPasteboard = .general, source: @escaping () -> (id: String?, name: String?) = {
        let app = NSWorkspace.shared.frontmostApplication
        return (app?.bundleIdentifier, app?.localizedName)
    }) {
        self.folder = folder; self.pasteboard = pasteboard; self.source = source
    }

    func apply(enabled: Bool, days: Int, excluded: [String]) {
        self.days = days; self.excluded = Set(excluded)
        if enabled, !running {
            // What was copied before the switch stays out.
            running = true; lastChange = pasteboard.changeCount
            let timer = Timer(timeInterval: 0.6, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
            timer.tolerance = 0.2
            RunLoop.main.add(timer, forMode: .common); self.timer = timer
            activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Clipboard history")
            // ⌘C and then ⌘Tab is quicker than the timer: what was copied belongs to the app that is being left.
            leaving = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didDeactivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                MainActor.assumeIsolated { self?.appLeft(app?.bundleIdentifier, app?.localizedName) }
            }
        } else if !enabled { stop() }
        store.prune(days: days); lastPrune = Date(); refresh(); check()
    }
    func stop() {
        running = false; timer?.invalidate(); timer = nil; left = nil; tooLarge = false; generation += 1
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        if let leaving { NSWorkspace.shared.notificationCenter.removeObserver(leaving) }
        activity = nil; leaving = nil
    }
    func appLeft(_ id: String?, _ name: String?) { check(from: (id, name)); left = id.map { ($0, Date()) } }

    func check(from app: (id: String?, name: String?)? = nil) {
        guard running else { return }
        if Date().timeIntervalSince(lastPrune) > 3600 { lastPrune = Date(); store.prune(days: days); refresh() }
        let behavior = pasteboard.accessBehavior
        if restricted != (behavior == .ask || behavior == .alwaysDeny) { restricted.toggle() }
        let change = pasteboard.changeCount
        // An app empties the pasteboard first and writes a moment later, which does not raise the counter again.
        guard change != lastChange, let types = pasteboard.types, !types.isEmpty else { return }
        lastChange = change; tooLarge = false
        let origin = app ?? source()
        if app == nil, let left, Date().timeIntervalSince(left.date) < 1.5, excluded.contains(left.id) { return }
        guard !ClipboardStore.isPrivate(types: types.map(\.rawValue)), !excluded.contains(origin.id ?? "") else { return }
        if types.contains(.fileURL), let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            store.add(ClipboardItem(content: .files(urls.map(\.path)), app: origin.name))
        } else if let text = pasteboard.string(forType: .string), !text.isEmpty {
            tooLarge = !store.add(ClipboardItem(content: .text(text), app: origin.name))
        } else if let data = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff) {
            if data.count > 4 * ClipboardStore.maximumImage { tooLarge = true } else { add(data, encoded: types.contains(.png), app: origin.name) }
        } else { return }
        refresh()
    }
    /// A large photo takes a second to encode; menus and shortcuts must not wait for it.
    private func add(_ data: Data, encoded: Bool, app: String?) {
        let date = Date(), change = lastChange, began = generation
        Task {
            let picture = await Task.detached { () -> (png: Data, width: Int, height: Int)? in
                guard let bitmap = NSBitmapImageRep(data: data), let png = encoded ? data : bitmap.representation(using: .png, properties: [:]) else { return nil }
                return (png, bitmap.pixelsWide, bitmap.pixelsHigh)
            }.value
            guard began == generation, let picture else { return }
            if picture.png.count > ClipboardStore.maximumImage { if change == lastChange { tooLarge = true }; return }
            store.add(ClipboardItem(content: .image(file: "", width: picture.width, height: picture.height), date: date, app: app), image: picture.png); refresh()
        }
    }

    /// Puts an item back on the pasteboard, ready for ⌘V. Our own change is not a new copy.
    func copy(_ item: ClipboardItem) -> Bool {
        let done: Bool
        switch item.content {
        case .text(let text): pasteboard.clearContents(); done = pasteboard.setString(text, forType: .string)
        case .files(let paths):
            let files = paths.filter(FileManager.default.fileExists(atPath:)).map { URL(fileURLWithPath: $0) as NSURL }
            guard !files.isEmpty else { return false }
            pasteboard.clearContents(); done = pasteboard.writeObjects(files)
        case .image:
            guard let data = store.image(item) else { return false }
            pasteboard.clearContents(); done = pasteboard.setData(data, forType: .png)
        }
        lastChange = pasteboard.changeCount; tooLarge = false
        return done
    }
    /// A small picture for the list; the original stays on the disk.
    func thumbnail(_ item: ClipboardItem) -> NSImage? {
        if let known = thumbnails.object(forKey: item.id as NSUUID) { return known }
        guard let url = store.imageURL(item), let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 100] as CFDictionary) else { return nil }
        let image = NSImage(cgImage: small, size: .zero); thumbnails.setObject(image, forKey: item.id as NSUUID)
        return image
    }
    /// Preparing a long text takes far longer than looking through it, so that happens once.
    func searchText(_ item: ClipboardItem) -> NSString {
        if let known = searchTexts.object(forKey: item.id as NSUUID) { return known }
        let text = item.searchText.searchable as NSString; searchTexts.setObject(text, forKey: item.id as NSUUID)
        return text
    }
    func toggleFavorite(_ id: UUID) { store.toggleFavorite(id); refresh() }
    func remove(_ id: UUID) { store.remove(id); refresh() }
    func clear() { generation += 1; store.clear(); refresh() }
    private func refresh() { if items != store.items { items = store.items } }
}
