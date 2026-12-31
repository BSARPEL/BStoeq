import FanCore
import SwiftUI
import XCTest
@testable import BStoeq
@testable import BStoeqCore

@MainActor final class StandInFans: FanDriving {
    var installation = FanInstallation.ready
    var answer: (state: FanController.State, overheated: Bool)? = (.holding, false)
    var log: [String] = []
    /// The user thinks better of it in the password dialog.
    var cancels = false
    nonisolated init() {}
    func hold(_ speeds: [Double], force: Bool) async -> (state: FanController.State, overheated: Bool)? {
        log.append("hold " + speeds.map { "\(Int($0.rounded()))" }.joined(separator: " ") + (force ? " force" : "")); return answer
    }
    func look() async -> FanController.State? { log.append("look"); return answer?.state }
    func release() { log.append("release") }
    func install() async throws { log.append("install"); installation = .ready }
    func remove() async throws { if cancels { throw ToolError.cancelled }; log.append("remove"); installation = .missing }
}

/// Sensors and fans that always say the same, or nothing at all.
final class StandInSensors: SMCAccess {
    private let values: [String: Double]
    var silent = false
    init(_ values: [String: Double]) { self.values = values }
    func keys() -> [String] { silent ? [] : Array(values.keys) }
    func read(_ key: String) -> SMCValue? { silent ? nil : values[key].flatMap { SMCValue.encode($0, type: "flt ") } }
    func write(_ key: String, _ value: SMCValue) -> Bool { false }
}

final class ClimateToolTests: ToolboxTestCase {
    private var climate: ClimateTool { box.climate }
    /// The moment the test runs: XCTest makes all of them at once, long before the last one begins.
    private lazy var start = Date()
    private func snapshot(_ heat: Double, speed: Double = 1300, taken: Bool = false, flag: Bool = false) -> ClimateReader.Snapshot {
        var result = ClimateReader.Snapshot(); result.flag = flag; result.fans = [0, 1].map { Fan(id: $0, speed: speed, lowest: 1000, highest: 5000, forced: taken) }
        result.sensors = ["Tp04": heat, "TB0T": 30]; result.climate = Climate(sensors: result.sensors, averageCPU: heat - 10, highestCPU: heat, averageGPU: 40); return result
    }
    private func feed(_ heat: Double, after seconds: Double, taken: Bool = false, flag: Bool = false) async throws {
        climate.take(snapshot(heat, taken: taken, flag: flag), at: start + seconds); try await Task.sleep(nanoseconds: 40_000_000)
    }

    /// The rules are on from the start, but only the helper can reach the fans, and only the user can install it.
    func testNothingHappensUnasked() async throws {
        fans.installation = .missing; box.start(); XCTAssertEqual(climate.settings.fans.mode, .rulesGradual); try await feed(99, after: 0); XCTAssertEqual(fans.log, []); XCTAssertEqual(climate.fanState, .idle); XCTAssertTrue(box.time.alerts.isEmpty); XCTAssertNil(climate.fanNote)
    }
    func testAHelperThatWasThereIsMissed() async throws {
        box.start(); box.stop(); fans.installation = .missing; box = make(); box.start(); XCTAssertEqual(box.time.alerts.map(\.titleKey), ["Fanlar macOS’ta"]); climate.installHelper(); try await wait("install") { !self.climate.installing }
        climate.removeHelper(); try await wait("remove") { !self.climate.installing }; box.stop(); box = make(); climate.settings.fans.mode = .rulesGradual; box.start(); XCTAssertTrue(box.time.alerts.isEmpty, "the user removed it")
    }
    func testASwitchedOffHelperIsMentionedOnce() async throws {
        fans.installation = .disabled; box.start(); XCTAssertEqual(box.time.alerts.count, 1); XCTAssertTrue(box.time.alerts[0].name.contains("Sistem Ayarları")); box.stop(); box = make(); box.start(); XCTAssertTrue(box.time.alerts.isEmpty)
        box.stop(); fans.installation = .ready; box = make(); box.start(); box.stop(); fans.installation = .outdated; box = make(); box.start(); XCTAssertEqual(box.time.alerts.count, 1, "something new")
        climate.installHelper(); try await wait("install") { !self.climate.installing }; box.stop(); fans.installation = .outdated; box = make(); box.start(); XCTAssertEqual(box.time.alerts.count, 1, "the next update")
    }
    func testACancelledRemovalChangesNothing() async throws {
        box.start(); climate.settings.fans.gradual = 1; climate.settings.fans.mode = .maximum; try await feed(50, after: 0); fans.cancels = true; climate.removeHelper(); XCTAssertEqual(fans.log.last, "release"); try await wait("cancel") { !self.climate.installing }
        XCTAssertEqual(climate.settings.fans.mode, .maximum); XCTAssertNil(box.notice); try await feed(50, after: 3); XCTAssertTrue(fans.log.last!.hasPrefix("hold"))
    }
    /// After a power failure the router needs longer than the Mac.
    func testAMailWaitsForTheNetwork() async throws {
        var sent: [String] = [], answers: [Error?] = [ToolError.message(ClimateMail.unreachable, detail: "x"), ToolError.message(ClimateMail.unreachable, detail: "x"), nil]
        climate.settings.mail.on = true; climate.patience = 0; climate.deliver = { _, subject, body in sent.append(subject + "|" + body); if let error = answers.removeFirst() { throw error } }
        box.start(); try await feed(105, after: 0); try await wait("mail") { answers.isEmpty }; XCTAssertEqual(sent.count, 3); XCTAssertEqual(Set(sent).count, 1); XCTAssertTrue(sent[0].hasPrefix("BStoeq: Mac çok sıcak|Performans") || sent[0].contains("105 °C")); XCTAssertNil(box.notice)
        answers = [ToolError.message("E-posta gönderilemedi: %@", detail: "login")]; try await feed(105, after: 700); try await wait("notice") { self.box.notice != nil }; XCTAssertEqual(sent.count, 4, "a wrong password stays wrong")
    }
    func testWhatTheMacSaysAboutItself() async throws {
        let began = Date(timeIntervalSince1970: 1_797_831_415), report = ClimateTool.Report(battery: BatteryHealth(cycles: 900, capacity: 71, condition: "Service Recommended"), shutdown: LastShutdown(started: began, orderly: false, note: ""))
        climate.examination = { _ in report }; box.start(); try await wait("alerts") { self.box.time.alerts.count == 2 }; XCTAssertEqual(Set(box.time.alerts.map(\.titleKey)), ["Son kapanış kayıtlı değil", "Pilin servise ihtiyacı var"])
        func again(_ orderly: Bool?, _ started: Date) async throws -> Int {
            let answer = ClimateTool.Report(battery: report.battery, shutdown: LastShutdown(started: started, orderly: orderly, note: ""))
            box.stop(); box = make(); climate.examination = { _ in answer }; box.start(); try await wait("report") { self.climate.report != nil }; try await Task.sleep(nanoseconds: 50_000_000); return box.time.alerts.count
        }
        var count = try await again(false, began); XCTAssertEqual(count, 0, "said once")
        // Started by an update: what BStoeq knew then still holds when it is opened again later.
        count = try await again(nil, began + 90_000); XCTAssertEqual(count, 0); count = try await again(false, began + 90_000); XCTAssertEqual(count, 0); count = try await again(false, began + 180_000); XCTAssertEqual(count, 1)
    }
    func testManualSpeedAndBack() async throws {
        box.start(); climate.settings.fans.gradual = 1; climate.settings.fans.linked = false; climate.settings.fans.manual = [0: 50, 1: 25]; climate.settings.fans.mode = .manual
        try await feed(50, after: 0); try await feed(50, after: 5); XCTAssertEqual(fans.log.last, "hold 3000 2000"); XCTAssertEqual(climate.fanState, .holding)
        climate.settings.fans.mode = .system; XCTAssertEqual(fans.log.last, "release"); XCTAssertEqual(climate.fanState, .idle)
        let count = fans.log.count; try await feed(50, after: 6); XCTAssertEqual(fans.log.count, count)
    }
    func testASliderIsHeardAtOnce() async throws {
        box.start(); XCTAssertEqual(climate.settings.fans.gradual, 10); climate.settings.fans.mode = .manual; try await feed(50, after: 0); XCTAssertEqual(fans.log.last, "hold 5000 5000")
        for percent in [70.0, 40, 20] { climate.wish(0).wrappedValue = percent }; try await wait("slider") { self.fans.log.last == "hold 1800 1800" }
    }
    func testSpeedRisesGradually() async throws {
        box.start(); climate.settings.fans.gradual = 10; climate.settings.fans.mode = .maximum
        try await feed(50, after: 0); XCTAssertEqual(fans.log.last, "hold 1300 1300"); try await feed(50, after: 5); XCTAssertEqual(fans.log.last, "hold 3150 3150"); try await feed(50, after: 20); XCTAssertEqual(fans.log.last, "hold 5000 5000")
    }
    /// macOS needs some seconds to let go of the fans. They rise after that, not in one jump at its end.
    func testTheRiseWaitsUntilTheFansObey() async throws {
        box.start(); fans.answer = (.taking, false); climate.settings.fans.mode = .maximum; for second in [0.0, 4, 8] { try await feed(50, after: second); XCTAssertEqual(fans.log.last, "hold 1300 1300") }
        fans.answer = (.holding, false); for (second, speed) in [(9.0, 1300), (14, 3150), (30, 5000)] { try await feed(50, after: second); XCTAssertEqual(fans.log.last, "hold \(speed) \(speed)") }
    }
    func testByHandMeansFullSpeedUntilSomebodyMovesASlider() async throws {
        box.start(); climate.settings.fans.gradual = 1; try await feed(40, after: 0); climate.settings.fans.mode = .manual; try await feed(40, after: 1); try await feed(40, after: 20); XCTAssertEqual(fans.log.last, "hold 5000 5000")
        climate.wish(1).wrappedValue = 60.2; XCTAssertEqual(climate.settings.fans.manual, [0: 60, 1: 60]); XCTAssertEqual(climate.wish(0).wrappedValue, 60); climate.settings.fans.linked = false; climate.wish(1).wrappedValue = 10; XCTAssertEqual(climate.settings.fans.manual, [0: 60, 1: 10])
    }
    func testRulesHoldAndLetGo() async throws {
        box.start(); climate.settings.fans.gradual = 1; climate.settings.fans.adapterRules = [FanRule(percent: 40, threshold: 70)]; climate.settings.fans.batteryRules = climate.settings.fans.adapterRules; climate.settings.fans.mode = .rulesGradual
        try await feed(60, after: 0); XCTAssertEqual(fans.log, []); try await feed(75, after: 2); try await feed(75, after: 5); XCTAssertEqual(fans.log.last, "hold 2600 2600"); XCTAssertEqual(climate.activeRules.count, 1)
        try await feed(50, after: 6); XCTAssertEqual(fans.log.last, "hold 2600 2600"); try await feed(50, after: 25); XCTAssertEqual(fans.log.last, "release"); XCTAssertEqual(climate.fanState, .idle)
    }
    /// Only the flag is left and no fan is taken: no other program is behind that, and the note must not say so.
    func testAFlagLeftAloneIsNotBlamedOnAnotherProgram() async throws {
        try XCTSkipIf(ClimateTool.rival != nil, "a fan program runs on this Mac, and the note names it")
        box.start(); fans.answer = (.busy, false); climate.settings.fans.mode = .maximum
        try await feed(80, after: 0); XCTAssertEqual(climate.fanState, .busy)
        XCTAssertEqual(climate.fanNote?.text, "macOS fanları şu an ısıya göre ayarlamıyor; geride kalmış bir ayar buna engel. BStoeq bunu bir dakika içinde düzeltir.")
        try await feed(80, after: 20, taken: true); XCTAssertEqual(climate.fanNote?.text, "Fanlar başka bir programın bıraktığı ayarda duruyor.")
    }
    /// Nobody asks for the fans, so nothing else would start the helper that undoes the flag. It is kept running, and asked for no fan.
    func testAFlagLeftAloneIsUndoneInEveryMode() async throws {
        box.start(); XCTAssertEqual(climate.settings.fans.mode, .rulesGradual)
        for second in [0.0, 2, 4] { try await feed(40, after: second, flag: true) }; XCTAssertEqual(fans.log, [], "another program may be about to take the fans")
        climate.settings.fans.mode = .system; try await feed(40, after: 12, flag: true); try await wait("look") { self.fans.log == ["look"] }
        try await feed(40, after: 20, flag: true); try await feed(40, after: 33, flag: true); try await wait("again") { self.fans.log == ["look", "look"] }
        try await feed(40, after: 70); XCTAssertEqual(fans.log, ["look", "look", "release"], "undone: the helper may end"); try await feed(40, after: 90); XCTAssertEqual(fans.log.count, 3)
        // Without the helper there is nobody to start.
        fans.installation = .missing; climate.refreshInstallation(); fans.log = []; for second in [100.0, 120, 140] { try await feed(40, after: second, flag: true) }; XCTAssertEqual(fans.log, [])
    }
    /// A Mac that does not let the helper undo it: some minutes are enough, the helper may end, and nothing is promised any more.
    func testAFlagThatStaysIsNotPromisedAway() async throws {
        try XCTSkipIf(ClimateTool.rival != nil, "a fan program runs on this Mac, and the note names it")
        box.start(); climate.settings.fans.mode = .system; for second in stride(from: 0.0, through: 290, by: 10) { try await feed(40, after: second, flag: true) }
        try await wait("looks") { self.fans.log.filter { $0 == "look" }.count >= 10 }; XCTAssertFalse(fans.log.contains("release"))
        try await feed(40, after: 300, flag: true); try await feed(40, after: 400, flag: true); XCTAssertEqual(fans.log.last, "release"); let count = fans.log.count
        try await feed(40, after: 420, flag: true); XCTAssertEqual(fans.log.count, count, "the helper had its chance")
        let promise = "macOS fanları şu an ısıya göre ayarlamıyor; geride kalmış bir ayar buna engel. BStoeq bunu bir dakika içinde düzeltir.", failed = "macOS fanları şu an ısıya göre ayarlamıyor; geride kalmış bir ayar buna engel ve BStoeq bu ayarı değiştiremedi."
        fans.answer = (.busy, false); climate.settings.fans.mode = .maximum; try await feed(80, after: 500, flag: true); try await feed(80, after: 510, flag: true); XCTAssertEqual(climate.fanState, .busy); XCTAssertEqual(climate.fanNote?.text, failed)
        // Taken in between, and left again: the helper has its minute once more.
        try await feed(80, after: 520, taken: true, flag: true); try await feed(80, after: 530, flag: true); XCTAssertEqual(climate.fanNote?.text, promise)
        try await feed(80, after: 600, flag: true); XCTAssertEqual(climate.fanNote?.text, promise); try await feed(80, after: 660, flag: true); XCTAssertEqual(climate.fanNote?.text, failed)
    }
    func testWaitsAfterARefusal() async throws {
        box.start(); fans.answer = (.refused, false); climate.settings.fans.mode = .maximum
        try await feed(50, after: 0); try await feed(50, after: 3); XCTAssertEqual(fans.log.count, 1); XCTAssertEqual(climate.fanState, .refused)
        fans.answer = (.busy, false); try await feed(50, after: 40); XCTAssertEqual(climate.fanState, .busy); climate.forceTakeOver(); try await wait("force") { self.fans.log.last?.hasSuffix("force") == true }
    }
    /// The wish to take the fans from another program ends with the reason for it, also when the helper has not done it yet.
    func testATakeOverIsNotRepeatedLater() async throws {
        box.start(); climate.settings.fans.gradual = 1; climate.settings.fans.adapterRules = [FanRule(percent: 40, threshold: 70)]; climate.settings.fans.batteryRules = climate.settings.fans.adapterRules
        for (mode, end) in [(FanMode.maximum, { (climate: ClimateTool) in climate.settings.fans.mode = .system }), (.rulesGradual, { _ in })] {
            let later = mode == .maximum ? 0.0 : 1000; fans.answer = (.busy, false); climate.settings.fans.mode = mode; for second in [0.0, 5, 10] { try await feed(80, after: later + second) }; XCTAssertEqual(climate.fanState, .busy)
            fans.answer = (.taking, false); climate.forceTakeOver(); try await wait("force") { self.fans.log.last?.hasSuffix("force") == true }
            end(climate); for second in [20.0, 40, 60] { try await feed(50, after: later + second) }; XCTAssertEqual(climate.fanState, .idle, "\(mode)")
            fans.log = []; fans.answer = (.busy, false); climate.settings.fans.mode = mode; for second in [100.0, 105, 110] { try await feed(80, after: later + second) }
            XCTAssertFalse(fans.log.isEmpty); XCTAssertFalse(fans.log.contains { $0.hasSuffix("force") }, "\(mode): \(fans.log)")
        }
    }
    /// The menu bar must not say that BStoeq runs the fans once nobody is there to do it.
    func testTheMarkGoesWithTheHelper() async throws {
        for change in [{ (climate: ClimateTool, fans: StandInFans) in fans.installation = .outdated; climate.refreshInstallation() }, { $1.installation = .disabled; $0.refreshInstallation() },
                       { $1.installation = .missing; $0.refreshInstallation() }, { climate, _ in climate.installHelper() }] {
            box.stop(); fans.installation = .ready; box = make(); climate.settings.fans.mode = .maximum; box.start(); try await feed(50, after: 0); XCTAssertEqual(climate.fanState, .holding); XCTAssertTrue(climate.barContent.held)
            change(climate, fans); XCTAssertEqual(climate.fanState, .idle); XCTAssertFalse(climate.barContent.held); XCTAssertEqual(fans.log.filter { $0 != "install" }.last, "release"); try await wait("the end") { !self.climate.installing }
        }
    }
    /// Another account is in front of the Mac: its BStoeq decides about the fans, or macOS.
    func testAnAccountInTheBackgroundLeavesTheFansAlone() async throws {
        func tell(_ name: Notification.Name) async throws { NSWorkspace.shared.notificationCenter.post(name: name, object: NSWorkspace.shared); try await Task.sleep(nanoseconds: 40_000_000) }
        box.start(); climate.settings.fans.mode = .maximum; try await feed(50, after: 0); XCTAssertEqual(climate.fanState, .holding)
        try await tell(NSWorkspace.sessionDidResignActiveNotification); XCTAssertEqual(fans.log.last, "release"); XCTAssertEqual(climate.fanState, .idle)
        let count = fans.log.count; for second in [2.0, 4, 6] { try await feed(50, after: second) }; XCTAssertEqual(fans.log.count, count)
        try await tell(NSWorkspace.sessionDidBecomeActiveNotification); try await feed(50, after: 8); XCTAssertEqual(fans.log.count, count + 1); XCTAssertEqual(climate.fanState, .holding)
    }
    /// The fans go back before the Mac sleeps. BStoeq takes them again when the first readings after waking up can be trusted.
    func testSleepAndWakingUp() async throws {
        func tell(_ name: Notification.Name) async throws { NSWorkspace.shared.notificationCenter.post(name: name, object: NSWorkspace.shared); try await Task.sleep(nanoseconds: 40_000_000) }
        box.start(); climate.settings.fans.mode = .maximum; try await feed(50, after: 0, taken: true); XCTAssertEqual(climate.fanState, .holding); XCTAssertTrue(climate.current)
        try await tell(NSWorkspace.willSleepNotification); XCTAssertEqual(fans.log.last, "release"); XCTAssertEqual(climate.fanState, .idle); XCTAssertFalse(climate.current, "what was measured before says nothing after it")
        let count = fans.log.count; try await feed(50, after: 1); try await tell(NSWorkspace.didWakeNotification); try await feed(50, after: 3); XCTAssertEqual(fans.log.count, count, "too early")
        try await feed(50, after: 20); XCTAssertEqual(fans.log.count, count + 1); XCTAssertEqual(climate.fanState, .holding)
    }
    /// The controller says nothing when BStoeq starts, and a moment later everything.
    func testSensorsThatAnswerLate() async throws {
        let late = StandInSensors(["FNum": 1, "F0Ac": 2000, "F0Mn": 1300, "F0Mx": 5300, "Tp04": 90, "Tp05": 91, "TB0T": 30, "TV0s": 44]); late.silent = true; smc = late
        box.stop(); box = make(); box.start(); try await wait("a look") { self.climate.measured }; XCTAssertTrue(climate.sensors.isEmpty); late.silent = false
        for _ in 0..<3 { climate.sample(); try await Task.sleep(nanoseconds: 100_000_000) }
        XCTAssertEqual(Set(SensorGroup.allCases.filter { !climate.visible($0).isEmpty }), [.performance, .battery, .other]); XCTAssertFalse(climate.barContent.text.contains("–°C"), climate.barContent.text)
    }
    /// macOS writes down an update only some minutes after the start, and a second look before that must not find a crash.
    func testAnUpdateIsNoCrashAtTheSecondLookEither() async throws {
        for (stored, answers) in [("26B99", [nil, nil, nil]), (nil, [false, false, nil])] as [(String?, [Bool?])] {
            box.stop(); box = make(); defaults.set(stored, forKey: ClimateTool.buildKey); var written = false
            climate.examination = { build in ClimateTool.Report(battery: nil, shutdown: LastShutdown(started: nil, orderly: written || build != nil && build != LastShutdown.build ? nil : false, note: "")) }
            for (look, answer) in answers.enumerated() { written = look == 2; await climate.examine(); XCTAssertEqual(climate.report?.shutdown.orderly, answer, "\(stored ?? "nothing") \(look)") }
        }
    }
    func testASilentHelper() async throws {
        box.start(); fans.answer = nil; climate.settings.fans.mode = .maximum; try await feed(50, after: 0); XCTAssertTrue(climate.silent); XCTAssertEqual(climate.fanState, .idle)
        fans.answer = (.holding, true); try await feed(50, after: 10); XCTAssertFalse(climate.silent); XCTAssertTrue(climate.overheated)
    }
    /// The page says that macOS has the fans only when it is true, and blames nobody for what BStoeq has just let go.
    func testWhoHasTheFans() async throws {
        let resting = "Şu an tutan kural yok; fanları macOS yönetiyor."
        box.start(); climate.settings.fans.adapterRules = [FanRule(percent: 40, threshold: 70)]; climate.settings.fans.batteryRules = climate.settings.fans.adapterRules
        try await feed(80, after: 0, taken: true); XCTAssertEqual(climate.fanState, .holding); XCTAssertFalse(climate.takenByOthers)
        try await feed(50, after: 2, taken: true); try await feed(50, after: 20, taken: true); XCTAssertEqual(fans.log.last, "release"); XCTAssertEqual(climate.fanNote?.text, "Fanlar macOS’a geri veriliyor."); XCTAssertFalse(climate.takenByOthers)
        try await feed(50, after: 22); XCTAssertEqual(climate.fanNote?.text, resting)
        try await feed(50, after: 24, taken: true); XCTAssertFalse(climate.takenByOthers); try await feed(50, after: 26, taken: true); XCTAssertTrue(climate.takenByOthers); XCTAssertEqual(climate.fanNote?.text, ClimateTool.rival == nil ? "Fanlar henüz macOS’a dönmedi." : nil)
        fans.answer = nil; try await feed(80, after: 40, taken: true); XCTAssertTrue(climate.silent); XCTAssertEqual(climate.fanNote?.text, "Yardımcı program yanıt vermiyor. Seçenekler bölümünden yeniden kurabilirsin."); XCTAssertFalse(climate.takenByOthers, "the helper may have them")
        try await feed(50, after: 42); XCTAssertTrue(climate.silent); try await feed(50, after: 60); XCTAssertFalse(climate.silent, "nothing is asked any more"); XCTAssertEqual(climate.fanNote?.text, resting)
        // Another program has them all the time.
        fans.answer = (.busy, false); try await feed(80, after: 100, taken: true); XCTAssertEqual(climate.fanState, .busy); try await feed(50, after: 102, taken: true); try await feed(50, after: 120, taken: true); XCTAssertEqual(climate.fanState, .idle); XCTAssertTrue(climate.takenByOthers, "nothing went back")
        climate.installHelper(); climate.take(snapshot(80), at: start + 140); XCTAssertTrue(climate.installing); XCTAssertEqual(climate.activeRules.count, 1); XCTAssertNil(climate.fanNote, "a rule holds, but nobody can act on it yet"); try await wait("install") { !self.climate.installing }
    }
    func testQuittingGivesTheFansBack() async throws {
        box.start(); climate.settings.fans.mode = .maximum; try await feed(50, after: 0); box.stop(); XCTAssertEqual(fans.log.last, "release")
    }
    func testWithoutTheHelperNothingIsAsked() async throws {
        fans.installation = .missing; box.start(); climate.settings.fans.mode = .maximum; XCTAssertEqual(climate.settings.watches(fansInReach: false), true); try await feed(50, after: 0); XCTAssertEqual(fans.log, [])
        climate.installHelper(); try await wait("install") { !self.climate.installing }; XCTAssertEqual(climate.installation, .ready); climate.removeHelper(); try await wait("remove") { !self.climate.installing }
        XCTAssertEqual(climate.settings.fans.mode, .system); XCTAssertEqual(climate.installation, .missing)
    }
    func testAlertAndLog() async throws {
        box.start(); climate.settings.alerts.anySensor = true; climate.settings.alerts.anyLimit = 90; climate.settings.alerts.sound = false; climate.settings.log.on = true; climate.settings.log.folder = folder.path; climate.settings.log.rotation = .never
        try await feed(95, after: 0); try await feed(96, after: 2); XCTAssertEqual(box.time.alerts.count, 1); XCTAssertTrue(box.time.alerts[0].name.contains("95 °C"))
        let text = try String(contentsOf: folder.appendingPathComponent("BStoeq Climate.csv"), encoding: .utf8); XCTAssertTrue(text.contains("Sol fan rpm")); XCTAssertEqual(text.split(separator: "\n").count, 4, text); XCTAssertTrue(text.hasPrefix("Tarih,"), "the columns come first")
        XCTAssertEqual(text.components(separatedBy: "95 °C").count - 1, 2, "the row and the alert"); XCTAssertEqual(text.components(separatedBy: "96 °C").count - 1, 1, "hot, but no second alert")
        try await feed(97, after: 700); XCTAssertEqual(box.time.alerts.count, 1, "the newer one takes its place"); XCTAssertTrue(box.time.alerts[0].name.contains("97 °C"))
    }
    /// Measured every two seconds, written every three: on average it has to be right.
    func testTheLogKeepsItsPace() async throws {
        box.start(); climate.settings.log.on = true; climate.settings.log.interval = 3; climate.settings.log.folder = folder.path; climate.settings.log.rotation = .never
        for second in stride(from: 100.0, through: 130, by: 2) { climate.take(snapshot(50), at: start + second) }
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("BStoeq Climate.csv"), encoding: .utf8).split(separator: "\n").filter { !$0.hasPrefix("Tarih") }.count, 11)
    }
    func testPeaks() async throws {
        box.start(); try await feed(70, after: 0); try await feed(60, after: 2); XCTAssertEqual(climate.peaks["Tp04"], 70); climate.resetPeaks(); XCTAssertEqual(climate.peaks["Tp04"], 60)
        var sleeping = snapshot(60); sleeping.sensors["Tp04"] = 0; climate.take(sleeping, at: Date()); climate.resetPeaks(); XCTAssertEqual(climate.peaks["Tp04"], 0, "it keeps its place in the list")
    }
    func testTheLogKnowsTheBattery() async throws {
        climate.examination = { _ in ClimateTool.Report(battery: BatteryHealth(cycles: 290, capacity: 89, condition: "Good"), shutdown: LastShutdown(started: nil, orderly: nil, note: "")) }
        climate.settings.log.folder = folder.path; climate.settings.log.rotation = .never; box.start()
        climate.settings.log.on = true; try await wait("report") { self.climate.report != nil }; climate.show([Sensor(keys: ["TB0T"], group: .battery, number: 1)]); try await feed(50, after: 0); let lines = try String(contentsOf: folder.appendingPathComponent("BStoeq Climate.csv"), encoding: .utf8).split(separator: "\n")
        XCTAssertTrue(lines[0].contains("Pil 1 (TB0T) °C")); XCTAssertTrue(lines[0].hasSuffix("Pil kapasitesi %,Pil çevrimi,Uyarı"), String(lines[0])); XCTAssertTrue(lines[1].hasSuffix("89.0,290.0,"), String(lines[1])); XCTAssertTrue(lines[1].contains("T"))
    }
    func testOneSliderMeansOneSpeed() async throws {
        box.start(); try await feed(50, after: 0); climate.settings.fans.linked = false; climate.settings.fans.manual = [0: 80, 1: 10]; climate.settings.fans.linked = true; XCTAssertEqual(climate.settings.fans.manual, [0: 80, 1: 80])
    }
    func testAnotherModeIsNoEndOfARule() async throws {
        box.start(); climate.settings.alerts.rules = true; climate.settings.alerts.sound = false; climate.settings.fans.adapterRules = [FanRule(percent: 40, threshold: 70)]; climate.settings.fans.batteryRules = climate.settings.fans.adapterRules
        climate.settings.fans.mode = .rulesGradual; for second in [0.0, 2, 4] { try await feed(80, after: second) }; XCTAssertEqual(box.time.alerts.map(\.titleKey), ["Fan kuralı devrede"])
        XCTAssertEqual(box.time.alerts.first?.name, "En sıcak işlemci çekirdeği ≥ 70 °C: %40", "the rule itself, not what is measured seconds later")
        climate.settings.fans.mode = .maximum; try await feed(80, after: 6); try await feed(80, after: 8); XCTAssertEqual(box.time.alerts.map(\.titleKey), ["Fan kuralı devrede"])
        climate.settings.fans.mode = .rulesGradual; for (heat, second) in [(80.0, 800.0), (80, 802), (50, 804), (50, 820)] { try await feed(heat, after: second) }; XCTAssertEqual(box.time.alerts.filter { $0.titleKey == "Fan kuralı bitti" }.map(\.name), ["Şu an tutan kural yok."])
    }
    /// The page of a closed window is still there, but nobody looks at it.
    func testAClosedWindowMeasuresNothing() async throws {
        climate.settings.bar.on = false; climate.settings.alerts.anySensor = false; climate.settings.fans.mode = .system
        box.start(); XCTAssertFalse(climate.measuring); climate.appear(); XCTAssertTrue(climate.measuring); box.windowClosed(); XCTAssertFalse(climate.measuring); box.windowHidden = false; XCTAssertTrue(climate.measuring)
        climate.disappear(); XCTAssertFalse(climate.measuring); climate.menuOpen = true; XCTAssertTrue(climate.measuring); climate.menuOpen = false; XCTAssertFalse(climate.measuring)
    }
    func testSettingsAreKept() { climate.settings.fahrenheit = true; climate.settings.fans.manual = [1: 40]; XCTAssertEqual(make().climate.settings, climate.settings) }
    func testTheTileOpensThePage() { var opened = ""; box.openLink = { opened = $0 }; box.activate(.temperature); XCTAssertEqual(opened, "climate") }
}

/// The item in the menu bar and the menu below it.
final class ClimateBarTests: ToolboxTestCase {
    private var climate: ClimateTool { box.climate }
    private let cores = [Sensor(keys: ["Tp04"], group: .performance, number: 1), Sensor(keys: ["Tp0C"], group: .performance, number: 2), Sensor(keys: ["TB0T"], group: .battery, number: 1), Sensor(keys: ["TV0s"], group: .other, number: 1)]
    private func snapshot(_ heat: Double, fans count: Int = 2) -> ClimateReader.Snapshot {
        var result = ClimateReader.Snapshot(); result.fans = [Fan(id: 0, speed: 5349, lowest: 1350, highest: 5349), Fan(id: 1, speed: 5395, lowest: 1458, highest: 5777)].prefix(count).map { $0 }
        result.sensors = ["Tp04": heat, "Tp0C": 0, "TB0T": 30, "TV0s": 20]; result.climate = Climate(sensors: ["Tp04": heat, "TB0T": 30], averageCPU: heat - 8, highestCPU: heat, averageGPU: 40); return result
    }
    private func feed(_ heat: Double, fans: Int = 2, at now: Date = Date()) { climate.show(cores); climate.take(snapshot(heat, fans: fans), at: now) }

    func testTwoLines() {
        XCTAssertEqual(climate.barContent.text, "–°C / –°C\n– RPM"); feed(87); XCTAssertEqual(climate.barContent.text, "87°C / 79°C\n5372 RPM"); XCTAssertTrue(climate.barContent.icon); XCTAssertTrue(climate.barContent.plain)
        climate.settings.fahrenheit = true; XCTAssertEqual(climate.barContent.text, "189°F / 174°F\n5372 RPM"); climate.settings.fahrenheit = false
        climate.settings.bar.short = true; XCTAssertEqual(climate.barContent.text, "87 79\n5372"); climate.settings.bar.stacked = false; XCTAssertEqual(climate.barContent.text, "87 79 5372"); climate.settings.bar.short = false; XCTAssertEqual(climate.barContent.text, "87°C / 79°C / 5372 RPM"); XCTAssertEqual(climate.barContent.size, 12)
        climate.settings.bar.stacked = true; climate.settings.bar.fan = .hidden; XCTAssertEqual(climate.barContent.text, "87°C\n79°C", "one kind uses both lines"); climate.settings.bar.temperatures = [.sensor("TB0T")]; climate.settings.bar.fan = .fastest; XCTAssertEqual(climate.barContent.text, "30°C\n5395 RPM")
        climate.settings.bar.fan = .fan(0); XCTAssertEqual(climate.barContent.text, "30°C\n5349 RPM"); climate.settings.bar.temperatures = []; climate.settings.bar.fan = .hidden; XCTAssertEqual(climate.barContent.lines, []); XCTAssertEqual(climate.barContent.text, "")
    }
    func testNothingOldAndNothingMissing() {
        feed(87, at: Date() - 3600); XCTAssertEqual(climate.barContent.text, "–°C / –°C\n– RPM"); XCTAssertTrue(climate.barHelp.contains(box.L("Ölçülüyor…"))); feed(87, fans: 0); XCTAssertEqual(climate.barContent.text, "87°C\n79°C", "a Mac without fans")
        climate.settings.bar.temperatures = [.sensor("Tp0C")]; XCTAssertEqual(climate.barContent.text, "–°C", "asleep")
    }
    func testNoNumberHasTwoColours() {
        for fahrenheit in [false, true] {
            var settings = ClimateSettings(); settings.fahrenheit = fahrenheit; var seen: [Int: Set<Heat?>] = [:]
            for tenth in 850...1050 { let celsius = Double(tenth) / 10; seen[settings.number(celsius), default: []].insert(Heat(celsius, settings)) }
            XCTAssertTrue(seen.values.allSatisfy { $0.count == 1 }); XCTAssertEqual([89, 90, 99, 100].map { seen[settings.number($0)]?.first ?? nil }, [nil, .warm, .warm, .hot])
        }
    }
    func testOnlyHeatAndTheMarkHaveAColour() async throws {
        feed(100); XCTAssertEqual(climate.barContent.lines[0].map(\.tint), [.hot, .plain, .warm]); XCTAssertFalse(climate.barContent.plain); climate.settings.bar.colors = false; XCTAssertTrue(climate.barContent.plain)
        box.start(); climate.settings.fans.mode = .maximum; feed(60); try await wait("holding") { self.climate.fanState == .holding }; XCTAssertEqual(climate.barContent.text, "60°C / 52°C\n5372 RPM ●"); XCTAssertFalse(climate.barContent.plain); XCTAssertTrue(climate.barHelp.contains("●")); climate.settings.bar.redMark = false; XCTAssertTrue(climate.barContent.plain)
    }
    func testTheTooltipNamesItsSources() { feed(87); XCTAssertEqual(climate.barHelp, "En sıcak algılayıcı (Performans 1): 87 °C\nİşlemci, ortalama: 79 °C\nFanların ortalaması: 5372 rpm") }

    /// Counts the pixels of a colour in the picture as it is drawn on a light or a dark menu bar.
    private func pixels(_ content: ClimateBarContent, dark: Bool, name: String? = nil) throws -> (light: Int, dark: Int, red: Int, orange: Int, size: NSSize) {
        let image = ClimateBarPicture.image(content), scale = 2, width = Int(image.size.width) * scale, height = Int(image.size.height) * scale
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)); bitmap.size = image.size
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        try XCTUnwrap(NSAppearance(named: dark ? .darkAqua : .aqua)).performAsCurrentDrawingAppearance { image.draw(in: NSRect(origin: .zero, size: image.size)) }
        NSGraphicsContext.restoreGraphicsState()
        if let name, let path = ProcessInfo.processInfo.environment["BSTOEQ_RENDER_DIR"] { try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path).appendingPathComponent("bar-\(name).png")) }
        var found = (light: 0, dark: 0, red: 0, orange: 0, size: image.size)
        for x in 0..<width { for y in 0..<height { if let color = bitmap.colorAt(x: x, y: y), color.alphaComponent > 0.9 {
            let (r, g, b) = (color.redComponent, color.greenComponent, color.blueComponent)
            if min(r, g, b) > 0.95 { found.light += 1 } else if max(r, g, b) < 0.05 { found.dark += 1 } else if r > 0.9, g < 0.45 { found.red += 1 } else if r > 0.9, b < 0.4 { found.orange += 1 }
        } } }
        return found
    }
    func testThePicture() throws {
        feed(87); var content = climate.barContent; let plain = ClimateBarPicture.image(content); XCTAssertTrue(plain.isTemplate, "the system tints it"); XCTAssertEqual(plain.size.height, 22); XCTAssertEqual(plain.size.width, 69, accuracy: 3)
        XCTAssertGreaterThan(try pixels(content, dark: false, name: "plain").dark, 200)
        content.held = true; XCTAssertFalse(ClimateBarPicture.image(content).isTemplate); let dark = try pixels(content, dark: true, name: "dark"), light = try pixels(content, dark: false, name: "light")
        XCTAssertGreaterThan(dark.light, 200); XCTAssertEqual(dark.dark, 0); XCTAssertGreaterThan(light.dark, 200); XCTAssertEqual(light.light, 0); XCTAssertGreaterThan(dark.red, 80); XCTAssertGreaterThan(light.red, 80)
        content.lines[0][0].tint = .hot; content.lines[0][2].tint = .warm; let hot = try pixels(content, dark: true, name: "hot"); XCTAssertGreaterThan(hot.red, dark.red + 50); XCTAssertGreaterThan(hot.orange, 50)
        content.redMark = false; content.lines = [content.lines[0]]; content.icon = false; _ = try pixels(content, dark: true, name: "single")
        XCTAssertEqual(ClimateBarPicture.image(ClimateBarContent()).size.width, 11, accuracy: 4, "never an empty item"); XCTAssertGreaterThan(try pixels(ClimateBarContent(), dark: true, name: "icon").dark, 30)
        var wide = content; wide.lines = [[.init(text: "101°C / 100°C")], [.init(text: "11111 RPM")]]; var same = wide; same.lines[1] = [.init(text: "88888 RPM")]; XCTAssertEqual(ClimateBarPicture.image(wide).size, ClimateBarPicture.image(same).size, "the neighbours must not dance")
    }

    private func titles(_ menu: NSMenu) -> [String] { menu.items.map { $0.isSeparatorItem ? "-" : $0.view != nil ? "view" : $0.title } }
    func testTheMenu() {
        fans.installation = .missing; climate.refreshInstallation(); feed(87); let menu = ClimateMenu(box: box, standalone: true); menu.fill()
        XCTAssertEqual(titles(menu.menu), ["view", "Fan denetimini etkinleştir…", "-", "view", "En sıcak işlemci çekirdeği: 87 °C", "İşlemci, ortalama: 79 °C", "Grafik, ortalama: 40 °C", "view", "Performans 1: 87 °C", "view", "Pil 1: 30 °C",
                                           "-", "Sıcaklık sayfasını aç…", "Sıcaklık ayarları…", "-", "BStoeq ayarları…", "BStoeq’ten çık"])
        climate.settings.bar.fansFirst = false; climate.settings.bar.linksFirst = true; climate.settings.hidden = [.battery]; fans.installation = .ready; climate.refreshInstallation(); let inside = ClimateMenu(box: box, standalone: false); inside.fill()
        XCTAssertEqual(titles(inside.menu), ["Sıcaklık sayfasını aç…", "Sıcaklık ayarları…", "-", "view", "En sıcak işlemci çekirdeği: 87 °C", "İşlemci, ortalama: 79 °C", "Grafik, ortalama: 40 °C", "view", "Performans 1: 87 °C", "view", "TV0s: 20 °C", "-", "view"])
        feed(87, fans: 0); inside.fill(); XCTAssertEqual(titles(inside.menu).last, "TV0s: 20 °C", "a Mac without fans"); XCTAssertEqual(inside.menu.items.filter(\.isSeparatorItem).count, 1)
    }
    func testTheMenuIsAliveAndShowsNothingOld() throws {
        climate.show(cores); let menu = ClimateMenu(box: box, standalone: true); menu.menuNeedsUpdate(menu.menu); XCTAssertEqual(titles(menu.menu).prefix(2), ["view", "En sıcak işlemci çekirdeği: …"])
        menu.menuWillOpen(menu.menu); XCTAssertTrue(climate.menuOpen); feed(66); menu.refresh(); XCTAssertTrue(titles(menu.menu).contains("Performans 1: 66 °C")); XCTAssertEqual(titles(menu.menu).filter { $0 == "view" }.count, 4, "the fans have come")
        var more = snapshot(91); more.sensors["Tp0C"] = 55; climate.take(more, at: Date()); menu.refresh(); XCTAssertTrue(titles(menu.menu).contains("Performans 2: 55 °C")); let hot = try XCTUnwrap(menu.menu.items.first { $0.title == "Performans 1: 91 °C" })
        XCTAssertEqual(hot.attributedTitle?.attribute(.foregroundColor, at: hot.title.count - 1, effectiveRange: nil) as? NSColor, .systemOrange); more.sensors["Tp0C"] = 0; climate.take(more, at: Date()); menu.refresh(); XCTAssertTrue(titles(menu.menu).contains("Performans 2: —"), "asleep")
        climate.take(more, at: Date() - 3600); menu.refresh(); XCTAssertTrue(titles(menu.menu).contains("Performans 1: …")); menu.menuDidClose(menu.menu); XCTAssertFalse(climate.menuOpen)
    }
    func testTheWaysOutOfTheMenu() throws {
        var opened: [String] = [], settings = 0; box.openLink = { opened.append($0 + " " + self.climate.tab.rawValue) }; feed(60); let menu = ClimateMenu(box: box, standalone: true); menu.openSettings = { settings += 1 }; menu.fill()
        func choose(_ title: String) throws { let index = try XCTUnwrap(menu.menu.items.firstIndex { $0.title == title }); menu.menu.performActionForItem(at: index) }
        try choose("Sıcaklık ayarları…"); try choose("Performans 1: 60 °C"); try choose("Sıcaklık sayfasını aç…"); try choose("BStoeq ayarları…"); XCTAssertEqual(opened, ["climate Seçenekler", "climate Genel bakış", "climate Genel bakış"]); XCTAssertEqual(settings, 1)
    }
    /// The controls inside the menu, in a window instead.
    func testTheFansInTheMenu() async throws {
        fans.installation = .ready; climate.refreshInstallation(); feed(60)
        let view = ClickableWindow(FanMenuView(box: box, climate: climate), width: ClimateMenu.width, height: 160); defer { view.close() }; try await Task.sleep(nanoseconds: 200_000_000)
        climate.settings.fans.mode = .manual; try await Task.sleep(nanoseconds: 200_000_000); try draw(view.window, "menu-fans"); climate.settings.fans.mode = .rulesGradual; try await Task.sleep(nanoseconds: 200_000_000)
        try await view.click(55, 38); XCTAssertEqual(climate.settings.fans.mode, .system); try await view.click(170, 38); XCTAssertEqual(climate.settings.fans.mode, .manual); try await Task.sleep(nanoseconds: 100_000_000)
        try await view.click(228, 80); let half = climate.settings.fans.percent(0); XCTAssertEqual(half, 50, accuracy: 15); XCTAssertEqual(climate.settings.fans.manual, [0: half, 1: half])
        XCTAssertEqual(FanLevel.percent(at: 5, width: 160, knob: 10), 0); XCTAssertEqual(FanLevel.percent(at: 155, width: 160, knob: 10), 100); XCTAssertEqual(FanLevel.percent(at: 80, width: 160, knob: 10), 50); XCTAssertEqual(FanLevel.percent(at: -90, width: 0, knob: 10), 0)
    }

    /// The real menu, open for a moment on this screen, with clicks that go through the same queue as those of the mouse.
    func testTheOpenMenu() throws {
        guard ProcessInfo.processInfo.environment["BSTOEQ_LIVE_TOOLS"] != nil else { throw XCTSkip("opens a menu on the screen") }
        fans.installation = .ready; climate.refreshInstallation(); feed(87); let menu = ClimateMenu(box: box, standalone: true); climate.onChange = { menu.refresh() }
        var seen: [String] = [], step = 0
        func click(_ x: CGFloat, _ y: CGFloat, to end: CGFloat? = nil) {
            guard let view = menu.menu.items.first?.view, let window = view.window else { return XCTFail("the view is in no window") }
            func post(_ type: NSEvent.EventType, _ x: CGFloat) {
                let point = view.convert(NSPoint(x: x, y: view.isFlipped ? y : view.bounds.height - y), to: nil)
                NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1).map { NSApp.postEvent($0, atStart: false) }
            }
            post(.leftMouseDown, x); if let end { post(.leftMouseDragged, (x + end) / 2); post(.leftMouseDragged, end) }; post(.leftMouseUp, end ?? x)
        }
        let timer = Timer(timeInterval: 0.3, repeats: true) { [self] _ in MainActor.assumeIsolated {
            step += 1; let fans = climate.settings.fans; seen.append("\(fans.mode.rawValue) \(Int(fans.percent(0))) \(Int(fans.percent(1)))" + (climate.menuOpen ? "" : " closed"))
            switch step {
            case 1: try? menu.menu.items.first?.view?.window.map { try draw($0, "menu-open") }; click(145, 40)
            case 2: click(225, 80)
            case 3: click(160, 80, to: 304)
            case 4: click(290, 40)
            case 5: click(144, 121)
            case 6: feed(95); click(235, 40)
            default: XCTAssertTrue(menu.menu.items.contains { $0.title == "Performans 1: 95 °C" }); menu.menu.cancelTracking()
            }
        } }
        RunLoop.main.add(timer, forMode: .common); let screen = try XCTUnwrap(NSScreen.main).frame
        menu.menu.popUp(positioning: nil, at: NSPoint(x: screen.midX, y: screen.maxY - 60), in: nil); timer.invalidate(); XCTAssertFalse(climate.menuOpen)
        XCTAssertEqual(seen, ["rulesGradual 100 100", "manual 100 100", "manual 50 50", "manual 100 100", "manual 100 100", "manual 100 0", "rulesGradual 100 0"]); XCTAssertFalse(climate.settings.fans.linked)
    }
    private func draw(_ window: NSWindow, _ name: String) throws {
        guard let path = ProcessInfo.processInfo.environment["BSTOEQ_RENDER_DIR"], let view = window.contentView, let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: image); try image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path).appendingPathComponent(name + ".png"))
    }
    private func search(_ items: Set<String>?, told: Bool = true) async throws -> Int {
        climate.settings.bar.tellsWhenHidden = told; box.time.alerts.forEach { box.time.dismiss($0.id) }
        let bar = ClimateBar(box: box); defer { bar.stop() }; bar.pause = .milliseconds(1); bar.visibleItems = { items }; bar.update(); XCTAssertNotNil(bar.picture); try await Task.sleep(nanoseconds: 120_000_000); bar.update(); return box.time.alerts.count
    }
    func testAnItemWithoutRoomIsNoticed() async throws {
        feed(60); let both: Set = [ClimateBar.identifier, ClimateBar.mainIdentifier]
        var count = try await search(both); XCTAssertEqual(count, 0); count = try await search(nil); XCTAssertEqual(count, 0, "nobody can tell"); count = try await search([]); XCTAssertEqual(count, 0, "full screen"); count = try await search([ClimateBar.mainIdentifier], told: false); XCTAssertEqual(count, 0)
        count = try await search([ClimateBar.mainIdentifier]); XCTAssertEqual(count, 1); XCTAssertEqual(box.time.alerts.first?.titleKey, "Menü çubuğunda yer kalmadı")
    }
    func testTheItemComesAndGoes() {
        let bar = ClimateBar(box: box); defer { bar.stop() }; bar.visibleItems = { nil }; bar.update(); XCTAssertNotNil(bar.picture); feed(60); bar.update(); XCTAssertNotNil(bar.picture); climate.settings.bar.on = false; bar.update(); XCTAssertNil(bar.picture)
        climate.settings.bar.on = true; climate.show([]); climate.take(ClimateReader.Snapshot(), at: Date()); bar.update(); XCTAssertNil(bar.picture, "a Mac that reports nothing"); XCTAssertFalse(bar.owns(nil))
    }
    /// ⌘-drag, off, on: it comes back where the user has put it. macOS only forgets the place in an application that runs.
    func testTheItemKeepsItsPlace() {
        let key = "NSStatusItem Preferred Position Barlet.Climate", store = UserDefaults.standard; defer { store.removeObject(forKey: key) }
        store.set(312.0, forKey: key); let bar = ClimateBar(box: box); bar.visibleItems = { nil }; var places: [Double] = [], step = 0
        let timer = Timer(timeInterval: 0.2, repeats: true) { [self] timer in MainActor.assumeIsolated {
            step += 1; places.append(store.double(forKey: key))
            switch step {
            case 1: bar.update()
            case 2, 3: climate.settings.bar.on = step == 3; bar.update(); XCTAssertEqual(bar.picture != nil, step == 3)
            case 4: bar.stop()
            default: timer.invalidate(); NSApp.stop(nil); NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0).map { NSApp.postEvent($0, atStart: false) }
            }
        } }
        RunLoop.main.add(timer, forMode: .common); NSApp.run(); XCTAssertEqual(places, [312, 312, 312, 312, 312])
    }
    func testTheNeighboursStayWhereTheyAre() {
        let bar = ClimateBar(box: box); defer { bar.stop() }; bar.visibleItems = { nil }; func width(_ heat: Double) -> CGFloat { feed(heat); bar.update(); return bar.picture?.size.width ?? 0 }
        let cool = width(99), hot = width(100.4); XCTAssertGreaterThan(hot, cool); XCTAssertEqual(width(98.7), hot); climate.settings.bar.short = true; XCTAssertLessThan(width(98.7), cool)
    }
    func testAnItemWithOnlyItsIconHasAName() {
        let bar = ClimateBar(box: box); defer { bar.stop() }; bar.visibleItems = { nil }; climate.settings.bar.temperatures = []; climate.settings.bar.fan = .hidden; feed(60); bar.update()
        XCTAssertEqual(bar.button?.accessibilityLabel(), "Sıcaklık ve fan"); XCTAssertEqual(bar.button?.toolTip, "Sıcaklık ve fan"); language = .english; bar.update(); XCTAssertEqual(bar.button?.accessibilityLabel(), box.L("Sıcaklık ve fan"))
    }
    func testThePermissionCanComeLater() async throws {
        feed(60); var able = false; let bar = ClimateBar(box: box); defer { bar.stop() }; bar.pause = .milliseconds(5); bar.trusted = { able }; bar.visibleItems = { able ? [ClimateBar.mainIdentifier] : nil }; bar.update(); try await Task.sleep(nanoseconds: 60_000_000); XCTAssertTrue(box.time.alerts.isEmpty)
        able = true; bar.update(); try await wait("the notice") { self.box.time.alerts.count == 1 }; bar.update(); try await Task.sleep(nanoseconds: 60_000_000); XCTAssertEqual(box.time.alerts.count, 1)
    }
    /// The helper was allowed or switched off in the System Settings meanwhile.
    func testTheMenuKnowsWhatHappenedOutside() {
        for (before, after) in [(FanInstallation.ready, FanInstallation.missing), (.missing, .ready)] {
            fans.installation = before; climate.refreshInstallation(); feed(60); let menu = ClimateMenu(box: box, standalone: true); fans.installation = after
            menu.menuNeedsUpdate(menu.menu); menu.menuWillOpen(menu.menu); XCTAssertEqual(titles(menu.menu).contains("Fan denetimini etkinleştir…"), after == .missing); menu.menuDidClose(menu.menu)
        }
    }
    /// Another mode needs another height at once, not with the next measurement.
    func testTheFansGetTheirHeightAtOnce() async throws {
        smc = StandInSensors(["FNum": 2, "F0Ac": 1350, "F0Mn": 1350, "F0Mx": 5349, "F1Ac": 1458, "F1Mn": 1458, "F1Mx": 5777, "Tp04": 50]); box.stop(); box = make(); fans.answer = (.busy, false); climate.settings.fans.mode = .system
        box.start(); let bar = ClimateBar(box: box); defer { bar.stop() }; bar.visibleItems = { nil }; climate.onChange = { bar.update() }; try await wait("first") { self.climate.measured }
        let menu = bar.menu; menu.menuNeedsUpdate(menu.menu); menu.menuWillOpen(menu.menu); defer { menu.menuDidClose(menu.menu) }
        let view = try XCTUnwrap(menu.menu.items.first?.view), window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 322, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.alphaValue = 0; window.ignoresMouseEvents = true; window.contentView?.addSubview(view); window.orderFrontRegardless(); defer { window.close() }; try await Task.sleep(nanoseconds: 200_000_000); let low = view.frame.height
        climate.settings.fans.mode = .maximum; try await wait("the warning", seconds: 1) { view.frame.height > low + 20 }; climate.settings.fans.mode = .system; try await wait("low again", seconds: 1) { view.frame.height == low }
        // The mark comes with the answer, too.
        fans.answer = (.holding, false); let width = bar.picture?.size.width ?? 0; climate.settings.fans.mode = .maximum; try await wait("the mark", seconds: 1) { (bar.picture?.size.width ?? 0) > width }
    }
    /// A drive can have a long name, and the menu becomes as wide as its longest entry.
    func testTheHeadingsStayOnTheLeftOfAWideMenu() async throws {
        feed(60); let menu = ClimateMenu(box: box, standalone: true); menu.fill()
        for view in menu.menu.items.compactMap(\.view).prefix(2) {
            var begins: [Int] = []
            for width in [ClimateMenu.width, 376] {
                view.setFrameSize(NSSize(width: width, height: view.frame.height)); let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false); window.isReleasedWhenClosed = false; window.contentView?.addSubview(view); defer { window.close() }
                try await Task.sleep(nanoseconds: 100_000_000); let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds)); view.cacheDisplay(in: view.bounds, to: image)
                begins.append((0..<image.pixelsWide).first { x in (0..<image.pixelsHigh).contains { (image.colorAt(x: x, y: $0)?.alphaComponent ?? 0) > 0.5 } } ?? -1); view.removeFromSuperview()
            }
            XCTAssertGreaterThan(begins[0], 0); XCTAssertEqual(begins[0], begins[1])
        }
    }
    func testShortcuts() {
        let one = Shortcut(keyCode: 17, modifiers: 256 | 2048, label: "⌥ ⌘ T"); box.reservedShortcuts = { [.toggle] }; XCTAssertFalse(box.isTaken(one, besides: \.climateMenuShortcut)); XCTAssertTrue(box.isTaken(.toggle, besides: \.climateMenuShortcut))
        box.settings.climateMenuShortcut = one; XCTAssertFalse(box.isTaken(one, besides: \.climateMenuShortcut)); XCTAssertTrue(box.isTaken(one, besides: \.climatePageShortcut)); XCTAssertEqual(make().settings.climateMenuShortcut, one)
        let left = Shortcut(keyCode: WindowRegion.allCases[0].key.code, modifiers: 4096 | 2048, label: ""); XCTAssertFalse(box.isTaken(left, besides: \.climatePageShortcut)); box.settings.windowShortcuts = true; XCTAssertTrue(box.isTaken(left, besides: \.climatePageShortcut))
        box.settings.clipboardEnabled = true; box.settings.clipboardShortcut = true; XCTAssertTrue(box.isTaken(Shortcut(keyCode: 9, modifiers: 4096 | 256, label: ""), besides: \.climatePageShortcut))
    }
    func testAConflictIsSaidUntilItIsSolved() {
        // A key hardly any keyboard has, with all four modifiers.
        let rare = Shortcut(keyCode: 90, modifiers: 256 | 512 | 2048 | 4096, label: "F20"); box.start(); XCTAssertNil(box.notice)
        box.settings.climateMenuShortcut = rare; XCTAssertNil(box.notice); box.settings.climatePageShortcut = rare; XCTAssertEqual(box.notice?.problem, true)
        box.registerHotKeys(); XCTAssertNotNil(box.notice); box.settings.climatePageShortcut = nil; XCTAssertNil(box.notice)
        box.report("Görsel okunamadı."); box.registerHotKeys(); XCTAssertNotNil(box.notice, "another message is none of its business")
    }
}

final class FanInstallerTests: XCTestCase {
    private func shell(_ script: String) throws -> (Int32, String) {
        let process = Process(), pipe = Pipe(); process.executableURL = URL(fileURLWithPath: "/bin/sh"); process.arguments = ["-c", script]; process.standardOutput = pipe; process.standardError = pipe
        try process.run(); let data = pipe.fileHandleForReading.readDataToEndOfFile(); process.waitUntilExit(); return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }
    /// The real script with its folders moved to a temporary one and launchctl replaced; nothing on this Mac changes.
    private func tamed(_ script: String, _ root: URL) -> String {
        "launchctl() { echo \"$@\" >> '\(root.path)/calls'; [ \"$1\" != print ]; }\n" + script
            .replacingOccurrences(of: "/private/var/root/", with: root.path + "/").replacingOccurrences(of: "/Library/", with: root.path + "/Library/")
            .replacingOccurrences(of: "-o root -g wheel ", with: "")
    }
    func testScript() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("fan-install-" + UUID().uuidString); defer { try? FileManager.default.removeItem(at: root) }
        let library = root.appendingPathComponent("Library"); try FileManager.default.createDirectory(at: library.appendingPathComponent("LaunchDaemons"), withIntermediateDirectories: true)
        let source = root.appendingPathComponent("It's $(touch nope)"); try Data("helper".utf8).write(to: source); let job = try FanHelper.plist(client: "cdhash H\"00\"")
        let good = "6b0a7f0c", hash = try shell("printf helper | shasum -a 256 | cut -c 1-64").1.trimmingCharacters(in: .whitespacesAndNewlines)
        let bad = try shell(tamed(FanInstaller.script(source: source.path, hash: good, job: job), root)); XCTAssertNotEqual(bad.0, 0); XCTAssertFalse(FileManager.default.fileExists(atPath: root.path + "/calls"), "a changed file must stop everything")
        let done = try shell(tamed(FanInstaller.script(source: source.path, hash: hash, job: job), root)); XCTAssertEqual(done.0, 0, done.1)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: root.path + FanHelper.toolPath)), Data("helper".utf8)); XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: root.path + FanHelper.plistPath)), job)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: root.path + FanHelper.toolPath)[.posixPermissions] as? Int, 0o755); XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: root.path + FanHelper.plistPath)[.posixPermissions] as? Int, 0o644)
        XCTAssertTrue(try String(contentsOfFile: root.path + "/calls", encoding: .utf8).contains("bootstrap system")); XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted(), ["It's $(touch nope)", "Library", "calls"])
        XCTAssertEqual(try shell(tamed(FanInstaller.removeScript, root)).0, 0); XCTAssertFalse(FileManager.default.fileExists(atPath: root.path + FanHelper.toolPath)); XCTAssertFalse(FileManager.default.fileExists(atPath: root.path + FanHelper.plistPath))
    }
    /// What osascript makes of the text: all of it has to arrive at the shell unchanged.
    func testAppleScriptQuoting() async throws {
        let script = "set -e\nd='a \"b\" \\ c'\nprintf '%s|' \"$d\" $((1+1))"; let escaped = script.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let result = try await SystemTool.run("/usr/bin/osascript", ["-e", "do shell script \"\(escaped)\""]); XCTAssertEqual(result.text, "a \"b\" \\ c|2|\n", result.error)
    }
    func testInputReachesTheTool() async throws { let result = try await SystemTool.run("/bin/cat", [], input: Data("geheim".utf8)); XCTAssertEqual(result.text, "geheim") }
    func testRequirementNamesThisCode() { if case .success(let text) = FanInstaller.requirement { XCTAssertTrue(text.contains("cdhash") || text.contains("anchor apple")) } }
}

final class ClimateViewTests: ToolboxTestCase {
    /// A closed window must not draw the page again with every measurement.
    func testAClosedWindowHasNoPage() async throws {
        let host = NSHostingView(rootView: ClimateView(box: box, climate: box.climate).frame(width: 700)), window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host; defer { window.contentView = nil; window.close() }; try await wait("shown") { host.fittingSize.height > 300 }
        box.climate.windowHidden = true; try await wait("gone") { host.fittingSize.height < 100 }; box.climate.windowHidden = false; try await wait("back") { host.fittingSize.height > 300 }
    }
    /// In the lowest window every entry of the sidebar has to stay reachable.
    func testTheSidebarFitsTheLowestWindow() async throws {
        let suite = NSTemporaryDirectory() + "sidebar-" + UUID().uuidString, defaults = try XCTUnwrap(UserDefaults(suiteName: suite)); defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(defaults: defaults); model.selection = "climate"; defer { model.stop() }
        for height in [772.0, 900] {
            let window = ClickableWindow(SettingsView(model: model), width: 980, height: height); defer { window.close() }
            try await Task.sleep(nanoseconds: 500_000_000)
            if let path = ProcessInfo.processInfo.environment["BSTOEQ_RENDER_DIR"], let host = window.window.contentView, let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: image); try image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path).appendingPathComponent("window-\(Int(height)).png"))
            }
            model.selection = "climate"; var reached = Set<String>()
            for y in stride(from: 110.0, through: 720, by: 12) { try await window.click(170, y); reached.insert(model.selection) }
            XCTAssertTrue(reached.isSuperset(of: ["menu", "climate", "uninstall", "permissions", "general"]), "\(height): \(reached)")
        }
    }
    override func make() -> Toolbox {
        guard ProcessInfo.processInfo.environment["BSTOEQ_RENDER_DIR"] != nil else { return super.make() }
        return Toolbox(defaults: defaults, localize: { [unowned self] in Localizer(language: self.language) }, switches: switches, clipboard: ClipboardMonitor(folder: folder, pasteboard: pasteboard), fanDriver: fans)
    }
    func testEveryPartDraws() async throws {
        let output = ProcessInfo.processInfo.environment["BSTOEQ_RENDER_DIR"].map(URL.init(fileURLWithPath:)), climate = box.climate
        climate.settings.mail.on = output != nil; climate.settings.log.on = true; climate.settings.log.folder = folder.path; climate.settings.drives = true
        for language in [AppLanguage.turkish, .german] {
            self.language = language
            for (name, tab, mode, installed) in [("setup", ClimateTool.Tab.overview, FanMode.system, FanInstallation.missing), ("manual", .overview, .manual, .ready), ("rules", .overview, .rulesGradual, .ready), ("alerts", .alerts, .system, .ready), ("health", .health, .system, .ready), ("options", .options, .system, .ready)] {
                fans.installation = installed; fans.answer = (mode == .manual ? .busy : .holding, false); climate.refreshInstallation(); climate.settings.fans.linked = name != "manual"; climate.tab = tab
                let host = NSHostingView(rootView: ClimateView(box: box, climate: climate).environment(\.locale, Locale(identifier: language.rawValue)).padding(30).frame(width: 772).background(Palette.page))
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 772, height: 800), styleMask: [.borderless], backing: .buffered, defer: false); window.isReleasedWhenClosed = false; window.contentView = host
                try await Task.sleep(nanoseconds: output == nil ? 60_000_000 : 900_000_000); if output != nil { climate.settings.fans.mode = mode; box.start(); climate.sample(); try await Task.sleep(nanoseconds: 600_000_000) }
                window.setContentSize(host.fittingSize); host.layoutSubtreeIfNeeded(); XCTAssertLessThanOrEqual(host.fittingSize.width, 774, name)
                if let output, let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) { host.cacheDisplay(in: host.bounds, to: image); try image.representation(using: .png, properties: [:])?.write(to: output.appendingPathComponent("\(language.rawValue)-climate-\(name).png")) }
                window.contentView = nil; window.close()
            }
        }
    }
}
