import XCTest
@testable import ArchiveCore

final class ArchivesRegressionTests: XCTestCase {
    var folder: URL!
    var service: ArchiveService!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("bstoeq-archives-regression-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        service = ArchiveService(tool: root.appendingPathComponent("Resources/Tools/7zz"))
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }
    private func file(_ name: String, contents: String = "original") throws -> URL {
        let url = folder.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: url)
        return url
    }
    private func directory(_ name: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    private func files(in archive: URL) async throws -> [String] {
        try await service.list(archive, control: JobControl()).entries.filter { !$0.isDirectory }.map(\.path).sorted()
    }

    /// Finder's Compress uses ditto. tar keeps the icon's attributes in "._Icon\r" beside it.
    func testArchivesOfAFolderWithACustomIconCanBeExtracted() async throws {
        let source = try file("src/MyFolder/doc.txt", contents: "doc").deletingLastPathComponent()
        let icon = try file("src/MyFolder/Icon\r", contents: "")
        XCTAssertEqual(setxattr(icon.path, "local.bstoeq.test", "x", 1, 0, 0), 0)
        let made: [(String, URL, [String])] = [
            ("ditto", URL(fileURLWithPath: "/usr/bin/ditto"), ["-c", "-k", "--sequesterRsrc", "--keepParent", "MyFolder", folder.appendingPathComponent("finder.zip").path]),
            ("tar", URL(fileURLWithPath: "/usr/bin/tar"), ["-cf", folder.appendingPathComponent("mac.tar").path, "MyFolder"]),
            ("7z", service.tool, ["a", "-t7z", "-spd", folder.appendingPathComponent("other.7z").path, "MyFolder"])]
        for (name, tool, arguments) in made {
            guard FileManager.default.isExecutableFile(atPath: tool.path) else { continue }
            _ = try await ProcessRunner.run(tool: tool, arguments: arguments, directory: source.deletingLastPathComponent(), control: JobControl())
            let archive = URL(fileURLWithPath: arguments.first { $0.hasPrefix(folder.path) }!)
            let raw = try await ProcessRunner.run(tool: service.tool, arguments: ["l", "-slt", "--", archive.path], control: JobControl())
            XCTAssertTrue(raw.contains("MyFolder/Icon\r\n"), "\(name) holds no icon file, so this proves nothing")
            if name == "tar" { XCTAssertTrue(raw.contains("MyFolder/._Icon\r\n"), "tar kept no attributes of the icon") }
            // tar's other "._" files are ordinary entries and stay.
            let listed = try await files(in: archive)
            XCTAssertEqual(listed.filter { !$0.contains("._") }, ["MyFolder/doc.txt"], name)
            XCTAssertFalse(listed.contains { $0.hasSuffix("Icon\r") }, name)
            let out = try await service.extract(archive, to: try directory("out-" + name), control: JobControl())
            XCTAssertEqual(try String(contentsOf: out.appendingPathComponent("MyFolder/doc.txt"), encoding: .utf8), "doc", name)
            XCTAssertFalse(try FileManager.default.subpathsOfDirectory(atPath: out.path).contains { $0.hasSuffix("Icon\r") }, name)
            let one = try await service.extract(archive, to: try directory("one-" + name), paths: ["MyFolder/doc.txt"], control: JobControl())
            XCTAssertEqual(try FileManager.default.subpathsOfDirectory(atPath: one.path).sorted(), ["MyFolder", "MyFolder/doc.txt"], name)
        }
    }

    /// The parser has to keep a name's carriage return, but still read a list whose lines end in "\r\n".
    func testListingKeepsACarriageReturnThatIsPartOfAName() throws {
        let lines = ["Path = a.zip", "Type = zip", "", "----------", "Path = MyFolder/Icon\r", "Size = 0", "", "Path = b.txt", "Size = 3", ""]
        XCTAssertEqual(try ListingParser.parse(lines.joined(separator: "\n")).entries.map(\.path), ["MyFolder/Icon\r", "b.txt"])
        XCTAssertEqual(try ListingParser.parse(lines.joined(separator: "\r\n")).entries.map(\.path), ["MyFolder/Icon\r", "b.txt"])
        let windows = lines.map { $0.replacingOccurrences(of: "\r", with: "") }.joined(separator: "\r\n")
        XCTAssertEqual(try ListingParser.parse(windows).entries.map(\.path), ["MyFolder/Icon", "b.txt"])
    }

    func testAFolderNamedLikeAPasswordErrorDoesNotMakeEveryFailureOne() async throws {
        let notArchive = try file("Encrypted archives/report.zip", contents: "not an archive at all")
        do { _ = try await service.list(notArchive, control: JobControl()); XCTFail("Listed a text file") }
        catch ArchiveError.password { XCTFail("A file that is no archive is reported as needing a password") }
        catch ArchiveError.message(let reason) { XCTAssertEqual(reason, "ARCHIVE_UNREADABLE") }
        let made = try await service.create(files: [file("big.txt", contents: String(repeating: "abc", count: 5000))],
                                            at: try directory("Wrong password stuff").appendingPathComponent("damaged.zip"), options: ArchiveOptions(), control: JobControl())
        let damaged = try XCTUnwrap(made.first), data = try Data(contentsOf: damaged)
        try data.prefix(data.count / 2).write(to: damaged)
        do { _ = try await service.extract(damaged, to: try directory("out"), control: JobControl()); XCTFail("Extracted half an archive") }
        catch ArchiveError.password { XCTFail("A damaged archive is reported as needing a password") }
        catch { }
    }

    func testWrongAndMissingPasswordsAreStillRecognised() async throws {
        let source = try file("secret.txt", contents: String(repeating: "secret ", count: 100_000))
        for (format, headers) in [(ArchiveFormat.zip, false), (.sevenZip, false), (.sevenZip, true)] {
            var options = ArchiveOptions(); options.format = format; options.encryptNames = headers
            let made = try await service.create(files: [source], at: try directory("Encrypted archives").appendingPathComponent("\(format.rawValue)-\(headers)"),
                                                options: options, password: "right", control: JobControl())
            let archive = try XCTUnwrap(made.first)
            for password in ["", "wrong"] {
                do { _ = try await service.extract(archive, to: try directory("out-\(format.rawValue)-\(headers)-\(password)"), password: password, control: JobControl()); XCTFail("Extracted") }
                catch ArchiveError.password { }
            }
            do { _ = try await service.test(archive, password: "wrong", control: JobControl()); XCTFail("Tested") } catch ArchiveError.password { }
            _ = try await service.extract(archive, to: try directory("out-\(format.rawValue)-\(headers)"), password: "right", control: JobControl())
        }
        // With -bsp1 the engine erases its progress with backspaces, and the message follows them on the same line.
        XCTAssertTrue(ProcessRunner.asksForPassword(in: "Type = zip\n\n  0%\u{8}\u{8}\u{8}\u{8}    \u{8}\u{8}\u{8}\u{8}ERROR: Wrong password : a.txt\n", sent: true))
        XCTAssertTrue(ProcessRunner.asksForPassword(in: "Type = zip\n\n  0%\u{8}\u{8}\u{8}\u{8}\nEnter password:\n\nBreak signaled\n", sent: false))
        XCTAssertTrue(ProcessRunner.asksForPassword(in: "Testing archive: /x/h.7z\n\nEnter password:\nERROR: /x/h.7z\nCannot open encrypted archive. Wrong password?\n", sent: true))
        XCTAssertFalse(ProcessRunner.asksForPassword(in: "Listing archive: /x/Enter password/Wrong password? : Encrypted archive.zip\n\nERROR: /x : Is not archive\n", sent: false))
    }

    /// A Mac folder holds README.txt or Readme.txt, never both: the engine would add the second beside the first.
    func testNamesThatDifferOnlyInCaseReplaceInsteadOfDoubling() async throws {
        for format in [ArchiveFormat.zip, .sevenZip] {
            var options = ArchiveOptions(); options.format = format
            _ = try file("v1-\(format.rawValue)/docs/A.txt", contents: "old")
            let made = try await service.create(files: [file("v1-\(format.rawValue)/README.txt", contents: "old"), file("v1-\(format.rawValue)/docs/b.txt", contents: "keep")
                                                        .deletingLastPathComponent()],
                                                at: folder.appendingPathComponent("case-" + format.rawValue), options: options, control: JobControl())
            let archive = try XCTUnwrap(made.first)
            try await service.edit(archive, operation: .add([file("v2-\(format.rawValue)/Readme.txt", contents: "new"), file("v2-\(format.rawValue)/Docs/a.txt", contents: "new")
                                                                .deletingLastPathComponent()]), control: JobControl())
            let listed = try await files(in: archive)
            XCTAssertEqual(listed, ["Docs/a.txt", "Docs/b.txt", "Readme.txt"], "\(format)")
            let out = try await service.extract(archive, to: try directory("out-" + format.rawValue), control: JobControl())
            for (name, text) in [("Readme.txt", "new"), ("Docs/a.txt", "new"), ("Docs/b.txt", "keep")] {
                XCTAssertEqual(try String(contentsOf: out.appendingPathComponent(name), encoding: .utf8), text, "\(format) \(name)")
            }
            let before = try Data(contentsOf: archive)
            do { try await service.edit(archive, operation: .rename("Readme.txt", "docs"), control: JobControl()); XCTFail("\(format): renamed onto a folder of another case") }
            catch ArchiveError.message(let reason) { XCTAssertTrue(reason.hasPrefix("ARCHIVE_PATH_CONFLICT:"), reason) }
            do { try await service.edit(archive, operation: .rename("Docs/b.txt", "Docs/A.txt"), control: JobControl()); XCTFail("\(format): renamed onto a file of another case") }
            catch ArchiveError.message(let reason) { XCTAssertTrue(reason.hasPrefix("ARCHIVE_PATH_CONFLICT:"), reason) }
            XCTAssertEqual(try Data(contentsOf: archive), before)
            // A case-only rename of the entry itself is fine.
            try await service.edit(archive, operation: .rename("Readme.txt", "README.TXT"), control: JobControl())
            let renamed = try await files(in: archive)
            XCTAssertEqual(renamed, ["Docs/a.txt", "Docs/b.txt", "README.TXT"], "\(format)")
        }
    }

    func testPastingAPackageOrACompressedTARNextToItselfKeepsItsExtension() throws {
        _ = try file("Tool.app/Contents/Info.plist")
        _ = try file("backup.tar.gz"); _ = try file("notes.txt"); _ = try directory("v1.2")
        let sources = ["Tool.app", "backup.tar.gz", "notes.txt", "v1.2"].map { folder.appendingPathComponent($0) }
        let copies = try FileOperations.copy(sources, to: folder, control: JobControl())
        XCTAssertEqual(copies.map(\.lastPathComponent), ["Tool (2).app", "backup (2).tar.gz", "notes (2).txt", "v1.2 (2)"])
        let again = try FileOperations.copy([sources[0]], to: folder, control: JobControl())
        XCTAssertEqual(again.map(\.lastPathComponent), ["Tool (3).app"])
    }

    func testTarGzipNamesItsInnerFileAfterTheArchive() async throws {
        let source = try file("Backup/a.txt").deletingLastPathComponent()
        for (name, inner) in [("Backup", "Backup.tar"), ("Old.tgz", "Old.tar")] {
            var options = ArchiveOptions(); options.format = .tarGzip
            let made = try await service.create(files: [source], at: try directory("out").appendingPathComponent(name), options: options, control: JobControl())
            let raw = try await ProcessRunner.run(tool: service.tool, arguments: ["l", "-slt", "--", try XCTUnwrap(made.first).path], control: JobControl())
            XCTAssertEqual(raw.components(separatedBy: "\n").filter { $0.hasPrefix("Path = ") }.last, "Path = " + inner)
        }
    }

    func testAMultipartRARExtractsIntoAFolderWithoutItsPartNumber() {
        for (archive, expected) in ["Movie.part1.rar": "Movie", "Movie.part01.rar": "Movie", "Movie.PART3.RAR": "Movie", "Report.part.rar": "Report.part",
                                    "Movie.part1.zip": "Movie.part1", "Movie.7z.001": "Movie"] {
            XCTAssertEqual(ArchiveService.folderName(for: archive), expected, archive)
        }
    }

    func testSearchFindsNamesNotEverythingInAMatchingFolder() {
        let listing = ArchiveListing(entries: [ArchiveEntry(path: "Reports 2025", isDirectory: true), ArchiveEntry(path: "Reports 2025/jan.pdf"),
                                               ArchiveEntry(path: "Reports 2025/feb.pdf"), ArchiveEntry(path: "notes/report.txt")])
        XCTAssertEqual(Set(listing.children(of: "", search: "report").map(\.path)), ["Reports 2025", "notes/report.txt"])
    }
}
