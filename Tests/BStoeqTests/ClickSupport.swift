import AppKit
import SwiftUI
import XCTest
@testable import BStoeq

/// A view in a window, and real mouse clicks on it: whether an empty part of a row reacts shows only when it is clicked.
@MainActor struct ClickableWindow {
    let window: NSWindow
    /// The pasteboard of macOS still holds what the user dragged last. No test may find that and work on it.
    private let dragged = NSPasteboard.withUniqueName()

    init(_ view: some View, width: CGFloat, height: CGFloat) {
        _ = NSApplication.shared
        // The very first event an application takes from its queue is otherwise lost.
        while let event = NSApp.nextEvent(matching: .any, until: Date(timeIntervalSinceNow: 0.05), inMode: .default, dequeue: true) { NSApp.sendEvent(event) }
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view.environment(\.dragged, dragged))
        // It has to be on the screen to be drawn, but nobody at this Mac should see it or click on it.
        window.alphaValue = 0.01; window.ignoresMouseEvents = true
        window.orderFrontRegardless()
    }

    func close() { window.close(); Self.assist(false); dragged.releaseGlobally() }

    /// The point is counted from the top left corner of the view. The second click of a double click has the count 2.
    func click(_ x: CGFloat, _ y: CGFloat, count: Int = 1) async throws {
        let point = NSPoint(x: x, y: (window.contentView?.bounds.height ?? 0) - y)
        func event(_ type: NSEvent.EventType) -> NSEvent? {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: type == .leftMouseDown ? 1 : 0)
        }
        guard let down = event(.leftMouseDown), let up = event(.leftMouseUp) else { throw CocoaError(.featureUnsupported) }
        // The button waits for the release in a loop of its own, so that has to be in the queue already.
        NSApp.postEvent(up, atStart: false)
        window.sendEvent(down)
        while let next = NSApp.nextEvent(matching: .any, until: nil, inMode: .default, dequeue: true) { NSApp.sendEvent(next) }
        try await Task.sleep(nanoseconds: 30_000_000)
    }
    /// Clicks the middle of a control, found by a text that VoiceOver reads.
    func click(_ name: String, _ index: Int = 0, count: Int = 1) async throws {
        let places = elements.filter { $0.texts.contains(name) }.map(\.frame)
        guard places.indices.contains(index) else { throw CocoaError(.featureUnsupported, userInfo: [NSLocalizedDescriptionKey: "There is no \(name) number \(index)."]) }
        try await click(places[index].midX, places[index].midY, count: count)
    }

    /// What VoiceOver reads, from top to bottom.
    var texts: [String] { elements.flatMap(\.texts) }
    /// The names of all controls of one kind.
    func names(_ role: NSAccessibility.Role) -> [String] { elements.filter { $0.role == role }.map(\.label) }

    private struct Element { let label: String, texts: [String], role: NSAccessibility.Role?, frame: CGRect }
    /// Their places are counted from the top left corner.
    private var elements: [Element] {
        guard let view = window.contentView else { return [] }
        Self.assist(true)
        var found: [Element] = []
        func visit(_ element: AnyObject) {
            // SwiftUI gives some names with attributes, and those cannot be taken for a plain text.
            func text(_ selector: Selector) -> String? {
                guard let element = element as? NSObject, element.responds(to: selector), let answer = element.perform(selector)?.takeUnretainedValue() else { return nil }
                return answer as? String ?? (answer as? NSAttributedString)?.string
            }
            let label = text(#selector(NSAccessibilityElement.accessibilityLabel)), title = text(#selector(NSAccessibilityElement.accessibilityTitle)), value = text(#selector(NSAccessibilityElement.accessibilityValue))
            let role: NSAccessibility.Role? = element.accessibilityRole?() ?? nil, frame: NSRect = element.accessibilityFrame?() ?? .zero, children: [Any]? = element.accessibilityChildren?() ?? nil
            var texts: [String] = []
            for text in [label, title, value].compactMap({ $0 }) where !text.isEmpty && !texts.contains(text) { texts.append(text) }
            found.append(Element(label: label ?? "", texts: texts, role: role, frame: CGRect(x: frame.minX - window.frame.minX, y: window.frame.minY + view.bounds.height - frame.maxY, width: frame.width, height: frame.height)))
            for child in children ?? [] { visit(child as AnyObject) }
        }
        visit(view)
        return found
    }
    /// SwiftUI describes its views only while an assistive app seems to be at work.
    private static func assist(_ on: Bool) { NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: on), with: "AXEnhancedUserInterface") }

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

extension ClickableWindow {
    private func all(_ view: NSView?) -> [NSView] { view.map { [$0] + $0.subviews.flatMap(all) } ?? [] }
    /// The parts of one kind that AppKit draws, such as text fields.
    func parts<Part: NSView>(_ kind: Part.Type) -> [Part] { window.contentView?.layoutSubtreeIfNeeded(); return all(window.contentView).compactMap { $0 as? Part } }

    /// Drops files on the first place that takes them. A field that is being edited takes them, too, as text.
    func drop(_ files: [URL]) async throws {
        dragged.clearContents(); dragged.writeObjects(files as [NSURL]); let info = FileDrop(dragged)
        guard let target = parts(NSView.self).first(where: { !($0 is NSText) && !$0.registeredDraggedTypes.isEmpty }), target.draggingEntered(info) == .copy,
              target.draggingUpdated(info) == .copy, target.prepareForDragOperation(info), target.performDragOperation(info) else { throw CocoaError(.featureUnsupported) }
        try await Task.sleep(nanoseconds: 100_000_000)
    }
    /// Types over what is in a field, counted from the top, once it is there. `enter` presses Return as well.
    func type(_ text: String, field: Int = 0, enter: Bool = false) async throws {
        var fields: [NSTextField] { parts(NSTextField.self).filter(\.isEditable) }
        for _ in 0..<100 where !fields.indices.contains(field) { try await Task.sleep(nanoseconds: 20_000_000) }
        guard fields.indices.contains(field), window.makeFirstResponder(fields[field]), let editor = window.firstResponder as? NSTextView else { throw CocoaError(.featureUnsupported) }
        editor.selectAll(nil); editor.insertText(text, replacementRange: editor.selectedRange())
        try await Task.sleep(nanoseconds: 100_000_000)
        if enter { editor.insertNewline(nil); try await Task.sleep(nanoseconds: 50_000_000) }
    }
}

/// Files dragged from Finder.
@MainActor private final class FileDrop: NSObject, @preconcurrency NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    init(_ pasteboard: NSPasteboard) { draggingPasteboard = pasteboard }
    var draggingDestinationWindow: NSWindow? { nil }
    var draggingSourceOperationMask: NSDragOperation { .copy }
    var draggingLocation: NSPoint { .zero }
    var draggedImageLocation: NSPoint { .zero }
    var draggingSequenceNumber: Int { 1 }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingFormation = NSDraggingFormation.default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func resetSpringLoading() {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any],
                                using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}
