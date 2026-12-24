import XCTest
import AppKit
import BStoeqCore
import ConvertCore
@testable import BStoeq

private final class AlwaysVisibleWindow: NSWindow {
    override var isVisible: Bool { true }
}

final class RegressionTests: XCTestCase {
    @MainActor private func makeModel() throws -> (AppModel, () -> Void) {
        let suite = NSTemporaryDirectory() + "local.barlet.regression-tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let model = AppModel(defaults: defaults)
        return (model, { model.stop(); defaults.removePersistentDomain(forName: suite) })
    }

    /// The status item's own window is always visible; only Settings may enable
    /// the periodic accessibility scans.
    func testOnlyTheSettingsWindowCountsAsVisibleSettings() async {
        await MainActor.run {
            let statusLike = AlwaysVisibleWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
            let settings = AlwaysVisibleWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
            settings.identifier = AppModel.settingsWindowID
            let closedSettings = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
            closedSettings.identifier = AppModel.settingsWindowID
            XCTAssertFalse(AppModel.settingsWindowVisible(in: []))
            XCTAssertFalse(AppModel.settingsWindowVisible(in: [statusLike]))
            XCTAssertFalse(AppModel.settingsWindowVisible(in: [statusLike, closedSettings]))
            XCTAssertTrue(AppModel.settingsWindowVisible(in: [statusLike, settings]))
        }
    }

    func testStartingASecondRecorderKeepsHotkeysSuspended() async {
        await MainActor.run {
            _ = NSApplication.shared
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.titled], backing: .buffered, defer: true)
            let first = RecorderButton(), second = RecorderButton()
            first.frame = NSRect(x: 0, y: 0, width: 100, height: 30)
            second.frame = NSRect(x: 120, y: 0, width: 100, height: 30)
            window.contentView?.addSubview(first); window.contentView?.addSubview(second)
            var recording: [Bool] = []
            let token = NotificationCenter.default.addObserver(forName: .barletRecordingChanged, object: nil, queue: nil) {
                recording.append($0.object as? Bool ?? false)
            }
            defer { NotificationCenter.default.removeObserver(token) }

            first.performClick(nil)
            XCTAssertEqual(recording, [true])
            second.performClick(nil)
            XCTAssertFalse(first.recording)
            XCTAssertTrue(second.recording)
            // The last announcement decides whether the global hotkeys are registered.
            XCTAssertEqual(recording, [true, false, true])
            XCTAssertTrue(window.makeFirstResponder(nil))
            XCTAssertFalse(second.recording)
            XCTAssertEqual(recording.last, false)
        }
    }

    func testClosingSettingsRestoresHotkeysWhileARecorderHasFocus() async {
        await MainActor.run {
            _ = NSApplication.shared
            let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            let recorder = RecorderButton()
            window.contentView?.addSubview(recorder)
            var changes: [Bool] = []
            let observer = NotificationCenter.default.addObserver(forName: .barletRecordingChanged, object: nil, queue: nil) {
                if let recording = $0.object as? Bool { changes.append(recording) }
            }
            defer { NotificationCenter.default.removeObserver(observer) }
            recorder.performClick(nil)
            XCTAssertTrue(recorder.recording)
            NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
            XCTAssertFalse(recorder.recording)
            recorder.performClick(nil)
            window.close()
            XCTAssertFalse(recorder.recording)
            XCTAssertEqual(changes, [true, false, true, false])
        }
    }

    func testFunctionAndNavigationKeysGetReadableLabels() async {
        await MainActor.run {
            XCTAssertEqual(RecorderButton.keyLabel(keyCode: 122, characters: "\u{F704}", space: "Boşluk"), "F1")
            XCTAssertEqual(RecorderButton.keyLabel(keyCode: 111, characters: "\u{F70F}", space: "Boşluk"), "F12")
            XCTAssertEqual(RecorderButton.keyLabel(keyCode: 49, characters: " ", space: "Leertaste"), "Leertaste")
            XCTAssertEqual(RecorderButton.keyLabel(keyCode: 11, characters: "b", space: "Boşluk"), "B")
            XCTAssertEqual(RecorderButton.keyLabel(keyCode: 123, characters: "\u{F702}", space: "Boşluk"), "←")
            // An unnamed key with an undrawable character falls back to its code.
            XCTAssertEqual(RecorderButton.keyLabel(keyCode: 114, characters: "\u{F746}", space: "Boşluk"), "#114")
            XCTAssertEqual(RecorderButton.keyLabel(keyCode: 10, characters: nil, space: "Boşluk"), "#10")
        }
    }

    func testOnlyHoverRevealsAreMarkedAsHover() async throws {
        try await MainActor.run {
            let (model, cleanUp) = try makeModel()
            defer { cleanUp() }
            model.update { $0.revealOnHover = true }
            model.revealFromHover()
            XCTAssertTrue(model.expanded)
            XCTAssertTrue(model.revealedByHover)
            model.hide()
            XCTAssertFalse(model.revealedByHover)
            model.toggle()
            XCTAssertTrue(model.expanded)
            XCTAssertFalse(model.revealedByHover)
            model.hide()
            model.revealFromHover()
            model.revealEverything()
            XCTAssertFalse(model.revealedByHover)
        }
    }

    func testNamesAreKeptOnlyForAppsWithASavedRule() async throws {
        try await MainActor.run {
            let (model, cleanUp) = try makeModel()
            defer { cleanUp() }
            let app = BarApp(id: "local.barlet.regression.fixture", name: "Fixture", icon: nil, running: true)
            model.reconcileApps([app])
            model.assign(app.id, to: .hidden)
            XCTAssertEqual(model.preferences.names, [app.id: "Fixture"])
            model.assign(app.id, to: .visible)
            XCTAssertTrue(model.preferences.assignments.isEmpty)
            XCTAssertTrue(model.preferences.names.isEmpty)
        }
    }

    /// A sidebar row reacts over its whole width, not only on its icon and its title.
    @MainActor func testSidebarRowsReactOnTheirEmptyPart() async throws {
        let (model, done) = try makeModel()
        defer { done() }
        model.selection = "general"
        let page = ClickableWindow(SettingsView(model: model), width: 1060, height: 780)
        defer { page.close() }
        try await Task.sleep(nanoseconds: 500_000_000)
        // Down the right end of the column, from below the first row; the test stops well before Archives.
        var reached: [String] = []
        for y in stride(from: 152.0, through: 324, by: 9) {
            try await page.click(170, y)
            if model.selection != "general", reached.last != model.selection { reached.append(model.selection) }
        }
        XCTAssertEqual(reached, ["behavior", "shortcuts", "downloads", "converter", "disk"])
    }

    /// The three dots are a few points high; the tile around them is what one clicks.
    @MainActor func testAMenuBarIconIsChosenFromAnywhereOnItsTile() async throws {
        let (model, done) = try makeModel()
        defer { done() }
        model.selection = "general"
        model.update { $0.language = .turkish }
        let page = ClickableWindow(SettingsView(model: model), width: 1060, height: 780)
        defer { page.close() }
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertNotEqual(model.preferences.icon, "ellipsis")
        try await page.click(877, 446)
        XCTAssertEqual(model.preferences.icon, "ellipsis")
    }

    /// The row of a finished conversion gives way to its history entry while the page is open.
    @MainActor func testAFinishedConversionLeavesNoWaitingRow() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bstoeq-row-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("Tablo.csv")
        try Data("Ad;Tutar\nÇay;12,50\n".utf8).write(to: source)
        let suite = NSTemporaryDirectory() + "local.barlet.regression-tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let converter = ConverterManager(defaults: defaults, moveToTrash: { _ in })
        let model = AppModel(defaults: defaults, converter: converter)
        defer { model.stop() }
        model.selection = "converter"
        let page = ClickableWindow(SettingsView(model: model), width: 1060, height: 780)
        defer { page.close() }
        /// The icon of the first row under "recent conversions": arrows for a job, the file's own for a history entry.
        func icon(in page: ClickableWindow) throws -> Data { try XCTUnwrap(page.pixels(245, 396, 48, 50)) }
        func wait(_ done: () throws -> Bool) async throws -> Bool {
            for _ in 0..<100 { if try done() { return true }; try await Task.sleep(nanoseconds: 20_000_000) }
            return try done()
        }
        try await Task.sleep(nanoseconds: 500_000_000)
        let empty = try icon(in: page)
        converter.start([source], target: try XCTUnwrap(TargetCatalog.target(id: "xlsx")), origin: .page)
        XCTAssertNotEqual(try icon(in: page), empty)
        let finished = try await wait { converter.activities.allSatisfy { $0.phase == .finished } }
        XCTAssertTrue(finished)
        XCTAssertEqual(converter.history.count, 1)
        // The page opened anew shows the history entry; the page that was open all along has to look the same.
        let reopened = ClickableWindow(SettingsView(model: model), width: 1060, height: 780)
        defer { reopened.close() }
        try await Task.sleep(nanoseconds: 500_000_000)
        let same = try await wait { try icon(in: page) == icon(in: reopened) }
        XCTAssertTrue(same, "The finished job still shows its waiting row")
    }
}
