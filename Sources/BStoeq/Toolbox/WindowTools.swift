import AppKit
import ApplicationServices
import Carbon
import SwiftUI
import BStoeqCore

/// Global shortcuts of the toolbox; the app's own three are `ShortcutManager`'s.
@MainActor final class ToolHotKeys {
    private static let signature = OSType(0x42535442)
    private var references: [EventHotKeyRef] = []
    private var actions: [UInt32: () -> Void] = [:]
    private var handler: EventHandlerRef?

    func register(_ keys: [(code: UInt32, modifiers: UInt32, action: () -> Void)]) -> Int {
        unregister()
        if handler == nil, !keys.isEmpty {
            var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
                var id = EventHotKeyID()
                guard let event, let context, GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                                                MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr, id.signature == 0x42535442 else { return OSStatus(eventNotHandledErr) }
                let owner = Unmanaged<ToolHotKeys>.fromOpaque(context).takeUnretainedValue()
                MainActor.assumeIsolated { owner.actions[id.id]?() }
                return noErr
            }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
        }
        var failed = 0
        for (index, key) in keys.enumerated() {
            var reference: EventHotKeyRef?
            let id = UInt32(index + 1)
            if RegisterEventHotKey(key.code, key.modifiers, EventHotKeyID(signature: Self.signature, id: id), GetApplicationEventTarget(), 0, &reference) == noErr, let reference {
                references.append(reference); actions[id] = key.action
            } else { failed += 1 }
        }
        return failed
    }
    func unregister() { references.forEach { UnregisterEventHotKey($0) }; references.removeAll(); actions.removeAll() }
    func stop() { unregister(); if let handler { RemoveEventHandler(handler) }; handler = nil }
}

/// Moving other apps' windows, dimming what is behind the one in use, and clearing the way to the desktop.
@MainActor final class WindowTools: ObservableObject {
    @Published private(set) var focusing = false
    @Published private(set) var showingDesktop = false
    private unowned let box: Toolbox
    private var observer: NSObjectProtocol?
    private var unhides: NSObjectProtocol?
    /// The app the user worked in before opening BStoeq.
    private(set) var lastApp: NSRunningApplication?
    private var dimmers: [NSWindow] = []
    private var focusTimer: Timer?
    private var focused: CGWindowID = 0
    /// Windows that stayed in front of the dimming although it was just put behind the one in use; and whether that has yet to be seen.
    private var stuck: [CGWindowID] = [], settling = false
    private var hiddenApps: [NSRunningApplication] = []
    private var hidOwnWindow = false
    /// The apps "Show desktop" may hide.
    var openApps: () -> [NSRunningApplication] = {
        // The Finder draws the desktop itself; hiding it takes away its windows only, so without one there is nothing to hide.
        let owners = Set(WindowTools.windows().map(\.pid))
        return NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isHidden && $0.processIdentifier != getpid() && ($0.bundleIdentifier != WindowTools.finder || owners.contains($0.processIdentifier))
        }
    }
    private var monitors: [Any] = []
    private var drag: (window: AXUIElement, frame: CGRect)?
    private var dragStarted = false
    private var preview: NSWindow?

    init(box: Toolbox) { self.box = box }

    func start() {
        guard observer == nil else { return }
        remember(NSWorkspace.shared.frontmostApplication)
        observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { self?.remember(app); self?.updateDimmers() }
        }
        // Not the activation: hiding the app in front makes macOS activate the next one, which is about to be hidden, too.
        unhides = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didUnhideApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { self?.returned(to: app) }
        }
    }
    private func remember(_ app: NSRunningApplication?) {
        if let app, app.processIdentifier != getpid(), app.activationPolicy == .regular { lastApp = app }
    }
    func stop() {
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        if let unhides { NSWorkspace.shared.notificationCenter.removeObserver(unhides) }
        observer = nil; unhides = nil; setFocusing(false); setSnapping(false)
        hidOwnWindow = false
        if showingDesktop { toggleDesktop() }
    }

    // MARK: Placing windows

    static var mainHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

    func place(_ region: WindowRegion) {
        box.notice = nil
        guard AXIsProcessTrusted() else { box.report("Pencereleri yerleştirmek için Erişilebilirlik izni gerekiyor.", accessibility: true); return }
        let front = NSWorkspace.shared.frontmostApplication
        guard let app = front?.processIdentifier == getpid() ? lastApp : front, !app.isTerminated,
              let window = Self.focusedWindow(of: app.processIdentifier), let frame = Self.frame(of: window) else {
            box.report("Yerleştirilecek bir pencere bulunamadı."); return
        }
        let screens = NSScreen.screens.map { (screen: $0, frame: WindowRegion.flip($0.frame, mainHeight: Self.mainHeight)) }
        guard let screen = screens.max(by: { Self.overlap($0.frame, frame) < Self.overlap($1.frame, frame) })?.screen else { return }
        move(window, to: region, on: screen, size: frame.size)
    }
    private func move(_ window: AXUIElement, to region: WindowRegion, on screen: NSScreen, size: CGSize) {
        let area = WindowRegion.flip(screen.visibleFrame, mainHeight: Self.mainHeight)
        guard Self.setFrame(region.frame(in: area, window: size), of: window) else { box.report("Bu pencere taşınamıyor."); return }
        if let real = Self.frame(of: window) {
            let origin = WindowRegion.origin(of: real, inside: area)
            if origin != real.origin { Self.setOrigin(origin, of: window) }
        }
    }
    private static func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat { let common = a.intersection(b); return common.isNull ? 0 : common.width * common.height }

    static func focusedWindow(of pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1)
        for attribute in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            var value: CFTypeRef?
            if AXUIElementCopyAttributeValue(app, attribute as CFString, &value) == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID() { return whole(value as! AXUIElement) }
        }
        return nil
    }
    /// An open sheet has the focus, but only the window it hangs on can be moved.
    private static func whole(_ element: AXUIElement) -> AXUIElement {
        var window = element
        for _ in 0..<4 {
            var role: CFTypeRef?, parent: CFTypeRef?
            guard AXUIElementCopyAttributeValue(window, kAXRoleAttribute as CFString, &role) == .success, role as? String != kAXWindowRole,
                  AXUIElementCopyAttributeValue(window, kAXParentAttribute as CFString, &parent) == .success, let parent, CFGetTypeID(parent) == AXUIElementGetTypeID() else { return window }
            var above: CFTypeRef?
            // The parent of a window is its app.
            guard AXUIElementCopyAttributeValue(parent as! AXUIElement, kAXRoleAttribute as CFString, &above) == .success, above as? String != kAXApplicationRole else { return window }
            window = parent as! AXUIElement
        }
        return window
    }
    static func frame(of window: AXUIElement) -> CGRect? {
        var position: CFTypeRef?, size: CFTypeRef?, point = CGPoint.zero, extent = CGSize.zero
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &position) == .success, let position, CFGetTypeID(position) == AXValueGetTypeID(),
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &size) == .success, let size, CFGetTypeID(size) == AXValueGetTypeID(),
              AXValueGetValue(position as! AXValue, .cgPoint, &point), AXValueGetValue(size as! AXValue, .cgSize, &extent) else { return nil }
        return CGRect(origin: point, size: extent)
    }
    @discardableResult static func setFrame(_ frame: CGRect, of window: AXUIElement) -> Bool {
        var size = frame.size
        guard let extent = AXValueCreate(.cgSize, &size) else { return false }
        // A window that is too large for its place is pushed back by macOS: size, place, then size again.
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, extent)
        let moved = setOrigin(frame.origin, of: window)
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, extent)
        return moved
    }
    @discardableResult private static func setOrigin(_ origin: CGPoint, of window: AXUIElement) -> Bool {
        var origin = origin
        guard let position = AXValueCreate(.cgPoint, &origin) else { return false }
        return AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, position) == .success
    }

    // MARK: Dragging to an edge

    func setSnapping(_ on: Bool) {
        monitors.forEach(NSEvent.removeMonitor); monitors.removeAll(); endDrag()
        guard on else { return }
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp], handler: { [weak self] event in
            MainActor.assumeIsolated { self?.mouse(event.type) }
        }) { monitors.append(monitor) }
    }
    private func mouse(_ type: NSEvent.EventType) {
        switch type {
        case .leftMouseDown: endDrag()
        case .leftMouseDragged:
            if !dragStarted {
                dragStarted = true
                if let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid(), AXIsProcessTrusted(),
                   let window = Self.focusedWindow(of: app.processIdentifier), let frame = Self.frame(of: window) { drag = (window, frame) }
            }
            guard drag != nil else { return }
            showPreview(snapTarget())
        default:
            // A selection or a scroll bar dragged to the edge moves no window.
            if let drag, let target = snapTarget(), let frame = Self.frame(of: drag.window), Self.moved(frame, from: drag.frame) {
                move(drag.window, to: target.region, on: target.screen, size: frame.size)
            }
            endDrag()
        }
    }
    /// Pulling the left or upper border changes the place as well, but the opposite border stays: a resize.
    /// A window that macOS gives its earlier size back when it leaves a tile moves on both sides.
    static func moved(_ frame: CGRect, from start: CGRect) -> Bool {
        func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 2 }
        guard frame.origin != start.origin else { return false }
        if near(frame.width, start.width), near(frame.height, start.height) { return true }
        return !((near(frame.minX, start.minX) || near(frame.maxX, start.maxX)) && (near(frame.minY, start.minY) || near(frame.maxY, start.maxY)))
    }
    private func snapTarget() -> (region: WindowRegion, screen: NSScreen)? {
        let pointer = NSEvent.mouseLocation
        guard let screen = NSScreen.containing(pointer),
              let region = WindowRegion.snap(pointer: CGPoint(x: pointer.x, y: Self.mainHeight - pointer.y), screen: WindowRegion.flip(screen.frame, mainHeight: Self.mainHeight)) else { return nil }
        return (region, screen)
    }
    private func showPreview(_ target: (region: WindowRegion, screen: NSScreen)?) {
        guard let target, let drag, let frame = Self.frame(of: drag.window), Self.moved(frame, from: drag.frame) else { preview?.orderOut(nil); preview = nil; return }
        let area = target.region.frame(in: WindowRegion.flip(target.screen.visibleFrame, mainHeight: Self.mainHeight), window: frame.size)
        let window = preview ?? Self.overlay(level: .floating)
        window.contentView?.wantsLayer = true
        window.contentView?.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.25).cgColor
        window.contentView?.layer?.cornerRadius = 10
        window.setFrame(WindowRegion.flip(area, mainHeight: Self.mainHeight).insetBy(dx: 6, dy: 6), display: true)
        window.orderFrontRegardless(); preview = window
    }
    private func endDrag() { drag = nil; dragStarted = false; preview?.orderOut(nil); preview = nil }

    private static func overlay(level: NSWindow.Level) -> NSWindow {
        let window = NSWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.isOpaque = false; window.backgroundColor = .clear; window.hasShadow = false
        window.ignoresMouseEvents = true; window.level = level; window.animationBehavior = .none
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        return window
    }

    // MARK: Focus on window

    func setFocusing(_ on: Bool) {
        guard on != focusing else { return }
        focusing = on; focused = 0; stuck = []; settling = false
        focusTimer?.invalidate(); focusTimer = nil
        dimmers.forEach { $0.orderOut(nil) }; dimmers.removeAll()
        guard on else { return }
        updateDimmers()
        // Switching between two windows of one app is announced by nobody.
        let timer = Timer(timeInterval: 0.3, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.updateDimmers() } }
        timer.tolerance = 0.1; RunLoop.main.add(timer, forMode: .common); focusTimer = timer
    }
    func updateDimmers(force: Bool = false) {
        guard focusing else { return }
        let screens = NSScreen.screens, order = Self.windows()
        guard let front = Self.frontWindow(in: order) else { dimmers.forEach { $0.orderOut(nil) }; focused = 0; return }
        let changed = dimmers.count != screens.count || zip(dimmers, screens).contains { $0.frame != $1.frame }
        // "Bring All to Front" puts the other windows of an app between the one in use and the dimming.
        let between = Self.between(front, and: Set(dimmers.map { CGWindowID(max(0, $0.windowNumber)) }), in: order.map(\.number))
        if settling, front == focused { stuck = between; settling = false }
        guard front != focused || changed || force || !between.isEmpty && between != stuck else { return }
        if changed {
            dimmers.forEach { $0.orderOut(nil) }
            dimmers = screens.map { screen in
                let window = Self.overlay(level: .normal)
                window.setFrame(screen.frame, display: false)
                return window
            }
        }
        focused = front; settling = true
        for window in dimmers {
            window.backgroundColor = NSColor.black.withAlphaComponent(box.settings.focusDim)
            window.order(.below, relativeTo: Int(front))
        }
    }
    /// The ordinary windows on the screen, the front one first. Only numbers, owners and places are read, which needs no permission.
    private static func windows() -> [(number: CGWindowID, pid: pid_t)] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { info in
            guard info[kCGWindowLayer as String] as? Int == 0, let number = info[kCGWindowNumber as String] as? CGWindowID, let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  let bounds = (info[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) }), bounds.width > 60, bounds.height > 60 else { return nil }
            return (number, pid)
        }
    }
    /// The frontmost window of the app in use.
    private static func frontWindow(in windows: [(number: CGWindowID, pid: pid_t)]) -> CGWindowID? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        // Our own dimming windows lie on this level, too.
        return windows.first { window in window.pid == pid && (pid != getpid() || NSApp.windows.contains { $0.windowNumber == Int(window.number) && $0.styleMask.contains(.titled) }) }?.number
    }
    /// What lies behind the window in use and still in front of the last dimming one; nothing where none of them is on the screen.
    static func between(_ front: CGWindowID, and dimmers: Set<CGWindowID>, in order: [CGWindowID]) -> [CGWindowID] {
        guard let start = order.firstIndex(of: front), let end = order.lastIndex(where: dimmers.contains), end > start else { return [] }
        return order[(start + 1)..<end].filter { !dimmers.contains($0) }
    }

    // MARK: Show desktop

    /// Going back to work through the Dock ends it; the others stay hidden, as macOS leaves them.
    private func returned(to app: NSRunningApplication?) {
        // A click on the desktop brings the Finder back, but the desktop is just what the user wants then.
        guard showingDesktop, let app, app.activationPolicy == .regular, app.processIdentifier != getpid(), app.bundleIdentifier != Self.finder else { return }
        hiddenApps.removeAll(); hidOwnWindow = false; showingDesktop = false; box.refreshSwitches()
    }
    private static let finder = "com.apple.finder"

    func toggleDesktop() {
        if showingDesktop {
            for app in hiddenApps where !app.isTerminated { app.unhide() }
            hiddenApps.removeAll(); showingDesktop = false
            if hidOwnWindow { hidOwnWindow = false; box.showWindow?() }
            return
        }
        hiddenApps = openApps()
        hiddenApps.forEach { $0.hide() }
        showingDesktop = true
        hidOwnWindow = box.hideWindow?() ?? false; box.windowClosed()
    }
}
