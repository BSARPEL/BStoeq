import Foundation

public struct ClipboardItem: Codable, Equatable, Identifiable, Sendable {
    public enum Content: Codable, Equatable, Sendable {
        case text(String)
        /// File name inside the store and the pixel size.
        case image(file: String, width: Int, height: Int)
        case files([String])
    }
    public var id = UUID()
    public var content: Content
    public var date: Date
    public var app: String?
    public var favorite = false
    public init(content: Content, date: Date = Date(), app: String? = nil) { self.content = content; self.date = date; self.app = app }

    public var searchText: String {
        switch content {
        case .text(let text): text
        case .image: ""
        case .files(let paths): paths.map { ($0 as NSString).lastPathComponent }.joined(separator: "\n")
        }
    }
}

/// The copied items, newest first, in a folder only this user can read.
public final class ClipboardStore {
    public static let maximumItems = 500
    public static let maximumText = 1_000_000
    public static let maximumImage = 20 << 20
    public let folder: URL
    public private(set) var items: [ClipboardItem] = []
    private var index: URL { folder.appendingPathComponent("index.json") }
    /// The index is there and could not be read: whose the pictures are is not known then.
    private var unread = false

    public init(folder: URL) {
        self.folder = folder
        guard let data = try? Data(contentsOf: index) else { unread = FileManager.default.fileExists(atPath: index.path); return }
        items = (try? JSONDecoder().decode([ClipboardItem].self, from: data)) ?? []
    }

    /// Adds an item in front. The same content again only moves up and keeps its star.
    @discardableResult public func add(_ item: ClipboardItem, image: Data? = nil) -> Bool {
        var item = item
        switch item.content {
        case .text(let text):
            guard !text.isEmpty, text.utf8.count <= Self.maximumText else { return false }
        case .files(let paths): guard !paths.isEmpty else { return false }
        case .image(_, let width, let height):
            guard let image, !image.isEmpty, image.count <= Self.maximumImage else { return false }
            if let existing = items.firstIndex(where: { old in
                guard case .image(let file, width, height) = old.content else { return false }
                // The size settles most cases without reading the picture.
                let url = folder.appendingPathComponent(file)
                return (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize == image.count && (try? Data(contentsOf: url)) == image
            }) {
                var old = items.remove(at: existing); old.date = max(old.date, item.date); old.app = item.app
                insert(old); save(); return true
            }
            let name = item.id.uuidString + ".png"
            guard write(image, to: folder.appendingPathComponent(name)) else { return false }
            item.content = .image(file: name, width: width, height: height)
        }
        if let existing = items.firstIndex(where: { $0.content == item.content }) { item.favorite = items.remove(at: existing).favorite }
        insert(item)
        trim(); save()
        return true
    }
    /// A picture is encoded first and may come after what was copied later. Dates in the future are left from a wrong clock.
    private func insert(_ item: ClipboardItem) {
        let now = Date()
        items.insert(item, at: items.firstIndex { $0.date <= item.date || $0.date > now } ?? items.count)
    }

    public func imageURL(_ item: ClipboardItem) -> URL? {
        guard case .image(let file, _, _) = item.content, !file.contains("/") else { return nil }
        return folder.appendingPathComponent(file)
    }
    public func image(_ item: ClipboardItem) -> Data? { imageURL(item).flatMap { try? Data(contentsOf: $0) } }
    public func toggleFavorite(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].favorite.toggle(); save()
    }
    public func remove(_ id: UUID) { discard { $0.id == id }; save() }
    /// Everything without a star.
    public func clear() { discard { !$0.favorite }; save() }
    /// Forgets items older than `days`; stars stay.
    public func prune(days: Int, now: Date = Date()) {
        let limit = now.addingTimeInterval(-Double(max(1, days)) * 86400), before = items.count
        discard { !$0.favorite && $0.date < limit }
        if items.count != before { save() }
        guard !unread else { return }
        // A damaged index leaves its pictures behind, and no row would ever delete them.
        let named = Set(items.compactMap { imageURL($0)?.lastPathComponent }), files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "png" && !named.contains(file.lastPathComponent) { try? FileManager.default.removeItem(at: file) }
    }

    private func trim() {
        var kept = 0
        discard { item in
            if item.favorite { return false }
            kept += 1
            return kept > Self.maximumItems
        }
    }
    private func discard(_ matches: (ClipboardItem) -> Bool) {
        items.removeAll { item in
            guard matches(item) else { return false }
            if case .image(let file, _, _) = item.content, !file.contains("/") { try? FileManager.default.removeItem(at: folder.appendingPathComponent(file)) }
            return true
        }
    }
    private func write(_ data: Data, to url: URL) -> Bool {
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard (try? data.write(to: url, options: .atomic)) != nil else { return false }
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return true
    }
    private func save() { if let data = try? JSONEncoder().encode(items) { _ = write(data, to: index) } }

    /// Password managers mark what must not be kept; see nspasteboard.org.
    public static func isPrivate(types: [String]) -> Bool {
        !Set(types).isDisjoint(with: ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType",
                                      "com.agilebits.onepassword", "de.petermaurer.TransientPasteboardType", "com.typeit4me.clipping", "Pasteboard generator type"])
    }
}
