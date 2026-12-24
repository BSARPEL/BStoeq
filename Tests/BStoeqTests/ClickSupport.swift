import AppKit
import SwiftUI

/// Real mouse clicks on a view: whether an empty part of a row reacts shows only when it is clicked.
@MainActor struct ClickableWindow {
    let window: NSWindow

    init(_ view: some View, width: CGFloat, height: CGFloat) {
        _ = NSApplication.shared
        // The very first event an application takes from its queue is otherwise lost.
        while let event = NSApp.nextEvent(matching: .any, until: Date(timeIntervalSinceNow: 0.05), inMode: .default, dequeue: true) { NSApp.sendEvent(event) }
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.orderFrontRegardless()
    }

    func close() { window.close() }

    /// The point is counted from the top left corner of the view.
    func click(_ x: CGFloat, _ y: CGFloat) async throws {
        let point = NSPoint(x: x, y: (window.contentView?.bounds.height ?? 0) - y)
        func event(_ type: NSEvent.EventType) -> NSEvent? {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)
        }
        guard let down = event(.leftMouseDown), let up = event(.leftMouseUp) else { throw CocoaError(.featureUnsupported) }
        // The button waits for the release in a loop of its own, so that has to be in the queue already.
        NSApp.postEvent(up, atStart: false)
        window.sendEvent(down)
        while let next = NSApp.nextEvent(matching: .any, until: nil, inMode: .default, dequeue: true) { NSApp.sendEvent(next) }
        try await Task.sleep(nanoseconds: 30_000_000)
    }

    /// The pixels of a part of the view, its origin counted from the top left corner.
    func pixels(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> Data? {
        guard let view = window.contentView else { return nil }
        view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
        let area = NSRect(x: x, y: view.isFlipped ? y : view.bounds.height - y - height, width: width, height: height)
        guard let image = view.bitmapImageRepForCachingDisplay(in: area) else { return nil }
        view.cacheDisplay(in: area, to: image)
        return image.tiffRepresentation
    }
}
