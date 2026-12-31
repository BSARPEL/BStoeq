import XCTest
@testable import FanCore

/// The flag left alone, and fans that go back late: nothing may stay as it is for ever.
final class FansRegressionTests: XCTestCase {
    var smc = StandInSMC(), now = Date(timeIntervalSince1970: 1_000_000), marks: [Bool] = []
    lazy var controller = FanController(smc: smc, clock: { self.now }, hottest: { 50 }, mark: { self.marks.append($0) })
    /// The helper ticks every second; the app, if it runs, asks every two.
    func pass(_ seconds: Int, asking speeds: [Int: Double]? = nil) {
        for second in 0..<seconds { now += 1; if let speeds, second % 2 == 0 { controller.hold(speeds) }; controller.tick() }
    }
    /// macOS has every fan, but the flag that keeps it from reacting to heat is still set.
    func leaveTheFlag() { smc.set("Ftst", 1, "ui8 "); smc.set("F0Md", 0, "ui8 "); smc.set("F1Md", 0, "ui8 ") }

    func testAStrayFlagIsUndoneWhileTheAppAsks() {
        leaveTheFlag(); pass(50, asking: [0: 3000])
        XCTAssertEqual(controller.state, .busy, "somebody may be about to take the fans"); XCTAssertEqual(smc.writes, [])
        pass(20, asking: [0: 3000]); XCTAssertEqual(controller.state, .holding, "nobody holds the fans"); XCTAssertEqual(smc.number("F0Tg"), 3000)
        controller.release(); XCTAssertEqual(smc.number("Ftst"), 0); XCTAssertFalse(FanController.taken(smc))
    }
    func testAStrayFlagIsUndoneWithoutTheApp() {
        leaveTheFlag(); pass(50); XCTAssertEqual(smc.number("Ftst"), 1)
        pass(20); XCTAssertEqual(smc.number("Ftst"), 0, "with it macOS would never react to heat again"); XCTAssertEqual(smc.writes, ["Ftst=0"]); XCTAssertEqual(controller.state, .idle)
    }
    func testAStrayFlagIsUndoneAfterARefusal() {
        smc.stubborn = nil; controller.hold([0: 3000]); pass(40, asking: [0: 3000]); XCTAssertEqual(controller.state, .refused)
        leaveTheFlag(); pass(70); XCTAssertEqual(smc.number("Ftst"), 0)
    }
    /// The flag comes first, the fans some seconds later: that is how anybody takes them.
    func testAnotherProgramTakingTheFansIsLeftAlone() {
        leaveTheFlag(); pass(30, asking: [0: 3000]); smc.set("F0Md", 1, "ui8 "); pass(600, asking: [0: 3000])
        XCTAssertEqual(controller.state, .busy); XCTAssertEqual(smc.writes, []); XCTAssertEqual(smc.number("Ftst"), 1)
        // It lets go of the fans, but forgets the flag.
        smc.set("F0Md", 0, "ui8 "); pass(50); XCTAssertEqual(smc.number("Ftst"), 1); pass(20); XCTAssertEqual(smc.number("Ftst"), 0)
    }
    /// Only the time in which somebody looked counts.
    func testANightDoesNotMakeAFlagStray() {
        leaveTheFlag(); pass(10); now += 8 * 3600; pass(10); XCTAssertEqual(smc.number("Ftst"), 1); pass(60); XCTAssertEqual(smc.number("Ftst"), 0)
    }
    func testAFlagThatComesBackWaitsAgain() {
        leaveTheFlag(); pass(70); XCTAssertEqual(smc.number("Ftst"), 0); smc.set("Ftst", 1, "ui8 "); pass(50); XCTAssertEqual(smc.number("Ftst"), 1); pass(20); XCTAssertEqual(smc.number("Ftst"), 0)
    }

    /// A fan refuses to go back for longer than a minute, then would.
    func testAFanThatCanGoBackLaterGoesBack() {
        controller.hold([0: 1300]); pass(1); smc.stuckFans = [1]; controller.release(); pass(70); XCTAssertEqual(controller.state, .busy)
        smc.stuckFans = []; pass(40); XCTAssertEqual(smc.number("F1Md"), 0); XCTAssertEqual(controller.state, .idle); XCTAssertFalse(FanController.taken(smc)); XCTAssertEqual(marks, [true, false])
    }
    func testAFanThatCanGoBackLaterGoesBackWhileTheAppAsks() {
        controller.hold([0: 1300]); pass(1); smc.stuckFans = [1]; controller.release(); pass(70); XCTAssertEqual(controller.state, .busy)
        smc.stuckFans = []; pass(40, asking: [0: 1300]); XCTAssertEqual(controller.state, .holding); XCTAssertEqual(marks, [true, false, true])
    }
    /// The app goes away, or switches to macOS: that must not end the attempts.
    func testAReleaseDoesNotForgetAFanThatIsStillOut() {
        controller.hold([0: 1300]); pass(1); smc.stuckFans = [1]; controller.release(); pass(70); controller.release(); XCTAssertEqual(controller.state, .busy)
        smc.stuckFans = []; pass(40); XCTAssertEqual(smc.number("F1Md"), 0); XCTAssertEqual(controller.state, .idle); XCTAssertEqual(marks, [true, false])
    }
    /// The helper ends after half a minute of rest, unless something is still to be put right.
    func testTheHelperStaysUntilEverythingIsRight() {
        XCTAssertFalse(controller.unsettled); leaveTheFlag(); pass(2); XCTAssertTrue(controller.unsettled, "nobody else clears the flag")
        pass(70); XCTAssertFalse(controller.unsettled)
        controller.hold([0: 1300]); pass(1); smc.stuckFans = [1]; controller.release(); pass(70); controller.release(); XCTAssertTrue(controller.unsettled, "a fan is still out")
        smc.stuckFans = []; pass(40); XCTAssertFalse(controller.unsettled)
        // What another program holds is its own business.
        smc.set("Ftst", 1, "ui8 "); smc.set("F0Md", 1, "ui8 "); pass(120, asking: [0: 3000]); XCTAssertEqual(controller.state, .busy); XCTAssertFalse(controller.unsettled)
    }
    /// Against a fan that never goes back it asks less and less often.
    func testAFanThatNeverGoesBackIsAskedRarely() {
        controller.hold([0: 1300]); pass(1); smc.stuckFans = [1]; controller.release(); pass(70); let count = smc.writes.count
        pass(3600); XCTAssertEqual(controller.state, .busy); XCTAssertLessThan(smc.writes.count - count, 20); XCTAssertEqual(marks, [true])
    }

    /// A fan stayed out at the hand-back; then the user starts another fan program, which takes them all at its own speed.
    func reachBusyThenAnotherProgram(_ take: @escaping () -> Void) -> () -> Void {
        controller.hold([0: 3000]); pass(1); smc.stuckFans = [1]; controller.release(); pass(70); XCTAssertEqual(controller.state, .busy); smc.stuckFans = []
        take(); return take
    }
    func everything() { smc.set("Ftst", 1, "ui8 "); for id in 0..<2 { smc.set("F\(id)Md", 1, "ui8 "); smc.set("F\(id)Tg", 2000, "flt ") } }
    /// It writes its keys again every ten seconds; nothing BStoeq does in between may take the fans from it.
    func live(_ take: () -> Void, asking: Bool) -> [FanController.State] {
        let count = smc.writes.count; var states = [controller.state]
        for second in 0..<1800 {
            now += 1; if second % 10 == 0 { take() }; if asking, second % 2 == 0 { controller.hold([0: 3000]) }; controller.tick()
            if states.last != controller.state { states.append(controller.state) }
        }
        XCTAssertEqual(Array(smc.writes[count...]), [], "the fans are the other program's now"); return states
    }
    func testTheHandBackIsNotRetriedAgainstAnotherProgram() {
        let take = reachBusyThenAnotherProgram(everything); XCTAssertEqual(live(take, asking: false), [.busy]); XCTAssertEqual(marks, [true], "the next start of the helper looks again")
        XCTAssertFalse(controller.unsettled, "what another program holds keeps nobody running")
    }
    func testTheAppDoesNotGetTheFansFromAnotherProgramByARetry() {
        let take = reachBusyThenAnotherProgram(everything); XCTAssertEqual(live(take, asking: true), [.busy]); XCTAssertEqual(smc.number("F0Tg"), 2000)
    }
    /// It takes only the fan that BStoeq left taken, and runs it at its own speed.
    func testAFanThatAnotherProgramRunsIsNotHandedBack() {
        let take = reachBusyThenAnotherProgram { self.smc.set("F1Tg", 2500, "flt ") }; XCTAssertEqual(live(take, asking: false), [.busy]); XCTAssertEqual(smc.number("F1Md"), 1)
    }

    /// The Mac refuses the flag: it is asked less and less often, and the helper may end after some attempts.
    func testAFlagThatCannotBeUndoneLetsTheHelperEnd() {
        let refusing = Refusing(smc, "Ftst"); controller = FanController(smc: refusing, clock: { self.now }, hottest: { 50 }, mark: { self.marks.append($0) })
        leaveTheFlag(); pass(100); XCTAssertTrue(controller.unsettled, "worth another try"); pass(3500)
        XCTAssertLessThan(refusing.attempts, 20); XCTAssertGreaterThan(refusing.attempts, 3); XCTAssertFalse(controller.unsettled); XCTAssertEqual(controller.state, .idle)
        // A refusal is not for ever.
        refusing.key = nil; pass(300); XCTAssertEqual(smc.number("Ftst"), 0)
    }
    func testAFlagSeenBeforeTheMacFellSilentLetsTheHelperEnd() {
        leaveTheFlag(); pass(10); XCTAssertTrue(controller.unsettled); smc.silent = true; pass(10); XCTAssertFalse(controller.unsettled)
        smc.silent = false; pass(50); XCTAssertEqual(smc.number("Ftst"), 1, "it waits from the start"); pass(20); XCTAssertEqual(smc.number("Ftst"), 0)
    }

    /// BStoeq's own hand-back leaves only the flag, and the Mac refuses to write it: asked rarely, and the helper may end.
    func testAHandBackThatLeavesOnlyTheFlagLetsTheHelperEnd() {
        let refusing = Refusing(smc, "Ftst"); refusing.key = nil
        controller = FanController(smc: refusing, clock: { self.now }, hottest: { 50 }, mark: { self.marks.append($0) })
        controller.hold([0: 3000]); pass(1); XCTAssertEqual(controller.state, .holding); XCTAssertEqual(smc.number("Ftst"), 1)
        refusing.key = "Ftst"; controller.release(); pass(70)
        XCTAssertEqual(controller.state, .busy); XCTAssertEqual(smc.number("F0Md"), 0); XCTAssertTrue(controller.unsettled, "worth another try")
        let before = refusing.attempts; pass(3600)
        XCTAssertFalse(controller.unsettled); XCTAssertLessThan(refusing.attempts - before, 40); XCTAssertEqual(marks, [true], "the next start of the helper undoes it")
        // A refusal is not for ever; then the hand-back ends as it should.
        refusing.key = nil; pass(400); XCTAssertEqual(smc.number("Ftst"), 0); XCTAssertEqual(controller.state, .idle); XCTAssertEqual(marks, [true, false])
    }
    /// A program that takes over while a fan is still out is left alone, and the helper may end; the mark stays for the next start.
    func testAnotherProgramTakingOverDuringTheHandBackIsLeftAlone() {
        controller.hold([0: 3000]); pass(1); smc.stuckFans = [1]; controller.release()
        for _ in 0..<70 { now += 1; smc.set("F1Tg", 2500, "flt "); controller.tick() }
        let count = smc.writes.count; for _ in 0..<600 { now += 1; smc.set("F1Tg", 2500, "flt "); controller.tick() }
        XCTAssertEqual(controller.state, .busy); XCTAssertEqual(marks, [true]); XCTAssertFalse(controller.unsettled); XCTAssertEqual(smc.writes.count, count)
    }
    /// A controller silent at the time of a retry tells nothing: the fan that is still out is not taken for another program's.
    func testASilenceDuringTheHandBackIsNotAnotherProgram() {
        controller.hold([0: 1300]); pass(1); smc.stuckFans = [1]; controller.release(); pass(70); XCTAssertEqual(controller.state, .busy)
        smc.silent = true; pass(100); smc.silent = false; smc.stuckFans = []; pass(400)
        XCTAssertEqual(smc.number("F1Md"), 0); XCTAssertEqual(controller.state, .idle); XCTAssertEqual(marks, [true, false])
    }
}

/// Refuses every write of one key, and counts them.
final class Refusing: SMCAccess {
    let smc: SMCAccess; var key: String?, attempts = 0
    init(_ smc: SMCAccess, _ key: String) { self.smc = smc; self.key = key }
    func keys() -> [String] { smc.keys() }
    func read(_ key: String) -> SMCValue? { smc.read(key) }
    func write(_ key: String, _ value: SMCValue) -> Bool { if key == self.key { attempts += 1; return false }; return smc.write(key, value) }
}
