import XCTest
@testable import FanCore

/// A Mac made of a dictionary. It refuses like a real one: no mode while macOS is in charge, no target without the mode.
final class StandInSMC: SMCAccess {
    var values: [String: SMCValue] = [:]
    var writes: [String] = []
    /// How many attempts after the flag it takes until macOS lets go; nil never.
    var stubborn: Int? = 0
    var stuckFans: Set<Int> = []
    /// Nobody answers, neither to questions nor to orders.
    var silent = false
    /// Missing in the list of keys, though they are there; and whether the silence that causes it goes on.
    var gaps: Set<String> = [], silentAfterTheList = false
    let hasFlag: Bool

    init(fans: Int = 2, flag: Bool = true, lowercase: Bool = false) {
        hasFlag = flag; set("FNum", Double(fans), "ui8 ")
        if flag { set("Ftst", 0, "ui8 ") }
        for id in 0..<fans {
            set("F\(id)Ac", 0, "flt "); set("F\(id)Mn", 1300, "flt "); set("F\(id)Mx", 5300, "flt "); set("F\(id)Tg", 0, "flt ")
            set(lowercase ? "F\(id)md" : "F\(id)Md", flag ? 3 : 0, "ui8 ")
        }
    }
    func set(_ key: String, _ number: Double, _ type: String) { values[key] = SMCValue.encode(number, type: type) }
    func number(_ key: String) -> Double? { values[key]?.number }
    func keys() -> [String] { if silent { return [] }; silent = silentAfterTheList; return values.keys.filter { !gaps.contains($0) } }
    func read(_ key: String) -> SMCValue? { silent ? nil : values[key] }
    func write(_ key: String, _ value: SMCValue) -> Bool {
        guard !silent, values[key] != nil, let number = value.number else { return false }
        let id = key.dropFirst().first.flatMap { Int(String($0)) }
        if key.hasSuffix("Md") || key.hasSuffix("md") {
            if number == 1, hasFlag {
                guard self.number("Ftst") == 1, let left = stubborn else { return false }
                if left > 0 { stubborn = left - 1; return false }
            }
            if number == 0, self.number(key) == 3 { return false }
            if number == 0, let id, stuckFans.contains(id) { return false }
        }
        if key.hasSuffix("Tg"), let id { guard (self.number("F\(id)Md") ?? self.number("F\(id)md")) == 1 else { return false } }
        values[key] = value; writes.append("\(key)=\(Int(number))"); return true
    }
}

final class FanControllerTests: XCTestCase {
    var smc = StandInSMC(), now = Date(timeIntervalSince1970: 1_000_000), heat: Double? = 50, marks: [Bool] = []
    lazy var controller = make()
    func make() -> FanController { FanController(smc: smc, clock: { self.now }, hottest: { self.heat }, mark: { self.marks.append($0) }) }
    func pass(_ seconds: Double, step: Double = 1, asking speeds: [Int: Double]? = nil) {
        var left = seconds
        while left > 0 { now += step; left -= step; if let speeds { controller.hold(speeds) }; controller.tick() }
    }
    var free: Bool { !FanController.taken(smc) }

    func testTakesAndGivesBack() {
        XCTAssertEqual(controller.hold([0: 3000, 1: 4000]), .taking); XCTAssertEqual(smc.number("Ftst"), 1)
        pass(1); XCTAssertEqual(controller.state, .holding); XCTAssertEqual(smc.number("F0Tg"), 3000); XCTAssertEqual(smc.number("F1Tg"), 4000); XCTAssertEqual(marks, [true])
        controller.release(); XCTAssertEqual(controller.state, .idle); XCTAssertTrue(free); XCTAssertEqual(smc.number("Ftst"), 0); XCTAssertEqual(marks, [true, false])
    }
    func testWaitsForAStubbornMac() {
        smc.stubborn = 40; controller.hold([0: 3000]); pass(6, asking: [0: 3000]); XCTAssertEqual(controller.state, .taking)
        pass(8, asking: [0: 3000]); XCTAssertEqual(controller.state, .holding)
    }
    func testGivesUpAndLeavesNoFlag() {
        smc.stubborn = nil; controller.hold([0: 3000]); XCTAssertEqual(smc.number("Ftst"), 1)
        for _ in 0..<40 where controller.state == .taking { pass(1); if controller.state == .taking { controller.hold([0: 3000]) } }
        XCTAssertEqual(controller.state, .refused); XCTAssertTrue(free); XCTAssertEqual(smc.number("Ftst"), 0); XCTAssertEqual(marks.last, false)
    }
    /// The app goes on asking every two seconds, whatever happens.
    func testAStubbornMacKeepsItsOwnControlMostOfTheTime() {
        smc.stubborn = nil; var flagged = 0.0, refused = 0
        for second in 0..<900 { now += 1; if second % 2 == 0, controller.hold([0: 3000]) == .refused { refused += 1 }; controller.tick(); if smc.number("Ftst") == 1 { flagged += 1 } }
        XCTAssertLessThan(flagged, 200); XCTAssertGreaterThan(refused, 300); controller.forgive(); XCTAssertEqual(controller.hold([0: 3000]), .taking)
    }
    func testHeatEndsAnAttempt() {
        smc.stubborn = nil; heat = 100; controller.hold([0: 3000]); pass(4, asking: [0: 3000]); XCTAssertEqual(controller.state, .refused); XCTAssertEqual(smc.number("Ftst"), 0); XCTAssertTrue(free)
    }
    func testSpeedsStayWithinWhatTheFansAreMadeFor() {
        controller.hold([0: 0, 1: 99999, 7: 3000]); pass(1); XCTAssertEqual(smc.number("F0Tg"), 1300); XCTAssertEqual(smc.number("F1Tg"), 5300)
        controller.hold([0: .nan, 1: -.infinity]); XCTAssertEqual(controller.state, .idle); XCTAssertTrue(free)
    }
    func testAFanNobodyAskedForGoesAlong() {
        controller.hold([0: 3300]); pass(1); XCTAssertEqual(smc.number("F1Tg"), 3300, "nobody else regulates it while the flag is set")
    }
    func testLeaseEnds() {
        controller.hold([0: 3000]); pass(5); XCTAssertEqual(controller.state, .holding)
        pass(9); XCTAssertEqual(controller.state, .idle); XCTAssertTrue(free)
        controller.hold([0: 3000]); pass(60, asking: [0: 3000]); XCTAssertEqual(controller.state, .holding)
    }
    func testHeatOverrulesTheWish() {
        controller.hold([0: 1300, 1: 1300]); pass(1, asking: [0: 1300]); heat = 97
        pass(1, asking: [0: 1300]); XCTAssertFalse(controller.overheated, "one reading can be a mistake")
        pass(4, asking: [0: 1300]); XCTAssertTrue(controller.overheated); XCTAssertEqual(smc.number("F0Tg"), 5300)
        heat = 90; pass(3, asking: [0: 1300]); XCTAssertTrue(controller.overheated)
        heat = 80; pass(2, asking: [0: 1300]); XCTAssertFalse(controller.overheated); XCTAssertEqual(smc.number("F0Tg"), 1300)
    }
    func testBlindMeansBackToMacOS() {
        controller.hold([0: 1300]); pass(1, asking: [0: 1300]); heat = nil
        for _ in 0..<6 { now += 1; controller.tick() }
        XCTAssertEqual(controller.state, .refused); XCTAssertTrue(free)
        smc.writes = []; for _ in 0..<300 { pass(2, asking: [0: 1300]) }; XCTAssertEqual(smc.writes, [], "blind it does not even begin"); heat = 50; pass(2, asking: [0: 1300]); XCTAssertEqual(controller.state, .holding)
    }
    /// The controller falls silent for some seconds: nobody knows then who has the fans, least of all that macOS has them.
    func testNoAnswerIsNoGoodNews() {
        controller.hold([0: 1300]); pass(1); smc.silent = true; controller.release(); pass(200); XCTAssertEqual(controller.state, .releasing); XCTAssertEqual(marks, [true]); XCTAssertFalse(free)
        smc.silent = false; pass(1); XCTAssertEqual(controller.state, .idle); XCTAssertTrue(free); XCTAssertEqual(marks, [true, false])
        controller.hold([0: 1300]); pass(1); smc.silent = true; pass(3); smc.silent = false; pass(1, asking: [0: 1300]); XCTAssertEqual(controller.state, .holding, "a short moment")
        smc.values["Ftst"] = nil; controller.release(); XCTAssertEqual(controller.state, .releasing, "it was there before")
    }
    /// The helper starts again and does not know what it had taken.
    func testAfterACrashNoAnswerIsNoGoodNewsEither() {
        smc.set("Ftst", 1, "ui8 "); smc.set("F1Md", 1, "ui8 "); smc.silent = true; controller.recover(); pass(200); XCTAssertEqual(controller.state, .releasing); XCTAssertEqual(marks, [])
        smc.silent = false; pass(1); XCTAssertEqual(controller.state, .idle); XCTAssertTrue(free); XCTAssertEqual(marks, [false])
        // The mark came with a copy of another system: here there are no such keys, and nothing is held.
        for key in ["Ftst", "F0Md", "F1Md"] { smc.values[key] = nil }; controller = make(); controller.recover(); XCTAssertEqual(controller.state, .idle); XCTAssertEqual(marks, [false, false])
    }
    /// The list of keys is cut short by a moment of silence. What it lacks may still be held.
    func testAfterACrashAGapInTheListHidesNothing() {
        for gaps in [["F1Md"], ["Ftst"], ["F0Md", "F1Md", "Ftst"]] as [Set<String>] {
            for goesOn in [false, true] {
                smc = StandInSMC(); smc.gaps = gaps; smc.silentAfterTheList = goesOn; marks = []; for key in ["Ftst", "F0Md", "F1Md"] { smc.set(key, 1, "ui8 ") }
                controller = make(); controller.recover(); pass(3); if goesOn { XCTAssertEqual(marks, []); smc.silentAfterTheList = false; smc.silent = false; pass(1) }
                XCTAssertEqual(controller.state, .idle); XCTAssertTrue(free, "\(gaps)"); XCTAssertEqual(smc.number("Ftst"), 0); XCTAssertEqual(marks, [false])
            }
        }
    }
    func testAFanWithAnImpossibleSpeedGoesBackToo() {
        controller.hold([0: 1300]); pass(1); smc.set("F1Ac", 25000, "flt "); XCTAssertEqual(FanController.fans(smc).count, 1); controller.release(); XCTAssertEqual(smc.number("F1Md"), 0); XCTAssertEqual(controller.state, .idle)
    }
    func testLeavesOtherProgramsAlone() {
        smc.set("Ftst", 1, "ui8 "); smc.set("F0Md", 1, "ui8 "); smc.set("F0Tg", 2500, "flt ")
        XCTAssertEqual(controller.hold([0: 5000]), .busy); controller.tick(); controller.release(); XCTAssertEqual(smc.writes, []); XCTAssertEqual(smc.number("F0Tg"), 2500); XCTAssertEqual(marks, [])
        controller.hold([0: 5000], force: true); pass(1); XCTAssertEqual(controller.state, .holding); controller.release(); XCTAssertTrue(free)
    }
    func testAFanThatWillNotGoBackRuns() {
        controller.hold([0: 1300]); pass(1); smc.stuckFans = [1]; controller.release()
        XCTAssertEqual(controller.state, .releasing); XCTAssertEqual(smc.number("Ftst"), 0); XCTAssertEqual(smc.number("F0Md"), 0)
        XCTAssertEqual(controller.hold([0: 1300]), .releasing); pass(8); XCTAssertEqual(smc.number("F1Tg"), 5300); XCTAssertEqual(marks, [true])
        smc.stuckFans = []; pass(1); XCTAssertEqual(controller.state, .idle); XCTAssertTrue(free); XCTAssertEqual(marks, [true, false])
    }
    /// The clock goes on while the Mac sleeps, and after waking up a fan may still refuse for a while.
    func testANightDoesNotCountAsTrying() {
        controller.hold([0: 1300]); pass(1); smc.stuckFans = [0, 1]; controller.release(); pass(3); XCTAssertEqual(smc.number("F0Tg"), 1300); now += 8 * 3600
        pass(45); XCTAssertEqual(controller.state, .releasing); XCTAssertEqual(smc.number("F0Tg"), 5300); smc.stuckFans = []; pass(1); XCTAssertEqual(controller.state, .idle); XCTAssertTrue(free); XCTAssertEqual(marks, [true, false])
    }
    func testDoesNotFightForEver() {
        controller.hold([0: 1300]); pass(1); smc.stuckFans = [0, 1]; controller.release(); pass(70); XCTAssertEqual(controller.state, .busy); let count = smc.writes.count
        pass(10); XCTAssertEqual(smc.writes.count, count); XCTAssertEqual(marks, [true], "the next start tries again")
    }
    func testTakesBackWhatMacOSTook() {
        controller.hold([0: 3000]); pass(1); smc.set("F0Md", 3, "ui8 "); pass(1, asking: [0: 3000]); XCTAssertEqual(controller.state, .holding); XCTAssertEqual(smc.number("F0Md"), 1)
    }
    func testAfterACrash() {
        smc.set("Ftst", 1, "ui8 "); smc.set("F0Md", 1, "ui8 "); controller.recover(); XCTAssertTrue(free); XCTAssertEqual(controller.state, .idle); XCTAssertEqual(marks, [false])
    }
    func testNewerMacsWithoutTheFlag() {
        smc = StandInSMC(flag: false, lowercase: true); controller = make()
        XCTAssertEqual(controller.hold([0: 3000]), .holding); XCTAssertEqual(smc.number("F0md"), 1); controller.release(); XCTAssertEqual(smc.number("F0md"), 0); XCTAssertEqual(controller.state, .idle)
    }
    func testAMacWithoutFans() {
        smc = StandInSMC(fans: 0); controller = make(); XCTAssertEqual(controller.hold([0: 3000]), .idle); XCTAssertEqual(smc.writes, [])
    }
}

/// The real connection, but inside this process and with the stand-in at its end.
final class FanServiceTests: XCTestCase {
    func testAcrossAConnection() throws {
        let smc = StandInSMC(), controller = FanController(smc: smc, hottest: { 50 }, mark: { _ in }), service = FanService(controller: controller)
        let listener = NSXPCListener.anonymous(); listener.delegate = service; listener.resume(); service.start(); defer { listener.invalidate() }
        let connection = NSXPCConnection(listenerEndpoint: listener.endpoint); connection.remoteObjectInterface = FanHelper.interface; connection.resume()
        let proxy = try XCTUnwrap(connection.remoteObjectProxyWithErrorHandler { XCTFail("\($0)") } as? FanHelperProtocol)
        let asked = expectation(description: "status"); proxy.status { version, state, hot in XCTAssertEqual(version, FanHelper.version); XCTAssertEqual(state, 0); XCTAssertFalse(hot); asked.fulfill() }
        let held = expectation(description: "hold"); proxy.hold([3000, -1], force: false) { state, _ in XCTAssertEqual(state, FanController.State.taking.rawValue); held.fulfill() }
        wait(for: [asked, held], timeout: 5)
        func eventually(_ what: String, _ done: () -> Bool) { let end = Date() + 5; while Date() < end, !service.queue.sync(execute: done) { usleep(50_000) }; XCTAssertTrue(service.queue.sync(execute: done), what) }
        eventually("holding") { controller.state == .holding && smc.number("F0Tg") == 3000 }
        // The app crashed or quit.
        connection.invalidate(); eventually("released") { controller.state == .idle && !FanController.taken(smc) }
    }
    func testNothingIsTakenOnTheWayToSleep() throws {
        let smc = StandInSMC(flag: false), controller = FanController(smc: smc, hottest: { 50 }, mark: { _ in }), service = FanService(controller: controller)
        func hold() -> Int { let done = expectation(description: "hold"); var result = -1; service.hold([3000, 3000], force: false) { state, _ in result = state; done.fulfill() }; wait(for: [done], timeout: 5); return result }
        XCTAssertEqual(hold(), FanController.State.holding.rawValue); service.releaseNow(seconds: 1, sleeping: true); XCTAssertFalse(FanController.taken(smc))
        XCTAssertEqual(hold(), 0); XCTAssertFalse(FanController.taken(smc)); service.wake(); XCTAssertEqual(hold(), FanController.State.holding.rawValue)
        service.releaseNow(seconds: 1, sleeping: false); service.wake(); XCTAssertEqual(hold(), 0); XCTAssertFalse(FanController.taken(smc), "the helper is about to end")
    }
    func testTheJobBelongsToRoot() throws {
        let job = try XCTUnwrap(PropertyListSerialization.propertyList(from: FanHelper.plist(client: "identifier \"x\" & <y>"), format: nil) as? [String: Any])
        XCTAssertEqual(job["ProgramArguments"] as? [String], [FanHelper.toolPath, "--client", "identifier \"x\" & <y>"]); XCTAssertEqual(job["RunAtLoad"] as? Bool, true)
        XCTAssertTrue([FanHelper.toolPath, FanHelper.markPath].allSatisfy { $0.hasPrefix("/Library/PrivilegedHelperTools/") })
    }
}

final class FanPolicyTests: XCTestCase {
    let start = Date(timeIntervalSince1970: 0)
    func testStrongestRuleWins() {
        var engine = FanRuleEngine(); let rules = [FanRule(percent: 40, threshold: 60), FanRule(fan: 1, percent: 90, threshold: 70), FanRule(percent: 10, trigger: .always)]
        XCTAssertEqual(engine.decide(rules, fans: [0, 1], climate: Climate(highestCPU: 50), fullSpeed: false, at: start), [0: 10, 1: 10])
        XCTAssertEqual(engine.decide(rules, fans: [0, 1], climate: Climate(highestCPU: 71), fullSpeed: false, at: start), [0: 40, 1: 90])
        XCTAssertEqual(engine.decide(Array(rules.prefix(1)), fans: [0, 1], climate: Climate(highestCPU: 61), fullSpeed: true, at: start), [0: 100, 1: 100])
    }
    func testARuleEndsLateNotAtOnce() {
        var engine = FanRuleEngine(); let rule = [FanRule(percent: 40, threshold: 60)]
        func run(_ heat: Double?, _ second: Double) -> Bool { !engine.decide(rule, fans: [0], climate: Climate(highestCPU: heat), fullSpeed: false, at: start + second).isEmpty }
        XCTAssertFalse(run(59, 0)); XCTAssertTrue(run(60, 1)); XCTAssertTrue(run(58, 2)); XCTAssertTrue(run(40, 3)); XCTAssertTrue(run(40, 17)); XCTAssertFalse(run(40, 19))
        XCTAssertTrue(run(60, 20)); XCTAssertTrue(run(40, 21)); XCTAssertTrue(run(61, 30)); XCTAssertTrue(run(40, 37), "counts from the last hot moment"); XCTAssertTrue(run(nil, 40), "a silent sensor keeps the fans"); XCTAssertTrue(run(nil, 99)); XCTAssertFalse(run(nil, 101), "but not for ever")
    }
    /// Going down, the fans follow the rules as they do going up, fifteen seconds later; the last one lets go only when it is clearly cooler.
    func testCoolingDownStepByStep() {
        var engine = FanRuleEngine(); let steps = [FanRule(percent: 20, trigger: .always)] + [(40, 65), (60, 70), (80, 75), (100, 80)].map { FanRule(percent: $0.0, threshold: $0.1) }
        func speed(_ heat: Double?, _ second: Double, _ rules: [FanRule]) -> Double? { engine.decide(rules, fans: [0], climate: Climate(highestCPU: heat), fullSpeed: false, at: start + second)[0] }
        XCTAssertEqual([(62, 0), (68, 1), (86, 2), (73, 3), (73, 17), (73, 18), (79, 19), (79, 40)].map { speed($0.0, $0.1, steps) }, [20, 40, 100, 100, 100, 60, 80, 80])
        engine.reset(); let rules = Array(steps.dropFirst()); XCTAssertEqual([(86, 0), (64, 1), (64, 16), (60, 20), (60, 34), (60, 35)].map { speed($0.0, $0.1, rules) }, [100, 100, 40, 40, 40, nil])
        engine.reset(); XCTAssertEqual([speed(86, 0, rules), speed(nil, 1, rules)], [100, 100], "too loud is better than too hot")
        // What everybody starts with, some time after the Mac has cooled down.
        for (hot, heat, percent) in [(80.0, 77.2, 90.0), (61, 57.5, 45), (85, 48, 25), (80, 80, 100)] { engine.reset(); _ = speed(hot, 0, curve); _ = speed(heat, 1, curve); XCTAssertEqual(speed(heat, 60, curve), percent, "\(heat)") }
    }
    private let curve = FanSettings.curve.map { FanRule(percent: $0.percent, threshold: $0.threshold) }
    /// What the user is told: the rule whose speed counts, not one that only waits for its end.
    func testTheRuleBehindTheSpeed() {
        var engine = FanRuleEngine(); XCTAssertNil(engine.leading)
        func rule(_ heat: Double, _ second: Double) -> Double? { let speed = engine.decide(curve, fans: [0, 1], climate: Climate(highestCPU: heat), fullSpeed: false, at: start + second)[0], rule = curve.first { $0.id == engine.leading }; XCTAssertEqual(rule?.percent, speed); return rule?.threshold }
        XCTAssertEqual([(62, 0), (58, 1), (58, 15), (58, 16), (81, 20), (78, 21), (78, 36), (30, 40), (30, 55)].map { rule($0.0, $0.1) }, [60, 60, 60, 55, 80, 80, 75, 75, nil]); _ = rule(62, 60); engine.reset(); XCTAssertNil(engine.leading)
        let own = [FanRule(fan: 1, percent: 90, trigger: .always), FanRule(percent: 20, trigger: .always)]; XCTAssertEqual(engine.decide(own, fans: [0, 1], climate: Climate(), fullSpeed: false, at: start), [0: 20, 1: 90]); XCTAssertEqual(engine.leading, own[0].id)
    }
    /// Work comes in bursts. The fans must not swing with every one of them.
    func testBurstsOfWorkDoNotSwingTheFans() {
        var engine = FanRuleEngine(), seen: Set<Double> = []
        func run(_ heat: (Int) -> Double) -> Set<Double> { engine.reset(); seen = []; for beat in 0..<150 { let speed = engine.decide(curve, fans: [0], climate: Climate(highestCPU: heat(beat)), fullSpeed: false, at: start + Double(beat) * 2)[0]; if beat > 10 { seen.insert(speed ?? -1) } }; return seen }
        XCTAssertEqual(run { $0 / 4 % 2 == 0 ? 82 : 66 }, [100], "eight seconds each"); XCTAssertEqual(run { 70 + [0.6, -0.5, 0.9, -0.8, 0.2, -0.3][$0 % 6] }, [80], "a degree of noise")
    }
    func testRamp() {
        var ramp = FanRamp(); XCTAssertEqual(ramp.speed(for: 100, current: 20, over: 10, at: start), 20); XCTAssertEqual(ramp.speed(for: 100, current: 0, over: 10, at: start + 5), 60)
        XCTAssertEqual(ramp.speed(for: 0, current: 0, over: 10, at: start + 5), 60, accuracy: 0.01); XCTAssertEqual(ramp.speed(for: 0, current: 0, over: 10, at: start + 20), 0)
    }
    func testModes() {
        var settings = FanSettings(), engine = FanRuleEngine(); let cool = Climate(highestCPU: 40)
        func wanted(_ mode: FanMode) -> [Int: Double] { settings.mode = mode; return settings.wanted(fans: [0, 1], climate: cool, onBattery: false, engine: &engine, at: start) }
        settings.manual = [0: 30]; XCTAssertEqual(wanted(.system), [:]); XCTAssertEqual(wanted(.maximum), [0: 100, 1: 100]); XCTAssertEqual(wanted(.manual), [0: 30, 1: 30], "one slider for all"); XCTAssertEqual(wanted(.rulesGradual), [:])
        settings.linked = false; XCTAssertEqual(wanted(.manual), [0: 30, 1: 100], "nobody set the second one")
    }
    /// The rules everybody starts with.
    func testTheCurve() {
        var settings = FanSettings(), engine = FanRuleEngine(); XCTAssertEqual(settings.mode, .rulesGradual); XCTAssertEqual(settings.gradual, 10); XCTAssertTrue(settings.linked)
        func speed(_ heat: Double, battery: Bool = false) -> Double? { engine.reset(); return settings.wanted(fans: [0], climate: Climate(averageCPU: heat, highestCPU: 99), onBattery: battery, engine: &engine, at: start)[0] }
        XCTAssertNil(speed(44.9)); XCTAssertEqual([45, 50, 55, 60, 65, 70, 75, 80, 95].map { speed($0) }, [25, 30, 45, 60, 70, 80, 90, 100, 100]); XCTAssertEqual(speed(62, battery: true), 60)
        settings.mode = .rulesFull; XCTAssertEqual(speed(46), 100)
    }
    func testThreeWaysAreOffered() {
        var settings = FanSettings(); XCTAssertEqual(settings.modes, [.system, .manual, .rulesGradual]); settings.offer(gradual: false); XCTAssertEqual(settings.mode, .rulesFull); XCTAssertEqual(settings.modes, [.system, .manual, .rulesFull])
        settings.offer(manual: false); XCTAssertEqual(settings.mode, .rulesFull); XCTAssertEqual(settings.modes, [.system, .maximum, .rulesFull]); settings.mode = .maximum; settings.offer(manual: true); XCTAssertEqual(settings.mode, .manual)
        for mode in FanMode.allCases { settings.mode = mode; XCTAssertTrue(settings.modes.contains(mode)); XCTAssertEqual(settings.modes.count, 3) }
    }
    func testSettingsSurviveNonsense() throws {
        let data = Data(#"{"interval": 0.01, "bar": {"on": 5, "short": true, "temperatures": [{"always": {}}], "fan": {"fan": {"_0": 77}}}, "fans": {"mode": "warp", "gradual": 9000, "manual": {"0": 500, "99": 4}}, "alerts": 1, "mail": {"port": 0, "user": "a"}, "log": {"rotation": "x", "interval": 5}, "future": true}"#.utf8)
        let settings = try JSONDecoder().decode(ClimateSettings.self, from: data)
        XCTAssertEqual(settings.interval, 1); XCTAssertEqual(settings.fans.mode, .rulesGradual); XCTAssertEqual(settings.fans.gradual, 120); XCTAssertEqual(settings.fans.manual, [0: 100]); XCTAssertEqual(settings.alerts, ClimateAlertSettings()); XCTAssertEqual(settings.mail.port, 465); XCTAssertEqual(settings.mail.user, "a")
        XCTAssertTrue(settings.bar.on); XCTAssertTrue(settings.bar.short); XCTAssertEqual(settings.bar.temperatures, []); XCTAssertEqual(settings.bar.fan, .average); XCTAssertEqual(settings.log.rotation, .start); XCTAssertEqual(settings.log.interval, 5)
        var full = ClimateSettings(); full.bar.temperatures = [.averageCPU, .sensor("Tp04")]; full.bar.fan = .fan(1); full.log.on = true; full.mail.server = "smtp.example.com"
        XCTAssertEqual(try JSONDecoder().decode(ClimateSettings.self, from: JSONEncoder().encode(full)), full)
        full.fans.manual = [0: 80, 1: 20]; full.normalize(); XCTAssertEqual(full.fans.manual, [0: 80, 1: 80], "one slider"); full.fans.linked = false; full.fans.manual = [0: 80, 1: 20]; full.normalize(); XCTAssertEqual(full.fans.manual, [0: 80, 1: 20])
    }
    func testUnits() { var settings = ClimateSettings(); XCTAssertEqual(settings.degrees(50.4), "50 °C"); settings.fahrenheit = true; XCTAssertEqual(settings.degrees(100), "212 °F"); XCTAssertEqual(settings.number(0), 32) }
    func testWhatNeedsMeasuring() {
        var settings = ClimateSettings(); XCTAssertTrue(settings.watches(fansInReach: false), "the menu bar shows them"); settings.bar.on = false; XCTAssertTrue(settings.watches(fansInReach: false), "and somebody has to notice the heat")
        settings.alerts.anySensor = false; XCTAssertFalse(settings.watches(fansInReach: false)); XCTAssertTrue(settings.watches(fansInReach: true), "the rules"); settings.fans.mode = .system; XCTAssertFalse(settings.watches(fansInReach: true))
        settings.bar.on = true; settings.bar.temperatures = []; settings.bar.fan = .hidden; XCTAssertFalse(settings.watches(fansInReach: true)); settings.log.on = true; XCTAssertTrue(settings.watches(fansInReach: false))
    }

    func testAlertsDoNotNag() {
        var policy = ClimateAlertPolicy(), settings = ClimateAlertSettings(); settings.anySensor = true; settings.rules = true
        func check(_ heat: Double, _ second: Double, rules: Bool = false) -> [ClimateAlert] { policy.check(settings, climate: Climate(sensors: ["a": heat, "b": 20]), rulesActive: rules, at: start + second) }
        XCTAssertEqual(check(99, 0), []); XCTAssertEqual(check(101, 1), [.sensor(id: "a", celsius: 101)]); XCTAssertEqual(check(102, 2), []); XCTAssertEqual(check(90, 3), []); XCTAssertEqual(check(101, 4), [], "within ten minutes")
        XCTAssertEqual(check(90, 700), []); XCTAssertEqual(check(101, 701), [.sensor(id: "a", celsius: 101)]); XCTAssertEqual(check(50, 702, rules: true), [.rulesOn]); XCTAssertEqual(check(50, 703), [.rulesOff])
    }
    func testAlertsAreLateRatherThanLost() {
        var policy = ClimateAlertPolicy(), settings = ClimateAlertSettings(); settings.processor = true; settings.processorLimit = 100; settings.rules = true
        func check(_ heat: Double, _ second: Double, _ rules: Bool?) -> [ClimateAlert] { policy.check(settings, climate: Climate(highestCPU: heat), rulesActive: rules, at: start + second) }
        XCTAssertEqual(check(101, 0, false), [.processor(celsius: 101)]); XCTAssertEqual(check(90, 60, false), []); XCTAssertEqual(check(101, 120, false), []); XCTAssertEqual(check(102, 601, false), [.processor(celsius: 102)]); XCTAssertEqual(check(102, 1200, false), []); XCTAssertEqual(check(102, 1201, false), [.processor(celsius: 102)], "it is still hot")
        XCTAssertEqual(check(50, 2000, nil), []); XCTAssertEqual(check(50, 2001, true), [.rulesOn]); XCTAssertEqual(check(50, 2060, false), [.rulesOff])
        for second in stride(from: 2061.0, to: 2600, by: 30) { XCTAssertEqual(check(50, second, true), []); XCTAssertEqual(check(50, second + 15, false), []) }
        XCTAssertEqual(check(50, 2700, true), [.rulesOn]); policy.forgetRules(); XCTAssertEqual(check(50, 2701, false), [])
    }
    func testAStuckFanIsReported() {
        var policy = ClimateAlertPolicy(); let fan = Fan(id: 1, speed: 0, lowest: 1300, highest: 5000, forced: true, target: 3000)
        XCTAssertEqual(policy.stuck([fan], held: true, at: start), []); XCTAssertEqual(policy.stuck([fan], held: true, at: start + 31), [.fan(1)]); XCTAssertEqual(policy.stuck([fan], held: true, at: start + 40), [])
        XCTAssertEqual(policy.stuck([fan], held: false, at: start + 700), [], "a resting fan is nothing unusual")
    }
}

final class SensorTests: XCTestCase {
    func testNames() {
        XCTAssertNil(SensorCatalog.group("Tf06", chip: "Apple M3 Max")); XCTAssertEqual(SensorCatalog.group("Tp09", chip: "Apple M1 Pro"), .efficiency); XCTAssertEqual(SensorCatalog.group("Tp09", chip: "Apple M3"), .performance)
        XCTAssertEqual(SensorCatalog.group("TaLP", chip: ""), .airflow); XCTAssertNil(SensorCatalog.group("FNum", chip: "")); XCTAssertNil(SensorCatalog.group("Tö", chip: ""))
        let list = SensorCatalog.sensors(keys: ["Tp06", "Tp04", "Tp05", "Tp0D", "Tp0C", "TB1T", "TB0T", "Te09"], chip: "Apple M4")
        XCTAssertEqual(list.map(\.keys), [["Tp04", "Tp05", "Tp06"], ["Tp0C", "Tp0D"], ["Te09"], ["TB0T"], ["TB1T"]]); XCTAssertEqual(list.map(\.number), [1, 2, 1, 1, 2])
    }
    /// The measuring points of a real M3 Max: two clusters of six cores with two points each, two more per cluster, and pairs that repeat the highest values.
    func testTheCoresOfAnM3Max() {
        let keys = "Tp04 Tp05 Tp06 Tp0C Tp0D Tp0E Tp0K Tp0L Tp0M Tp0R Tp0S Tp0T Tp0U Tp0V Tp0W Tp0a Tp0b Tp0c Tp0g Tp0h Tp0i Tp0m Tp0n Tp0o Tp0u Tp0v Tp0w Tp0y Tp0z Tp10 Tp16 Tp17 Tp18 Tp1E Tp1F Tp1G Tp1I Tp1J Tp1K Tp1Q Tp1R Tp1S Tp1g Tp1h Tp1i Tp1o Tp1p Tp1q Tp1x Tp1y Tp1z Tp25 Tp26 Tp27 Tp29 Tp2A Tp2B Tp2H Tp2I Tp2J Tp2P Tp2Q Tp2R Tp2X Tp2Y Tp2Z Tp2f Tp2g Tp2h Tp2j Tp2k Tp2l Tp2r Tp2s Tp2t Tp2z Tp30 Tp31 Tp33 Tp34 Tp35 Tp3B Tp3C Tp3D Tp3O Tp3P Tp3S Tp3T Tp3W Tp3X Tp3a Tp3b Tp3e Tp3f Tp3i Tp3j Te04 Te05 Te06 Te0K Te0L Te0M Te0P Te0Q Te0S Te0T".split(separator: " ").map(String.init)
        let list = SensorCatalog.sensors(keys: keys.shuffled(), chip: "Apple M3 Max"), cores = list.filter { $0.group == .performance }
        XCTAssertEqual(cores.count, 12); XCTAssertTrue(cores.allSatisfy { $0.keys.count == 6 }); XCTAssertEqual(cores[0].keys, ["Tp04", "Tp05", "Tp06", "Tp0U", "Tp0V", "Tp0W"]); XCTAssertEqual(cores[4].keys, ["Tp16", "Tp17", "Tp18", "Tp1I", "Tp1J", "Tp1K"]); XCTAssertEqual(cores[6].id, "Tp1g")
        XCTAssertEqual(list.filter { $0.group == .efficiency }.map(\.id), ["Te04", "Te0K"]); XCTAssertEqual(Set(list.flatMap(\.keys)), Set(keys), "nothing gets lost"); XCTAssertEqual(list.flatMap(\.keys).count, keys.count)
        let other = SensorCatalog.sensors(keys: keys, chip: "Apple M9"); XCTAssertEqual(other.filter { $0.group == .performance }.count, 34, "an unknown chip shows its points as they are")
    }
    /// All keys from one to another, as other chips report them.
    private func keys(_ runs: String) -> [String] {
        let digits = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz")
        func number(_ text: Substring) -> Int { text.suffix(2).reduce(0) { $0 * 62 + digits.firstIndex(of: $1)! } }
        return runs.split(separator: " ").flatMap { run in let ends = run.split(separator: "-"); return (number(ends[0])...number(ends[ends.count - 1])).map { "\(ends[0].prefix(2))\(digits[$0 / 62])\(digits[$0 % 62])" } }
    }
    func testTheCoresOfOtherChips() {
        func count(_ runs: String, _ chip: String) -> [Int] { let list = SensorCatalog.sensors(keys: keys(runs), chip: chip); return [.performance, .efficiency].map { group in list.filter { $0.group == group }.count } }
        // The numbers of an M4 Pro jump in the middle of a core.
        let m4 = "Tp00-Tp02 Tp04-Tp06 Tp08-Tp0A Tp0C-Tp0E Tp0G-Tp0I Tp0K-Tp0M Tp0O-Tp0Q Tp0S-Tp0U Tp0W-Tp0Y Tp0a-Tp0g Tp0i Tp0k-Tp0o Tp0q Tp0t-Tp0w Tp1i-Tp1k Tp1m-Tp1o Tp1q Tp1t-Tp2E Tp2G Tp2I-Tp2O Tp2Q-Tp2X Tpx0-Tpx5 Tpx8-TpxD Te04-Te06 Te0R-Te0T Tex0-Tex3"
        XCTAssertEqual(count(m4, "Apple M4 Pro"), [30, 2]); XCTAssertTrue(SensorCatalog.sensors(keys: keys(m4), chip: "Apple M4 Pro").contains { $0.keys == ["Tp0g", "Tp0i", "Tp0k"] })
        let m1 = "Tp00-Tp02 Tp04-Tp06 Tp08-Tp0A Tp0C-Tp0E Tp0G-Tp0I Tp0K-Tp0M Tp0O-Tp0Q Tp0S-Tp0U Tp0W-Tp0Y Tp0a-Tp0c Te00-Te02"; XCTAssertEqual(count(m1, "Apple M1 Pro"), [8, 3])
        XCTAssertEqual(count("Tp00-Tp02 Tp1g-Tp1i Tp1k-Tp1m Tp1o-Tp1q Tp1s-Tp1u Te04-Te06", "Apple M2 Max"), [1, 5])
        XCTAssertEqual(count("Tp2a-Tp2b Tp2x Tp2z Tp3a-Tp3b Tp3x Tp3z Te0a-Te0b Te0x Te0z", "Apple M1"), [2, 1])
        XCTAssertEqual(["Apple M5", "Apple M5 Pro", "Apple M5 Max"].map { SensorCatalog.group("Tm00", chip: $0) }, [.memory, .other, .other])
        // The power supply of an M1 Ultra stays cool while the cores are hot; it must not calm anybody down.
        let smc = StandInSMC(); for key in keys(m1) { smc.set(key, 96, "flt ") }; for key in keys("TpD0-TpD9 TpDX TpDa-TpDj") { smc.set(key, 35, "flt ") }
        XCTAssertEqual(ClimateReader(smc: smc, chip: "Apple M1 Ultra").read().climate.strain, 96)
    }
    /// 40 degrees and a few around zero mean "asleep" on the chip only.
    func testABatteryIsNeverAsleep() {
        let smc = StandInSMC(); for (key, value) in [("Tp04", 40), ("Tp0C", -4), ("Tp0K", -127), ("TB0T", 40), ("Ts0P", 8), ("TB1T", 0), ("TB2T", -127)] { smc.values[key] = SMCValue(type: "sp78", bytes: [UInt8(bitPattern: Int8(value)), 0]) }
        let result = ClimateReader(smc: smc, chip: "Apple M3").read(); XCTAssertEqual(result.sensors, ["Tp04": 0, "Tp0C": 0, "TB0T": 40, "Ts0P": 8, "TB1T": 0]); XCTAssertEqual(result.broken, ["Tp0K", "TB2T"])
    }
    func testReading() {
        let smc = StandInSMC(); for (key, value) in [("Tp04", 60.0), ("Tp05", 70), ("Tp0C", 40), ("Tp0D", 3), ("Tg04", 50), ("TB0T", 200), ("TV0s", 129), ("TV1s", 500)] { smc.set(key, value, "flt ") }
        let reader = ClimateReader(smc: smc, chip: "Apple M3"), result = reader.read()
        XCTAssertEqual(result.sensors, ["Tp04": 65, "Tp0C": 0, "Tg04": 50, "TV0s": 129]); XCTAssertEqual(result.broken, ["TB0T"]); XCTAssertEqual(result.climate.averageCPU, 65); XCTAssertEqual(result.climate.highestCPU, 65)
        XCTAssertEqual(result.climate.strain, 65); XCTAssertEqual(result.climate.value(.anySensor), 65, "nobody knows what TV0s means"); XCTAssertEqual(result.fans.count, 2)
        let known = reader.read(everything: false); XCTAssertEqual(known.sensors, ["Tp04": 65, "Tp0C": 0, "Tg04": 50]); XCTAssertEqual(known.climate, result.climate)
    }
    func testNumbers() {
        for (type, number) in [("flt ", 1350.0), ("ui8 ", 3), ("fpe2", 2000.25)] { XCTAssertEqual(SMCValue.encode(number, type: type)?.number, number) }
        XCTAssertEqual(SMCValue.encode(1350, type: "flt ")?.bytes, [0, 0xc0, 0xa8, 0x44]); XCTAssertNil(SMCValue.encode(.nan, type: "flt ")); XCTAssertNil(SMCValue.encode(300, type: "ui8 ")); XCTAssertNil(SMCValue(type: "flt ", bytes: [1]).number)
        XCTAssertEqual(SMCValue(type: "sp78", bytes: [0xff, 0]).number, -1); XCTAssertEqual(SMCValue(type: "ioft", bytes: [0, 0x80, 1, 0, 0, 0, 0, 0]).number, 1.5)
    }
    /// Only reads.
    func testThisMac() throws {
        guard let smc = SMC() else { throw XCTSkip("no controller") }
        let result = ClimateReader(smc: smc).read(); XCTAssertFalse(result.sensors.isEmpty); XCTAssertTrue(result.fans.allSatisfy { $0.highest > $0.lowest })
        if let heat = result.climate.highestCPU { XCTAssertTrue((10..<130).contains(heat)) }
        print("drives:", DriveTemperature.now()); print("shutdown:", LastShutdown.now()); XCTAssertFalse(smc.write("F0Tg", SMCValue(type: "none", bytes: [])))
    }
}

final class ClimateFileTests: XCTestCase {
    var folder: URL!
    override func setUpWithError() throws { folder = FileManager.default.temporaryDirectory.appendingPathComponent("climate-" + UUID().uuidString) }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }
    func testLog() throws {
        let log = ClimateLog(folder: folder, rotation: .never), now = Date()
        log.add([("CPU, 1", 50.04), ("Fan", nil)], alert: "", at: now); log.alert("=heiß", at: now); log.add([("CPU, 1", 51), ("Fan", 1300)], alert: "Fan: 1", at: now); log.add([("CPU, 1", 52)], at: now)
        let lines = try String(contentsOf: log.url(at: now), encoding: .utf8).split(separator: "\n").map { $0.replacingOccurrences(of: #"^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d"#, with: "T", options: .regularExpression) }
        XCTAssertEqual(lines, ["Date,\"CPU, 1\",Fan,Alert", "T,50.0,,", "T,,,'=heiß", "T,51.0,1300.0,Fan: 1", "Date,\"CPU, 1\"", "T,52.0"]); XCTAssertFalse(log.failed)
        XCTAssertEqual(ClimateLog.field("=1+1"), "'=1+1"); XCTAssertEqual(ClimateLog.field("-3.5"), "-3.5")
    }
    func testLogDatesWithTheirZone() throws {
        let log = ClimateLog(folder: folder, rotation: .never, isoDates: true), now = Date(); log.add([("a", 1)], at: now); let line = try XCTUnwrap(String(contentsOf: log.url(at: now), encoding: .utf8).split(separator: "\n").last)
        XCTAssertNotNil(line.range(of: #"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(Z|[+-]\d\d:\d\d),1\.0$"#, options: .regularExpression), String(line)); XCTAssertEqual(try XCTUnwrap(ISO8601DateFormatter().date(from: String(line.dropLast(4)))).timeIntervalSince(now), 0, accuracy: 1.1)
    }
    func testLogDaysAndFailure() {
        let log = ClimateLog(folder: folder, rotation: .daily), day = Date(timeIntervalSince1970: 1_700_000_000); log.add([("a", 1)], at: day); log.add([("a", 1)], at: day + 86400)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 2)
        let bad = ClimateLog(folder: URL(fileURLWithPath: "/System/nowhere"), rotation: .never); bad.add([("a", 1)], at: day); XCTAssertTrue(bad.failed)
    }
    func testMail() throws {
        var mail = MailSettings(); XCTAssertFalse(mail.complete); mail.server = "smtp.example.com"; mail.sender = "a@example.com"; mail.recipient = "b@example.com"; mail.user = "a@example.com"; XCTAssertTrue(mail.complete)
        let text = try XCTUnwrap(mail.configuration(password: #"p"\x"#, message: URL(fileURLWithPath: "/tmp/m")))
        XCTAssertTrue(text.contains(#"user = "a@example.com:p\"\\x""#)); XCTAssertTrue(text.contains("smtps://smtp.example.com:465")); XCTAssertTrue(text.contains("ssl-reqd"))
        XCTAssertNil(mail.configuration(password: "a\nurl = x", message: folder)); mail.port = 587; XCTAssertTrue(try XCTUnwrap(mail.configuration(password: "", message: folder)).contains("\"smtp://"))
        for (server, sender) in [("a b", "a@b.c"), ("x/y", "a@b.c"), ("ok.com", "a@b.c>\r\nBcc: <x@y.z"), ("ok.com\n", "a@b.c")] { mail.server = server; mail.sender = sender; XCTAssertFalse(mail.complete, server) }
        mail.sender = "a@b.c"; let subject = "BStoeq: İşlemci çok sıcak – ölçülen değer sınırın üstünde, lütfen bak"
        let message = String(decoding: mail.message(subject: subject, body: "Grüße\nşöyle", at: Date()), as: UTF8.self); XCTAssertTrue(message.contains("\r\n\r\n")); XCTAssertTrue(message.contains(Data("Grüße\nşöyle".utf8).base64EncodedString()))
        let title = message.components(separatedBy: "Subject: ")[1].components(separatedBy: "\r\nDate")[0].components(separatedBy: "\r\n ")
        XCTAssertTrue(title.allSatisfy { $0.count <= 75 }); XCTAssertEqual(title.map { String(decoding: Data(base64Encoded: String($0.dropFirst(10).dropLast(2)))!, as: UTF8.self) }.joined(), subject)
    }
    func testTheServerFollowsTheAddress() {
        var mail = MailSettings(); func state() -> [String] { [mail.server, "\(mail.port)", mail.sender] }
        for end in ["me", "me@gmail.co", "me@gmail.com"] { mail.signIn(as: end) }; XCTAssertEqual(state(), ["smtp.gmail.com", "465", "me@gmail.com"]); mail.signIn(as: "me@iCloud.com"); XCTAssertEqual(state(), ["smtp.mail.me.com", "587", "me@iCloud.com"])
        mail.server = "mail.example.com"; mail.sender = "mac@example.com"; mail.signIn(as: "me@gmx.de"); XCTAssertEqual(state(), ["mail.example.com", "587", "mac@example.com"], "written by hand"); mail.signIn(as: ""); XCTAssertEqual(mail.sender, "mac@example.com")
    }
    /// Whatever goes wrong while writing, the rows that follow stand under the right names.
    func testLogAfterATroubledWrite() throws {
        let log = ClimateLog(folder: folder, rotation: .never), now = Date(), path = log.url(at: now).path; log.add([("a", 1)], at: now)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: path); log.add([("a", 1), ("b", 2)], at: now); XCTAssertTrue(log.failed)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: path); log.add([("a", 3), ("b", 4)], at: now); XCTAssertFalse(log.failed)
        XCTAssertEqual(try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n").map { $0.split(separator: ",").dropFirst().joined(separator: ",") }, ["a", "1.0", "a,b", "3.0,4.0"])
    }
    /// After a restart the rows go on under the names that stand there already.
    func testARestartDoesNotRepeatTheNames() throws {
        let now = Date(), file = ClimateLog(folder: folder, rotation: .never).url(at: now)
        for (names, date) in [(["a"], "Date"), (["a"], "Date"), (["a", "b"], "Date"), (["a"], "Date"), (["a"], "Date"), (["a"], "Datum")] {
            let log = ClimateLog(folder: folder, rotation: .never); log.titles.date = date; for value in [1.0, 2] { log.add(names.map { ($0, value) }, at: now) }; XCTAssertFalse(log.failed)
        }
        let text = try String(contentsOf: file, encoding: .utf8); XCTAssertEqual(text.split(separator: "\n").filter { !$0.hasPrefix("2") }, ["Date,a", "Date,a,b", "Date,a", "Datum,a"]); XCTAssertEqual(text.split(separator: "\n").count, 16)
        XCTAssertEqual(ClimateLog.names(in: file), "Datum,a\n"); XCTAssertNotEqual(ClimateLog.names(in: file, reach: 30), "Datum,a\n", "too far back: then they are written once more"); XCTAssertNil(ClimateLog.names(in: folder.appendingPathComponent("none")))
    }
    func testAnOpenLastLineIsClosedFirst() throws {
        let now = Date(), file = ClimateLog(folder: folder, rotation: .never).url(at: now); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (before, lines) in [("Date,a\n2026-01-01 00:00:00,1.0", 3), ("Date,a", 3), ("", 2)] {
            try Data(before.utf8).write(to: file); ClimateLog(folder: folder, rotation: .never).add([("a", 2)], at: now)
            let text = try String(contentsOf: file, encoding: .utf8); XCTAssertEqual(text.split(separator: "\n").count, lines, text); XCTAssertTrue(text.hasPrefix(before + (before.isEmpty ? "" : "\n"))); XCTAssertTrue(text.hasSuffix(",2.0\n"))
        }
    }
    func testAnAlertComesFirst() throws {
        let log = ClimateLog(folder: folder, rotation: .never), now = Date(); log.alert("hot", at: now); log.add([("a", 1)], alert: "", at: now)
        XCTAssertEqual(try String(contentsOf: log.url(at: now), encoding: .utf8).split(separator: "\n").map { $0.split(separator: ",", omittingEmptySubsequences: false).dropFirst().joined(separator: ",") }, ["Alert", "hot", "a,Alert", "1.0,"])
    }
    func testHealth() {
        let answer = Data(#"{"SPPowerDataType":[{"_name":"x"},{"sppower_battery_health_info":{"sppower_battery_cycle_count":290,"sppower_battery_health":"Good","sppower_battery_health_maximum_capacity":"89%"}}]}"#.utf8)
        XCTAssertEqual(BatteryHealth.parse(answer), BatteryHealth(cycles: 290, capacity: 89, condition: "Good")); XCTAssertNil(BatteryHealth.parse(Data("[]".utf8)))
        XCTAssertFalse(BatteryHealth(cycles: 1, capacity: 90, condition: "Good").needsService); XCTAssertTrue(BatteryHealth(cycles: 1, capacity: 60, condition: "Service Recommended").needsService)
        let day = Date(timeIntervalSince1970: 0)
        XCTAssertEqual(LastShutdown.judge([(true, day + 9), (false, day)], note: "").orderly, true); XCTAssertEqual(LastShutdown.judge([(true, day + 9), (true, day)], note: "").orderly, false); XCTAssertNil(LastShutdown.judge([(true, day)], note: "").orderly); XCTAssertNil(LastShutdown.judge([], note: "").started)
        // What a real Mac wrote: October before December, and starts that no shutdown came before.
        let mixed = [(true, day + 300), (false, day + 299), (true, day + 200_000), (true, day + 150_000), (true, day + 100_000), (false, day + 99_000)]
        XCTAssertEqual(LastShutdown.judge(mixed, boot: day + 199_990, note: ""), LastShutdown(started: day + 200_000, orderly: false, note: "")); XCTAssertEqual(LastShutdown.judge(mixed, note: "").started, day + 200_000)
        XCTAssertEqual(LastShutdown.judge(mixed, boot: day + 100_001, note: "").orderly, true); XCTAssertEqual(LastShutdown.judge(mixed, boot: day + 500_000, note: "x"), LastShutdown(started: day + 500_000, orderly: false, note: "x"), "a start nobody wrote down")
        // An update restarts the Mac without a word about it.
        let history: [[String: Any]] = [["displayName": "Command Line Tools", "date": day + 200_010], ["displayName": "macOS 27.3", "date": day + 150_094], ["displayName": "macOS"]]
        XCTAssertEqual(LastShutdown.installs(history), [day + 150_094]); XCTAssertEqual(LastShutdown.installs(nil), []); XCTAssertNil(LastShutdown.judge(mixed, updated: { $0 == day + 200_000 }, note: "").orderly); XCTAssertEqual(LastShutdown.judge(mixed, updated: { $0 == day + 1 }, note: "").orderly, false)
        XCTAssertNotEqual(LastShutdown.now(version: "0A0").orderly, false, "another macOS than the last time")
    }
    func testTheSteadyClock() {
        let one = Steady.now, two = Steady.now; XCTAssertLessThanOrEqual(one, two); XCTAssertEqual(two.timeIntervalSinceNow, 0, accuracy: 5)
    }
}
