import XCTest
@testable import BStoeq
import BStoeqCore

/// Defects of the disk tools' managers that were found in an audit.
final class DiskToolsManagerRegressionTests: XCTestCase {
    private let fm = FileManager.default
    private var home: URL!

    override func setUpWithError() throws {
        let temporary = try XCTUnwrap(DiskScanner.canonicalPath(fm.temporaryDirectory.path))
        home = URL(fileURLWithPath: temporary).appendingPathComponent("barlet-disk-tools-home-\(UUID().uuidString)")
        let data = Data(repeating: 9, count: 4_000)
        for app in ["SomeApp", "OtherApp"] {
            let url = home.appendingPathComponent("Library/Application Support/\(app)/model.bin")
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }
    }
    override func tearDownWithError() throws { try? fm.removeItem(at: home) }

    // dup-1: choosing the Library is refused with a reason instead of an empty or a dangerous result.
    @MainActor func testChoosingTheLibraryTellsWhyNothingIsScanned() throws {
        let manager = DuplicateFinderManager(home: home.path, ownBundle: nil, mountPoints: { [] },
                                             moveToTrash: { _ in XCTFail("Nothing may move") })
        manager.setMinimumBytes(1)
        for folder in ["Library", "Library/Application Support"] {
            manager.scan(home.appendingPathComponent(folder).path)
            XCTAssertEqual(manager.phase, .idle, folder)
            XCTAssertNil(manager.folder)
            XCTAssertEqual(manager.problem?.key, "Kitaplık klasörü ve macOS’a ait klasörler taranmaz: içlerindeki kopyalar onları oraya koyan yazılımlara ait. Başka bir klasör seç.")
            XCTAssertTrue(manager.groups.isEmpty)
        }
        manager.scan(home.path)
        XCTAssertEqual(manager.phase, .scanning, "The home folder itself is scanned, without its Library")
        XCTAssertNil(manager.problem)
        manager.cancelScan()
    }

    // dup-cloud-regression: iCloud Drive and the cloud providers live in the Library, yet hold the user's files.
    @MainActor func testChoosingICloudDriveOrADropboxFolderScansIt() throws {
        let manager = DuplicateFinderManager(home: home.path, ownBundle: nil, mountPoints: { [] },
                                             moveToTrash: { _ in XCTFail("Nothing may move") })
        manager.setMinimumBytes(1)
        let data = Data(repeating: 5, count: 4_000)
        for cloud in ["Library/Mobile Documents/com~apple~CloudDocs", "Library/CloudStorage/Dropbox"] {
            for name in ["a.bin", "alt/b.bin"] {
                let url = home.appendingPathComponent("\(cloud)/\(name)")
                try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: url)
            }
            manager.scan(home.appendingPathComponent(cloud).path)
            XCTAssertNil(manager.problem?.key, cloud)
            let deadline = Date().addingTimeInterval(10)
            while manager.phase == .scanning, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            XCTAssertEqual(manager.phase, .ready, cloud)
            XCTAssertEqual(manager.groups.count, 1, "copies in \(cloud) not found")
            manager.close()
        }
    }
}
