import AppKit
import BStoeqCore
import Carbon
import SwiftUI
import XCTest
@testable import BStoeq

/// The parts of the toolbox that deal with windows, and BStoeq's own window around it.
final class WindowToolTests: ToolboxTestCase {
    func testWhatLiesBetweenTheWindowInUseAndTheDimming() {
        // 1 is in use, 8 and 9 are the dimming.
        XCTAssertEqual(WindowTools.between(1, and: [8, 9], in: [1, 8, 9, 2, 3]), []); XCTAssertEqual(WindowTools.between(1, and: [8, 9], in: [1, 2, 3, 8, 9, 4]), [2, 3])
        XCTAssertEqual(WindowTools.between(1, and: [8, 9], in: [1, 8, 2, 9, 4]), [2]); XCTAssertEqual(WindowTools.between(1, and: [8, 9], in: [5, 1, 8, 9]), [], "in front of it is not between")
        XCTAssertEqual(WindowTools.between(1, and: [8, 9], in: [1, 2, 3]), [], "no dimming on this desktop"); XCTAssertEqual(WindowTools.between(1, and: [8, 9], in: [8, 9, 1, 2]), []); XCTAssertEqual(WindowTools.between(7, and: [8], in: [1, 8]), [])
    }
    /// Nothing is hidden here: the list of the open apps is empty.
    func testTheDesktopTakesTheOwnWindowAwayAndBringsItBack() throws {
        var hidden = 0, shown = 0
        box.windows.openApps = { [] }; box.hideWindow = { hidden += 1; return true }; box.showWindow = { shown += 1 }; box.windows.start()
        box.toggle(.showDesktop); XCTAssertTrue(box.on.contains(.showDesktop)); XCTAssertEqual([hidden, shown], [1, 0]); box.toggle(.showDesktop); XCTAssertFalse(box.on.contains(.showDesktop)); XCTAssertEqual([hidden, shown], [1, 1])
        box.hideWindow = { false }; box.toggle(.showDesktop); box.toggle(.showDesktop); XCTAssertEqual(shown, 1, "it was not open")
        // An app comes back, whether the tool had hidden it or the user did so before.
        let apps = NSWorkspace.shared.runningApplications, app = try XCTUnwrap(apps.first { $0.activationPolicy == .regular && $0.bundleIdentifier != "com.apple.finder" && $0.processIdentifier != getpid() })
        func comeBack(_ app: NSRunningApplication) { NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didUnhideApplicationNotification, object: NSWorkspace.shared, userInfo: [NSWorkspace.applicationUserInfoKey: app]) }
        box.hideWindow = { true }; box.toggle(.showDesktop)
        if let finder = apps.first(where: { $0.bundleIdentifier == "com.apple.finder" }) { comeBack(finder); XCTAssertTrue(box.on.contains(.showDesktop), "a click on the desktop") }
        comeBack(app); XCTAssertFalse(box.on.contains(.showDesktop)); XCTAssertEqual(shown, 1)
        box.toggle(.showDesktop); box.windows.stop(); XCTAssertFalse(box.windows.showingDesktop); XCTAssertEqual(shown, 1, "BStoeq quits")
    }
    func testKeysAreCalledWhatTheKeyboardPrints() throws {
        let sources = TISCreateInputSourceList([kTISPropertyInputSourceType: kTISTypeKeyboardLayout] as CFDictionary, true).takeRetainedValue() as? [TISInputSource] ?? []
        func letter(_ code: UInt32, _ id: String) throws -> String? {
            let source = try XCTUnwrap(sources.first { TISGetInputSourceProperty($0, kTISPropertyInputSourceID).map { Unmanaged<CFString>.fromOpaque($0).takeUnretainedValue() as String } == "com.apple.keylayout." + id }, id)
            return KeyName.letter(code, on: source)
        }
        for region in WindowRegion.allCases where region.key.label.first?.isLetter == true { XCTAssertEqual(try letter(region.key.code, "US"), region.key.label) }
        XCTAssertEqual(try letter(34, "Turkish-QWERTY-PC"), "I", "the dotless one"); XCTAssertEqual(try letter(40, "Turkish-Standard"), "M"); XCTAssertEqual(try letter(9, "French"), "V"); XCTAssertEqual(try letter(14, "Dvorak"), ".")
        XCTAssertEqual(KeyName.letter((123, "←")), "←"); XCTAssertEqual(KeyName.letter((36, "↩")), "↩")
    }
    func testOneProblemIsOneCard() async throws {
        box.start(); box.windowVisible = { false }
        for _ in 0..<5 { box.report("Bu pencere taşınamıyor.") }
        try await wait("the card") { !self.box.time.alerts.isEmpty }; try await Task.sleep(nanoseconds: 200_000_000); XCTAssertEqual(box.time.alerts.count, 1)
        box.report("Kablosuz donanım bulunamadı."); try await wait("another problem") { self.box.time.alerts.count == 2 }
        // Two alarms with the same name both ring.
        for _ in 0..<2 { box.time.raise(ToolAlert(symbol: "alarm", titleKey: "Alarm", sound: "Glass")) }; XCTAssertEqual(box.time.alerts.count, 4)
    }
    func testAnAttemptForgetsTheProblemBefore() throws {
        try XCTSkipIf(AXIsProcessTrusted(), "would move a window")
        box.start(); box.settings.windowSnapping = true; XCTAssertEqual(box.notice?.pane, "Privacy_Accessibility", "a switch that cannot work says so"); box.notice = nil; box.settings.windowSnapping = false; XCTAssertNil(box.notice)
        box.say("Kopyalandı"); box.windows.place(.leftHalf); XCTAssertEqual(box.notice?.message.key, "Pencereleri yerleştirmek için Erişilebilirlik izni gerekiyor.")
    }
    func testFavoritesAreForEveryTool() { box.settings.favorites = []; box.toggleFavorite(.lockScreen); box.toggleFavorite(.timer); XCTAssertEqual(box.settings.favorites, [.lockScreen, .timer]); box.toggleFavorite(.lockScreen); XCTAssertEqual(box.settings.favorites, [.timer]) }
}

final class ToolTileTests: XCTestCase {
    /// Two lines are all a card has, and it can be as narrow as 228 points.
    @MainActor func testDescriptionsFitTheirCards() {
        for language in [AppLanguage.turkish, .english, .german] {
            let localizer = Localizer(language: language)
            for tool in ToolKind.allCases {
                let text = NSTextStorage(string: localizer.text(tool.detailKey), attributes: [.font: NSFont.systemFont(ofSize: 10)]), layout = NSLayoutManager()
                let area = NSTextContainer(size: NSSize(width: 228 - 24 - 34 - 11 - (tool.hasOptions ? 16 : 0), height: 1000)); area.lineFragmentPadding = 0; layout.addTextContainer(area); text.addLayoutManager(layout)
                var lines = 0, index = 0, range = NSRange()
                while index < layout.numberOfGlyphs { _ = layout.lineFragmentRect(forGlyphAt: index, effectiveRange: &range); index = NSMaxRange(range); lines += 1 }
                XCTAssertLessThanOrEqual(lines, 2, "\(tool.rawValue), \(language.rawValue): \(text.string)")
            }
        }
    }
}

final class SettingsWindowTests: XCTestCase {
    @MainActor func testEveryPageStartsAtItsTop() async throws {
        _ = NSApplication.shared
        let suite = NSTemporaryDirectory() + "local.barlet.tests." + UUID().uuidString, defaults = try XCTUnwrap(UserDefaults(suiteName: suite)); defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(defaults: defaults); model.selection = "toolbox"
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1060, height: 800), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.alphaValue = 0; window.ignoresMouseEvents = true; window.contentView = NSHostingView(rootView: SettingsView(model: model)); window.orderFrontRegardless(); defer { window.close() }
        func scrollView(_ view: NSView?) -> NSScrollView? { (view as? NSScrollView) ?? view?.subviews.lazy.compactMap(scrollView).first }
        func settle() async throws { try await Task.sleep(nanoseconds: 350_000_000) }
        /// Stays there, too: a page that is still being built must not push it away again.
        func arrives(_ y: CGFloat, _ what: String) async throws {
            let end = Date().addingTimeInterval(10); while abs(offset() - y) > 1, Date() < end { try await Task.sleep(nanoseconds: 20_000_000) }
            XCTAssertEqual(offset(), y, accuracy: 1, what); try await settle(); XCTAssertEqual(offset(), y, accuracy: 1, what)
        }
        try await settle(); let scroll = try XCTUnwrap(scrollView(window.contentView)), top = scroll.contentView.bounds.minY
        func offset() -> CGFloat { scroll.contentView.bounds.minY - top }
        func move(_ y: CGFloat) async throws { scroll.contentView.scroll(to: NSPoint(x: 0, y: top + y)); scroll.reflectScrolledClipView(scroll.contentView); try await settle(); XCTAssertEqual(offset(), y, accuracy: 1) }
        try await move(900); model.toolbox.page = .resolution; try await arrives(0, "a tool")
        model.toolbox.page = nil; try await arrives(900, "back where the tile is")
        model.selection = "converter"; try await arrives(0, "another page")
        model.selection = "climate"; try await arrives(0, "the page of the temperatures")
    }
    /// The tile that a message answers can be far down on its page.
    @MainActor func testAMessageIsSeenWhereverThePageStands() async throws {
        let suite = NSTemporaryDirectory() + "local.barlet.tests." + UUID().uuidString, defaults = try XCTUnwrap(UserDefaults(suiteName: suite)); defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(defaults: defaults), box = model.toolbox; model.update { $0.language = .english }
        for page in ["toolbox", "climate"] {
            model.selection = page; let window = ClickableWindow(SettingsView(model: model), width: 1060, height: 800); defer { window.close() }
            try await Task.sleep(nanoseconds: 350_000_000); let scroll = try XCTUnwrap(window.parts(NSScrollView.self).max { $0.frame.width < $1.frame.width })
            scroll.contentView.scroll(to: NSPoint(x: 0, y: scroll.contentView.bounds.minY + 400)); scroll.reflectScrolledClipView(scroll.contentView)
            box.report("Görsel okunamadı."); try await Task.sleep(nanoseconds: 200_000_000); XCTAssertEqual(window.texts.filter { $0 == "The picture could not be read." }.count, 1, page)
            try await window.click("Close"); XCTAssertNil(box.notice, "the message on the page \(page) is out of reach")
        }
        model.selection = "general"; box.report("Görsel okunamadı."); let window = ClickableWindow(SettingsView(model: model), width: 1060, height: 800); defer { window.close() }
        try await Task.sleep(nanoseconds: 200_000_000); XCTAssertFalse(window.texts.contains("The picture could not be read."))
    }
}
