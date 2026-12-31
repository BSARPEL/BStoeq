import XCTest
@testable import BStoeqCore

final class ToolboxSystemRegressionTests: XCTestCase {
    /// Simulator.app sits inside Xcode.app and has a Dock icon of its own: its helper counts for Simulator only.
    func testHelpersOfANestedAppCountOnce() {
        let sizes: [pid_t: Int64] = [1: 100, 2: 10, 3: 1000, 4: 5]
        let programs: [ProcessMemory.Program] = [(1, "/Applications/Xcode.app/Contents/MacOS/Xcode", 1), (2, "/Applications/Xcode.app/Contents/Developer/Applications/Simulator.app/Contents/MacOS/Simulator", 2),
                                                 (3, "/Applications/Xcode.app/Contents/Developer/Applications/Simulator.app/Contents/MacOS/Helper", 1), (4, "/Applications/Xcode.app/Contents/SharedFrameworks/Helper", 2)]
        let apps: [(pid: pid_t, path: String?)] = [(1, "/Applications/Xcode.app"), (2, "/Applications/Xcode.app/Contents/Developer/Applications/Simulator.app")]
        XCTAssertEqual(ProcessMemory.sum(apps, programs: programs, footprint: { sizes[$0] }), [105, 1010])
    }

    /// Two copies of one app (started with `open -n`) share a bundle: each helper counts for the copy macOS holds responsible for it.
    func testHelpersOfTwoCopiesOfOneAppGoToTheirOwnCopy() {
        let main = "/A.app/Contents/MacOS/A", helper = "/A.app/Contents/Helpers/H"
        let apps: [(pid: pid_t, path: String?)] = [(1, "/A.app"), (2, "/A.app")]
        XCTAssertEqual(ProcessMemory.sum(apps, programs: [(1, main, nil), (2, main, nil), (3, helper, 2)], footprint: { _ in 10 }), [10, 20])
        XCTAssertEqual(ProcessMemory.sum(apps, programs: [(1, main, nil), (2, main, nil), (3, helper, 1), (4, helper, 2), (5, helper, nil)], footprint: { _ in 10 }), [30, 20])
    }
}
