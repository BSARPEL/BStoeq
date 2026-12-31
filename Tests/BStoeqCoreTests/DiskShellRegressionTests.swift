import XCTest
@testable import BStoeqCore

/// Defects of the disk tools found in the review of the 2.3.2 fixes, each pinned by the case that showed it.
final class DiskShellRegressionTests: XCTestCase {
    private let fm = FileManager.default
    private var root: URL!

    override func setUpWithError() throws {
        let temporary = try XCTUnwrap(DiskScanner.canonicalPath(fm.temporaryDirectory.path))
        root = URL(fileURLWithPath: temporary).appendingPathComponent("barlet-disk-shell-\(UUID().uuidString)")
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

    // MARK: dup-cloud-regression

    /// iCloud Drive and every File Provider folder live in the Library; the open panel's sidebar leads there.
    func testICloudDriveAndCloudProviderFoldersAreScannedAndTheirCopiesTrashed() throws {
        let home = root.appendingPathComponent("home").path, library = home + "/Library"
        let data = Data(repeating: 7, count: 4_000)
        let clouds = ["Mobile Documents/com~apple~CloudDocs", "Mobile Documents/com~apple~TextEdit/Documents", "CloudStorage/Dropbox"]
        for cloud in clouds {
            try write("home/Library/\(cloud)/a.bin", data)
            try write("home/Library/\(cloud)/alt/b.bin", data)
        }
        for cloud in clouds {
            let folder = library + "/" + cloud
            XCTAssertFalse(DuplicateFinder.isLeftOut(folder, home: home), "\(cloud) refused")
            let result = try XCTUnwrap(DuplicateFinder.scan(folder, home: home, minimumBytes: 1))
            XCTAssertEqual(result.groups.count, 1, "copies in \(cloud) not found")
            let group = try XCTUnwrap(result.groups.first)
            var moved: [String] = []
            let outcome = DuplicateFinder.trash([group], selection: [group.files[1].id], home: home, mountPoints: [],
                                                moveToTrash: { moved.append($0.path) })
            XCTAssertEqual(moved, [group.files[1].path], "\(cloud): protected \(outcome.protected.map(\.path))")
        }
        // The folders that hold the providers, chosen whole.
        for parent in ["Mobile Documents", "CloudStorage"] {
            XCTAssertFalse(DuplicateFinder.isLeftOut(library + "/" + parent, home: home), parent)
        }
        XCTAssertEqual(try XCTUnwrap(DuplicateFinder.scan(library + "/Mobile Documents", home: home, minimumBytes: 1)).groups.count, 1)
        // The roots themselves never go, and the rest of the Library stays left out.
        for cloudRoot in ["Mobile Documents", "Mobile Documents/com~apple~CloudDocs", "CloudStorage", "CloudStorage/Dropbox"] {
            XCTAssertTrue(DiskSafety.isProtected(library + "/" + cloudRoot, home: home), cloudRoot)
        }
        XCTAssertTrue(DuplicateFinder.isLeftOut(library + "/CloudStorageOld", home: home), "Only the cloud folders are exempt")
        XCTAssertTrue(DuplicateFinder.isLeftOut(library + "/Application Support", home: home))
        XCTAssertTrue(DuplicateFinder.isLeftOut(DiskScanner.dataVolume + library + "/Caches", home: home))
        let bundle = library + "/Mobile Documents/com~apple~CloudDocs/BStoeq.app"
        XCTAssertTrue(DuplicateFinder.isLeftOut(bundle + "/Contents", home: home, ownBundle: bundle), "BStoeq kept in iCloud Drive")
    }

    // MARK: disk-settled-mtime

    /// `cp -p` over a file writes into the same inode and puts the old dates back.
    func testAFileRewrittenInPlaceWithItsOldDatesIsNotTakenOffAtItsNewSize() throws {
        let path = try write("klasor/dosya.bin", Data(repeating: 1, count: 4_000))
        try write("klasor/diger.bin", Data(repeating: 2, count: 600_000))
        let scanned = try XCTUnwrap(DiskScanner.scan(root.path)).root
        let folder = try child(scanned, "klasor")
        var before = stat()
        XCTAssertEqual(lstat(path, &before), 0)
        let handle = try XCTUnwrap(FileHandle(forWritingAtPath: path))
        handle.write(Data(repeating: 3, count: 500_000)); try handle.close()
        var times = [before.st_atimespec, before.st_mtimespec]
        XCTAssertEqual(utimensat(AT_FDCWD, path, &times, 0), 0)

        let late = try row("dosya.bin", of: folder, at: root.path + "/klasor")
        XCTAssertGreaterThan(late.size ?? 0, 400_000)
        try fm.removeItem(atPath: path)
        DiskTree.remove(late, from: [scanned, folder])
        let remaining = try XCTUnwrap(DiskScanner.scan(root.path + "/klasor")).root.size
        XCTAssertGreaterThanOrEqual(folder.size, remaining, "The folder's total fell below the file still in it")
    }

    /// The fingerprint that lets a tagged file go is used once: put back from the Trash
    /// and taken again, the same file must not come off the totals twice.
    func testATaggedFileTakenTwiceComesOffTheTotalsOnce() throws {
        let path = try write("klasor/film.mkv", Data(repeating: 4, count: 250_000))
        try write("klasor/not.txt", Data(repeating: 5, count: 300_000))
        let scanned = try XCTUnwrap(DiskScanner.scan(root.path)).root
        let folder = try child(scanned, "klasor")
        let start = folder.size
        var stamp = Int64(Date().timeIntervalSince1970)
        XCTAssertEqual(setxattr(path, "com.apple.lastuseddate#PS", &stamp, MemoryLayout<Int64>.size, 0, 0), 0)
        let first = try row("film.mkv", of: folder, at: root.path + "/klasor")
        let size = try XCTUnwrap(first.size)
        let away = root.appendingPathComponent("disarida.mkv").path
        try fm.moveItem(atPath: path, toPath: away)
        DiskTree.remove(first, from: [scanned, folder])
        XCTAssertEqual(folder.size, start - size, "Counted by the scan, so it comes off")
        try fm.moveItem(atPath: away, toPath: path)
        let again = try row("film.mkv", of: folder, at: root.path + "/klasor")
        try fm.removeItem(atPath: path)
        DiskTree.remove(again, from: [scanned, folder])
        XCTAssertEqual(folder.size, start - size, "Taken off a second time")
    }
}
