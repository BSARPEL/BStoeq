import XCTest
@testable import BStoeqCore

/// Defects of the disk tools that were found in an audit, each pinned by the case that showed it.
final class DiskToolsRegressionTests: XCTestCase {
    private let fm = FileManager.default
    private var root: URL!

    override func setUpWithError() throws {
        let temporary = try XCTUnwrap(DiskScanner.canonicalPath(fm.temporaryDirectory.path))
        root = URL(fileURLWithPath: temporary).appendingPathComponent("barlet-disk-tools-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? fm.removeItem(at: root) }

    @discardableResult
    private func write(_ relative: String, _ data: Data) throws -> String {
        let url = root.appendingPathComponent(relative)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        return url.path
    }
    private func child(_ node: DiskNode, _ name: String) throws -> DiskNode {
        try XCTUnwrap(node.children.first { $0.name == name }, name)
    }
    private func row(_ name: String, of node: DiskNode, at path: String) throws -> DiskRow {
        try XCTUnwrap(DiskListing.rows(try DiskListing.items(at: path, of: node), of: node, at: path).first { $0.name == name }, name)
    }
    /// What opening a file or giving it a tag does: an extended attribute, which moves its change time only.
    private func touchMetadata(_ path: String) {
        var stamp = Int64(Date().timeIntervalSince1970)
        XCTAssertEqual(setxattr(path, "com.apple.lastuseddate#PS", &stamp, MemoryLayout<Int64>.size, 0, 0), 0)
    }

    // MARK: disk-1

    func testAFileOpenedAfterTheScanIsTakenOffTheTotalsWhenItGoes() throws {
        let film = try write("klasor/film.mkv", Data(repeating: 1, count: 250_000))
        try write("klasor/not.txt", Data(repeating: 2, count: 3_000))
        let scanned = try XCTUnwrap(DiskScanner.scan(root.path)).root
        let folder = try child(scanned, "klasor")
        let folderRow = try row("klasor", of: scanned, at: root.path)
        let folderBefore = folder.size, rootBefore = scanned.size, filesBefore = folder.fileCount

        touchMetadata(film)
        let fileRow = try row("film.mkv", of: folder, at: folderRow.path)
        XCTAssertTrue(fileRow.stillMatchesFile())
        let size = try XCTUnwrap(fileRow.size)
        try fm.removeItem(atPath: film)
        DiskTree.remove(fileRow, from: [scanned, folder])
        XCTAssertEqual(folder.size, folderBefore - size, "The scan counted this file; its total must go down")
        XCTAssertEqual(scanned.size, rootBefore - size)
        XCTAssertEqual(folder.fileCount, filesBefore - 1)

        // Only BStoeq changed the folder above, so it may go at the first try.
        guard case .current = DiskTree.check(try row("klasor", of: scanned, at: root.path)) else {
            return XCTFail("The folder is refused as changed although only its own file left it")
        }
    }

    func testAFileMovedInOrWrittenAfterTheScanStillLeavesTheTotalsAlone() throws {
        let outside = root.appendingPathComponent("disarida")
        let elsewhere = try write("disarida/gec.bin", Data(repeating: 3, count: 120_000))
        try write("taranan/klasor/var.bin", Data(repeating: 4, count: 5_000))
        let rewritten = try write("taranan/klasor/yeniden.bin", Data(repeating: 5, count: 5_000))
        let scanned = try XCTUnwrap(DiskScanner.scan(root.path + "/taranan")).root
        let folder = try child(scanned, "klasor")
        let path = root.path + "/taranan/klasor"
        let before = [folder.size, scanned.size, Int64(folder.fileCount)]

        // Moved in from a folder the scan never saw, then opened there.
        let arrived = path + "/gec.bin"
        try fm.moveItem(atPath: elsewhere, toPath: arrived)
        touchMetadata(arrived)
        let late = try row("gec.bin", of: folder, at: path)
        try fm.removeItem(atPath: arrived)
        DiskTree.remove(late, from: [scanned, folder])
        XCTAssertEqual([folder.size, scanned.size, Int64(folder.fileCount)], before, "Never counted here")

        // Written again after the scan: whatever size it has now was not counted.
        try Data(repeating: 6, count: 400_000).write(to: URL(fileURLWithPath: rewritten))
        let grown = try row("yeniden.bin", of: folder, at: path)
        try fm.removeItem(atPath: rewritten)
        DiskTree.remove(grown, from: [scanned, folder])
        XCTAssertEqual([folder.size, scanned.size, Int64(folder.fileCount)], before, "Not counted at this size")
        try? fm.removeItem(at: outside)
    }

    // MARK: dup-1

    private func libraryFixture() throws -> (home: String, library: String) {
        let home = root.appendingPathComponent("home").path
        let data = Data(repeating: 9, count: 4_000)
        try write("home/Library/Application Support/SomeApp/model.bin", data)
        try write("home/Library/Application Support/OtherApp/model.bin", data)
        return (home, home + "/Library")
    }

    func testTheLibraryChosenAsTheFolderIsNotScanned() throws {
        let (home, library) = try libraryFixture()
        for folder in [library, library + "/Application Support", library + "/Application Support/SomeApp"] {
            XCTAssertTrue(DuplicateFinder.isLeftOut(folder, home: home), folder)
            let result = try XCTUnwrap(DuplicateFinder.scan(folder, home: home, minimumBytes: 1))
            XCTAssertEqual(result.groups.flatMap(\.files).map(\.path), [], "App data in \(folder) offered")
            XCTAssertEqual(result.scannedFiles, 0)
        }
        // The data volume's own name for the same folder.
        XCTAssertTrue(DuplicateFinder.isLeftOut(DiskScanner.dataVolume + library, home: home))
        XCTAssertTrue(DuplicateFinder.isLeftOut("/System/Library", home: home), "A folder of macOS")
        XCTAssertFalse(DuplicateFinder.isLeftOut(home, home: home))
        XCTAssertFalse(DuplicateFinder.isLeftOut(root.path + "/Library", home: home), "The Library of another folder is ordinary")
        XCTAssertFalse(DuplicateFinder.isLeftOut(home + "/Library copy", home: home))
    }

    func testCopiesInsideTheLibraryAreNeverMoved() throws {
        let (home, library) = try libraryFixture()
        // Groups found while the folder was not this account's Library, for instance before the home changed.
        let result = try XCTUnwrap(DuplicateFinder.scan(library, home: root.path + "/no-home", minimumBytes: 1))
        let group = try XCTUnwrap(result.groups.first)
        var moved: [String] = []
        let outcome = DuplicateFinder.trash([group], selection: [group.files[1].id], home: home, mountPoints: [],
                                            moveToTrash: { moved.append($0.path) })
        XCTAssertEqual(moved, [], "Would move app data")
        XCTAssertEqual(outcome.protected.map(\.path), [group.files[1].path])
    }
}
