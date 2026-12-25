import AppKit
import BStoeqCore
import SwiftUI
import XCTest

/// Language and appearance of one picture.
struct Look {
    let turkish: Bool, dark: Bool
    static let all = [false, true].flatMap { turkish in [false, true].map { Look(turkish: turkish, dark: $0) } }
    var ending: String { (turkish ? "-tr" : "-en") + (dark ? "-dark" : "-light") }
    var appearance: NSAppearance { NSAppearance(named: dark ? .darkAqua : .aqua)! }
    func text(_ english: String, _ turkish: String) -> String { self.turkish ? turkish : english }
}

/// A new folder for made-up files. It lies in the one that make.sh makes and deletes.
func stageFolder() throws -> URL {
    _ = lifeline
    let stage = try XCTUnwrap(ProcessInfo.processInfo.environment["BSTOEQ_STAGE"], "make.sh makes the folder for the made-up files")
    let folder = URL(fileURLWithPath: try XCTUnwrap(DiskScanner.canonicalPath(stage))).appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    return folder
}
/// Ends the drawing together with `swift test`. Otherwise it would go on after an interruption and fill the deleted folder again.
nonisolated(unsafe) private let lifeline: DispatchSourceProcess = {
    let source = DispatchSource.makeProcessSource(identifier: getppid(), eventMask: .exit, queue: .global())
    source.setEventHandler { _exit(1) }; source.activate()
    return source
}()

/// Draws views far outside the screen into PNG files with three pixels per point.
@MainActor enum Camera {
    /// Counts as the window in use, so that its three buttons and the controls inside are drawn in color.
    private final class FrontWindow: NSWindow {
        override var isKeyWindow: Bool { true }
        override var isMainWindow: Bool { true }
        @objc(hasKeyAppearance) dynamic func looksActive() -> Bool { true }
    }

    /// A page in a window as the app makes it. `settle` runs before every drawing and may bring in the last values.
    static func window(_ page: some View, height: CGFloat, _ name: String, _ look: Look, settle: () async throws -> Void = {}) async throws {
        let window = FrontWindow(contentRect: NSRect(x: -6000, y: -6000, width: 1060, height: height),
                                 styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.titleVisibility = .hidden; window.titlebarAppearsTransparent = true; window.toolbarStyle = .unified
        let content = NSHostingView(rootView: page)
        show(content, in: window, NSSize(width: 1060, height: height), look)
        try await draw(XCTUnwrap(content.superview), name, look, settle: settle)
        window.contentView = nil; window.close()
    }

    /// A view alone, on a clear ground.
    static func piece(_ view: some View, _ size: NSSize, _ name: String, _ look: Look) async throws {
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -6000, y: -6000), size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isOpaque = false; window.backgroundColor = .clear
        let content = NSHostingView(rootView: view); content.sizingOptions = []
        show(content, in: window, size, look)
        try await draw(content, name, look)
        window.contentView = nil; window.close()
    }

    private static func show(_ content: NSView, in window: NSWindow, _ size: NSSize, _ look: Look) {
        window.isReleasedWhenClosed = false; window.appearance = look.appearance
        window.contentView = content; window.setContentSize(size); content.layoutSubtreeIfNeeded()
    }

    /// On the screen the placeholder of an empty field is fainter than in a drawing of its view.
    private static func quietPlaceholders(_ view: NSView) {
        if let field = view as? NSTextField, field.isEditable, field.stringValue.isEmpty { field.alphaValue = 0.66 }
        view.subviews.forEach(quietPlaceholders)
    }

    /// Animations end and icons arrive at their own time, on a busy Mac much later. So it draws until two pictures in a row are the same.
    private static func draw(_ view: NSView, _ name: String, _ look: Look, settle: () async throws -> Void = {}) async throws {
        var last: NSBitmapImageRep?
        try await Task.sleep(nanoseconds: 500_000_000)
        for _ in 0..<30 {
            try await Task.sleep(nanoseconds: 300_000_000)
            try await settle(); view.layoutSubtreeIfNeeded(); quietPlaceholders(view)
            let picture = try picture(of: view, scale: 3, look)
            if let last, same(last, picture) { try save(picture, name, look); return }
            last = picture
        }
        XCTFail("\(name)\(look.ending) does not come to rest")
    }

    static func picture(of view: NSView, scale: CGFloat, _ look: Look) throws -> NSBitmapImageRep {
        let picture = try bitmap(view.bounds.size, scale: scale)
        look.appearance.performAsCurrentDrawingAppearance { view.cacheDisplay(in: view.bounds, to: picture) }
        return picture
    }

    static func same(_ one: NSBitmapImageRep, _ other: NSBitmapImageRep) -> Bool {
        guard one.size == other.size, let first = one.bitmapData, let second = other.bitmapData else { return false }
        return memcmp(first, second, one.bytesPerRow * one.pixelsHigh) == 0
    }

    static func bitmap(_ size: NSSize, scale: CGFloat) throws -> NSBitmapImageRep {
        let empty = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale), bitsPerSample: 8,
                                     samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        let picture = try XCTUnwrap(empty?.retagging(with: .sRGB)); picture.size = size
        return picture
    }

    static func save(_ picture: NSBitmapImageRep, _ name: String, _ look: Look) throws {
        let folder = try XCTUnwrap(ProcessInfo.processInfo.environment["BSTOEQ_PICTURES"], "make.sh says where the pictures go")
        try XCTUnwrap(picture.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + look.ending + ".png"))
    }
}
