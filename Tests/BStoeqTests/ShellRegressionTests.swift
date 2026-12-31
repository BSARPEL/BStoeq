import XCTest
import AppKit
import BStoeqCore
import BStoeqRuntime
@testable import BStoeq

final class ShellRegressionTests: XCTestCase {
    /// In menu-bar mode the menu of a revealed icon belongs to another process and
    /// hangs below the menu bar, so neither the panel nor the pointer test sees it.
    func testAutoHideWaitsWhileARevealedIconHasItsMenuOpen() throws {
        try MainActor.assumeIsolated {
            let fixture = try ShellFixture()
            defer { fixture.cleanUp() }
            let model = fixture.model
            var menuOpen = true
            var asked: [Set<String>] = []
            model.menuOpenInApps = { asked.append($0); return menuOpen }
            model.toggle()
            XCTAssertTrue(model.expanded)
            XCTAssertEqual(model.revealedIDs, [fixture.hidden.id])
            RunLoop.main.run(until: Date().addingTimeInterval(1.6))
            XCTAssertTrue(model.expanded, "auto-hide hid an icon while its menu was open")
            // The pointer test comes first; it alone keeps the icons revealed while the user's pointer rests in the menu bar.
            guard !NSScreen.menuBarContains(NSEvent.mouseLocation), NSEvent.pressedMouseButtons == 0 else { return }
            XCTAssertEqual(asked.last, [fixture.hidden.id])
            menuOpen = false
            RunLoop.main.run(until: Date().addingTimeInterval(1.3))
            XCTAssertFalse(model.expanded, "auto-hide must resume once the menu closes")
        }
    }

    func testOutsideClickKeepsIconsWhileARevealedIconHasItsMenuOpen() throws {
        try MainActor.assumeIsolated {
            let fixture = try ShellFixture()
            defer { fixture.cleanUp() }
            let model = fixture.model
            var menuOpen = true
            model.menuOpenInApps = { _ in menuOpen }
            model.toggle()
            guard NSEvent.pressedMouseButtons == 0 else { return }
            model.outsideClick()
            RunLoop.main.run(until: Date().addingTimeInterval(0.6))
            XCTAssertTrue(model.expanded, "a click inside a revealed icon's popover hid that icon")
            menuOpen = false
            model.outsideClick()
            RunLoop.main.run(until: Date().addingTimeInterval(0.6))
            XCTAssertFalse(model.expanded)
        }
    }

    func testNothingCountsAsRevealedWhileCollapsedOrShowingEverything() throws {
        try MainActor.assumeIsolated {
            let fixture = try ShellFixture()
            defer { fixture.cleanUp() }
            let model = fixture.model
            XCTAssertTrue(model.revealedIDs.isEmpty)
            model.toggle()
            XCTAssertFalse(model.revealedIDs.contains(fixture.alwaysHidden.id))
            model.revealEverything()
            XCTAssertTrue(model.revealedIDs.isEmpty)
        }
    }

    func testProbeTellsAMenuFromTheStatusItemItself() {
        let screens = [CGRect(x: 0, y: 0, width: 1512, height: 982), CGRect(x: -1920, y: -98, width: 1920, height: 1080)]
        let status = Int(CGWindowLevelForKey(.statusWindow)), menu = Int(CGWindowLevelForKey(.popUpMenuWindow))
        func open(_ window: RevealedMenuProbe.Window, pids: Set<pid_t> = [42]) -> Bool {
            RevealedMenuProbe.menuOpen([window], pids: pids, screens: screens)
        }
        // The status item spans the menu bar from its top edge, also with a notch.
        XCTAssertFalse(open(.init(pid: 42, layer: status, bounds: CGRect(x: 900, y: 0, width: 30, height: 24), alpha: 1)))
        XCTAssertFalse(open(.init(pid: 42, layer: status, bounds: CGRect(x: 900, y: 0, width: 30, height: 37), alpha: 1)))
        // Its menu and its popover hang below the bar, also on a display left of and above the primary one.
        XCTAssertTrue(open(.init(pid: 42, layer: menu, bounds: CGRect(x: 890, y: 24, width: 220, height: 40), alpha: 1)))
        XCTAssertTrue(open(.init(pid: 42, layer: status, bounds: CGRect(x: 800, y: 30, width: 320, height: 400), alpha: 1)))
        XCTAssertTrue(open(.init(pid: 42, layer: menu, bounds: CGRect(x: -600, y: -74, width: 220, height: 300), alpha: 1)))
        // Not a menu: another app, an ordinary window, a faded-out window, a window far from the bar.
        XCTAssertFalse(open(.init(pid: 7, layer: menu, bounds: CGRect(x: 890, y: 24, width: 220, height: 300), alpha: 1)))
        XCTAssertFalse(open(.init(pid: 42, layer: 0, bounds: CGRect(x: 100, y: 30, width: 800, height: 600), alpha: 1)))
        XCTAssertFalse(open(.init(pid: 42, layer: menu, bounds: CGRect(x: 890, y: 24, width: 220, height: 300), alpha: 0)))
        XCTAssertFalse(open(.init(pid: 42, layer: status, bounds: CGRect(x: 600, y: 500, width: 300, height: 200), alpha: 1)))
        XCTAssertFalse(open(.init(pid: 42, layer: menu, bounds: CGRect(x: 890, y: 24, width: 220, height: 300), alpha: 1), pids: []))
    }

    /// Screen dimmers, cursor highlighters and notch panels of a revealed app stay on screen as long
    /// as it runs; taken for a menu, they kept the icons revealed until the user hid them by hand.
    func testAnOverlayOrAPanelOfARevealedAppIsNotAnOpenMenu() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let item = RevealedMenuProbe.Window(pid: 42, layer: Int(CGWindowLevelForKey(.statusWindow)),
                                            bounds: CGRect(x: 1100, y: 0, width: 30, height: 37), alpha: 1)
        for key in [CGWindowLevelKey.statusWindow, .overlayWindow, .screenSaverWindow, .assistiveTechHighWindow] {
            let layer = Int(CGWindowLevelForKey(key))
            for bounds in [screen, CGRect(x: 0, y: 37, width: 1512, height: 945)] {
                let overlay = RevealedMenuProbe.Window(pid: 42, layer: layer, bounds: bounds, alpha: 1)
                XCTAssertFalse(RevealedMenuProbe.menuOpen([item, overlay], pids: [42], screens: [screen]), "level \(layer) \(bounds)")
                XCTAssertFalse(RevealedMenuProbe.menuOpen([overlay], pids: [42], screens: [screen]), "level \(layer) \(bounds), no icon listed")
            }
        }
        // A panel hanging from the notch, far from the app's icon; a menu under that icon still counts.
        let hud = RevealedMenuProbe.Window(pid: 42, layer: Int(CGWindowLevelForKey(.statusWindow)),
                                           bounds: CGRect(x: 606, y: 0, width: 300, height: 120), alpha: 1)
        XCTAssertFalse(RevealedMenuProbe.menuOpen([item, hud], pids: [42], screens: [screen]), "notch panel")
        let menu = RevealedMenuProbe.Window(pid: 42, layer: Int(CGWindowLevelForKey(.popUpMenuWindow)),
                                            bounds: CGRect(x: 1090, y: 37, width: 240, height: 300), alpha: 1)
        XCTAssertTrue(RevealedMenuProbe.menuOpen([item, hud, menu], pids: [42], screens: [screen]))
    }

    /// What was on screen when the icons were revealed cannot be a menu opened from them.
    func testAWindowAlreadyThereAtTheRevealIsNotAnOpenMenu() throws {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let panel = RevealedMenuProbe.Window(pid: 42, layer: Int(CGWindowLevelForKey(.popUpMenuWindow)),
                                             bounds: CGRect(x: 890, y: 24, width: 220, height: 300), alpha: 1, number: 7)
        XCTAssertTrue(RevealedMenuProbe.menuOpen([panel], pids: [42], screens: [screen]))
        XCTAssertFalse(RevealedMenuProbe.menuOpen([panel], pids: [42], screens: [screen], ignoring: [7]))
        var later = panel; later.number = 8
        XCTAssertTrue(RevealedMenuProbe.menuOpen([panel, later], pids: [42], screens: [screen], ignoring: [7]))

        try MainActor.assumeIsolated {
            let fixture = try ShellFixture()
            defer { fixture.cleanUp() }
            var reveals = 0
            fixture.model.onReveal = { reveals += 1 }
            fixture.model.toggle()
            XCTAssertEqual(reveals, 1, "The reveal took no note of the windows on screen")
            fixture.model.toggle()
            XCTAssertEqual(reveals, 1, "Hiding is no reveal")
        }
    }
}

@MainActor private final class ShellFixture {
    let suite = NSTemporaryDirectory() + "local.barlet.shell-tests.\(UUID().uuidString)"
    let defaults: UserDefaults
    let model: AppModel
    let hidden = BarApp(id: "local.barlet.shell.hidden", name: "Hidden", icon: nil, running: true)
    let alwaysHidden = BarApp(id: "local.barlet.shell.always-hidden", name: "Always hidden", icon: nil, running: true)

    init() throws {
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        model = AppModel(defaults: defaults, engine: MenuBarEngine(backend: ShellBackend()))
        model.update { $0.revealMode = .menuBar; $0.autoHide = true; $0.autoHideDelay = 1; $0.hideOnOutsideClick = true }
        model.start()
        model.reconcileApps([hidden, alwaysHidden])
        model.assign(hidden.id, to: .hidden)
        model.assign(alwaysHidden.id, to: .alwaysHidden)
    }

    func cleanUp() {
        model.stop()
        defaults.removePersistentDomain(forName: suite)
    }
}

@MainActor private final class ShellBackend: MenuBarBackend {
    let available = true
    func activate(allowed: Set<String>, completion: @escaping (String?) -> Void) -> AnyObject? { NSObject() }
    func invalidate(_ token: AnyObject) {}
}
