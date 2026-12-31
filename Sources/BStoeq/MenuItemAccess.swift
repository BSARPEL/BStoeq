import AppKit
import ApplicationServices
import BStoeqCore

/// Preserve the user's mouse-button intent. Prefer the matching accessibility
/// action; otherwise forward a click only to a freshly verified menu-bar target.
@MainActor final class MenuItemAccess {
    private var task: Task<Void, Never>?
    private(set) var isInteracting = false
    var onUnavailable: (() -> Void)?

    func cancel() {
        task?.cancel(); task = nil; isInteracting = false
    }

    func open(_ app: BarApp, action: MenuActivation) {
        cancel()
        guard AXIsProcessTrusted(),
              let pid = NSRunningApplication.runningApplications(withBundleIdentifier: app.id).first?.processIdentifier else {
            onUnavailable?(); return
        }
        let primaryTop = NSScreen.screens.first?.frame.maxY ?? 0
        let screens = NSScreen.screens.map { screen in
            CGRect(x: screen.frame.minX, y: primaryTop - screen.frame.maxY,
                   width: screen.frame.width, height: screen.frame.height)
        }
        isInteracting = true
        task = Task { [weak self] in
            let operation = Task.detached(priority: .userInitiated) {
                for _ in 0..<10 {
                    try? await Task.sleep(for: .milliseconds(100))
                    guard !Task.isCancelled, AXIsProcessTrusted() else { return false }
                    let items = Self.items(pid: pid)
                    // Prefer an item that explicitly supports the intended gesture.
                    if let item = items.first(where: { action.supports(Self.actions($0)) }) {
                        guard !Task.isCancelled else { return false }
                        let result = AXUIElementPerformAction(item, action.accessibilityAction as CFString)
                        if result == .success || result == .cannotComplete { return true }
                        // A timeout may mean a tracking menu is already open. Never
                        // follow it with a second click that would dismiss that menu.
                        if result != .actionUnsupported && result != .notImplemented { return false }
                    }
                    for item in items {
                        guard !Task.isCancelled else { return false }
                        if await Self.forwardClick(item: item, pid: pid, action: action, screens: screens) { return true }
                    }
                }
                return false
            }
            let opened = await withTaskCancellationHandler { await operation.value }
                onCancel: { operation.cancel() }
            guard !Task.isCancelled, let self else { return }
            if !opened { self.isInteracting = false; self.onUnavailable?(); return }
            try? await Task.sleep(for: .milliseconds(700))
            while !Task.isCancelled {
                let tracking = await Task.detached(priority: .utility) { Self.targetHasFocus(pid: pid) }.value
                guard !Task.isCancelled else { return }
                self.isInteracting = tracking
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    nonisolated private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }
    nonisolated private static func items(pid: pid_t) -> [AXUIElement] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        guard let value = attribute(app, "AXExtrasMenuBar"), CFGetTypeID(value) == AXUIElementGetTypeID(),
              let children = attribute(value as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement] else { return [] }
        for item in children { AXUIElementSetMessagingTimeout(item, 0.3) }
        return children
    }
    nonisolated private static func actions(_ item: AXUIElement) -> [String] {
        var value: CFArray?
        guard AXUIElementCopyActionNames(item, &value) == .success else { return [] }
        return value as? [String] ?? []
    }
    nonisolated private static func frame(_ item: AXUIElement) -> CGRect? {
        guard let p = attribute(item, kAXPositionAttribute), let s = attribute(item, kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero; var size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: point, size: size)
    }
    nonisolated private static func targetAtPoint(_ point: CGPoint, pid: pid_t) -> Bool {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.15)
        var value: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &value) == .success,
              let value else { return false }
        var owner: pid_t = 0
        return AXUIElementGetPid(value, &owner) == .success && owner == pid
    }
    nonisolated private static func forwardClick(item: AXUIElement, pid: pid_t, action: MenuActivation, screens: [CGRect]) async -> Bool {
        guard let rect = frame(item), MenuTargetGeometry.isOnMenuBar(rect, screens: screens) else { return false }
        let point = CGPoint(x: rect.midX, y: rect.midY)
        guard targetAtPoint(point, pid: pid), let original = CGEvent(source: nil)?.location else { return false }
        let button: CGMouseButton = action == .contextMenu ? .right : .left
        let downType: CGEventType = action == .contextMenu ? .rightMouseDown : .leftMouseDown
        let upType: CGEventType = action == .contextMenu ? .rightMouseUp : .leftMouseUp
        guard let down = CGEvent(mouseEventSource: nil, mouseType: downType, mouseCursorPosition: point, mouseButton: button),
              let up = CGEvent(mouseEventSource: nil, mouseType: upType, mouseCursorPosition: point, mouseButton: button),
              !Task.isCancelled else { return false }
        // WindowServer can route a menu-bar click using the current pointer location.
        // Restore only if the user has not moved their pointer in the meantime.
        CGWarpMouseCursorPosition(point)
        defer {
            if let current = CGEvent(source: nil)?.location, hypot(current.x - point.x, current.y - point.y) < 4 {
                CGWarpMouseCursorPosition(original)
            }
        }
        try? await Task.sleep(for: .milliseconds(25))
        guard !Task.isCancelled, AXIsProcessTrusted(), targetAtPoint(point, pid: pid) else { return false }
        down.flags = []; up.flags = []
        down.setIntegerValueField(.mouseEventClickState, value: 1)
        up.setIntegerValueField(.mouseEventClickState, value: 1)
        down.post(tap: .cghidEventTap)
        try? await Task.sleep(for: .milliseconds(35))
        // Always release a mouse button that we pressed, even after cancellation.
        up.post(tap: .cghidEventTap)
        return true
    }
    nonisolated private static func targetHasFocus(pid: pid_t) -> Bool {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.1)
        guard let value = attribute(system, kAXFocusedUIElementAttribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return false }
        var owner: pid_t = 0
        // Include custom popovers and controls, not only AXMenu / AXMenuItem.
        return AXUIElementGetPid(value as! AXUIElement, &owner) == .success && owner == pid
    }
}

/// Whether an app whose icon BStoeq revealed in the menu bar has its menu or popover open.
/// That menu belongs to another process, so BStoeq's own run loop never enters menu
/// tracking and the pointer has left the menu bar for the dropdown.
enum RevealedMenuProbe {
    struct Window: Equatable { var pid: pid_t; var layer: Int; var bounds: CGRect; var alpha: Double; var number = 0 }

    /// Windows above the status level on screen when the icons were last revealed. A menu
    /// opened from a revealed icon came later; an overlay, a dimming layer or a pinned
    /// panel of the same app that was already there would keep the icons out forever.
    @MainActor private(set) static var present: Set<Int> = []

    /// Window-server coordinates: screen origins at the top-left of the primary screen.
    /// The status item itself is a window at status level that spans the menu bar from
    /// its top edge; a menu or popover of it is at that level or above, hangs below,
    /// stays clear of the screen's edges and lies under one of the app's icons.
    static func menuOpen(_ windows: [Window], pids: Set<pid_t>, screens: [CGRect], ignoring present: Set<Int> = []) -> Bool {
        let shown = windows.filter { window in
            pids.contains(window.pid) && window.layer >= Int(CGWindowLevelForKey(.statusWindow)) && window.alpha > 0
                && window.bounds.width > 0 && window.bounds.height > 0
        }
        func isItem(_ b: CGRect, on screen: CGRect) -> Bool { screen.intersects(b) && b.minY <= screen.minY + 1 && b.height <= 80 }
        return shown.contains { window in
            let b = window.bounds
            guard !present.contains(window.number) else { return false }
            return screens.contains { screen in
                guard screen.intersects(b), b.minY >= screen.minY - 1, b.minY <= screen.minY + 80, !isItem(b, on: screen),
                      b.width < screen.width, b.maxY < screen.maxY else { return false }
                // Where the list shows the app's icons on this screen, the menu hangs from one of them.
                let items = shown.filter { $0.pid == window.pid && isItem($0.bounds, on: screen) }.map(\.bounds)
                return items.isEmpty || items.contains { $0.minX < b.maxX && $0.maxX > b.minX }
            }
        }
    }

    /// The window list needs no permission, and unlike keyboard focus it does not
    /// mistake a revealed app's ordinary window in use for one of its menus.
    @MainActor private static func windows(of pids: Set<pid_t>?) -> [Window] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { info -> Window? in
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t, pids?.contains(pid) ?? true,
                  let layer = info[kCGWindowLayer as String] as? Int, let number = info[kCGWindowNumber as String] as? Int,
                  let bounds = (info[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) }) else { return nil }
            return Window(pid: pid, layer: layer, bounds: bounds, alpha: info[kCGWindowAlpha as String] as? Double ?? 1, number: number)
        }
    }

    @MainActor static func noteWindows() {
        let status = Int(CGWindowLevelForKey(.statusWindow))
        present = Set(windows(of: nil).filter { $0.layer >= status }.map(\.number))
    }

    @MainActor static func isOpen(bundleIDs: Set<String>) -> Bool {
        let pids = Set(NSWorkspace.shared.runningApplications.compactMap { app in
            app.bundleIdentifier.flatMap { bundleIDs.contains($0) ? app.processIdentifier : nil }
        })
        guard !pids.isEmpty else { return false }
        let primaryTop = NSScreen.screens.first?.frame.maxY ?? 0
        let screens = NSScreen.screens.map { CGRect(x: $0.frame.minX, y: primaryTop - $0.frame.maxY, width: $0.frame.width, height: $0.frame.height) }
        return menuOpen(windows(of: pids), pids: pids, screens: screens, ignoring: present)
    }
}
