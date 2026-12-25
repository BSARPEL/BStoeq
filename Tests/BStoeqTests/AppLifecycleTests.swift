import XCTest
import AppKit
import ServiceManagement
import ArchiveCore
import BStoeqCore
@testable import BStoeq

final class AppLifecycleTests: XCTestCase {
    func testQuitAndRelaunchUpdateLivePanelWithoutLosingSavedRule() async throws {
        try await MainActor.run {
            let suite = NSTemporaryDirectory() + "local.barlet.tests.\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let model = AppModel(defaults: defaults)
            let app = BarApp(id: "local.barlet.lifecycle-fixture", name: "Fixture", icon: nil, running: true)
            model.reconcileApps([app])
            model.assign(app.id, to: .hidden)
            let saved = model.preferences
            model.expanded = true
            var counts: [Int] = []
            model.onChange = { counts.append(model.panelApps.count) }

            model.reconcileApps([])
            XCTAssertTrue(model.panelApps.isEmpty)
            XCTAssertTrue(model.panelPresented)
            XCTAssertEqual(model.availableApps.first?.running, false)
            XCTAssertEqual(model.availableApps.first?.name, "Fixture")
            XCTAssertEqual(model.preferences, saved)

            model.reconcileApps([app])
            XCTAssertEqual(model.panelApps.map(\.id), [app.id])
            XCTAssertEqual(model.availableApps.first?.running, true)
            XCTAssertEqual(counts, [0, 1])
            XCTAssertEqual(AppModel(defaults: defaults).preferences, saved)
        }
    }

    /// The sleep timer has warned a minute before, and nobody is there to answer.
    @MainActor func testBStoeqDoesNotHoldUpTheShutdownItAskedFor() async throws {
        let suite = NSTemporaryDirectory() + "local.barlet.tests.\(UUID().uuidString)", defaults = try XCTUnwrap(UserDefaults(suiteName: suite)); defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(defaults: defaults), app = AppDelegate(model: model), box = model.toolbox; var questions = 0, replies: [Bool] = []
        app.ask = { _ in questions += 1; return .alertSecondButtonReturn }; app.reply = { replies.append($0) }
        XCTAssertEqual(app.applicationShouldTerminate(NSApplication.shared), .terminateNow); XCTAssertEqual(questions, 0)
        let control = JobControl(); box.vaultJob = (control, Task { while (try? control.check()) != nil { try? await Task.sleep(nanoseconds: 5_000_000) } })
        for (asked, answer) in [(nil, NSApplication.TerminateReply.terminateCancel), (Date(timeIntervalSinceNow: -300), .terminateCancel), (Date(), .terminateLater)] {
            questions = 0; box.time.askedToShutDown = asked
            XCTAssertEqual(app.applicationShouldTerminate(NSApplication.shared), answer); XCTAssertEqual(questions, answer == .terminateCancel ? 1 : 0)
        }
        for _ in 0..<200 where replies.isEmpty { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(replies, [true]); XCTAssertThrowsError(try control.check(), "the unfinished file would stay behind")
    }

    func testQuittingSelectedAppDismissesMenuAndRejectsStaleClick() async throws {
        try await MainActor.run {
            let suite = NSTemporaryDirectory() + "local.barlet.tests.\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let model = AppModel(defaults: defaults)
            let app = BarApp(id: "local.barlet.lifecycle-fixture", name: "Fixture", icon: nil, running: true)
            model.reconcileApps([app])
            model.assign(app.id, to: .hidden)
            model.selectPanelApp(app, revealOnly: true)
            XCTAssertEqual(model.selectedMenuAppID, app.id)
            var cancelled = false
            model.cancelMenuOpening = { cancelled = true }

            model.reconcileApps([])
            XCTAssertNil(model.selectedMenuAppID)
            XCTAssertFalse(model.expanded)
            XCTAssertTrue(cancelled)
            XCTAssertEqual(model.visibility(app.id), .hidden)
            model.selectPanelApp(app, revealOnly: true)
            XCTAssertNil(model.selectedMenuAppID)
            XCTAssertFalse(model.expanded)
        }
    }

    func testBothPanelModesExcludeOfflineAndAlwaysHiddenApps() async throws {
        try await MainActor.run {
            let suite = NSTemporaryDirectory() + "local.barlet.tests.\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let model = AppModel(defaults: defaults)
            let apps = ["hidden", "offline", "secret", "visible"].map {
                BarApp(id: "local.barlet.test.\($0)", name: $0, icon: nil, running: true)
            }
            model.reconcileApps(apps)
            model.assign(apps[0].id, to: .hidden)
            model.assign(apps[1].id, to: .hidden)
            model.assign(apps[2].id, to: .alwaysHidden)
            model.reconcileApps(apps.filter { $0.name != "offline" })
            for mode in [RevealMode.bar, .list] {
                model.update { $0.revealMode = mode }
                XCTAssertEqual(model.panelApps.map(\.name), ["hidden"])
                XCTAssertEqual(model.hiddenIDs, Set([apps[0].id, apps[1].id, apps[2].id]))
                XCTAssertEqual(model.visibility(apps[1].id), .hidden)
            }
        }
    }

    private final class FakeLoginItem: LoginItemService {
        var status: SMAppService.Status
        var failure: Error?
        private(set) var settingsOpened = 0
        init(_ status: SMAppService.Status, failure: Error? = nil) { self.status = status; self.failure = failure }
        func register() throws { if let failure { throw failure }; status = .enabled }
        func unregister() throws { if let failure { throw failure }; status = .notRegistered }
        func openSettings() { settingsOpened += 1 }
    }

    @MainActor private func withModel(_ login: FakeLoginItem, _ check: (AppModel) -> Void) throws {
        let suite = NSTemporaryDirectory() + "local.barlet.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        check(AppModel(defaults: defaults, loginItem: login))
    }

    func testTheLoginSwitchLeadsToSystemSettingsWhenMacOSWantsApproval() async throws {
        let denied = NSError(domain: "SMAppServiceErrorDomain", code: 1)
        try await MainActor.run {
            // Turned off in System Settings: registering throws, and only the user can allow it there.
            let blocked = FakeLoginItem(.requiresApproval, failure: denied)
            try withModel(blocked) { model in
                XCTAssertTrue(model.loginNeedsApproval)
                model.setLogin(true)
                XCTAssertEqual(model.notice?.key, "Oturum açılışında başlatmak için Sistem Ayarları’nda BStoeq’e izin ver.")
                XCTAssertNil(model.error)
                XCTAssertEqual(blocked.settingsOpened, 1)
                XCTAssertFalse(model.loginEnabled)
                // Switching it off is no reason to open System Settings, whatever happens.
                model.notice = nil
                model.setLogin(false)
                XCTAssertNil(model.notice)
                XCTAssertNotNil(model.error)
                XCTAssertEqual(blocked.settingsOpened, 1)
            }
            // Any other failure is still an error.
            let broken = FakeLoginItem(.notRegistered, failure: denied)
            try withModel(broken) { model in
                model.setLogin(true)
                XCTAssertEqual(model.error?.key, "Başlangıç ayarı kaydedilemedi: %@")
                XCTAssertNil(model.notice)
                XCTAssertEqual(broken.settingsOpened, 0)
            }
            let working = FakeLoginItem(.notRegistered)
            try withModel(working) { model in
                model.setLogin(true)
                XCTAssertTrue(model.loginEnabled)
                model.setLogin(false)
                XCTAssertFalse(model.loginEnabled)
                XCTAssertNil(model.error); XCTAssertNil(model.notice)
                XCTAssertEqual(working.settingsOpened, 0)
            }
        }
    }

    func testQuittingWarnsAboutConversionsAndDownloads() throws {
        XCTAssertNil(AppDelegate.quitWarning(conversions: false, downloads: false))
        let both = [(true, false), (false, true), (true, true)].map { AppDelegate.quitWarning(conversions: $0.0, downloads: $0.1) }
        XCTAssertEqual(both.map { $0?.title }, ["Dönüştürme sürüyor", "İndirme sürüyor", "Dönüştürme ve indirme sürüyor"])
        for warning in try both.map({ try XCTUnwrap($0) }) {
            for key in [warning.title, warning.text] { XCTAssertNotNil(Localizer.catalog[key], key) }
        }
        XCTAssertEqual(both.map { $0?.text.contains("dönüştürme") }, [true, false, true])
        XCTAssertEqual(both.map { $0?.text.contains("indirme") }, [false, true, true])
    }

    func testASecondaryClickOnAClippedRowIsLeftAlone() async throws {
        await MainActor.run {
            _ = NSApplication.shared
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            // The list covers the lower half; what is above it belongs to something else, a search field say.
            let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
            let document = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 400))
            let row = SecondaryClickCapture.CaptureView(frame: NSRect(x: 0, y: 80, width: 200, height: 40))
            defer { row.stop(); window.close() }
            window.contentView?.addSubview(scroll)
            scroll.documentView = document; document.addSubview(row)
            scroll.contentView.scroll(to: .zero)
            var clicks = 0
            row.action = { clicks += 1 }
            @MainActor func click(_ y: CGFloat) {
                for type in [NSEvent.EventType.rightMouseDown, .rightMouseUp] {
                    guard let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: 100, y: y), modifierFlags: [],
                        timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return XCTFail() }
                    NSApp.sendEvent(event)
                }
            }
            XCTAssertTrue(row.bounds.contains(row.convert(NSPoint(x: 100, y: 110), from: nil)))
            click(110)
            XCTAssertEqual(clicks, 0)
            click(90)
            XCTAssertEqual(clicks, 1)
        }
    }
}
