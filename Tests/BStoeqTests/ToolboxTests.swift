import AppKit
import AVFoundation
import CoreAudio
import ImageIO
import Network
import PDFKit
import SwiftUI
import WebKit
import XCTest
import ArchiveCore
import FanCore
@testable import BStoeq
@testable import BStoeqCore

/// Remembers what was asked for and touches nothing on this Mac.
@MainActor final class StandInSwitches: SystemSwitching {
    var log: [String] = []
    var fails = false
    private func act(_ text: String) throws { if fails { throw ToolError.message("Mac uyutulamadı.") }; log.append(text) }
    var awake = false
    func preventSleep(_ on: Bool) throws { try act("awake \(on)"); awake = on }
    var desktopHidden = false
    func setDesktopHidden(_ hidden: Bool) throws { try act("desktop \(hidden)"); desktopHidden = hidden }
    var hiddenFilesShown = false
    func setHiddenFilesShown(_ shown: Bool) async throws { try act("files \(shown)"); hiddenFilesShown = shown }
    var microphoneMuted = false
    func setMicrophoneMuted(_ muted: Bool) throws { if muted != microphoneMuted { try act("mute \(muted)") }; microphoneMuted = muted }
    var wifiOn: Bool? = true
    func setWiFi(_ on: Bool) throws { try act("wifi \(on)"); wifiOn = on }
    /// While it waits, macOS is still asking the user for the permission.
    var bluetooth: Bool? = false, bluetoothWaits = false
    var bluetoothOn: Bool? { get async { while bluetoothWaits { try? await Task.sleep(nanoseconds: 5_000_000) }; return bluetooth } }
    func setBluetooth(_ on: Bool) { log.append("bluetooth \(on)"); bluetooth = on }
    func lockScreen() throws { try act("lock") }
    func sleepNow() throws { try act("sleep") }
    var mayShutDown = true
    func canShutDown() async -> Bool { mayShutDown }
    func shutDown() throws { try act("shut down") }
    func runShortcut(_ name: String) async throws { try act("shortcut \(name)"); try await Task.sleep(nanoseconds: 20_000_000) }
    func shortcutNames() async -> [String] { ["Odak aç", "Odak kapat"] }
    func launchShortcut(_ name: String) { log.append("launch \(name)") }
    var onMicrophoneLive: ((_ others: String?) -> Void)?
    func recover() { log.append("recover") }
}
/// Microphones that exist only here: what each control says, by name. A stubborn one is switched on again at once.
@MainActor final class StandInMicrophones: MicrophoneAccess {
    var all: [Microphone] = [], mute: [String: Float] = [:], volume: [String: Float] = [:], stubborn: Set<String> = []
    var onChange: (() -> Void)?
    func value(_ control: Microphone.Control, of microphone: Microphone) -> Float? { control == .mute ? mute[microphone.uid] : volume[microphone.uid] }
    func set(_ control: Microphone.Control, of microphone: Microphone, to value: Float) -> Bool {
        if control == .mute { mute[microphone.uid] = stubborn.contains(microphone.uid) ? 0 : value } else { volume[microphone.uid] = value }
        return true
    }
    func plug(_ name: String, isDefault: Bool = false, combined: Bool = false, mute: Float? = nil, volume: Float? = nil) {
        all.append(Microphone(id: 0, uid: name, name: name, isDefault: isDefault, combined: combined)); self.mute[name] = mute; self.volume[name] = volume; onChange?()
    }
}

@MainActor class ToolboxTestCase: XCTestCase {
    var folder: URL!, box: Toolbox!, switches: StandInSwitches!, fans = StandInFans(), defaults: UserDefaults!, pasteboard: NSPasteboard!
    private var suite = ""
    var language = AppLanguage.turkish
    /// What the sensors say; without it a measurement finds nothing.
    var smc: SMCAccess?
    override func setUp() async throws {
        _ = NSApplication.shared
        let name = "toolbox-tests-" + UUID().uuidString; switches = StandInSwitches(); pasteboard = NSPasteboard(name: .init(name))
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(name); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Under a path the settings live in this folder; under a plain name an empty file would stay in the preferences of this account.
        suite = folder.appendingPathComponent("settings").path; defaults = UserDefaults(suiteName: suite)
        box = make()
    }
    override func tearDown() async throws {
        box.stop(); box = nil; defaults.removePersistentDomain(forName: suite); pasteboard.releaseGlobally(); try? FileManager.default.removeItem(at: folder)
    }
    func make() -> Toolbox {
        let smc = smc, box = Toolbox(defaults: defaults, localize: { [unowned self] in Localizer(language: language) }, switches: switches,
                          clipboard: ClipboardMonitor(folder: folder.appendingPathComponent("Clipboard"), pasteboard: pasteboard, source: { ("com.example.app", "Örnek") }),
                          // No test may reach the real fans or the installed helper.
                          fanDriver: fans, smc: { smc })
        // What really happened to this Mac is none of the tests' business.
        box.climate.examination = { _ in ClimateTool.Report(battery: nil, shutdown: LastShutdown(started: nil, orderly: nil, note: "")) }
        // Without sensors an empty measurement would only come between those that a test makes up.
        box.climate.measures = smc != nil; box.capture.pasteboard = pasteboard
        return box
    }
    func wait(_ what: String, seconds: Double = 5, until done: @escaping () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !done() { if Date() > end { XCTFail("timed out: \(what)"); return }; try await Task.sleep(nanoseconds: 10_000_000) }
    }
    nonisolated static let archiveTool = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/Tools/7zz")
}

final class ToolboxSwitchTests: ToolboxTestCase {
    func testEveryTileDoesSomething() async throws {
        var pages = 0, links: [String] = []
        box.openPage = { pages += 1 }; box.openLink = { links.append($0) }
        for tool in ToolKind.allCases where tool.category != .capture || tool.behavior == .page {
            box.page = nil; let before = (pages, links.count, switches.log.count, box.on)
            if tool == .showDesktop || tool == .dimOthers { continue } // moves the windows of this Mac
            box.activate(tool); try await wait(tool.rawValue) { !self.box.working.contains(tool) }
            XCTAssertTrue(pages > before.0 || links.count > before.1 || switches.log.count > before.2 || box.on != before.3, "\(tool.rawValue) did nothing")
            if tool.behavior == .page { XCTAssertEqual(box.page, tool) }
        }
        XCTAssertEqual(Set(links), ["menu", "archives", "uninstall", "duplicates", "cache", "downloads", "converter", "climate"])
    }
    func testADownloadTileChoosesWhatItPromises() {
        var log: [String] = []; box.chooseDownload = { log.append($0.rawValue) }; box.openLink = { log.append($0) }
        for tool in [ToolKind.downloadAudio, .downloadVideo, .cleanup] { box.activate(tool) }
        XCTAssertEqual(log, ["audio", "downloads", "video", "downloads", "cache"], "chosen before the page opens")
    }
    func testDoNotSleepEndsByItself() async throws {
        box.toggle(.stayAwake); XCTAssertTrue(switches.awake); XCTAssertNil(box.awakeUntil); XCTAssertTrue(box.on.contains(.stayAwake)); box.toggle(.stayAwake); XCTAssertFalse(switches.awake)
        box.settings.doNotSleepMinutes = 30; box.toggle(.stayAwake); XCTAssertEqual(try XCTUnwrap(box.awakeUntil).timeIntervalSinceNow, 1800, accuracy: 5); box.toggle(.stayAwake); XCTAssertNil(box.awakeUntil)
    }
    /// Clicks a tile and waits until its work is done.
    private func click(_ tool: ToolKind) async throws { box.toggle(tool); try await wait(tool.rawValue) { !self.box.working.contains(tool) } }
    func testAirplaneModeBringsBackOnlyWhatWasOn() async throws {
        try await click(.airplane); XCTAssertEqual(switches.log, ["wifi false"]); XCTAssertTrue(box.on.contains(.airplane))
        // Closing the app in between must not lose what was on.
        box = make(); box.start(); XCTAssertTrue(box.on.contains(.airplane)); switches.log = []
        try await click(.airplane); XCTAssertEqual(switches.log, ["wifi true"]); XCTAssertFalse(box.on.contains(.airplane)); XCTAssertNil(box.settings.airplaneSaved)
    }
    func testAirplaneModeAsksBeforeItCutsBluetooth() async throws {
        var asked = 0; box.confirm = { _, _, _ in asked += 1; return false }
        try await click(.airplane); XCTAssertEqual(asked, 1); XCTAssertEqual(switches.log, []); XCTAssertFalse(box.on.contains(.airplane))
        box.settings.airplaneBluetooth = false; try await click(.airplane); XCTAssertEqual(asked, 1); XCTAssertEqual(switches.log, ["wifi false"])
    }
    func testAMacWithoutRadios() async throws { switches.wifiOn = nil; switches.bluetooth = nil; try await click(.airplane); XCTAssertEqual(box.notice?.problem, true); XCTAssertFalse(box.on.contains(.airplane)) }
    func testNothingElseWaitsForTheBluetoothPermission() async throws {
        switches.bluetooth = true; switches.bluetoothWaits = true; box.toggle(.airplane); try await Task.sleep(nanoseconds: 30_000_000); XCTAssertTrue(box.working.contains(.airplane)); box.toggle(.stayAwake); XCTAssertEqual(switches.log, ["awake true"])
        switches.bluetoothWaits = false; try await wait("airplane") { !self.box.working.contains(.airplane) }; XCTAssertEqual(switches.log, ["awake true", "wifi false", "bluetooth false"]); XCTAssertEqual(box.settings.airplaneSaved, ["wifi": true, "bluetooth": true])
    }
    func testAirplaneModeRemembersAWiFiThatDoesNotComeBack() async throws {
        try await click(.airplane); switches.fails = true; try await click(.airplane); XCTAssertEqual(box.notice?.problem, true); XCTAssertTrue(box.on.contains(.airplane))
        switches.fails = false; try await click(.airplane); XCTAssertEqual(switches.wifiOn, true); XCTAssertFalse(box.on.contains(.airplane))
    }
    func testAirplaneModeEndsWhenTheRadiosAreSwitchedOnElsewhere() async throws {
        switches.bluetooth = true; try await click(.airplane); switches.wifiOn = true; box.refreshSwitches(); try await Task.sleep(nanoseconds: 30_000_000); XCTAssertTrue(box.on.contains(.airplane), "Bluetooth is still off")
        switches.bluetooth = true; box.refreshSwitches(); try await wait("the end") { !self.box.on.contains(.airplane) }; XCTAssertNil(box.settings.airplaneSaved)
    }
    func testPresentationSwitchesOffOnlyWhatItSwitchedOn() async throws {
        box.settings.focusOnShortcut = "aç"; box.settings.focusOffShortcut = "kapat"; box.toggle(.stayAwake); switches.log = []
        box.toggle(.presentation); try await wait("focus on") { self.box.on.contains(.doNotDisturb) }
        XCTAssertEqual(switches.log, ["desktop true", "shortcut aç"]); XCTAssertTrue(box.on.isSuperset(of: [.presentation, .hideDesktop, .stayAwake]))
        box.toggle(.presentation); try await wait("focus off") { !self.box.on.contains(.doNotDisturb) }
        XCTAssertFalse(switches.desktopHidden); XCTAssertTrue(switches.awake, "the user had this on before"); XCTAssertEqual(box.on, [.stayAwake])
    }
    func testAPresentationHasNoTimeLimit() {
        box.settings.presentationSilences = false; box.settings.doNotSleepMinutes = 15; box.toggle(.stayAwake); XCTAssertNotNil(box.awakeUntil)
        box.toggle(.presentation); XCTAssertNil(box.awakeUntil); XCTAssertTrue(switches.awake); box.toggle(.presentation); XCTAssertTrue(switches.awake); XCTAssertNotNil(box.awakeUntil)
        box.toggle(.stayAwake); box.toggle(.presentation); XCTAssertNil(box.awakeUntil); box.toggle(.presentation); XCTAssertFalse(switches.awake)
    }
    func testAPresentationNeverLeavesFocusOn() async throws {
        box.settings.focusOnShortcut = "aç"; box.toggle(.presentation); XCTAssertFalse(switches.log.contains("shortcut aç"), "nothing could switch it off again"); box.toggle(.presentation)
        box.settings.focusOffShortcut = "kapat"; box.toggle(.presentation); box.toggle(.presentation)
        try await wait("focus off") { self.switches.log.contains("shortcut kapat") }; try await wait("switch") { !self.box.on.contains(.doNotDisturb) }
    }
    func testAPresentationSaysThatNotificationsAreNotSilenced() async throws {
        func height() -> CGFloat { NSHostingView(rootView: SwitchPage(box: box, tool: .presentation).frame(width: 600)).fittingSize.height }
        box.settings.focusOnShortcut = "aç"; box.toggle(.presentation); XCTAssertEqual(box.notice?.problem, true); XCTAssertTrue(box.on.contains(.presentation)); box.toggle(.presentation); let hint = height()
        box.settings.focusOffShortcut = "kapat"; box.notice = nil; box.toggle(.presentation); XCTAssertNil(box.notice); XCTAssertLessThan(height(), hint, "the page asks for the shortcuts although both are chosen")
    }
    func testAPresentationThatBeginsAgainAtOnceIsSilentToo() async throws {
        box.settings.focusOnShortcut = "aç"; box.settings.focusOffShortcut = "kapat"; box.settings.presentationHidesDesktop = false; try await click(.doNotDisturb); switches.log = []
        try await click(.presentation); XCTAssertEqual(switches.log, ["awake true"], "the user had this on before"); try await click(.presentation); XCTAssertTrue(box.on.contains(.doNotDisturb)); try await click(.doNotDisturb); switches.log = []
        func shortcuts() -> [String] { switches.log.filter { $0.hasPrefix("shortcut") } }
        box.toggle(.presentation); try await wait("focus on") { self.box.on.contains(.doNotDisturb) }; box.toggle(.presentation); box.toggle(.presentation)
        try await wait("focus on again") { shortcuts().count == 3 && !self.box.working.contains(.doNotDisturb) }; XCTAssertEqual(shortcuts(), ["shortcut aç", "shortcut kapat", "shortcut aç"]); XCTAssertTrue(box.on.contains(.doNotDisturb))
        box.toggle(.presentation); try await wait("focus off") { !self.box.on.contains(.doNotDisturb) }
    }
    func testSilenceIsRememberedWhenBStoeqQuits() async throws {
        box.settings.focusOnShortcut = "aç"; box.settings.focusOffShortcut = "kapat"; box.start(); try await click(.doNotDisturb); box.stop(); box = make(); box.start(); XCTAssertTrue(box.on.contains(.doNotDisturb)); switches.log = []
        try await click(.doNotDisturb); XCTAssertEqual(switches.log, ["shortcut kapat"]); XCTAssertFalse(box.on.contains(.doNotDisturb)); XCTAssertFalse(box.settings.silenced)
        // Quitting does not stop a shortcut that is still running.
        for silent in [true, false] { box.toggle(.doNotDisturb); box.stop(); box = make(); box.start(); XCTAssertEqual(box.on.contains(.doNotDisturb), silent) }
    }
    func testACrashDuringAPresentationIsTidiedUp() async throws {
        box.settings.focusOnShortcut = "aç"; box.settings.focusOffShortcut = "kapat"; box.start(); box.toggle(.presentation); try await wait("focus on") { self.box.on.contains(.doNotDisturb) }
        let crashed = box!; box = make(); switches.log = []; box.start(); try await wait("focus off") { !self.box.on.contains(.doNotDisturb) }
        XCTAssertFalse(switches.desktopHidden); XCTAssertTrue(switches.log.contains("shortcut kapat")); XCTAssertEqual(box.on, []); XCTAssertEqual(box.settings.presentationSet, []); crashed.stop()
        // The shortcut that silences was still running.
        box.toggle(.presentation); let early = box!; box = make(); switches.log = []; box.start(); try await wait("focus off again") { self.switches.log.last == "shortcut kapat" && !self.box.working.contains(.doNotDisturb) }
        XCTAssertEqual(box.on, []); XCTAssertFalse(box.settings.silenced); early.stop()
    }
    func testTheDesktopIsHiddenOnlyWhileBStoeqRuns() {
        box.start(); box.toggle(.hideDesktop); box.stop(); XCTAssertFalse(switches.desktopHidden); box = make(); box.start(); XCTAssertTrue(switches.desktopHidden); XCTAssertTrue(box.on.contains(.hideDesktop))
        switches.desktopHidden = false; box.stop(); box = make(); box.start(); XCTAssertFalse(switches.desktopHidden, "somebody else has shown it")
        switches.desktopHidden = true; box.stop(); XCTAssertTrue(switches.desktopHidden, "somebody else has hidden it")
    }
    func testEveryMicrophoneIsMuted() throws {
        let inputs = StandInMicrophones(), real = SystemSwitches(defaults: defaults, microphones: inputs); var live: [String?] = []; real.onMicrophoneLive = { live.append($0) }
        inputs.plug("Kulaklık", volume: 0.7); inputs.plug("Teams", mute: 1); inputs.plug("iPhone"); inputs.plug("Hepsi", combined: true); XCTAssertThrowsError(try real.setMicrophoneMuted(true)); inputs.plug("Dahili", isDefault: true, mute: 0, volume: 0.5)
        try real.setMicrophoneMuted(true); XCTAssertEqual(inputs.mute, ["Teams": 1, "Dahili": 1]); XCTAssertEqual(inputs.volume, ["Kulaklık": 0, "Dahili": 0.5]); XCTAssertEqual(live, ["iPhone"], "it cannot be muted")
        inputs.plug("Masa", mute: 0); XCTAssertEqual(inputs.mute["Masa"], 1); XCTAssertEqual(live.count, 1, "said once")
        try real.setMicrophoneMuted(false); XCTAssertEqual(inputs.mute, ["Teams": 1, "Dahili": 0, "Masa": 0]); XCTAssertEqual(inputs.volume, ["Kulaklık": 0.7, "Dahili": 0.5]); XCTAssertNil(inputs.onChange)
        try real.setMicrophoneMuted(true); XCTAssertEqual(live.count, 1); inputs.all[2].inUse = true; inputs.onChange?(); inputs.onChange?(); XCTAssertEqual(live, ["iPhone", "iPhone"], "now an app listens to it"); try real.setMicrophoneMuted(false)
    }
    func testAMutedMicrophoneThatIsOpenedAtOnceIsNoticed() throws {
        let inputs = StandInMicrophones(), real = SystemSwitches(defaults: defaults, microphones: inputs); inputs.plug("Dahili", isDefault: true, mute: 1); try real.setMicrophoneMuted(true)
        inputs.mute["Dahili"] = 0; inputs.onChange?(); XCTAssertEqual(inputs.mute["Dahili"], 1); try real.setMicrophoneMuted(false); XCTAssertEqual(inputs.mute["Dahili"], 0, "it was open before")
    }
    func testAMicrophoneSwitchedOnElsewhereIsMutedAgain() async throws {
        let inputs = StandInMicrophones(), real = SystemSwitches(defaults: defaults, microphones: inputs); var live: [String?] = []; real.onMicrophoneLive = { live.append($0) }
        inputs.plug("Dahili", isDefault: true, mute: 0); inputs.plug("Kulaklık", volume: 0.7); try real.setMicrophoneMuted(true); inputs.mute["Dahili"] = 0; inputs.volume["Kulaklık"] = 0.4; inputs.onChange?()
        try await wait("muted again") { inputs.mute["Dahili"] == 1 && inputs.volume["Kulaklık"] == 0 }; XCTAssertTrue(real.microphoneMuted); XCTAssertEqual(live.count, 0)
        // Another program insists.
        inputs.stubborn = ["Dahili"]; inputs.mute["Dahili"] = 0; inputs.onChange?(); try await wait("giving up") { !real.microphoneMuted }; XCTAssertEqual(live, [nil]); XCTAssertEqual(inputs.volume["Kulaklık"], 0.7)
    }
    /// An empty device that only this process sees makes the event; no real microphone is touched.
    func testMutingAgainAndAgainLeavesNoListenersBehind() throws {
        let microphones = Microphones(); var calls = 0
        func event() throws -> Int {
            var id = AudioObjectID(0); calls = 0
            let device: [String: Any] = [kAudioAggregateDeviceUIDKey: UUID().uuidString, kAudioAggregateDeviceNameKey: "Test", kAudioAggregateDeviceIsPrivateKey: 1]
            guard AudioHardwareCreateAggregateDevice(device as CFDictionary, &id) == noErr else { throw XCTSkip("no audio system") }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.4)); AudioHardwareDestroyAggregateDevice(id); RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.4))
            return calls
        }
        microphones.onChange = { calls += 1 }; let once = try event(); XCTAssertGreaterThan(once, 0)
        for _ in 0..<6 { microphones.onChange = nil; microphones.onChange = { calls += 1 } }
        XCTAssertLessThan(try event(), once * 3)
        microphones.onChange = nil; XCTAssertEqual(try event(), 0)
    }
    func testAShortcutIsNeverTakenForAnOption() { XCTAssertEqual(SystemSwitches.shortcutArguments("-o Odak"), ["run", "--", "-o Odak"]) }
    func testAMicrophoneThatCannotBeMutedIsReported() {
        box.start(); XCTAssertEqual(switches.log, ["recover"]); box.toggle(.muteMicrophone); XCTAssertTrue(box.on.contains(.muteMicrophone))
        switches.microphoneMuted = false; switches.onMicrophoneLive?(nil); XCTAssertFalse(box.on.contains(.muteMicrophone)); XCTAssertEqual(box.notice?.problem, true)
        box.toggle(.muteMicrophone); switches.onMicrophoneLive?("iPhone"); XCTAssertTrue(box.on.contains(.muteMicrophone)); XCTAssertEqual(box.notice?.message.detail, "iPhone")
    }
    func testResizingIsNoMove() {
        let start = CGRect(x: 100, y: 100, width: 600, height: 400)
        XCTAssertTrue(WindowTools.moved(start.offsetBy(dx: -100, dy: 0), from: start)); XCTAssertFalse(WindowTools.moved(start, from: start))
        XCTAssertFalse(WindowTools.moved(CGRect(x: 0, y: 100, width: 700, height: 400), from: start)); XCTAssertFalse(WindowTools.moved(CGRect(x: 100, y: 0, width: 600, height: 500), from: start))
        XCTAssertTrue(WindowTools.moved(CGRect(x: 40, y: 20, width: 500, height: 300), from: start), "leaving a tile")
    }
    func testPresentationFollowsAProjector() {
        func after(_ count: Int) -> Bool { box.displaysChanged(count); return box.on.contains(.presentation) }
        box.settings.presentationSilences = false; XCTAssertFalse(after(1)); XCTAssertFalse(after(0)); box.settings.presentationAutomatic = true; XCTAssertTrue(after(1)); XCTAssertTrue(after(1)); XCTAssertFalse(after(0))
        XCTAssertTrue(after(1)); box.toggle(.presentation); XCTAssertFalse(after(1)); XCTAssertTrue(after(2), "next to a monitor that is always there"); XCTAssertTrue(after(3)); XCTAssertTrue(after(2)); XCTAssertFalse(after(1)); XCTAssertFalse(after(0))
        box.toggle(.presentation); XCTAssertTrue(after(1)); XCTAssertFalse(after(0), "begun by hand")
    }
    func testOnlyAPresentationBegunByHandSaysThatItCannotSilence() {
        box.settings.presentationAutomatic = true; box.displaysChanged(1); XCTAssertTrue(box.on.contains(.presentation)); XCTAssertNil(box.notice)
        box.displaysChanged(0); XCTAssertFalse(box.on.contains(.presentation)); box.toggle(.presentation); XCTAssertEqual(box.notice?.message.key, "Bildirimler susturulmadı. Önce Rahatsız etme aracında kestirmeleri seç.")
    }
    func testQuittingGivesEverythingBack() async throws {
        box.settings.focusOnShortcut = "aç"; box.settings.focusOffShortcut = "kapat"; box.start(); box.toggle(.muteMicrophone); box.toggle(.presentation); try await wait("focus") { self.box.on.contains(.doNotDisturb) }
        box.stop(); XCTAssertFalse(switches.awake); XCTAssertFalse(switches.microphoneMuted); XCTAssertFalse(switches.desktopHidden); XCTAssertTrue(switches.log.contains("launch kapat"))
    }
    func testAFailureIsShownAndLeavesTheSwitchOff() async throws {
        switches.fails = true
        for tool in [ToolKind.stayAwake, .hideDesktop, .muteMicrophone, .airplane] { box.notice = nil; try await click(tool); XCTAssertEqual(box.notice?.problem, true, tool.rawValue); XCTAssertFalse(box.on.contains(tool), tool.rawValue) }
    }
    func testDoNotDisturbNeedsItsShortcuts() { box.toggle(.doNotDisturb); XCTAssertEqual(box.page, .doNotDisturb); XCTAssertEqual(box.notice?.problem, true); XCTAssertEqual(switches.log, []) }
    func testHiddenFilesAskFirst() async throws {
        box.confirm = { _, _, _ in false }; box.toggle(.hiddenFiles); XCTAssertEqual(switches.log, [])
        box.confirm = { _, _, _ in true }; box.toggle(.hiddenFiles); try await wait("files") { self.box.on.contains(.hiddenFiles) }; XCTAssertEqual(switches.log, ["files true"])
    }
    func testSettingsAreKept() { box.settings.favorites = [.checksum]; box.settings.gifWidth = 320; XCTAssertEqual(make().settings, box.settings) }
    /// 1 January 2027, 23:54 in Istanbul, stored as a moment; in Tokyo that is the next day.
    func testTheDatesOfAnEarlierBuildAreReadOnce() throws {
        defer { NSTimeZone.default = NSTimeZone.system }
        NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: "Europe/Istanbul")); defaults.set(Data(#"{"dates":[{"id":"\#(UUID())","name":"Tatil","date":820529640}]}"#.utf8), forKey: Toolbox.storageKey)
        box = make(); box.start(); NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo")); XCTAssertEqual(make().settings.dates, box.settings.dates); XCTAssertEqual(box.settings.dates.map { $0.date.formatted(.iso8601) }, ["2027-01-01T12:00:00Z"])
    }
    func testMessagesReachTheScreenWhenTheWindowIsClosed() async throws {
        box.start(); box.say("Kopyalandı"); try await Task.sleep(nanoseconds: 500_000_000); XCTAssertTrue(box.time.alerts.isEmpty)
        box.windowVisible = { false }; box.report("Mac uyutulamadı."); try await wait("alert") { self.box.time.alerts.count == 1 }
        XCTAssertEqual(box.time.alerts.first?.brief, false); box.say("Kopyalandı"); try await wait("second alert") { self.box.time.alerts.count == 2 }; XCTAssertEqual(box.time.alerts.last?.brief, true)
    }
    func testAMissingPermissionLeadsToItsSettingsFromTheCard() async throws {
        var asked = 0; box.requestAccessibility = { asked += 1 }; box.start(); box.windowVisible = { false }; box.report("Pencereleri yerleştirmek için Erişilebilirlik izni gerekiyor.", accessibility: true)
        try await wait("alert") { self.box.time.alerts.last?.choices.map(\.titleKey) == ["Sistem Ayarlarını aç"] }
        box.time.alerts.last?.choices.first?.action(); XCTAssertEqual(asked, 1)
    }
    func testOnlyANoticeAboutAFileOffersIt() async throws {
        let file = folder.appendingPathComponent("a.png"); box.start(); box.windowVisible = { false }; box.capture.finished(file); XCTAssertEqual(box.notice?.file, file)
        try await wait("alert") { self.box.time.alerts.last?.choices.count == 1 }
        box.say("Kopyalandı"); XCTAssertNil(box.notice?.file); try await wait("an alert without a button") { self.box.time.alerts.last?.choices.count == 0 }
    }
    func testLeavingTheWindowClosesTheCameraPage() { box.page = .takePhoto; box.windowClosed(); XCTAssertNil(box.page); box.page = .checksum; box.windowClosed(); XCTAssertEqual(box.page, .checksum)
        var gone = 0; let seen = box.windowGone.sink { gone += 1 }; box.page = .makeGIF; box.windowClosed(); XCTAssertEqual(gone, 1); XCTAssertEqual(box.page, .makeGIF); seen.cancel() }
    func testMenuListsEveryToolOnce() {
        box.settings.favorites = [.timer]; box.toggle(.stayAwake); let owner = ToolMenu(box: box), menu = owner.submenu(); defer { withExtendedLifetime(owner) {} }
        let parts = menu.items.compactMap(\.submenu); XCTAssertEqual(parts.count, 6); XCTAssertEqual(parts.flatMap(\.items).count, 56)
        XCTAssertEqual(parts.flatMap(\.items).filter { $0.state == .on }.map { $0.representedObject as? String }, ["stayAwake"]); XCTAssertTrue(parts.flatMap(\.items).allSatisfy { $0.image != nil && $0.target != nil })
        box.time.raise(ToolAlert(symbol: "bell", titleKey: "Alarm", sound: "Glass")); let ringing = owner.submenu(); XCTAssertEqual(ringing.items.count, menu.items.count + 2); ringing.performActionForItem(at: 0); XCTAssertTrue(box.time.alerts.isEmpty)
    }
    func testMenuBarText() {
        XCTAssertNil(ToolMenu.text([], box: box)); XCTAssertNil(ToolMenu.text([.countdown, .clock], box: box)); let now = Date()
        box.settings.timer = Countdown(duration: 90); box.settings.timer.start(at: now); box.settings.clocks = [WorldClock(zone: "Asia/Tokyo")]
        XCTAssertEqual(ToolMenu.text([.countdown], box: box, now: now), "⏱ 01:30"); XCTAssertTrue(ToolMenu.text([.countdown, .clock], box: box, now: now)?.contains("  Tokyo ") == true); XCTAssertNil(ToolMenu.text([.cpu, .network], box: box))
        box.settings.clocks = [WorldClock(zone: "Europe/Athens")]; XCTAssertTrue(ToolMenu.text([.clock], box: box, now: now)?.hasPrefix("Atina ") == true)
    }
    func testNothingIsClaimedBeforeItIsMeasured() async throws {
        box.start(); box.monitor.appear(); XCTAssertNil(box.monitor.reading.cpu); XCTAssertNil(box.monitor.reading.up); try await wait("the second look", seconds: 1.5) { self.box.monitor.reading.cpu != nil && self.box.monitor.reading.up != nil }
        XCTAssertTrue(ToolMenu.text([.cpu], box: box)?.hasPrefix("CPU %") == true); box.monitor.disappear(); XCTAssertNil(box.monitor.reading.cpu, "old by the next time"); XCTAssertNil(box.monitor.reading.up)
    }
    func testTheMonitorShowsTheTemperaturesOfTheirOwnPage() {
        box.climate.settings.bar.on = false; box.climate.settings.alerts.anySensor = false; box.climate.settings.fans.mode = .system; box.start(); XCTAssertFalse(box.climate.measuring); box.monitor.appear(); XCTAssertTrue(box.climate.measuring)
        var now = ClimateReader.Snapshot(); now.climate = Climate(averageCPU: 62, highestCPU: 81.4); now.fans = [Fan(id: 0, speed: 1299.6, lowest: 1000, highest: 5000)]; box.climate.take(now, at: Date()); XCTAssertFalse(box.monitor.reading.sensed, "too early to say that this Mac has no sensors"); box.monitor.sample()
        XCTAssertTrue(box.monitor.reading.sensed); XCTAssertEqual(box.monitor.reading.temperature, .init(average: 62, hottest: 81.4)); XCTAssertEqual(box.monitor.reading.fans, [1300]); XCTAssertEqual(ToolMenu.text([.temperature], box: box), "81°")
        box.climate.settings.fahrenheit = true; XCTAssertEqual(ToolMenu.text([.temperature], box: box), "179°"); let window = ClickableWindow(MonitorPage(box: box, monitor: box.monitor, tool: .systemMonitor), width: 760, height: 900); defer { window.close() }
        XCTAssertTrue(window.texts.contains { $0.contains("ortalama 144 °F · en yüksek 179 °F") }, "\(window.texts)")
        box.monitor.disappear(); XCTAssertFalse(box.climate.measuring); box.settings.readouts = [.temperature]; XCTAssertTrue(box.climate.measuring)
    }
    func testNoTrafficIsLost() {
        var counter = NetworkTotals(received: 1000, sent: 1000); box.monitor.counters = { ["en0": counter] }; box.settings.networkTracking = true; box.start(); counter = NetworkTotals(received: 5000, sent: 1500)
        box.settings.networkTracking = false; XCTAssertEqual(box.settings.network.total(), NetworkTotals(received: 4000, sent: 500)); box.settings.networkTracking = true; counter.sent += 7; box.stop(); XCTAssertEqual(box.settings.network.total().sent, 507)
    }
    func testTheLastDaysAgreeWithToday() {
        var counter = NetworkTotals(received: 1024, sent: 3_000_000); box.monitor.counters = { ["en0": counter] }
        for (day, totals) in [(0.0, NetworkTotals(sent: 5)), (1, NetworkTotals(sent: 430_000)), (2, NetworkTotals(received: 7_000, sent: 500))] { box.settings.network.add(totals, on: Date().addingTimeInterval(-86400 * day)) }
        box.start(); box.monitor.appear(); counter.sent += 100; box.monitor.sample(); XCTAssertEqual(box.monitor.recent.map(\.sent), [105, 430_000, 500]); XCTAssertEqual(box.monitor.recent.map(\.received), [nil, nil, 7_000])
    }
    func testSymbolsExist() {
        for tool in ToolKind.allCases { XCTAssertNotNil(NSImage(systemSymbolName: tool.symbol, accessibilityDescription: nil), "\(tool.rawValue): \(tool.symbol)") }
    }
    func testTheSoundsOfThisMac() throws {
        let names = ToolSounds.names(); XCTAssertTrue(Set(["Basso", "Glass", "Ping"]).isSubset(of: names)); XCTAssertEqual(Set(names).count, names.count)
        for name in names { XCTAssertNotNil(NSSound(named: name), name) }
        let mine = folder.appendingPathComponent("Sounds"); try FileManager.default.createDirectory(at: mine, withIntermediateDirectories: true)
        for file in ["Zil 10.wav", "Zil 2.caf", "Glass.aiff", "Glass.wav", "Not.txt", ".Gizli.wav"] { try Data().write(to: mine.appendingPathComponent(file)) }
        XCTAssertEqual(ToolSounds.names(in: [mine, mine.appendingPathComponent("yok")]), ["Glass", "Zil 2", "Zil 10"])
    }
}

final class TimeToolTests: ToolboxTestCase {
    func testAnAlertReplacesTheOneAboutTheSameThing() {
        let time = box.time; func raise(_ name: String, _ topic: String, sound: String? = "Glass") { time.raise(ToolAlert(symbol: "fan", titleKey: "Mac çok sıcak", name: name, sound: sound, topic: topic)) }
        raise("101", "a"); raise("99", "b"); raise("104", "a"); raise("102", "a", sound: nil); XCTAssertEqual(time.alerts.map(\.name), ["99", "102"])
        raise("1", ""); raise("2", ""); XCTAssertEqual(time.alerts.count, 4, "without a topic they stand beside each other")
    }
    private var now = Date(timeIntervalSince1970: 1_800_000_000)
    private func tools() -> TimeTools { TimeTools(box: box, clock: { [unowned self] in now }) }
    /// Due in two minutes.
    private func alarm(_ name: String = "", weekdays: Set<Int> = []) -> Alarm {
        let time = Calendar.current.dateComponents([.hour, .minute], from: now + 120); var alarm = Alarm(); alarm.name = name; alarm.hour = time.hour ?? 0; alarm.minute = time.minute ?? 0; alarm.weekdays = weekdays; return alarm
    }
    func testTheTimerRingsOnce() {
        let time = tools(); box.settings.timer = Countdown(duration: 60); box.settings.timer.start(at: now); now += 59; time.tick(); XCTAssertTrue(time.alerts.isEmpty)
        now += 2; time.tick(); time.tick(); XCTAssertEqual(time.alerts.map(\.titleKey), ["Süre doldu"]); XCTAssertFalse(box.settings.timer.active); time.dismiss(time.alerts[0].id); XCTAssertTrue(time.alerts.isEmpty); time.stop()
    }
    func testAnOldAlertLeavesANewTimerAlone() {
        let time = tools(); box.settings.timer = Countdown(duration: 60); box.settings.timer.start(at: now); now += 61; time.tick(); time.alerts[0].choices[0].action(); time.dismissAll()
        XCTAssertEqual(box.settings.timer.remaining(at: now), 300); XCTAssertEqual(box.settings.timer.progress(at: now + 150), 0.5, "five minutes count as a whole"); now += 301; time.tick(); XCTAssertEqual(time.alerts.count, 1)
        box.settings.timer.start(at: now); time.schedule(); XCTAssertTrue(time.alerts.isEmpty); time.stop()
    }
    func testAlarmsRingOnceAndCanBeSnoozed() throws {
        let time = tools(); box.settings.alarms = [alarm("Çay"), alarm(weekdays: Set(1...7))]
        now += 150; time.tick(); time.tick(); XCTAssertEqual(time.alerts.map(\.name), ["Çay", ""]); XCTAssertEqual(box.settings.alarms.map(\.enabled), [false, true])
        let tea = time.alerts[0]; tea.choices[0].action(); time.dismiss(tea.id); now += 301; time.tick(); XCTAssertEqual(time.alerts.map(\.name), ["", "Çay"])
        now += 86400 * 3; time.tick(); XCTAssertEqual(time.alerts.map(\.name), ["Çay", ""], "three missed days ring once, on one card"); time.stop()
    }
    func testAnAlarmTakesItsSnoozeAndItsAlertAlong() {
        for silence in [{ $0.settings.alarms = [] }, { $0.settings.alarms[0].enabled = false }] as [(Toolbox) -> Void] {
            let time = tools(); box.settings.alarms = [alarm(weekdays: Set(1...7))]; now += 121; time.tick(); time.alerts[0].choices[0].action(); time.dismissAll()
            silence(box); now += 301; time.tick(); XCTAssertTrue(time.alerts.isEmpty)
            box.settings.alarms = [alarm(weekdays: Set(1...7))]; now += 121; time.tick(); XCTAssertEqual(time.alerts.count, 1); silence(box); time.schedule(); XCTAssertTrue(time.alerts.isEmpty); time.stop()
        }
        let time = tools(); box.settings.alarms = [alarm()]; now += 121; time.tick(); XCTAssertEqual(time.alerts.count, 1); box.settings.alarms[0].enabled = true; time.schedule(); XCTAssertTrue(time.alerts.isEmpty, "a snooze would use up tomorrow"); time.stop()
    }
    func testARestartLosesNothing() {
        var time = tools(); box.settings.alarms = [alarm("Çay")]; box.settings.workMinutes = 10; box.settings.sleepMinutes = 45; time.sleepAction = .lock; time.startBreaks()
        now += 121; time.tick(); time.alerts[0].choices[0].action(); time.stop(); box = make(); time = tools(); XCTAssertEqual(time.sleepAction, .lock); XCTAssertEqual(box.settings.sleepMinutes, 45)
        now += 301; time.tick(); XCTAssertEqual(time.alerts.map(\.name), ["Çay"]); now += 180; time.tick(); XCTAssertEqual(time.alerts.map(\.titleKey), ["Alarm", "Mola zamanı"]); time.stop()
    }
    func testABreakThatEndedMeanwhileIsNoNews() {
        var time = tools(); box.settings.workMinutes = 5; box.settings.restMinutes = 1; time.startBreaks(); now += 300; time.tick(); time.stop(); box = make(); time = tools()
        now += 90; time.start(); time.tick(); XCTAssertTrue(time.alerts.isEmpty); XCTAssertEqual(time.breaks?.remaining(at: now), 300); time.stop(); box = make(); time = tools()
        now += 310; time.start(); time.tick(); XCTAssertEqual(time.alerts.map(\.titleKey), ["Mola zamanı"], "this one still lies ahead"); time.stop()
    }
    func testBreaksReplaceTheirOwnAlert() {
        let time = tools(); box.settings.workMinutes = 5; box.settings.restMinutes = 1; time.startBreaks(); now += 300; time.tick(); XCTAssertEqual(time.alerts.map(\.titleKey), ["Mola zamanı"])
        now += 60; time.tick(); XCTAssertEqual(time.alerts.map(\.titleKey), ["Mola bitti, işe dönebilirsin"]); time.stopBreaks(); XCTAssertTrue(time.alerts.isEmpty); XCTAssertNil(time.breaks); time.stop()
    }
    func testTheSleepTimerWarnsWaitsAndActs() {
        let time = tools(); time.startSleepTimer(minutes: 10); now += 545; time.tick(); XCTAssertEqual(time.alerts.count, 1); time.alerts[0].choices[1].action(); time.dismiss(time.alerts[0].id)
        now += 60; time.tick(); XCTAssertEqual(switches.log, []); now += 900; time.tick(); XCTAssertEqual(switches.log, ["sleep"]); XCTAssertNil(time.sleepTimer); time.tick(); XCTAssertEqual(switches.log, ["sleep"])
        time.sleepAction = .lock; time.startSleepTimer(minutes: 1); now += 1; time.tick(); XCTAssertEqual(time.alerts.count, 1, "the whole minute is the last one"); time.cancelSleepTimer(); now += 100; time.tick(); XCTAssertEqual(switches.log, ["sleep"]); time.startSleepTimer(minutes: 1); now += 61; time.tick(); XCTAssertEqual(switches.log, ["sleep", "lock"]); time.stop()
    }
    func testASleepTimerMissedWhileAsleepDoesNothing() {
        let time = tools(); time.sleepAction = .shutDown; time.startSleepTimer(minutes: 30); now += 8 * 3600; time.tick()
        XCTAssertEqual(switches.log, []); XCTAssertNil(time.sleepTimer); time.stop()
    }
    func testDoNotSleepEndsByTheClock() async throws {
        let time = tools(); var ticks = 0; box.time.onTick = { ticks += 1 }; box.settings.doNotSleepMinutes = 60; box.toggle(.stayAwake); try await wait("tick") { ticks > 0 }
        now = try XCTUnwrap(box.awakeUntil) - 1; time.tick(); XCTAssertTrue(switches.awake); now += 8 * 3600; time.tick(); XCTAssertFalse(switches.awake); XCTAssertNil(box.awakeUntil); XCTAssertFalse(box.on.contains(.stayAwake)); time.stop()
    }
    func testCancellingTheSleepTimerTakesItsWarningAway() {
        let time = tools(); time.startSleepTimer(minutes: 10); now += 545; time.tick(); XCTAssertEqual(time.alerts.count, 1); time.cancelSleepTimer(); XCTAssertTrue(time.alerts.isEmpty); time.stop()
    }
    func testShuttingDownNeedsItsPermissionAtTheStart() async throws {
        let time = tools(); switches.mayShutDown = false; time.sleepAction = .shutDown; time.startSleepTimer(minutes: 10); try await wait("refusal") { time.sleepTimer == nil }
        XCTAssertEqual(box.notice?.problem, true); switches.mayShutDown = true; time.startSleepTimer(minutes: 1); try await Task.sleep(nanoseconds: 50_000_000); XCTAssertNotNil(time.sleepTimer); XCTAssertFalse(time.shutsDown); now += 61; time.tick(); XCTAssertEqual(switches.log, ["shut down"])
        XCTAssertTrue(time.shutsDown); now += 119; XCTAssertTrue(time.shutsDown); now += 1; XCTAssertFalse(time.shutsDown, "another app has stopped it"); time.stop()
    }
}

final class ClipboardMonitorTests: ToolboxTestCase {
    private func put(_ text: String, type: NSPasteboard.PasteboardType? = nil) { pasteboard.clearContents(); pasteboard.setString(text, forType: .string); if let type { pasteboard.setString("", forType: type) }; box.clipboard.check() }
    func testCopiesAreKeptButSecretsAreNot() {
        put("vorher"); box.start(); box.settings.clipboardEnabled = true; XCTAssertTrue(box.clipboard.items.isEmpty, "what was copied before stays out")
        put("bir"); put("gizli", type: .init("org.nspasteboard.ConcealedType")); put("iki"); XCTAssertEqual(box.clipboard.items.map(\.searchText), ["iki", "bir"]); XCTAssertEqual(box.clipboard.items.first?.app, "Örnek")
        XCTAssertTrue(box.clipboard.copy(box.clipboard.items[1])); XCTAssertEqual(pasteboard.string(forType: .string), "bir"); box.clipboard.check(); XCTAssertEqual(box.clipboard.items.count, 2)
        box.settings.clipboardExcluded = ["com.example.app"]; put("üç"); XCTAssertEqual(box.clipboard.items.count, 2); box.settings.clipboardEnabled = false; XCTAssertFalse(box.clipboard.running)
    }
    /// Any window of BStoeq creates the toolbox, also in a test. What somebody copied is read only once that is started.
    func testTheHistoryIsNotReadBeforeTheStart() {
        let folder = folder.appendingPathComponent("Clipboard"); ClipboardStore(folder: folder).add(ClipboardItem(content: .text("gizli"), app: "Örnek"))
        box = make(); XCTAssertTrue(box.clipboard.items.isEmpty); box.start(); XCTAssertEqual(box.clipboard.items.map(\.searchText), ["gizli"])
    }
    func testACopyBelongsToTheAppThatIsLeft() {
        box.start(); box.settings.clipboardEnabled = true; box.settings.clipboardExcluded = ["com.bank"]
        func write(_ text: String) { pasteboard.clearContents(); pasteboard.setString(text, forType: .string) }
        write("hesap"); box.clipboard.appLeft("com.bank", "Banka"); box.clipboard.check(); XCTAssertTrue(box.clipboard.items.isEmpty)
        write("geç gelen"); box.clipboard.check(); XCTAssertTrue(box.clipboard.items.isEmpty, "written a moment after the app was left")
        write("not"); box.clipboard.appLeft("com.notes", "Notlar"); XCTAssertEqual(box.clipboard.items.first?.app, "Notlar")
    }
    func testACopyIsNotMissedBetweenEmptyingAndWriting() {
        box.start(); box.settings.clipboardEnabled = true; pasteboard.clearContents(); box.clipboard.check()
        pasteboard.setString("geç", forType: .string); box.clipboard.check(); XCTAssertEqual(box.clipboard.items.map(\.searchText), ["geç"])
    }
    func testWhatIsTooLargeIsSaid() async throws {
        let long = String(repeating: "x", count: ClipboardStore.maximumText + 1); box.start(); box.settings.clipboardEnabled = true; put(long); XCTAssertTrue(box.clipboard.tooLarge); put("kısa"); XCTAssertFalse(box.clipboard.tooLarge)
        put(long); XCTAssertTrue(box.clipboard.copy(box.clipboard.items[0])); XCTAssertFalse(box.clipboard.tooLarge, "the row is the last copy now")
        // Noise cannot be packed.
        let side = 2700, noise = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
                                                                colorSpaceName: .deviceRGB, bytesPerRow: side * 3, bitsPerPixel: 24)); arc4random_buf(noise.bitmapData, side * side * 3)
        pasteboard.clearContents(); pasteboard.setData(noise.tiffRepresentation, forType: .tiff); box.clipboard.check(); XCTAssertFalse(box.clipboard.tooLarge, "encoded without holding anything up")
        try await wait("the picture", seconds: 20) { self.box.clipboard.tooLarge }; XCTAssertEqual(box.clipboard.items.count, 1)
        box.settings.clipboardEnabled = false; XCTAssertFalse(box.clipboard.tooLarge)
    }
    func testAPictureOnItsWayEndsWithTheList() async throws {
        func copy(_ side: Int) throws {
            let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            pasteboard.clearContents(); pasteboard.setData(bitmap.tiffRepresentation, forType: .tiff); box.clipboard.check()
        }
        var widths: [Int] { box.clipboard.items.compactMap { item in if case .image(_, let width, _) = item.content { width } else { nil } } }
        // The large one takes longest, so the small one would be there by then.
        box.start(); box.settings.clipboardEnabled = true; try copy(2); box.clipboard.clear(); try copy(1000)
        try await wait("the picture after clearing") { widths.contains(1000) }; XCTAssertEqual(widths, [1000])
        try copy(3); box.settings.clipboardEnabled = false; box.settings.clipboardEnabled = true; try copy(1100)
        try await wait("the picture after a pause") { widths.contains(1100) }; XCTAssertEqual(widths, [1100, 1000])
    }
    func testMissingFilesAreNotCopied() throws {
        let files = ["a", "b"].map(folder.appendingPathComponent); for file in files { try Data().write(to: file) }
        box.start(); box.settings.clipboardEnabled = true; pasteboard.clearContents(); pasteboard.writeObjects(files as [NSURL]); box.clipboard.check(); let item = try XCTUnwrap(box.clipboard.items.first)
        try FileManager.default.removeItem(at: files[0]); XCTAssertTrue(box.clipboard.copy(item)); XCTAssertEqual((pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL])?.map(\.lastPathComponent), ["b"])
        try FileManager.default.removeItem(at: files[1]); put("metin"); XCTAssertFalse(box.clipboard.copy(item)); XCTAssertEqual(pasteboard.string(forType: .string), "metin")
    }
    func testTheShortcutGoesWithTheHistory() {
        let shortcut = Shortcut(keyCode: 9, modifiers: 4096 | 256, label: ""), keys = ToolHotKeys()
        func free() -> Bool { defer { keys.unregister() }; return keys.register([(shortcut.keyCode, shortcut.modifiers, {})]) == 0 }
        box.start(); box.settings.clipboardShortcut = true; box.settings.clipboardEnabled = true; XCTAssertFalse(free()); XCTAssertTrue(box.isTaken(shortcut, besides: \.climateMenuShortcut))
        box.settings.clipboardEnabled = false; XCTAssertTrue(free(), "its switch is hidden now"); XCTAssertFalse(box.isTaken(shortcut, besides: \.climateMenuShortcut)); keys.stop()
    }
    func testImagesAndFiles() async throws {
        box.start(); box.settings.clipboardEnabled = true; pasteboard.clearContents(); pasteboard.writeObjects([URL(fileURLWithPath: "/etc/hosts") as NSURL]); box.clipboard.check(); XCTAssertEqual(box.clipboard.items.first?.content, .files(["/etc/hosts"]))
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 3, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        pasteboard.clearContents(); pasteboard.setData(bitmap.tiffRepresentation, forType: .tiff); box.clipboard.check(); put("sonra")
        try await wait("the picture") { self.box.clipboard.items.count == 3 }; XCTAssertEqual(box.clipboard.items.map(\.searchText), ["sonra", "", "hosts"])
        let item = box.clipboard.items[1]; guard case .image(_, 3, 2) = item.content else { return XCTFail("\(item)") }
        XCTAssertNotNil(box.clipboard.thumbnail(item)); XCTAssertTrue(box.clipboard.copy(item)); XCTAssertNotNil(pasteboard.data(forType: .png))
    }
}

final class ToolFileTests: ToolboxTestCase {
    func testBarcodesReadBack() throws {
        for kind in BarcodeKind.allCases {
            let text = kind == .code128 ? "BStoeq 2026" : "https://example.com/ğüş?a=1", image = try XCTUnwrap(Barcodes.make(text, kind: kind), kind.rawValue)
            XCTAssertEqual(Barcodes.read(image).map(\.text), [text], kind.rawValue)
        }
        XCTAssertEqual(Barcodes.read(try XCTUnwrap(Barcodes.make("Grüße", kind: .aztec))).map(\.text), ["Grüße"]); XCTAssertEqual(Barcodes.repaired("é"), "é")
        XCTAssertNil(Barcodes.make("", kind: .qr)); XCTAssertNil(Barcodes.make("ğ", kind: .code128)); XCTAssertNil(Barcodes.make(String(repeating: "x", count: 9000), kind: .qr))
        XCTAssertNotNil(ScannedCode(kind: "QR", text: "https://a.de").link); XCTAssertNil(ScannedCode(kind: "QR", text: "file:///etc/passwd").link); XCTAssertNil(ScannedCode(kind: "QR", text: "WIFI:S:x;;").link)
    }
    func testLongCodesCanBeReadOffThePage() throws {
        for (kind, length) in [(BarcodeKind.code128, 64), (.code128, 76), (.code128, 80), (.pdf417, 600)] {
            let text = String(String(repeating: "BStoeq 2026/abc-", count: 40).prefix(length))
            let renderer = ImageRenderer(content: BarcodePicture(image: try XCTUnwrap(Barcodes.make(text, kind: kind)), kind: kind).frame(width: 618).padding(20).background(.white)); renderer.scale = 2
            XCTAssertEqual(Barcodes.read(try XCTUnwrap(renderer.cgImage)).map(\.text), [text], "\(kind.rawValue) \(length)")
        }
    }
    private func draw(_ image: CIImage) throws -> CGImage { try XCTUnwrap(CIContext().createCGImage(image, from: image.extent)) }
    private func png(_ image: CGImage, _ name: String) throws -> URL {
        let file = folder.appendingPathComponent(name); try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])).write(to: file); return file
    }
    func testCodesAreFoundWhateverThePictureIsLike() throws {
        let text = "https://ornek.com/kampanya", code = CIImage(cgImage: try XCTUnwrap(Barcodes.make(text, kind: .qr)))
        let clear = try draw(code.applyingFilter("CIColorInvert").applyingFilter("CIMaskToAlpha").applyingFilter("CIColorInvert")); XCTAssertEqual(Barcodes.read(clear).map(\.text), [text], "black on nothing")
        let page = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 1200, height: 20_000)), scale = 300 / code.extent.width
        let long = try draw(code.transformed(by: CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: 450, ty: 9_000)).composited(over: page)), loaded = try XCTUnwrap(ToolImages.load(png(long, "uzun.png")))
        XCTAssertEqual(loaded.height, 20_000); XCTAssertEqual(Barcodes.read(loaded).map(\.text), [text], "in a long screenshot")
        let ticket = try XCTUnwrap(CIFilter(name: "CIQRCodeGenerator", parameters: ["inputMessage": Data([0, 159, 146, 150, 255, 254, 1, 200])])?.outputImage).transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        XCTAssertEqual(Barcodes.read(try draw(ticket)).map(\.text), [""], "bytes that are no text")
    }
    func testPicturesComeFromFilesBrowsersAndTheClipboard() async throws {
        let image = try XCTUnwrap(Barcodes.make("resim", kind: .qr)), icon = try XCTUnwrap(Barcodes.make("simge", kind: .qr))
        let file = try png(image, "resim.png"), note = folder.appendingPathComponent("not.txt"); try Data("x".utf8).write(to: note)
        func copy(_ address: URL?, _ picture: CGImage) {
            let item = NSPasteboardItem(); item.setData(NSBitmapImageRep(cgImage: picture).tiffRepresentation ?? Data(), forType: .tiff)
            if let address { item.setString(address.absoluteString, forType: address.isFileURL ? .fileURL : .URL) }; pasteboard.clearContents(); pasteboard.writeObjects([item])
        }
        func text(_ load: (() -> CGImage?)?) -> String? { load?().map(Barcodes.read)?.first?.text }
        copy(file, icon); XCTAssertEqual(text(ToolImages.pasteboard(pasteboard)), "resim", "the Finder's icon was read"); copy(note, icon); XCTAssertNil(ToolImages.pasteboard(pasteboard))
        copy(nil, image); XCTAssertEqual(text(ToolImages.pasteboard(pasteboard)), "resim")
        var pictures: [String?] = [], files: [[URL]] = []
        func drop(_ providers: [NSItemProvider] = [], multiple: Bool = false) { XCTAssertTrue(DropZone(text: "", choose: "", multiple: multiple, picture: { pictures.append(text($0)) }) { files.append($0) }.take(providers, from: pasteboard)) }
        copy(URL(string: "https://ornek.com/resim.png"), image); drop(); XCTAssertEqual(pictures, ["resim"]); XCTAssertEqual(files, [])
        pasteboard.clearContents(); pasteboard.writeObjects([file as NSURL, note as NSURL]); drop(); drop(multiple: true); XCTAssertEqual(files, [[file], [file, note]])
        // Photos and Mail only promise a picture, and SwiftUI fetches it.
        let promised = NSItemProvider(), data = try Data(contentsOf: file); promised.registerDataRepresentation(for: .png, visibility: .all) { $0(data, nil); return nil }
        pasteboard.clearContents(); drop([promised]); try await wait("the promised picture") { pictures == ["resim", "resim"] }
        let width = try await ToolImages.use({ Thread.isMainThread ? nil : image }) { $0.width }; XCTAssertEqual(width, image.width)
        do { try await ToolImages.use({ ToolImages.load(note) }) { _ in }; XCTFail("a text file is no picture") } catch { XCTAssertEqual(error as? ToolError, .message("Görsel okunamadı.")) }
    }
    func testEncryptingAndDecrypting() async throws {
        let file = folder.appendingPathComponent("çok gizli.txt"); try Data("içerik".utf8).write(to: file)
        let made = try await FileVault.encrypt([file], password: "pa ss\"ğ", tool: Self.archiveTool, control: JobControl()); XCTAssertEqual(made.lastPathComponent, "çok gizli.txt.7z")
        XCTAssertNil(try Data(contentsOf: made).range(of: Data("gizli".utf16.flatMap { [UInt8($0 & 255), UInt8($0 >> 8)] })), "the name is readable")
        do { _ = try await FileVault.decrypt(made, password: "falsch", tool: Self.archiveTool, control: JobControl()); XCTFail("a wrong password opened the file") } catch {}
        try FileManager.default.removeItem(at: file); let out = try await FileVault.decrypt(made, password: "pa ss\"ğ", tool: Self.archiveTool, control: JobControl())
        XCTAssertEqual(out.lastPathComponent, file.lastPathComponent); XCTAssertEqual(try Data(contentsOf: out), Data("içerik".utf8))
        let again = try await FileVault.decrypt(made, password: "pa ss\"ğ", tool: Self.archiveTool, control: JobControl()); XCTAssertEqual(again.lastPathComponent, "çok gizli (2).txt")
        let twice = try await FileVault.encrypt([out], password: "x", tool: Self.archiveTool, control: JobControl()); XCTAssertEqual(twice.lastPathComponent, "çok gizli.txt (2).7z")
        XCTAssertNotEqual(FileVault.account(for: made), FileVault.account(for: twice)); let moved = folder.appendingPathComponent("taşındı.7z"); let key = FileVault.account(for: twice); XCTAssertNotNil(key)
        try FileManager.default.moveItem(at: twice, to: moved); XCTAssertEqual(FileVault.account(for: moved), key)
        var plain = ArchiveOptions(); plain.format = .zip; let open = try await ArchiveService(tool: Self.archiveTool).create(files: [out], at: folder.appendingPathComponent("açık.zip"), options: plain, password: "", control: JobControl())
        do { _ = try await FileVault.decrypt(open[0], password: "x", tool: Self.archiveTool, control: JobControl()); XCTFail("an open archive was decrypted") } catch { XCTAssertEqual(error as? ToolError, .message("Bu arşiv parolalı değil.")) }
        let second = folder.appendingPathComponent("b.txt"); try Data("b".utf8).write(to: second)
        let both = try await FileVault.encrypt([file, second], password: "x", tool: Self.archiveTool, control: JobControl()), opened = try await FileVault.decrypt(both, password: "x", tool: Self.archiveTool, control: JobControl())
        XCTAssertEqual(try Set(FileManager.default.contentsOfDirectory(atPath: opened.path)), ["çok gizli.txt", "b.txt"]); XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: folder.path).contains { $0.hasPrefix(".bstoeq") })
        do { _ = try await FileVault.encrypt([file], password: "", tool: Self.archiveTool, control: JobControl()); XCTFail("empty password") } catch { XCTAssertEqual(error as? ToolError, .message("Parola boş olamaz.")) }
    }
    func testTheReasonIsNamedWhenEncryptingFails() async throws {
        let fm = FileManager.default
        func file(_ path: String) throws -> URL {
            let url = folder.appendingPathComponent(path); try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true); try Data("x".utf8).write(to: url); return url
        }
        func reason(_ files: [URL], decrypting: Bool = false) async -> ToolError? {
            do {
                _ = decrypting ? try await FileVault.decrypt(files[0], password: "x", tool: Self.archiveTool, control: JobControl()) : try await FileVault.encrypt(files, password: "x", tool: Self.archiveTool, control: JobControl())
                XCTFail("nothing was refused"); return nil
            } catch { return error as? ToolError ?? FileVault.reason(error, beside: files[0]) }
        }
        let note = try file("Proje/a.txt"), project = note.deletingLastPathComponent(); try fm.createSymbolicLink(at: project.appendingPathComponent("latest"), withDestinationURL: note)
        var found = await reason([project]); XCTAssertEqual(found, .message("Arşivin dışına çıkan bağlantılar ve sabit bağlantılar desteklenmiyor: %@", detail: "Proje/latest"))
        // It turns the reading direction around, so that a program can look like a picture.
        found = await reason([try file("fatura\u{202E}fdp.app")]); XCTAssertEqual(found, .message("Arşivde kullanılamayan ad veya yol: %@", detail: "fatura\u{202E}fdp.app"))
        found = await reason([folder.appendingPathComponent("yok.txt")]); XCTAssertEqual(found, .message("Dosya bulunamadı."))
        let locked = try file("Kilitli/a.txt"), made = try await FileVault.encrypt([locked], password: "x", tool: Self.archiveTool, control: JobControl())
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: locked.deletingLastPathComponent().path); defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.deletingLastPathComponent().path) }
        found = await reason([locked]); XCTAssertEqual(found, .message("Bu klasöre yazılamıyor: %@", detail: "Kilitli")); found = await reason([made], decrypting: true); XCTAssertEqual(found, .message("Bu klasöre yazılamıyor: %@", detail: "Kilitli"))
        for error in [ArchiveError.message("NOT_ENOUGH_SPACE"), ArchiveError.engine(2, "System ERROR:\nerrno=28 : No space left on device"), CocoaError(.fileWriteOutOfSpace)] as [Error] {
            XCTAssertEqual(FileVault.reason(error, beside: note), .message("Diskte yeterli yer yok."), "\(error)")
        }
        XCTAssertEqual(FileVault.reason(ArchiveError.message("ARCHIVE_PATH_CONFLICT: a"), beside: made), .message("İki öğenin adı aynı: %@", detail: "a")); XCTAssertNil(FileVault.reason(ArchiveError.password, beside: made))
    }
    func testWhatUsedToBeRefusedComesBackWhole() async throws {
        let fm = FileManager.default, project = folder.appendingPathComponent("Proje"), note = project.appendingPathComponent("👩‍💻 Notlar.txt"), months = ["Ocak/fatura.pdf", "Şubat/Fatura.pdf", "Ocak/Straße.txt", "Şubat/STRASSE.txt"].map(folder.appendingPathComponent)
        for file in [note] + months { try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true); try Data(file.path.utf8).write(to: file) }
        try fm.createSymbolicLink(atPath: project.appendingPathComponent("son").path, withDestinationPath: note.lastPathComponent)
        let made = try await FileVault.encrypt([project] + months, password: "x", tool: Self.archiveTool, control: JobControl()), back = try await FileVault.decrypt(made, password: "x", tool: Self.archiveTool, control: JobControl())
        for file in [note] + months { XCTAssertEqual(try String(contentsOf: back.appendingPathComponent(String(file.path.dropFirst(folder.path.count + 1))), encoding: .utf8), file.path) }
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: back.appendingPathComponent("Proje/son").path), note.lastPathComponent)
    }
    func testEjectingIsJudgedByWhatStaysMounted() async {
        func volume(_ name: String, _ disk: String) -> MountedVolume { MountedVolume(url: URL(fileURLWithPath: "/Volumes/" + name), name: name, kind: .external, size: 0, disk: disk) }
        let first = volume("1", "A"), second = volume("2", "A"), outer = volume("dış", "B"), image = volume("görüntü", "C"), everything = [first, second, outer, image]
        /// macOS unmounts all volumes of the disk but those in use; the disk with the image is in use until that is gone.
        func left(_ list: [MountedVolume], inUse: MountedVolume? = nil) async -> (named: [MountedVolume], mounted: [MountedVolume]) {
            var mounted = everything
            let named = await MountedVolume.eject(list, mounted: { mounted }) { volume in
                let before = mounted; mounted.removeAll { $0.disk == volume.disk && $0 != inUse && !($0 == outer && before.contains(image)) }
                if !before.contains(volume) || mounted.contains(where: { $0.disk == volume.disk }) { throw CocoaError(.fileNoSuchFile) }
            }
            return (named, mounted)
        }
        var result = await left(everything); XCTAssertEqual(result.named, []); XCTAssertEqual(result.mounted, [])
        result = await left([first]); XCTAssertEqual(result.named, []); XCTAssertEqual(result.mounted, [outer, image])
        result = await left([first], inUse: second); XCTAssertEqual(result.named, [second]); result = await left(everything, inUse: second); XCTAssertEqual(result.named, [second]); XCTAssertEqual(result.mounted, [second])
        result = await left([outer]); XCTAssertEqual(result.named, [outer]); XCTAssertEqual(result.mounted, everything)
    }
    /// Only with an image of its own. NSWorkspace leaves one with APFS attached, and that keeps the disk with its file in use.
    func testAnEjectedDiskImageIsReallyGone() async throws {
        func hdiutil(_ arguments: String...) throws -> String? {
            let process = Process(), pipe = Pipe(); process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil"); process.arguments = arguments; process.standardOutput = pipe; process.standardError = FileHandle.nullDevice
            try process.run(); let output = pipe.fileHandleForReading.readDataToEndOfFile(); process.waitUntilExit(); return process.terminationStatus == 0 ? String(decoding: output, as: UTF8.self) : nil
        }
        let image = folder.appendingPathComponent(UUID().uuidString + ".dmg"), mount = folder.appendingPathComponent("disk")
        guard try hdiutil("create", "-size", "20m", "-fs", "APFS", "-volname", "BSTTEST", image.path) != nil,
              let device = try hdiutil("attach", "-nobrowse", "-noautoopen", "-mountpoint", mount.path, image.path)?.split(whereSeparator: \.isWhitespace).first else { throw XCTSkip("No disk can be made here") }
        defer { _ = try? hdiutil("detach", "-force", String(device)) }
        let volume = try XCTUnwrap(MountedVolume.all(hidden: true).first { $0.url.resolvingSymlinksInPath() == mount.resolvingSymlinksInPath() }), left = await MountedVolume.eject([volume])
        XCTAssertEqual(left, []); XCTAssertEqual(try hdiutil("info")?.contains(image.lastPathComponent), false)
    }
    static func movie(at url: URL, seconds: Int = 2) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4), input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 180])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 180])
        writer.add(input); writer.startWriting(); writer.startSession(atSourceTime: .zero)
        for frame in 0..<(seconds * 20) {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            var buffer: CVPixelBuffer?; CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer); CVPixelBufferLockBaseAddress(buffer!, [])
            memset(CVPixelBufferGetBaseAddress(buffer!), Int32(frame * 5 % 256), CVPixelBufferGetDataSize(buffer!)); CVPixelBufferUnlockBaseAddress(buffer!, [])
            adaptor.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 20))
        }
        input.markAsFinished(); await writer.finishWriting()
    }
    /// Nothing can be written into the folder until the test is over.
    private func lock(_ folder: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        addTeardownBlock { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
    }
    func testMakingAGIF() async throws {
        let movie = folder.appendingPathComponent("film.mp4"); try await Self.movie(at: movie)
        func make(_ caption: String, loops: Bool = true) async throws -> URL { try await GIFJob(source: movie, start: 0.5, end: 1.5, framesPerSecond: 10, width: 160, caption: caption, loops: loops).run { _ in } }
        let first = try await make("Merhaba dünya"), second = try await make(""); XCTAssertEqual([first, second].map(\.lastPathComponent), ["film.gif", "film 2.gif"])
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(first as CFURL, nil)); XCTAssertEqual(CGImageSourceGetCount(source), 10)
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]; XCTAssertEqual(properties?[kCGImagePropertyPixelWidth] as? Int, 160); XCTAssertEqual(properties?[kCGImagePropertyPixelHeight] as? Int, 90)
        XCTAssertEqual((properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any])?[kCGImagePropertyGIFUnclampedDelayTime] as? Double ?? 0, 0.1, accuracy: 0.001)
        XCTAssertNotEqual(try Data(contentsOf: first), try Data(contentsOf: second)); let task = Task { try await make("x") }; task.cancel(); do { _ = try await task.value; XCTFail("not cancelled") } catch {}
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix("gif") }.count, 2)
        try lock(folder); do { _ = try await make(""); XCTFail("written") } catch { XCTAssertEqual(error as? ToolError, .unwritable(folder)) }
    }
    func testAGIFMadeInPartsIsTheSame() async throws {
        let movie = folder.appendingPathComponent("film.mp4"); try await Self.movie(at: movie)
        func make(_ partSize: Double) async throws -> (gif: URL, grays: [CGFloat], said: [[Double?]]) {
            let gif = try await GIFJob(source: movie, start: 0, end: 2, framesPerSecond: 10, width: 160, caption: "", loops: true, partSize: partSize).run { _ in }, source = try XCTUnwrap(CGImageSourceCreateWithURL(gif as CFURL, nil))
            func said(_ properties: CFDictionary?, _ key: CFString) -> Double? { ((properties as? [CFString: Any])?[kCGImagePropertyGIFDictionary] as? [CFString: Any])?[key] as? Double }
            let frames = 0..<CGImageSourceGetCount(source), loop = said(CGImageSourceCopyProperties(source, nil), kCGImagePropertyGIFLoopCount); XCTAssertEqual(CGImageSourceGetStatus(source), .statusComplete)
            return (gif, try frames.map { NSBitmapImageRep(cgImage: try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, $0, nil))).colorAt(x: 80, y: 45)?.greenComponent ?? 0 },
                    frames.map { [loop, said(CGImageSourceCopyPropertiesAtIndex(source, $0, nil), kCGImagePropertyGIFUnclampedDelayTime)] })
        }
        // With room for three pictures it takes seven parts.
        let whole = try await make(100e6), parts = try await make(3 * 160 * 90 * 4); XCTAssertNotEqual(try Data(contentsOf: whole.gif), try Data(contentsOf: parts.gif))
        XCTAssertEqual(parts.said, Array(repeating: [0, 0.1], count: 20)); XCTAssertEqual(parts.said, whole.said)
        // macOS takes the same picture of some films for two neighbours.
        XCTAssertEqual(parts.grays, parts.grays.sorted()); XCTAssertGreaterThan(Set(parts.grays).count, 10); for (part, whole) in zip(parts.grays, whole.grays) { XCTAssertEqual(part, whole, accuracy: 0.05) }
    }
    func testAWholePageIsCaptured() async throws {
        let html = "<html><body style='margin:0'><div style='height:3000px;background:linear-gradient(red,blue)'>x</div></body></html>", page = try XCTUnwrap(URL(string: "data:text/html;base64," + Data(html.utf8).base64EncodedString()))
        let png = try await PageCapture().capture(page, width: 600, format: .png); let image = try XCTUnwrap(NSBitmapImageRep(data: png.data)); XCTAssertEqual(Double(image.pixelsHigh) / Double(image.pixelsWide), 5, accuracy: 0.05); XCTAssertFalse(png.cut)
        let bottom = try XCTUnwrap(image.colorAt(x: 20, y: image.pixelsHigh - 10)); XCTAssertGreaterThan(bottom.blueComponent, 0.7, "the lower part is empty")
        let pdf = try await PageCapture().capture(page, width: 600, format: .pdf); XCTAssertTrue(pdf.data.starts(with: Data("%PDF".utf8)))
        XCTAssertNil(PageCapture.url(typed: "file:///etc")); XCTAssertNil(PageCapture.url(typed: "mailto:a@b.de")); XCTAssertEqual(PageCapture.url(typed: "example.com")?.absoluteString, "https://example.com")
    }
    private func page(_ html: String) -> URL { URL(string: "data:text/html;base64," + Data(html.utf8).base64EncodedString())! }
    /// Answers on this Mac only: slowly under a path that says so, and one without an answer keeps the visitor waiting.
    private func serve(_ answers: [String: String] = [:]) async throws -> (server: NWListener, root: String) {
        let parameters = NWParameters.tcp; parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let server = try NWListener(using: parameters), ready = expectation(description: "listening")
        server.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
        server.newConnectionHandler = { visitor in
            visitor.start(queue: .main)
            visitor.receive(minimumIncompleteLength: 1, maximumLength: 9999) { request, _, _, _ in
                let path = String(decoding: request ?? Data(), as: UTF8.self).components(separatedBy: " ").dropFirst().first ?? ""
                guard let answer = answers[path] else { return visitor.receive(minimumIncompleteLength: 1, maximumLength: 1) { _, _, _, _ in visitor.cancel() } }
                DispatchQueue.main.asyncAfter(deadline: .now() + (path.contains("slow") ? 1.5 : 0)) {
                    visitor.send(content: Data("HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Type: \(answer)".utf8), completion: .contentProcessed { _ in visitor.cancel() })
                }
            }
        }
        server.start(queue: .main); await fulfillment(of: [ready], timeout: 10); return (server, "http://127.0.0.1:\(try XCTUnwrap(server.port).rawValue)")
    }
    /// r, g or b in the middle of a picture, at these distances from its top.
    private func colors(_ data: Data, width: Int, at places: [Int]) throws -> String {
        let image = try XCTUnwrap(NSBitmapImageRep(data: data)), scale = image.pixelsWide / width
        return try places.map { y in
            let color = try XCTUnwrap(image.colorAt(x: image.pixelsWide / 2, y: y * scale), "\(y)"); return zip("rgb", [color.redComponent, color.greenComponent, color.blueComponent]).filter { $0.1 > 0.6 }.map { String($0.0) }.joined()
        }.joined(separator: " ")
    }
    func testAPageIsPicturedAsItIsSeen() async throws {
        // The stripes are red until the page moves, knows its visitor and has no scroll bar; the last one fades in.
        let html = """
            <body style="margin:0"><style>div{height:100px;background:red} #late{margin-top:2000px;background:lime;opacity:0;transition:opacity .3s}</style><div id=moves></div><div id=knows></div><div id=wide></div><div id=late></div><script>
            const on = e => e.style.background = 'lime'; let frames = 0; const frame = () => ++frames > 5 ? on(moves) : requestAnimationFrame(frame); frame()
            if (/Version\\/\\d+\\.\\d Safari\\//.test(navigator.userAgent)) on(knows)
            if (getComputedStyle(document.documentElement).scrollbarWidth == 'none') on(wide)
            new IntersectionObserver(seen => { if (seen[0].isIntersecting) late.style.opacity = 1 }).observe(late)</script>
            """
        let job = Task { try await PageCapture().capture(page(html), width: 400, format: .png).data }
        try await wait("the page") { NSApp.windows.contains { $0.contentView is WKWebView } }; let window = try XCTUnwrap(NSApp.windows.first { $0.contentView is WKWebView })
        try await Task.sleep(nanoseconds: 500_000_000); let shown = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        XCTAssertFalse(shown.contains { $0[kCGWindowNumber as String] as? Int == window.windowNumber }, "on the screen"); XCTAssertFalse(window.isKeyWindow)
        // Without an answer from here WebKit would ask the user, for a window that nobody sees.
        for name in ["webView:requestMediaCapturePermissionForOrigin:initiatedByFrame:type:decisionHandler:", "webView:requestGeolocationPermissionForOrigin:initiatedByFrame:decisionHandler:"] { XCTAssertTrue(PageCapture().responds(to: NSSelectorFromString(name)), name) }
        let data = try await job.value; XCTAssertEqual(try colors(data, width: 400, at: [50, 150, 250, 2350]), "g g g g")
    }
    func testSectionsAsHighAsTheWindowStaySo() async throws {
        let url = page("<body style='margin:0'><div style='position:fixed;top:0;height:50px;width:100%;background:red'></div><div style='height:100vh;background:blue'></div><div style='height:2000px;background:lime'></div>")
        let png = try await PageCapture().capture(url, width: 400, format: .png).data, image = try XCTUnwrap(NSBitmapImageRep(data: png)); XCTAssertEqual(image.pixelsHigh * 400 / image.pixelsWide, 2900)
        XCTAssertEqual(try colors(png, width: 400, at: [25, 75, 875, 925, 1825, 2725, 2895]), "r b b g g g g", "what stays in place is drawn once")
        let pdf = try await PageCapture().capture(url, width: 400, format: .pdf).data; XCTAssertEqual(PDFDocument(data: pdf)?.page(at: 0)?.bounds(for: .mediaBox).size, CGSize(width: 400, height: 2900))
    }
    func testAPageThatChangesWhileItIsDrawn() async throws {
        func capture(_ html: String) -> Task<Data, Error> { Task { try await PageCapture().capture(page("<style>body{margin:0;background:lime} div{height:100px}</style>" + html), width: 400, format: .png).data } }
        let head = capture("<div id=head style='position:sticky;top:0;background:blue'></div>" + (0..<30).map { "<div style='background:\(["red", "lime", "blue"][$0 % 3])'></div>" }.joined()
            + "<script>onscroll = () => head.style.height = scrollY > 50 ? '60px' : '100px'</script>")
        let dialog = capture("<div style='height:1350px'></div><div style='position:fixed;top:250px;height:400px;width:100%;background:red'></div>")
        // Every page is gone through twice, first to load it and then to draw it.
        let growing = capture("<div style='height:4000px'></div><div id=more style='height:0;background:blue'></div>"
            + "<script>let was = 0, times = 0; onscroll = () => { if (was < 900 && scrollY >= 900 && ++times == 2) more.style.height = '1500px'; was = scrollY }</script>")
        let scene = capture("<style>@keyframes clock { to { width: 9px } } @keyframes in { from { opacity: 0 } }</style><div style='height:2500px;animation:clock 60s' onanimationend=\"document.body.style.background = 'red'\"></div>"
            + "<div style='background:blue;animation:in 1s 9s both'></div><div style='background:red;animation:in 60s'></div>")
        let stripes = Array(stride(from: 105, to: 3100, by: 10)), striped = try await head.value, whole = try await dialog.value, grown = try await growing.value, first = try await scene.value
        XCTAssertEqual(try colors(striped, width: 400, at: stripes), stripes.map { ["r", "g", "b"][($0 / 100 - 1) % 3] }.joined(separator: " "), "a head that shrinks leaves a gap or takes something with it")
        XCTAssertEqual(try colors(whole, width: 400, at: [200, 300, 600, 700, 1300]), "g r r g g"); XCTAssertEqual(try colors(grown, width: 400, at: [3950, 4050, 5450]), "g b b")
        XCTAssertEqual(try colors(first, width: 400, at: [500, 1400, 2400, 2550, 2650]), "g g g b r", "the page has gone on to its next scene, or what comes late or slowly is missing")
    }
    func testAPageThatIsNeverReady() async throws {
        let (server, root) = try await serve(), late = ToolError.message("Sayfa zamanında yüklenmedi."); defer { server.cancel() }
        var ends: [String: Any] = [:]
        @discardableResult func capture(_ name: String, _ url: URL, patience: Double = 2) -> Task<Void, Never> {
            let page = PageCapture(); page.patience = (patience, patience); return Task { do { ends[name] = try await page.capture(url, width: 400, format: .png).data } catch { ends[name] = error } }
        }
        let endless = page("<script>onload = () => setTimeout(() => { while (true) {} }, 100)</script>x"); capture("script", endless); capture("answer", try XCTUnwrap(URL(string: root + "/never")))
        capture("picture", page("<body style='margin:0'><div style='height:1200px;background:lime'></div><img src='\(root)/never'>")); let given = capture("given up", endless, patience: 60)
        capture("growing", page("<body><script>let high = 1500; setInterval(() => document.body.style.height = (high += 3) + 'px', 40)</script>"))
        try await wait("the limits", seconds: 20) { ends.count == 4 }; given.cancel(); try await wait("the end") { ends.count == 5 }; XCTAssertTrue(ends["growing"] is Data)
        XCTAssertEqual(ends["script"] as? ToolError, late); XCTAssertEqual(ends["answer"] as? ToolError, late); XCTAssertTrue(ends["given up"] is CancellationError)
        XCTAssertEqual(try colors(XCTUnwrap(ends["picture"] as? Data, "one missing picture costs the page"), width: 400, at: [1100]), "g")
    }
    func testWhereAnAddressLeads() async throws {
        // The tests run without the app's Info.plist, so none of them would notice that plain http addresses never load there.
        let resources = Self.archiveTool.deletingLastPathComponent().deletingLastPathComponent(), info = try PropertyListSerialization.propertyList(from: Data(contentsOf: resources.appendingPathComponent("Info.plist")), format: nil) as? [String: Any]
        XCTAssertEqual(info?["NSAppTransportSecurity"] as? [String: Bool], ["NSAllowsArbitraryLoadsInWebContent": true])
        func sending(to path: String) -> String { "text/html\r\n\r\n<body style='background:red'><script>onload = () => setTimeout(() => location = '\(path)', 200)</script>x" }
        let bar = "<div style='position:fixed;top:0;height:50px;width:100%;background:blue'></div><div style='height:1500px'></div>"
        let (server, root) = try await serve(["/a": sending(to: "/slow"), "/slow": "text/html\r\n\r\n<body style='background:lime'>x", "/b": sending(to: "/slowfile"), "/slowfile": "application/zip\r\n\r\nPK",
                                              "/c": sending(to: "/never") + bar, "/pdf": "application/pdf\r\n\r\n%PDF-1.4", "/sent": "text/html\r\nContent-Disposition: attachment\r\n\r\nx"]); defer { server.cancel() }
        func capture(_ path: String) -> (page: PageCapture, job: Task<Data, Error>) { let page = PageCapture(); return (page, Task { try await page.capture(XCTUnwrap(URL(string: root + path)), width: 400, format: .png).data }) }
        let next = capture("/a"), kept = capture("/b"), nowhere = capture("/c"); nowhere.page.patience.page = 3
        for path in ["/pdf", "/sent"] { do { _ = try await capture(path).job.value; XCTFail(path) } catch { XCTAssertEqual(error as? ToolError, .message("Bu adres bir web sayfasına değil, bir dosyaya götürüyor.")) } }
        for (code, reason) in [-1003: ToolError.message("Bu adreste bir site bulunamadı."), -1009: .message("İnternet bağlantısı yok."), -1007: .message("Sayfa yüklenemedi (hata %@).", detail: "-1007")] {
            let (page, job) = capture("/never"); try await Task.sleep(nanoseconds: 100_000_000); page.webView(WKWebView(), didFailProvisionalNavigation: nil, withError: NSError(domain: NSURLErrorDomain, code: code))
            do { _ = try await job.value; XCTFail("\(code)") } catch { XCTAssertEqual(error as? ToolError, reason) }
        }
        let target = try await next.job.value, first = try await kept.job.value; XCTAssertEqual(try colors(target, width: 400, at: [500]), "g"); XCTAssertEqual(try colors(first, width: 400, at: [500]), "r", "a download leaves the page where it is")
        let same = try await nowhere.job.value; XCTAssertEqual(try colors(same, width: 400, at: [25, 500, 1400]), "b r r", "drawn a second time, a page has lost what stays in place")
    }
    func testALongPageHoldsNothingUp() async throws {
        // Noise takes longest to pack, and WebKit is slow only when it starts for the first time.
        let noise = "const x = c.getContext('2d'), d = x.createImageData(800, 3000), a = new Uint32Array(d.data.buffer); for (let i = 0; i < a.length; i++) a[i] = Math.random() * 2 ** 32 | 255 << 24; x.putImageData(d, 0, 0)"
        _ = try await PageCapture().capture(page("x"), width: 400, format: .png)
        var last = Date(), longest = 0.0; let clock = Timer.scheduledTimer(withTimeInterval: 0.005, repeats: true) { _ in longest = max(longest, -last.timeIntervalSinceNow); last = Date() }
        let data = try await PageCapture().capture(page("<canvas id=c width=800 height=3000></canvas><script>\(noise)</script>"), width: 800, format: .png).data; longest = max(longest, -last.timeIntervalSinceNow); clock.invalidate()
        let picture = try XCTUnwrap(NSBitmapImageRep(data: data)?.cgImage), begun = Date(); _ = NSBitmapImageRep(cgImage: picture).representation(using: .png, properties: [:]); XCTAssertLessThan(longest, -begun.timeIntervalSinceNow / 2)
    }
    func testTheToolForAWebPage() async throws {
        let (server, root) = try await serve(["/long": "text/html\r\n\r\n<body style='height:31000px'>x"]); defer { server.cancel() }
        box.settings.captureFolder = folder.path; box.settings.captureFormat = .pdf; box.settings.pageWidth = 390
        let window = ClickableWindow(WebCapturePage(box: box).frame(width: 660, height: 300, alignment: .top), width: 660, height: 300); defer { window.close() }
        func loading() -> Bool { NSApp.windows.contains { $0.contentView is WKWebView } }
        try await window.type(root + "/never", enter: true); try await wait("the page") { loading() }
        try await window.click("Vazgeç"); try await wait("Vazgeç") { !loading() }; XCTAssertNil(box.notice)
        try await window.type(root + "/long", enter: true); try await wait("the file", seconds: 20) { self.box.notice != nil }; let name = try XCTUnwrap(FileManager.default.contentsOfDirectory(atPath: folder.path).first { $0.hasSuffix(".pdf") })
        XCTAssertEqual(box.notice?.message, UserMessage("Kaydedildi: %@. Sayfa çok uzun olduğu için sonu kesildi.", detail: name)); XCTAssertEqual(box.notice?.problem, false)
        XCTAssertEqual(box.notice?.file?.lastPathComponent, name)
        XCTAssertEqual(PDFDocument(url: folder.appendingPathComponent(name))?.page(at: 0)?.bounds(for: .mediaBox).width, 390)
    }
    func testSelectingAnArea() throws {
        let view = AreaView(frame: NSRect(x: 0, y: 0, width: 400, height: 300)), window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true); window.isReleasedWhenClosed = false; window.contentView = view
        var results: [CGRect?] = []; view.finish = { results.append($0) }
        func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) throws -> NSEvent { try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: 300 - y), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)) }
        view.mouseDown(with: try mouse(.leftMouseDown, 200, 150)); view.mouseUp(with: try mouse(.leftMouseUp, 201, 150)); XCTAssertTrue(results.isEmpty)
        view.mouseDown(with: try mouse(.leftMouseDown, 200, 150)); view.mouseDragged(with: try mouse(.leftMouseDragged, 50, -20)); view.mouseUp(with: try mouse(.leftMouseUp, 50, -20)); XCTAssertEqual(results, [CGRect(x: 50, y: 0, width: 150, height: 150)])
        XCTAssertTrue(CaptureTools.pixels(CGSize(width: 101, height: 51), scale: 1) == (100, 50, false)); XCTAssertTrue(CaptureTools.pixels(CGSize(width: 3440, height: 1440), scale: 2).hevc)
    }
    func testALongCaptionIsComplete() throws {
        let image = try XCTUnwrap(CGContext(data: nil, width: 640, height: 360, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        func picture(_ caption: String) -> Data? { GIFJob.caption(caption, on: image)?.dataProvider?.data as Data? }
        let long = String(repeating: "Uzun bir açıklama ", count: 80); XCTAssertNotNil(picture(long))
        XCTAssertNotEqual(picture(long + "son"), picture(long + "SON"), "the end is missing"); XCTAssertNotEqual(picture("ilk " + long), picture("İLK " + long), "the beginning is missing")
    }
    func testAVideoThatMacOSCannotRead() async throws {
        let movie = folder.appendingPathComponent("film.mkv"); try Data("matroska".utf8).write(to: movie)
        do { _ = try await GIFJob.open(AVURLAsset(url: movie)); XCTFail("it was opened") } catch { XCTAssertEqual(error as? ToolError, .message("Bu video okunamadı. MKV ve WebM gibi biçimleri önce Dönüştürücü’de MP4’e çevir.")) }
    }
    /// Stands in for screencapture, which would take a real picture: leaves empty files or fails with the given words.
    private func takePictures(_ failure: @escaping () -> String = { "" }, seen: @escaping ([String]) async throws -> Void) {
        box.settings.captureFolder = folder.path; box.capture.mayCapture = { true }
        box.capture.screencapture = { arguments in
            try await seen(arguments); let error = failure()
            if error.isEmpty { for path in arguments where path.hasPrefix("/") { try Data().write(to: URL(fileURLWithPath: path)) } }
            return SystemTool.Output(status: error.isEmpty ? 0 : 1, text: "", error: error)
        }
    }
    func testOwnMessagesAreNotInThePicture() async throws {
        var open: [Int] = [], failure = ""; box.start(); box.windowVisible = { false }
        // It takes a moment, so that a message which is about to appear would do so.
        takePictures({ failure }, seen: { _ in try await Task.sleep(nanoseconds: 450_000_000); open.append(self.box.time.alerts.count) })
        for count in 1...2 { box.activate(.captureScreen); try await wait("picture \(count)") { !self.box.capture.busy } }
        try await wait("message") { self.box.time.alerts.count == 1 }; box.activate(.captureScreen); try await wait("the last picture") { !self.box.capture.busy }; XCTAssertEqual(open, [0, 0, 0])
        // Nobody has seen this one yet.
        failure = "Escape"; box.report("Mac uyutulamadı."); box.activate(.captureArea); try await wait("the problem") { self.box.time.alerts.contains { !$0.brief } }; try await wait("Escape") { !self.box.capture.busy }
    }
    func testAMessageShowsOnlyItsOwnFile() async throws {
        let file = folder.appendingPathComponent("a.png"); box.start(); box.windowVisible = { false }; box.capture.finished(file); XCTAssertEqual(box.notice?.file, file)
        try await wait("file") { self.box.time.alerts.last?.choices.map(\.titleKey) == ["Finder’da göster"] }
        box.say("Görüntü panoya kopyalandı."); XCTAssertNil(box.notice?.file); try await wait("copy") { self.box.time.alerts.last?.choices.isEmpty == true }
    }
    func testEveryPictureWaits() async throws {
        var calls: [[String]] = [], began = Date(); box.settings.captureDelay = 1; takePictures { calls.append($0 + ["\(Int(Date().timeIntervalSince(began)))"]) }
        for tool in [ToolKind.captureArea, .captureWindow, .captureScreen] { began = Date(); box.activate(tool); try await wait(tool.rawValue) { !self.box.capture.busy } }
        XCTAssertEqual(calls.map { $0.last ?? "" }, ["1", "1", "0"]); XCTAssertEqual(calls.last?.dropFirst(2).prefix(2), ["-T", "1"], "screencapture waits itself")
    }
    func testPicturesThatFailAndPicturesNobodyWants() async throws {
        var failure = ""; takePictures({ failure }, seen: { _ in })
        for (tool, clipboard, words, message) in [(ToolKind.captureScreen, true, "could not create image from display", "Görüntü panoya kopyalanamadı."), (.captureArea, true, "could not create image from rect", "Görüntü panoya kopyalanamadı."),
                                                  (.captureScreen, false, "could not create image from display", "Dosya yazılamadı."), (.captureArea, true, "Escape", nil), (.captureWindow, false, "Escape", nil)] {
            // The clipboard needs no folder.
            box.settings.captureToClipboard = clipboard; box.settings.captureFolder = clipboard ? "/nirgendwo" : folder.path; failure = words; box.notice = nil
            box.activate(tool); try await wait(tool.rawValue) { !self.box.capture.busy }; XCTAssertEqual(box.notice?.message.key, message, "\(tool.rawValue), \(words)")
        }
    }
    func testAMissingCaptureFolderIsReported() async throws {
        var calls = 0; takePictures { _ in calls += 1 }; box.settings.captureFolder = "/nirgendwo"; let missing = ToolError.message("Kayıt klasörü bulunamadı: %@", detail: "/nirgendwo")
        XCTAssertThrowsError(try box.capture.checkFolder()) { XCTAssertEqual($0 as? ToolError, missing) }; XCTAssertThrowsError(try box.capture.freshURL("Fotoğraf", "jpg")) { XCTAssertEqual($0 as? ToolError, missing) }
        box.activate(.captureArea); try await wait("report") { self.box.notice?.message.detail == "/nirgendwo" }; XCTAssertEqual(calls, 0); box.settings.captureFolder = folder.path; XCTAssertNoThrow(try box.capture.checkFolder())
        try lock(folder); XCTAssertThrowsError(try box.capture.checkFolder()) { XCTAssertEqual($0 as? ToolError, .unwritable(folder)) }
    }
    func testARefusedMicrophoneLeadsToTheSettings() async throws {
        box.capture.mayCapture = { true }; box.capture.mayUse = { _ in false }; box.settings.recordMicrophone = true
        box.capture.recordScreen(CGMainDisplayID()); try await wait("screen") { !self.box.capture.busy }; XCTAssertEqual(box.notice?.pane, "Privacy_Microphone"); XCTAssertNil(box.capture.recording)
    }
    /// The window takes a moment to fade out before a recording, and it can be opened again meanwhile.
    func testAWindowOpenedAgainKeepsItsPage() async throws {
        box.capture.mayCapture = { true }; box.capture.mayUse = { _ in false }; box.settings.recordMicrophone = true; box.hideWindow = { true }; box.page = .freeMemory
        box.capture.recordScreen(CGMainDisplayID()); try await Task.sleep(nanoseconds: 100_000_000); XCTAssertNil(box.page); box.page = .freeMemory
        try await wait("screen") { !self.box.capture.busy }; XCTAssertEqual(box.page, .freeMemory)
    }
}

final class ToolboxViewTests: ToolboxTestCase {
    /// Pages that ask macOS for the camera or the screen as soon as they appear.
    private static let asking: Set<ToolKind> = [.takePhoto, .takeVideo, .recordWindow]
    private func fill() {
        box.settings.clocks = [WorldClock(zone: "America/New_York"), WorldClock(zone: "Asia/Tokyo")]; var alarm = Alarm(); alarm.name = "Toplantı"; alarm.weekdays = [2, 3, 4]; box.settings.alarms = [alarm, Alarm()]
        box.settings.dates = [DateCountdown(name: "Tatil", date: Date().addingTimeInterval(86400 * 12)), DateCountdown(name: "Dünkü", date: Date().addingTimeInterval(-86400))]; box.settings.launchSets = [LaunchSet(name: "İş", items: ["/Applications/Safari.app", "https://example.com"])]
        box.settings.stopwatch.start(at: Date().addingTimeInterval(-100)); box.settings.stopwatch.lap(); box.settings.timer = Countdown(duration: 600); box.settings.timer.start(); box.settings.network.add(NetworkTotals(received: 5_000_000, sent: 900_000))
        box.settings.rates = ExchangeRates(day: "2026-12-24", perEuro: ["USD": 1.17, "TRY": 50, "EUR": 1]); box.clipboard.store.add(ClipboardItem(content: .text("Kopyalanan metin"), app: "Notlar")); box.clipboard.store.add(ClipboardItem(content: .files(["/a/Rapor.pdf"]), app: "Finder")); box.settings.clipboardEnabled = true; box.start()
    }
    /// Draws every page in every language; with BSTOEQ_RENDER_DIR the pictures are kept for looking at them.
    func testEveryPageDraws() async throws {
        fill(); let output = ProcessInfo.processInfo.environment["BSTOEQ_RENDER_DIR"].map(URL.init(fileURLWithPath:))
        for language in output == nil ? [AppLanguage.german] : [.turkish, .german] {
            self.language = language
            for tool in [nil] + ToolKind.allCases.filter({ $0.behavior == .page || $0.hasOptions }).map(Optional.some) where !(tool.map(Self.asking.contains) ?? false) {
                box.page = tool; let host = NSHostingView(rootView: ToolboxView(box: box).environment(\.locale, Locale(identifier: language.rawValue)).padding(36).frame(width: 760).background(Palette.page))
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 800), styleMask: [.borderless], backing: .buffered, defer: false); window.isReleasedWhenClosed = false; window.contentView = host
                try await Task.sleep(nanoseconds: tool == .systemMonitor || tool == .freeMemory ? (output == nil ? 400_000_000 : 2_600_000_000) : 60_000_000)
                window.setContentSize(host.fittingSize); host.layoutSubtreeIfNeeded(); XCTAssertGreaterThan(host.fittingSize.height, 120, tool?.rawValue ?? "grid"); XCTAssertLessThanOrEqual(host.fittingSize.width, 762, tool?.rawValue ?? "grid")
                if let output, let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: image); try image.representation(using: .png, properties: [:])?.write(to: output.appendingPathComponent("\(language.rawValue)-\(tool?.rawValue ?? "grid").png"))
                }
                window.contentView = nil; window.close()
            }
        }
    }
    /// A view in a window that never appears. SwiftUI prepares what VoiceOver reads only when somebody seems to listen.
    private func hosted(_ view: some View) -> NSHostingView<AnyView> {
        let host = NSHostingView(rootView: AnyView(view)), window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 800), styleMask: [.borderless], backing: .buffered, defer: false)
        func listen(_ on: Bool) { NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: on, with: "AXEnhancedUserInterface") }
        window.isReleasedWhenClosed = false; window.contentView = host; listen(true); addTeardownBlock { @MainActor in listen(false); window.contentView = nil; window.close() }
        return host
    }
    /// Everything VoiceOver finds in a view, with the name and value it reads.
    private func spoken(_ element: AnyObject) -> [(words: String, element: AnyObject)] {
        let name: String? = element.accessibilityLabel?() ?? nil, value: String? = element.accessibilityValueDescription?() ?? nil, children: [Any]? = element.accessibilityChildren?() ?? nil
        return [([name, value].compactMap { $0 }.joined(separator: " "), element)] + (children ?? []).flatMap { spoken($0 as AnyObject) }
    }
    /// SwiftUI's player looks for AVKit's class by its name and ends the app when nothing has loaded it.
    func testTheGIFPageShowsAVideo() async throws {
        _ = try XCTUnwrap(NSClassFromString("AVPlayerView")); let movie = folder.appendingPathComponent("film.mp4"); try await ToolFileTests.movie(at: movie, seconds: 1)
        let host = hosted(GIFPage(box: box, source: movie)); try await Task.sleep(nanoseconds: 200_000_000); host.layoutSubtreeIfNeeded(); XCTAssertGreaterThan(host.fittingSize.height, 400)
        XCTAssertTrue(Set(spoken(host).map(\.words)).isSuperset(of: ["Başlangıç 00:00.0", "Bitiş 00:00.0"]), "the sliders have no names")
    }
    /// SwiftUI starts the camera for the new page before it takes the old page away.
    func testTheNextCameraPageKeepsItsCamera() async throws {
        var asked = 0, said: ToolNotice?; box.capture.mayUse = { _ in asked += 1; said = self.box.notice; return false }; box.page = .takePhoto; let host = hosted(ToolboxView(box: box)); try await wait("photo") { self.box.camera.failed }
        for (count, page) in [(2, ToolKind.takeVideo), (3, .takePhoto)] {
            box.page = page; try await wait(page.rawValue) { asked == count }; try await Task.sleep(nanoseconds: 200_000_000)
            XCTAssertTrue(box.camera.failed, "the page before \(page.rawValue) has switched it off"); XCTAssertNil(said, "that was the try before")
        }
        _ = try XCTUnwrap(spoken(host).first { $0.words == "Yeniden dene" }).element.accessibilityPerformPress?(); try await wait("another try") { asked == 4 && self.box.camera.failed }
        box.page = nil; try await wait("the end") { !self.box.camera.failed }
    }
    func testATileReactsWhereverItIsClicked() async throws {
        let window = ClickableWindow(ToolTile(box: box, tool: .checksum).frame(width: 260, height: 70), width: 260, height: 70); defer { window.close() }
        for (x, y) in [(20.0, 20.0), (245, 62), (130, 35)] { box.page = nil; try await window.click(x, y); XCTAssertEqual(box.page, .checksum, "\(x), \(y)") }
    }
    private func open(_ tool: ToolKind) async throws -> ClickableWindow {
        box.page = tool; let window = ClickableWindow(ToolboxView(box: box).environment(\.locale, box.localizer.locale).padding(30).frame(width: 772, height: 700, alignment: .top), width: 772, height: 700)
        try await Task.sleep(nanoseconds: 300_000_000); return window
    }
    func testADoubleClickCountsOnce() async throws {
        let page = try await open(.alarm); try await page.type("   "); try await page.click("Alarm ekle"); try await page.click("Alarm ekle", count: 2); XCTAssertEqual(box.settings.alarms.map(\.name), [""]); XCTAssertTrue(page.texts.contains { $0.contains("08:00") }, "also as 08:00 AM"); page.close()
        for name in ["Fırını kapat", "İlaç"] { box.time.raise(ToolAlert(symbol: "bell", titleKey: "Alarm", name: name, sound: "Glass")) }
        let alerts = ClickableWindow(AlertPanelView(box: box, time: box.time).frame(height: 260, alignment: .top), width: 344, height: 260); defer { alerts.close() }; try await Task.sleep(nanoseconds: 300_000_000)
        try await alerts.click("Tamam"); try await alerts.click("Tamam", count: 2); XCTAssertEqual(box.time.alerts.map(\.name), ["İlaç"]); try await alerts.click("Tamam"); XCTAssertTrue(box.time.alerts.isEmpty)
    }
    func testAnEmptyTimerDoesNotStart() async throws {
        box.settings.timer = Countdown(duration: 0); let page = try await open(.timer); defer { page.close() }; XCTAssertEqual(page.names(.textField), ["sa", "dk", "sn"])
        try await page.click("Başlat"); XCTAssertFalse(box.settings.timer.active); box.settings.timer = Countdown(duration: 60); try await Task.sleep(nanoseconds: 100_000_000); try await page.click("Başlat"); XCTAssertTrue(box.settings.timer.running)
    }
    func testAClosedWindowRestsAndIsUpToDateWhenItOpens() async throws {
        defer { NSTimeZone.default = NSTimeZone.system }
        box.settings.stopwatch.start(); var page = try await open(.stopwatch)
        func moves() async throws -> Bool { try await Task.sleep(nanoseconds: 100_000_000); let before = page.texts; try await Task.sleep(nanoseconds: 300_000_000); return page.texts != before }
        var moving = try await moves(); XCTAssertTrue(moving); box.windowClosed(); moving = try await moves(); XCTAssertFalse(moving); box.windowHidden = false; moving = try await moves(); XCTAssertTrue(moving); page.close()
        // Past 23:00 here, and past 01:00 of the next day two zones further on.
        let now = Date(), hours = 23 - Int(now.timeIntervalSince1970) / 3600 % 24, zone = hours > 11 ? hours - 24 : hours
        NSTimeZone.default = try XCTUnwrap(TimeZone(secondsFromGMT: zone * 3600)); box.settings.dates = [DateCountdown(name: "Tatil", date: now + 3600)]; page = try await open(.daysUntil); defer { page.close() }; XCTAssertTrue(page.texts.contains("Yarın"))
        box.windowClosed(); try await Task.sleep(nanoseconds: 100_000_000); NSTimeZone.default = try XCTUnwrap(TimeZone(secondsFromGMT: (zone + 2) * 3600)); box.windowHidden = false; try await Task.sleep(nanoseconds: 200_000_000); XCTAssertTrue(page.texts.contains("Bugün"))
    }
    func testCitiesThatAreThereMakeRoomForOthers() async throws {
        let turkish = Locale(identifier: "tr"), found = WorldClock.search("arjantin", locale: turkish); box.settings.clocks = found.prefix(8).map(WorldClock.init)
        let page = try await open(.worldClock); defer { page.close() }; XCTAssertEqual(page.names(.slider), ["Zaman çevirici"]); try await page.type("arjantin"); XCTAssertTrue(page.texts.contains(WorldClock.city(found[8], locale: turkish)))
        box.settings.clocks = found.map(WorldClock.init); try await Task.sleep(nanoseconds: 100_000_000); XCTAssertTrue(page.texts.contains("Zaten listede."))
        try await page.type("Pekin"); XCTAssertTrue(page.texts.contains("Şehir bulunamadı. Aynı saat dilimindeki büyük bir şehri dene."))
    }
    private func files(_ names: String...) throws -> [URL] { try names.map { let url = folder.appendingPathComponent($0); try Data().write(to: url); return url } }
    private func encryptPage(_ engine: URL? = nil) -> ClickableWindow { ClickableWindow(VStack { EncryptPage(box: box, engine: engine ?? Self.archiveTool) }.frame(width: 600, height: 460, alignment: .top), width: 600, height: 460) }
    private func typePasswords(_ window: ClickableWindow) async throws { try await window.type("x"); try await window.type("x", field: 1, enter: true) }
    func testAnEncryptionOutlivesItsPage() async throws {
        // An engine that waits until "go" is there makes a job last as long as it has to. It goes away with its folder.
        let go = folder.appendingPathComponent("go"), engine = folder.appendingPathComponent("motor"), files = try files("a.txt", "b.txt")
        try Data("#!/bin/sh\nwhile [ -e \"$0\" ] && [ ! -e '\(go.path)' ]; do sleep 0.05; done\nexec '\(Self.archiveTool.path)' \"$@\"\n".utf8).write(to: engine); try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: engine.path)
        let window = encryptPage(engine); defer { window.close() }
        try await window.drop([files[0]]); try await typePasswords(window); XCTAssertNotNil(box.vaultJob, "Return did not start it")
        // The page opened again shows the job and, beside the progress, the button that ends it.
        let returned = encryptPage(engine); defer { returned.close() }
        let progress = try XCTUnwrap(returned.parts(NSProgressIndicator.self).first, "the running job is not shown"), place = progress.convert(progress.bounds, to: nil)
        try await returned.click(place.maxX + 25, 460 - place.midY); try await wait("the end of the job") { self.box.vaultJob == nil && returned.parts(NSProgressIndicator.self).isEmpty }
        try await typePasswords(window); let job = try XCTUnwrap(box.vaultJob).control
        try await window.drop([files[1]]); try await typePasswords(window); XCTAssertTrue(box.vaultJob?.control === job, "a second job started")
        try Data().write(to: go); try await wait("the first file") { self.box.vaultJob == nil }
        // The file that came later is still there, and so is its password.
        try await window.type("x", field: 1, enter: true); try await wait("the second file") { self.box.vaultJob == nil && files.allSatisfy { FileManager.default.fileExists(atPath: $0.path + ".7z") } }
    }
    func testEncryptingAnArchiveIsChosenForThatOneOnly() async throws {
        // Empty ones: the page looks into the keychain for the password of a real archive.
        let archives = try files("bir.zip", "iki.7z"), window = encryptPage(); defer { window.close() }
        try await window.drop([archives[0]]); try await wait("the only field") { window.parts(NSSecureTextField.self).count == 1 }
        let choice = try XCTUnwrap(window.parts(NSSegmentedControl.self).first); choice.selectedSegment = 1; choice.sendAction(choice.action, to: choice.target); try await wait("the second field") { window.parts(NSSecureTextField.self).count == 2 }
        try await typePasswords(window); try await wait("the job") { self.box.vaultJob == nil && FileManager.default.fileExists(atPath: archives[0].path + ".7z") }
        try await window.drop([archives[1]]); try await wait("the next archive") { !window.parts(NSSecureTextField.self).isEmpty }; XCTAssertEqual(window.parts(NSSecureTextField.self).count, 1, "it is not opened but encrypted")
    }
    func testThePageSaysWhyItCannotEncrypt() async throws {
        let window = encryptPage(); defer { window.close() }
        try await window.drop(try files("a\u{202E}b.txt")); try await typePasswords(window); try await wait("the reason") { self.box.notice?.message == UserMessage("Arşivde kullanılamayan ad veya yol: %@", detail: "a\u{202E}b.txt") }
    }
    func testChecksumsAnswerEveryInput() async throws {
        let window = ClickableWindow(VStack { ChecksumPage(box: box) }.frame(width: 600), width: 600, height: 500); defer { window.close() }
        try await window.drop([folder]); try await wait("the message") { self.box.notice?.message.key == "Klasörlerin ve uygulamaların özeti hesaplanamaz. Tek bir dosya seç." }
        try await window.drop(try files("a.txt")); try await wait("the digests") { window.parts(NSTextField.self).contains { $0.isEditable } }; XCTAssertNil(box.notice, "the old message stays")
        let height = window.window.contentView?.fittingSize.height ?? 0; try await window.type("sha256-abc="); try await wait("the answer") { window.window.contentView?.fittingSize.height ?? 0 > height }
    }
}

final class TextPageTests: ToolboxTestCase {
    private func open(_ page: some View, height: CGFloat = 460) async throws -> ClickableWindow {
        let window = ClickableWindow(VStack(alignment: .leading, spacing: 14) { page }.padding(20).frame(width: 660, height: height, alignment: .top), width: 660, height: height)
        try await Task.sleep(nanoseconds: 100_000_000); return window
    }
    /// The field or editor with this number gets the focus and then the text, as from the keyboard.
    @discardableResult private func type(_ text: String, _ index: Int = 0, in window: ClickableWindow) async throws -> NSTextView {
        func inputs(_ view: NSView) -> [NSView] { view is NSTextView || (view as? NSTextField)?.isEditable == true ? [view] : view.subviews.flatMap(inputs) }
        window.window.makeFirstResponder(try XCTUnwrap(window.window.contentView.map(inputs)?[index])); let editor = try XCTUnwrap(window.window.firstResponder as? NSTextView)
        editor.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0)); try await Task.sleep(nanoseconds: 30_000_000); return editor
    }
    private func shows(_ text: String, _ window: ClickableWindow) -> Bool { window.texts.contains { $0.contains(text) } }
    func testUndoAroundATransformation() async throws {
        let observers = AppDelegate.announceUndo(); defer { observers.forEach(NotificationCenter.default.removeObserver) }
        let window = try await open(TransformPage(box: box)); defer { window.close() }
        let editor = try await type("   abc   ", in: window), undo = try XCTUnwrap(editor.undoManager)
        try await window.click("Satır boşluklarını kırp"); XCTAssertEqual(editor.string, "abc"); XCTAssertFalse(undo.canUndo, "the steps belong to a longer text")
        try await type(" sonra", in: window); try await window.click("Geri al"); XCTAssertEqual(editor.string, "abc sonra", "what was typed since then stays")
        undo.undo(); try await wait("the page to notice it") { self.shows("3 karakter · 1 sözcük · 1 satır", window) }; XCTAssertEqual(editor.string, "abc")
        try await window.click("Geri al"); XCTAssertEqual(editor.string, "   abc   "); XCTAssertFalse(undo.canUndo)
    }
    func testLaunchGroups() async throws {
        box.settings.launchSets = (1...3).map { LaunchSet(name: "Grup \($0)", items: $0 == 2 ? ["https://a.de", "https://b.de", "https://c.de"] : []) }
        let window = try await open(LaunchPage(box: box), height: 900); defer { window.close() }
        var items: [[String]] { box.settings.launchSets.map(\.items) }; var names: [String] { box.settings.launchSets.map(\.name) }
        try await window.click("Kaldır"); try await window.click("Kaldır", count: 2); XCTAssertEqual(items[1], ["https://b.de", "https://c.de"], "a double click takes one row away")
        // The fields are name and address of the first group, then of the second.
        let address = try await type("ornek.com", 1, in: window); try await window.click("Ekle", 1); XCTAssertFalse(items[1].contains("https://ornek.com"), "typed for the other group")
        address.doCommand(by: #selector(NSResponder.insertNewline)); try await wait("Return") { items[0] == ["https://ornek.com"] }
        try await type("ornek.com", 1, in: window); try await window.click("Ekle"); XCTAssertEqual(items[0], ["https://ornek.com"], "once is enough")
        try await window.click("Sil"); try await window.click("Sil", count: 2); XCTAssertEqual(names, ["Grup 2", "Grup 3"])
        try await window.click("Yeni grup"); XCTAssertEqual(names, ["Grup 2", "Grup 3", "Grup 1"]); try await window.click("Yeni grup"); XCTAssertEqual(names.last, "Grup 4")
    }
    func testClipboardRows() async throws {
        let store = ClipboardStore(folder: folder.appendingPathComponent("Clipboard")), texts = ["Işık bir": 5000.0, "iki": 4000, "üç": 3000, " \n ": 2000, String(repeating: " ", count: 400) + "sonda": 57]
        for (text, age) in texts { store.add(ClipboardItem(content: .text(text), date: Date(timeIntervalSinceNow: -age), app: "Örnek")) }
        store.add(ClipboardItem(content: .files(["/tmp/Rapor.pdf"]), date: Date(timeIntervalSinceNow: -7200), app: "Finder"))
        box = make(); box.start(); let clipboard = box.clipboard, window = try await open(ClipboardPage(box: box, clipboard: clipboard)); defer { window.close() }
        XCTAssertTrue(shows("sonda, Örnek", window), "blank space in front takes no room"); XCTAssertTrue(shows("Yalnızca boşluk, Örnek", window))
        try await wait("a minute later", seconds: 10) { self.shows("sonda, Örnek, 1 dakika önce", window) }
        try await window.click("Yıldızla", 2); XCTAssertEqual(clipboard.items.filter(\.favorite).map(\.searchText), ["üç"]); XCTAssertEqual(window.texts.filter { $0 == "Yıldızı kaldır" }.count, 1)
        try await window.click("Sil"); try await window.click("Sil", count: 2); XCTAssertEqual(clipboard.items.count, 5, "a double click takes one row away")
        for (query, found) in [("ISIK", ["Işık bir"]), ("rapor", ["Rapor.pdf"]), ("ORNEK", ["Yalnızca boşluk", "üç", "iki", "Işık bir"]), ("yokki", [])] {
            try await type(query, in: window); XCTAssertEqual(["Yalnızca boşluk", "üç", "iki", "Işık bir", "Rapor.pdf"].filter { shows($0 + ", ", window) }, found, query)
        }
        XCTAssertTrue(shows("Eşleşen öğe yok", window))
    }
    func testMissingAccessIsSaid() async throws {
        // Only the general pasteboard is ever refused, so this one has to say it on its own.
        final class Refused: NSPasteboard {}
        class_addMethod(Refused.self, NSSelectorFromString("accessBehavior"), imp_implementationWithBlock({ _ in 3 } as @convention(block) (AnyObject) -> Int), "q@:")
        let real: AnyClass = try XCTUnwrap(object_setClass(pasteboard, Refused.self)); defer { object_setClass(pasteboard, real) }
        box.start(); box.settings.clipboardEnabled = true; let window = try await open(ClipboardPage(box: box, clipboard: box.clipboard)); defer { window.close() }
        XCTAssertTrue(shows("Diğer Uygulamalardan Yapıştır", window)); XCTAssertTrue(shows("Sistem Ayarlarını aç", window)); XCTAssertFalse(shows("Bir şey kopyaladığında burada görünür.", window))
        object_setClass(pasteboard, real); try await wait("access") { !self.shows("Sistem Ayarlarını aç", window) }; XCTAssertTrue(shows("Bir şey kopyaladığında burada görünür.", window))
    }
    func testTheEditMenuKnowsRedo() {
        let menu = AppDelegate.editMenu { self.box.L($0) }, redo = menu.items.first { $0.title == "Yinele" }
        XCTAssertEqual(redo?.keyEquivalent, "Z"); XCTAssertEqual(redo?.action, NSSelectorFromString("redo:")); XCTAssertTrue(menu.items.allSatisfy { Localizer.catalog[$0.title] != nil })
    }
    func testANewPictureStartsANewUndoHistory() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["BSTOEQ_VISION_TESTS"] == "1", "Set BSTOEQ_VISION_TESTS=1 to run the Vision models")
        let window = ClickableWindow(VStack { RecognizePage(box: box, pasteboard: pasteboard) }.frame(width: 700, height: 500, alignment: .top), width: 700, height: 500); defer { window.close() }
        func editor(_ view: NSView?) -> NSTextView? { view as? NSTextView ?? view?.subviews.lazy.compactMap(editor).first }
        func paste(_ text: String) async throws {
            let picture = NSImage(size: NSSize(width: 600, height: 120), flipped: false) { area in
                NSColor.white.setFill(); area.fill(); NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 36)]).draw(at: NSPoint(x: 30, y: 40)); return true
            }
            pasteboard.clearContents(); pasteboard.writeObjects([picture]); try await window.click(250, 171); try await wait(text, seconds: 20) { editor(window.window.contentView)?.string == text }
        }
        try await paste("Uzun bir metin"); let text = try XCTUnwrap(editor(window.window.contentView))
        window.window.makeFirstResponder(text); text.insertText(" daha", replacementRange: NSRange(location: text.string.utf16.count, length: 0)); XCTAssertEqual(text.undoManager?.canUndo, true)
        try await paste("Merhaba"); XCTAssertEqual(text.undoManager?.canUndo, false, "undoing would reach past the end of the new text")
    }
}

/// Uses the real switches of this Mac for a moment and puts them back. Only with BSTOEQ_LIVE_TOOLS=1.
final class LiveToolTests: ToolboxTestCase {
    func testRealSwitches() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["BSTOEQ_LIVE_TOOLS"] == "1", "Set BSTOEQ_LIVE_TOOLS=1 to use the real switches of this Mac")
        let real = SystemSwitches()
        func assertions() async throws -> Bool { try await SystemTool.run("/usr/bin/pmset", ["-g", "assertions"]).text.contains("named: \"BStoeq\"") }
        try real.preventSleep(true); var held = try await assertions(); XCTAssertTrue(held); try real.preventSleep(false); held = try await assertions(); XCTAssertFalse(held)
        let desktop = real.desktopHidden; try real.setDesktopHidden(!desktop); XCTAssertEqual(real.desktopHidden, !desktop); try real.setDesktopHidden(desktop); XCTAssertEqual(real.desktopHidden, desktop)
        try real.setMicrophoneMuted(true); XCTAssertTrue(real.microphoneMuted); try real.setMicrophoneMuted(false); XCTAssertFalse(real.microphoneMuted)
        XCTAssertNotNil(real.wifiOn); let names = await real.shortcutNames(); print("shortcuts:", names.count)
        box.display.refresh(); print("displays:", box.display.displays.map { "\($0.name) \($0.modes.count) modes, current \($0.current.map { "\($0.width)x\($0.height)" } ?? "?")" }); XCTAssertFalse(box.display.displays.isEmpty)
        for display in box.display.displays { XCTAssertTrue(display.modes.contains { $0.choice == display.current }, display.name) }
        print("volumes:", MountedVolume.all().map { "\($0.kind) \($0.size)" }); XCTAssertFalse(MountedVolume.all().contains { $0.url.path == "/" })
    }
    func testRealRatesAndPage() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["BSTOEQ_LIVE_TOOLS"] == "1", "Set BSTOEQ_LIVE_TOOLS=1 to use the network")
        let (data, _) = try await URLSession.shared.data(from: ExchangeRates.source); let rates = try XCTUnwrap(ExchangeRates(xml: data)); XCTAssertNotNil(rates.perEuro["TRY"]); XCTAssertNotNil(rates.perEuro["USD"])
        let page = try await PageCapture().capture(XCTUnwrap(URL(string: "https://example.com")), width: 1024, format: .jpg); XCTAssertNotNil(NSBitmapImageRep(data: page.data))
    }
}
