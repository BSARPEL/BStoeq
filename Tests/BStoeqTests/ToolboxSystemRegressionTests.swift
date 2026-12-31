import AppKit
import XCTest
@testable import BStoeq

final class ToolboxSystemRegressionTests: XCTestCase {
    /// A chosen sound whose file is gone must not leave an alarm silent.
    func testAMissingAlarmSoundFallsBackToOneThatExists() {
        var asked: [String] = []
        let glass = NSSound()
        let sound = ToolSounds.sound(named: "Gone", load: { asked.append($0); return $0 == "Glass" ? glass : nil })
        XCTAssertTrue(sound === glass); XCTAssertEqual(asked, ["Gone", "Glass"])
        XCTAssertNotNil(ToolSounds.sound(named: "NoSuchSound-\(UUID().uuidString)"))
    }
    func testAnExistingSoundIsKept() {
        let chosen = NSSound()
        XCTAssertTrue(ToolSounds.sound(named: "Mine", load: { $0 == "Mine" ? chosen : nil }) === chosen)
    }
}
