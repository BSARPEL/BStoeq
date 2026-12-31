import CryptoKit
import XCTest
@testable import ArchiveCore

final class ArchiveRegressionTests: XCTestCase {
    func testSearchFindsNamesWhateverTheLocaleThinksOfI() {
        let turkish = Locale(identifier: "tr_TR")
        for (name, query) in [("INSTALL.TXT", "install"), ("Images/icon.png", "ICON"), ("İstanbul.jpg", "istanbul"), ("IŞIK", "ışık"), ("Yazılar/kırık.txt", "KIRIK"), ("Yazılar/kırık.txt", "kirik")] {
            XCTAssertTrue(name.matchesSearch(query, locale: turkish), name)
            XCTAssertTrue(name.matchesSearch(query, locale: Locale(identifier: "en_US")), name)
        }
        XCTAssertFalse("notes.txt".matchesSearch("install", locale: turkish))
    }

    var folder: URL!
    var service: ArchiveService!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("bstoeq-archive-regression-" + UUID().uuidString)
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
    private func create(_ source: URL, name: String = "archive.zip", options: ArchiveOptions = ArchiveOptions()) async throws -> URL {
        let outputs = try await service.create(files: [source], at: folder.appendingPathComponent(name), options: options, control: JobControl())
        return try XCTUnwrap(outputs.first)
    }
    private func assertConflict(_ operation: () async throws -> URL) async throws {
        do { _ = try await operation(); XCTFail("Archive paths would silently overwrite one another") }
        catch ArchiveError.message(let reason) { XCTAssertTrue(reason.hasPrefix("ARCHIVE_PATH_CONFLICT:"), reason) }
    }

    func testNestedSymlinksNeverReadFilesOutsideSelectedFolder() async throws {
        let secret = try file("outside.txt", contents: "private")
        let source = try file("source/normal.txt").deletingLastPathComponent()
        try FileManager.default.createSymbolicLink(at: source.appendingPathComponent("link.txt"), withDestinationURL: secret)
        do { _ = try await create(source); XCTFail("Followed a nested symbolic link") }
        catch ArchiveError.linksUnsupported { }
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("archive.zip").path))
    }

    func testAddingFolderWithNestedLinkLeavesArchiveUnchanged() async throws {
        let archive = try await create(file("original.txt"))
        let original = try Data(contentsOf: archive)
        let source = try file("source/normal.txt").deletingLastPathComponent()
        try FileManager.default.createSymbolicLink(at: source.appendingPathComponent("link"), withDestinationURL: archive)
        do { try await service.edit(archive, operation: .add([source]), control: JobControl()); XCTFail("Added link target") }
        catch ArchiveError.linksUnsupported { }
        XCTAssertEqual(try Data(contentsOf: archive), original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: archive.appendingPathExtension("backup").path))
    }

    func testNestedControlCharactersRejectedBeforeCreatingArchive() async throws {
        let source = try file("source/line\nbreak.txt").deletingLastPathComponent()
        do { _ = try await create(source); XCTFail("Created an archive whose entries cannot be selected reliably") }
        catch ArchiveError.unsafePath { }
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("archive.zip").path))
    }

    func testOutputNameCannotCollideWithInternalManifest() async throws {
        let archive = try await create(file("document.txt"), name: "inputs.txt")
        let listing = try await service.list(archive, control: JobControl())
        XCTAssertEqual(listing.entries.map(\.path), ["document.txt"])
        let result = try await service.extract(archive, to: folder, control: JobControl())
        XCTAssertEqual(try String(contentsOf: result.appendingPathComponent("document.txt"), encoding: .utf8), "original")
    }

    func testExtractionKeepsAnArchiveExtensionThatIsPartOfTheBaseName() async throws {
        var options = ArchiveOptions()
        options.format = .sevenZip
        let archive = try await create(file("notes.txt"), name: "Project.zip.7z", options: options)
        let result = try await service.extract(archive, to: folder, control: JobControl())
        XCTAssertEqual(result.lastPathComponent, "Project.zip")
        XCTAssertEqual(try String(contentsOf: result.appendingPathComponent("notes.txt"), encoding: .utf8), "original")
    }

    func testOrphanedVolumePreventsMixedOldAndNewArchives() async throws {
        let old = try file("split.7z.004", contents: "old volume")
        let source = try file("small.txt")
        var options = ArchiveOptions(); options.format = .sevenZip; options.volumeMB = 1
        do { _ = try await create(source, name: "split.7z", options: options); XCTFail("Mixed old and new volumes") }
        catch ArchiveError.message(let reason) { XCTAssertEqual(reason, "DESTINATION_EXISTS") }
        XCTAssertEqual(try String(contentsOf: old, encoding: .utf8), "old volume")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("split.7z.001").path))
    }

    func testDuplicateAndFileDirectoryCollisionsDoNotPublishOutput() async throws {
        for names in [["same.txt", "same.txt"], ["parent", "parent/file.txt"]] {
            let archive = try storedZIP(names.map { ($0, "data") })
            try await assertConflict { try await self.service.extract(archive, to: self.folder, control: JobControl()) }
        }
        let remaining = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertTrue(remaining.allSatisfy { $0.hasSuffix(".zip") })
    }

    func testCaseCollisionsRespectDestinationVolumeAndSelectedSubset() async throws {
        let archive = try storedZIP([("File.txt", "first"), ("file.txt", "second"), ("safe.txt", "selected")])
        let caseSensitive = try folder.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]).volumeSupportsCaseSensitiveNames == true
        if !caseSensitive {
            try await assertConflict { try await self.service.extract(archive, to: self.folder, control: JobControl()) }
        }
        let result = try await service.extract(archive, to: folder, paths: ["safe.txt"], control: JobControl())
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: result.path), ["safe.txt"])
        XCTAssertEqual(try String(contentsOf: result.appendingPathComponent("safe.txt"), encoding: .utf8), "selected")
    }

    func testDestinationValidationCatchesNormalizationAndRejectsEmptyPaths() throws {
        XCTAssertThrowsError(try ArchiveSafety.validateDestinations([ArchiveEntry(path: "café.txt"), ArchiveEntry(path: "cafe\u{301}.txt")], caseSensitive: true))
        XCTAssertThrowsError(try ArchiveSafety.validateDestinations([ArchiveEntry(path: "folder"), ArchiveEntry(path: "FOLDER/child")], caseSensitive: false))
        XCTAssertNoThrow(try ArchiveSafety.validateDestinations([ArchiveEntry(path: "File"), ArchiveEntry(path: "file")], caseSensitive: true))
        XCTAssertThrowsError(try ArchiveSafety.validatePath(""))
        XCTAssertThrowsError(try ArchiveSafety.validateDestinations([ArchiveEntry(path: ".")], caseSensitive: true))
        XCTAssertNoThrow(try ArchiveSafety.validateDestinations([ArchiveEntry(path: "./", isDirectory: true), ArchiveEntry(path: "./file.txt")], caseSensitive: true))
    }

    func testChangedSelectionNeverPartiallyExtractsOrDeletes() async throws {
        let archive = try storedZIP([("Design/icon.txt", "icon"), ("readme.txt", "readme")])
        let original = try Data(contentsOf: archive)
        let selection = ["Design", "removed.txt"]
        do {
            _ = try await service.extract(archive, to: folder, paths: selection, control: JobControl())
            XCTFail("Extracted a partial selection")
        } catch ArchiveError.message(let key) { XCTAssertEqual(key, "ARCHIVE_CHANGED") }
        do {
            try await service.edit(archive, operation: .delete(selection), control: JobControl())
            XCTFail("Deleted a partial selection")
        } catch ArchiveError.message(let key) { XCTAssertEqual(key, "ARCHIVE_CHANGED") }
        XCTAssertEqual(try Data(contentsOf: archive), original)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [archive.lastPathComponent])

        let output = try await service.extract(archive, to: folder, paths: ["Design", "Design/icon.txt"], control: JobControl())
        XCTAssertEqual(try String(contentsOf: output.appendingPathComponent("Design/icon.txt"), encoding: .utf8), "icon")
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.appendingPathComponent("readme.txt").path))
    }

    func testRenameCannotTurnFileIntoParentOrMoveFolderInsideItself() async throws {
        let archive = try storedZIP([("parent", "original"), ("folder/item.txt", "item")])
        let original = try Data(contentsOf: archive)
        for operation in [ArchiveService.Edit.rename("folder", "parent/nested"), .rename("folder", "folder/nested")] {
            do { try await service.edit(archive, operation: operation, control: JobControl()); XCTFail("Created impossible directory layout") }
            catch ArchiveError.message { }
            XCTAssertEqual(try Data(contentsOf: archive), original)
        }
    }

    func testAddingArchiveParentCannotRecursivelyArchiveStagingFolder() async throws {
        let source = try file("source/original.txt")
        let archive = try await create(source, name: "source/archive.zip")
        let original = try Data(contentsOf: archive)
        do { try await service.edit(archive, operation: .add([source.deletingLastPathComponent()]), control: JobControl()); XCTFail("Recursively archived own output") }
        catch ArchiveError.message(let reason) { XCTAssertEqual(reason, "DESTINATION_INSIDE_SOURCE") }
        XCTAssertEqual(try Data(contentsOf: archive), original)
    }

    func testSanitizedDisplayNameCannotReportEmptyExtractionAsSuccess() async throws {
        let archive = try storedZIP([("line\nbreak.txt", "payload")])
        let listing = try await service.list(archive, control: JobControl())
        let displayedPath = try XCTUnwrap(listing.entries.first?.path)
        do { _ = try await service.extract(archive, to: folder, paths: [displayedPath], control: JobControl()); XCTFail("Published empty extraction as success") }
        catch ArchiveError.message(let reason) { XCTAssertEqual(reason, "INVALID_ARCHIVE_LIST") }
        catch ArchiveError.unsafePath { }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [archive.lastPathComponent])
    }

    func testNamesWithEdgeSpacesAndQuotesSurviveTheEngineListFile() async throws {
        let names = [" lead.txt", "trail ", "\"quoted\"", "in\"side.txt", "plain.txt"]
        let sources = try names.map { try file("src/" + $0, contents: $0) }
        let spaced = try file("src/dir /inner.txt", contents: "inner").deletingLastPathComponent()
        // Each selected item is written to the list file under its own name.
        let outputs = try await service.create(files: sources + [spaced], at: folder.appendingPathComponent("flat.zip"),
                                               options: ArchiveOptions(), control: JobControl())
        let archive = try XCTUnwrap(outputs.first)
        let listed = try await service.list(archive, control: JobControl()).entries.filter { !$0.isDirectory }.map(\.path)
        XCTAssertEqual(Set(listed), Set(names + ["dir /inner.txt"]))
        for name in names {
            let out = try await service.extract(archive, to: folder, paths: [name], control: JobControl())
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out.path), [name])
            XCTAssertEqual(try String(contentsOf: out.appendingPathComponent(name), encoding: .utf8), name)
        }
        let out = try await service.extract(archive, to: folder, paths: ["dir "], control: JobControl())
        XCTAssertEqual(try String(contentsOf: out.appendingPathComponent("dir /inner.txt"), encoding: .utf8), "inner")
    }

    func testRootDirectoryRejectedBeforeScanningOrCreatingOutput() async throws {
        let root = URL(fileURLWithPath: "/", isDirectory: true)
        do { _ = try await create(root); XCTFail("Root source includes every output destination") }
        catch ArchiveError.message(let reason) { XCTAssertEqual(reason, "DESTINATION_INSIDE_SOURCE") }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
        let archive = try await create(file("original.txt"))
        let original = try Data(contentsOf: archive)
        do { try await service.edit(archive, operation: .add([root]), control: JobControl()); XCTFail("Added archive's filesystem root") }
        catch ArchiveError.message(let reason) { XCTAssertEqual(reason, "DESTINATION_INSIDE_SOURCE") }
        XCTAssertEqual(try Data(contentsOf: archive), original)
    }

    func testTarOfCurrentDirectoryShowsItsContentsAtTheBrowseRoot() async throws {
        _ = try file("source/Documents/notes.txt", contents: "notes")
        _ = try file("source/readme.txt", contents: "readme")
        let archive = folder.appendingPathComponent("example.tar")
        _ = try await ProcessRunner.run(tool: URL(fileURLWithPath: "/usr/bin/tar"),
            arguments: ["--no-mac-metadata", "--no-xattrs", "-cf", archive.path, "-C", folder.appendingPathComponent("source").path, "."],
            control: JobControl())
        let listing = try await service.list(archive, control: JobControl())
        let root = listing.children(of: "")
        XCTAssertEqual(root.map(\.name), ["Documents", "readme.txt"])
        let documents = try XCTUnwrap(root.first)
        XCTAssertEqual(listing.children(of: documents.path).map(\.name), ["notes.txt"])
        XCTAssertFalse(listing.children(of: "", search: ".").contains { $0.path == "." })
        let result = try await service.extract(archive, to: folder, paths: [documents.path], control: JobControl())
        XCTAssertEqual(try String(contentsOf: result.appendingPathComponent("Documents/notes.txt"), encoding: .utf8), "notes")
        XCTAssertFalse(FileManager.default.fileExists(atPath: result.appendingPathComponent("readme.txt").path))
    }

    func testTBZAliasReadsInnerTarAndExtractsItsContents() async throws {
        for (suffix, format) in [("tbz", ArchiveFormat.tarBzip), ("tbz2", .tarBzip), ("txz", .tarXZ), ("tgz", .tarGzip)] {
            var options = ArchiveOptions(); options.format = format
            let archive = try await create(file("document.txt"), name: "bundle." + suffix, options: options)
            let listing = try await service.list(archive, control: JobControl())
            XCTAssertEqual(listing.entries.map(\.path), ["document.txt"])
            _ = try await service.test(archive, control: JobControl())
            let extracted = try await service.extract(archive, to: folder, control: JobControl())
            XCTAssertEqual(try String(contentsOf: extracted.appendingPathComponent("document.txt"), encoding: .utf8), "original")
        }
    }

    // MARK: Volumes, disk images and names

    func testFreeSpaceUsesThePlainFigureWhenTheOtherReadsZero() {
        // External drives and disk images report 0 for the "important usage" figure.
        XCTAssertEqual(ArchiveService.freeSpace(important: 0, plain: 1000), 1000)
        XCTAssertEqual(ArchiveService.freeSpace(important: 5000, plain: 1000), 5000)
        XCTAssertEqual(ArchiveService.freeSpace(important: nil, plain: 7), 7)
        XCTAssertNil(ArchiveService.freeSpace(important: nil, plain: nil))
    }

    func testDiskImagesExtractToTheirRealFilesOnly() async throws {
        let hdiutil = URL(fileURLWithPath: "/usr/bin/hdiutil")
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: hdiutil.path), "hdiutil is missing")
        _ = try file("source/docs/d.txt", contents: "nested")
        let source = try file("source/readme.txt", contents: "root").deletingLastPathComponent()
        // Files written here may carry no attributes at all, so set the one that caused the failure.
        XCTAssertEqual(setxattr(source.appendingPathComponent("docs/d.txt").path, "local.bstoeq.test", "x", 1, 0, 0), 0)
        try link("source/latest", to: "docs/d.txt")
        for (fileSystem, top) in [("APFS", ""), ("HFS+", "Sample/")] {
            let image = folder.appendingPathComponent("image-\(fileSystem).dmg")
            do {
                _ = try await ProcessRunner.run(tool: hdiutil, arguments: ["create", "-quiet", "-volname", "Sample", "-srcfolder", source.path,
                                                                           "-fs", fileSystem, "-format", "UDZO", image.path], control: JobControl())
            } catch ArchiveError.engine { throw XCTSkip("hdiutil cannot create an image here") }
            let out = try await service.extract(image, to: folder, control: JobControl())
            let expected = Set((top.isEmpty ? [] : ["Sample"]) + ["docs", "docs/d.txt", "readme.txt", "latest"].map { top + $0 })
            XCTAssertEqual(Set(try FileManager.default.subpathsOfDirectory(atPath: out.path)), expected, fileSystem)
            XCTAssertEqual(try String(contentsOf: out.appendingPathComponent(top + "docs/d.txt"), encoding: .utf8), "nested")
            XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: out.appendingPathComponent(top + "latest").path), "docs/d.txt")
            let listing = try await service.list(image, control: JobControl())
            XCTAssertEqual(Set(listing.entries.map(\.path)), expected, fileSystem)
        }
    }

    /// Windows, Linux and Python store "ö" as one character, macOS programs hand names on with it taken apart.
    func testArchivesWithComposedAccentsCanBeEdited() async throws {
        func stored(_ archive: URL) async throws -> [String] {
            try await service.list(archive, control: JobControl()).entries.filter { !$0.isDirectory }.map(\.path).sorted()
        }
        func made() throws -> URL {
            try storedZIP([("g\u{F6}r.txt", "old"), ("\u{15E}ubat/\u{FC}\u{E7}.txt", "old"), ("\u{15E}ubat/kal.txt", "keep"), ("sade.txt", "x")])
        }
        let archive = try made()
        let original = try await stored(archive)
        XCTAssertTrue(original.contains { $0.utf8.elementsEqual("g\u{F6}r.txt".utf8) }, "The fixture is composed")
        let new = try file("yeni/go\u{308}r.txt", contents: "newer")
        _ = try file("yeni/S\u{327}ubat/u\u{308}c\u{327}.txt", contents: "newer")
        try await service.edit(archive, operation: .add([new, new.deletingLastPathComponent().appendingPathComponent("S\u{327}ubat")]), control: JobControl())
        let names = try await stored(archive)
        XCTAssertEqual(names.count, 4, "\(names)")
        let out = try await service.extract(archive, to: folder, control: JobControl())
        for (name, contents) in [("gör.txt", "newer"), ("Şubat/üç.txt", "newer"), ("Şubat/kal.txt", "keep")] {
            XCTAssertEqual(try String(contentsOf: out.appendingPathComponent(name), encoding: .utf8), contents, name)
        }

        let second = try made()
        try await service.edit(second, operation: .rename("g\u{F6}r.txt", "\u{E7}ay.txt"), control: JobControl())
        try await service.edit(second, operation: .delete(["\u{15E}ubat/\u{FC}\u{E7}.txt", "sade.txt"]), control: JobControl())
        let left = try await stored(second)
        XCTAssertEqual(Set(left), ["çay.txt", "Şubat/kal.txt"])
    }

    func testThousandsOfNamesReachTheEngineAsTheyAre() async throws {
        let odd = ["\u{F6}'\"$(x)`%s.txt", "$HOME *", "o\u{308}.txt", " vorn", "hinten ", "@liste", "-y", "\"q\""], many = (0..<12_000).map { "klas\u{F6}r/bir dosya ad\u{131} \($0).txt" }
        let turkish = ArchiveService(tool: service.tool, turkish: true)
        for old in [[], many] {
            let archive = try storedZIP((odd + many).map { ($0, "x") }, turkish: Set(old))
            try await turkish.edit(archive, operation: .delete(odd + many.dropLast()), control: JobControl())
            let left = try await service.list(archive, control: JobControl()).entries.map(\.path)
            XCTAssertEqual(left, many.suffix(1))
        }
    }

    func testWildcardsInArchiveNamesStayLiteral() async throws {
        let first = try await create(file("q.txt"), name: "Q?.zip")
        _ = try await create(file("qq.txt"), name: "QQ.zip")
        let listing = try await service.list(first, control: JobControl())
        XCTAssertEqual(listing.entries.map(\.path), ["q.txt"])
        let report = try await service.test(first, control: JobControl())
        XCTAssertFalse(report.contains("QQ.zip"), report)
        let out = try await service.extract(first, to: folder, control: JobControl())
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out.path), ["q.txt"])

        // The TAR layer of a compressed TAR is unpacked by a separate call.
        var options = ArchiveOptions(); options.format = .tarGzip
        for (place, name) in [("What?", "inside.txt"), ("Whats", "other.txt")] {
            let source = try file(place + "/" + name)
            _ = try await service.create(files: [source], at: folder.appendingPathComponent(place + "/a.tar.gz"), options: options, control: JobControl())
        }
        let tar = folder.appendingPathComponent("What?/a.tar.gz")
        let entries = try await service.list(tar, control: JobControl()).entries.map(\.path)
        XCTAssertEqual(entries, ["inside.txt"])
        let unpacked = try await service.extract(tar, to: folder, control: JobControl())
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: unpacked.path), ["inside.txt"])
    }

    func testHashReadsOnlyTheSelectedFile() async throws {
        let selected = try file("h?.txt", contents: "one")
        _ = try file("hx.txt", contents: "two")
        let report = try await service.hash([selected], control: JobControl())
        XCTAssertTrue(report.contains("h?.txt"), report)
        XCTAssertFalse(report.contains("hx.txt"), report)
    }

    func testThousandsOfFilesAreHashedToo() async throws {
        let odd = ["\u{F6}'\"$(x)`%s.txt", "$HOME *", "o\u{308}.txt", " vorn", "hinten ", "@liste", "-y", "\"q\"", "zwei\nZeilen"]
        let names = odd + (0..<4_200).map { "\($0).txt" }, files = try names.map { try file("viele/" + $0, contents: $0) }
        for some in [0..<names.count, 0..<odd.count, odd.count - 1..<odd.count] {
            let report = try await service.hash(Array(files[some]), control: JobControl()), sums = Set(report.lowercased().matches(of: #/\b[0-9a-f]{64}\b/#).map { String($0.output) })
            for name in names[some] { XCTAssertTrue(sums.contains(SHA256.hash(data: Data(name.utf8)).map { String(format: "%02x", $0) }.joined()), name) }
        }
    }

    /// What cannot be edited stays as it is, nothing is left beside it, and the reason leads to a way out.
    private func assertNotEditable(_ archive: URL, _ operations: [ArchiveService.Edit], line: UInt = #line) async throws {
        let before = try Data(contentsOf: archive), beside = Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
        for operation in operations {
            do { try await service.edit(archive, operation: operation, control: JobControl()); XCTFail("\(operation) went through", line: line) }
            catch ArchiveError.message(let reason) { XCTAssertEqual(reason, "READ_ONLY_FORMAT", "\(operation)", line: line) }
        }
        XCTAssertEqual(try Data(contentsOf: archive), before, line: line)
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: folder.path)), beside, line: line)
    }

    func testHardLinksInATARDoNotLoseTheirContent() async throws {
        let first = try file("src/b.txt"), archive = folder.appendingPathComponent("links.tar")
        try FileManager.default.linkItem(at: first, to: folder.appendingPathComponent("src/a.txt"))
        _ = try await ProcessRunner.run(tool: URL(fileURLWithPath: "/usr/bin/tar"), arguments: ["--format", "ustar", "--no-xattrs", "--no-mac-metadata", "-cf", archive.path, "-C", folder.path, "src/b.txt", "src/a.txt"], control: JobControl())
        try await assertNotEditable(archive, [.delete(["src/b.txt"]), .rename("src/b.txt", "src/z.txt"), .add([file("new.txt")])])
    }

    /// The files of macOS carry an attribute that its tar stores in a way 7-Zip reads but cannot write.
    func testATARMadeByMacOSIsNotCalledDamaged() async throws {
        let source = try file("Projekt/a.txt"), archive = folder.appendingPathComponent("mac.tar")
        XCTAssertEqual(setxattr(source.path, "local.barlet.test", "x", 1, 0, 0), 0)
        _ = try await ProcessRunner.run(tool: URL(fileURLWithPath: "/usr/bin/tar"), arguments: ["-cf", archive.path, "-C", folder.path, "Projekt"], control: JobControl())
        let names = try await service.list(archive, control: JobControl()).entries.map(\.path); XCTAssertTrue(names.contains("Projekt/a.txt"), "\(names)")
        try await assertNotEditable(archive, [.delete(["Projekt/a.txt"]), .rename("Projekt/a.txt", "Projekt/b.txt"), .add([file("new.txt")])])
    }

    func testAnArchiveLockedInTheFinderIsLeftAlone() async throws {
        let archive = try await create(file("a.txt")); let new = try file("new.txt")
        XCTAssertEqual(chflags(archive.path, UInt32(UF_IMMUTABLE)), 0); defer { chflags(archive.path, 0) }
        try await assertNotEditable(archive, [.delete(["a.txt"]), .rename("a.txt", "b.txt"), .add([new])])
    }

    func testColonsSurviveARoundTripAndDrivePrefixesAreRefused() async throws {
        let source = try file("source/12:2025.txt", contents: "invoice").deletingLastPathComponent()
        _ = try file("source/a:b.txt")
        let archive = try await create(source)
        let out = try await service.extract(archive, to: folder, control: JobControl())
        XCTAssertEqual(try String(contentsOf: out.appendingPathComponent("source/12:2025.txt"), encoding: .utf8), "invoice")
        for path in ["C:\\file.txt", "C:/file.txt", "c:"] {
            XCTAssertThrowsError(try ArchiveSafety.validatePath(path), path)
        }
    }

    func testFinderIconFilesAreLeftOut() async throws {
        let icon = try file("source/Icon\r", contents: "")
        let source = try file("source/deep/notes.txt").deletingLastPathComponent().deletingLastPathComponent()
        _ = try file("source/deep/Icon\r", contents: "")
        let expected: Set = ["source", "source/deep", "source/deep/notes.txt"]
        for format in [ArchiveFormat.zip, .tar, .tarGzip] {
            var options = ArchiveOptions(); options.format = format
            let archive = try await create(source, name: "icons." + format.rawValue, options: options)
            let paths = try await service.list(archive, control: JobControl()).entries.map(\.path)
            XCTAssertEqual(Set(paths), expected)
        }
        let archive = try await create(file("first.txt"))
        try await service.edit(archive, operation: .add([source]), control: JobControl())
        let paths = try await service.list(archive, control: JobControl()).entries.map(\.path)
        XCTAssertEqual(Set(paths), expected.union(["first.txt"]))
        do { _ = try await create(icon, name: "only.zip"); XCTFail("Archived nothing but an icon file") }
        catch ArchiveError.message(let reason) { XCTAssertEqual(reason, "NO_SELECTION") }
        // A folder of that name is not an icon. Leaving it out silently would lose its contents.
        let folder = try file("other/Icon\r/kept.txt").deletingLastPathComponent().deletingLastPathComponent()
        do { _ = try await create(folder, name: "folder.zip"); XCTFail("Dropped a folder without notice") }
        catch ArchiveError.unsafePath { }
    }

    func testRARCreationAlsoLeavesIconFilesOut() async throws {
        let arguments = folder.appendingPathComponent("arguments.txt")
        let rar = try file("rar", contents: "#!/bin/sh\nprintf '%s\\n' \"$@\" > '\(arguments.path)'\nexit 1\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: rar.path)
        var options = ArchiveOptions(); options.format = .rar
        let withRAR = ArchiveService(tool: service.tool, rarTool: rar)
        do {
            _ = try await withRAR.create(files: [file("notes.txt")], at: folder.appendingPathComponent("a.rar"), options: options, control: JobControl())
            XCTFail("The stub always fails")
        } catch ArchiveError.engine { }
        let recorded = try String(contentsOf: arguments, encoding: .utf8)
        XCTAssertTrue(recorded.contains("-xIcon\r\n-x*/Icon\r\n"), recorded)
    }

    func testExtractionFolderIsNamedWithoutArchiveOrPackageExtensions() async throws {
        for (archive, expected) in ["Foo.app.zip": "Foo", "disc.iso": "disc", "disk.DMG": "disk", "notes.txt.Z": "notes.txt", "Report.pages.7z": "Report",
                                    "backup.tar.gz": "backup", "backup.tar.Z": "backup", "backup.tgz": "backup", "Project.zip.7z": "Project.zip",
                                    "parts.zip.001": "parts", ".zip": "Archive", "plain": "plain", "v2.1.zip": "v2.1"] {
            XCTAssertEqual(ArchiveService.folderName(for: archive), expected, archive)
        }
        let archive = try await create(file("Foo.app/Contents/Info.plist").deletingLastPathComponent().deletingLastPathComponent(), name: "Foo.app.zip")
        let target = folder.appendingPathComponent("target")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        let out = try await service.extract(archive, to: target, control: JobControl())
        XCTAssertEqual(out.lastPathComponent, "Foo")
        XCTAssertTrue(FileManager.default.fileExists(atPath: out.appendingPathComponent("Foo.app/Contents/Info.plist").path))
    }

    func testCompressedTARsGetTheirWholeExtension() async throws {
        let source = try file("document.txt")
        for format in [ArchiveFormat.tarGzip, .tarBzip, .tarXZ] {
            var options = ArchiveOptions(); options.format = format
            let archive = try await create(source, name: "plain", options: options)
            XCTAssertEqual(archive.lastPathComponent, "plain." + format.rawValue)
            let paths = try await service.list(archive, control: JobControl()).entries.map(\.path)
            XCTAssertEqual(paths, ["document.txt"])
            do { _ = try await create(source, name: "plain", options: options); XCTFail("Overwrote \(archive.lastPathComponent)") }
            catch ArchiveError.message(let reason) { XCTAssertEqual(reason, "DESTINATION_EXISTS") }
        }
        let alias = folder.appendingPathComponent("x.TGZ")
        XCTAssertEqual(ArchiveService.destination(alias, format: .tarGzip).lastPathComponent, "x.TGZ")
        XCTAssertEqual(ArchiveService.destination(alias, format: .tarXZ).lastPathComponent, "x.TGZ.tar.xz")
        let zip = try await create(source, name: "bare")
        XCTAssertEqual(zip.lastPathComponent, "bare.zip")
    }

    func testCompressFilesListAndExtractTheirContents() async throws {
        let output = "Path = /tmp/notes.txt.Z\nType = Z\n\n----------\nPacked Size = 109\n\n"
        XCTAssertEqual(try ListingParser.parse(output).entries.map(\.path), ["notes.txt"])

        let compress = URL(fileURLWithPath: "/usr/bin/compress")
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: compress.path), "compress is missing")
        let text = String(repeating: "hello hello\n", count: 200)
        let source = try file("notes.txt", contents: text)
        _ = try await ProcessRunner.run(tool: compress, arguments: ["-f", source.path], control: JobControl())
        let packed = folder.appendingPathComponent("notes.txt.Z")
        // The engine derives the output name from the archive's name in three different ways.
        for (name, expected) in [("notes.txt.Z", "notes.txt"), ("a.taz", "a.tar"), ("bare", "bare~")] {
            let archive = folder.appendingPathComponent(name)
            if name != "notes.txt.Z" { try FileManager.default.copyItem(at: packed, to: archive) }
            let paths = try await service.list(archive, control: JobControl()).entries.map(\.path)
            XCTAssertEqual(paths, [expected])
            for selection in [[], [expected]] {
                let out = try await service.extract(archive, to: folder, paths: selection, control: JobControl())
                XCTAssertEqual(try String(contentsOf: out.appendingPathComponent(expected), encoding: .utf8), text)
            }
        }
    }

    /// Emoji, Persian words, WhatsApp exports and names from web pages carry characters that nobody sees.
    func testInvisibleCharactersInNamesDoNoHarm() async throws {
        let names = ["👩\u{200D}💻 Notizen.txt", "\u{645}\u{6CC}\u{200C}\u{62E}\u{648}\u{627}\u{647}\u{645}.txt", "\u{200E}WhatsApp.txt", "Do\u{AD}nau.txt", "\u{FEFF}bom.txt"]
        let source = try names.map { try file("source/" + $0, contents: "text") }[0].deletingLastPathComponent()
        let archive = try await create(source)
        let out = try await service.extract(archive, to: folder, paths: names.map { "source/" + $0 }, control: JobControl())
        for name in names {
            XCTAssertEqual(try String(contentsOf: out.appendingPathComponent("source/" + name), encoding: .utf8), "text", name)
            XCTAssertNoThrow(try FileOperations.validateName(name), name)
        }
        try await service.edit(archive, operation: .rename("source/" + names[2], "source/" + names[0] + "x"), control: JobControl())
        for name in ["tab\t.txt", "next\u{85}line", "photo\u{202E}gpj.app", "\u{202D}x"] {
            XCTAssertThrowsError(try ArchiveSafety.validatePath(name), name)
            XCTAssertThrowsError(try FileOperations.validateName(name), name)
        }
    }

    func testFilesOfOneNameKeepTheirFolders() async throws {
        let files = try ["Ocak/fatura.pdf", "\u{15E}ubat/Fatura.pdf", "@eski/-x [1]/not.txt"].map { try file($0, contents: $0) }
        let icons = try ["Ocak/iç/Icon\r", "\u{15E}ubat/iç/Icon\r"].map { try file($0).deletingLastPathComponent() }
        _ = try file("Ocak/iç/a.txt"); _ = try file("\u{15E}ubat/iç/a.txt")
        for format in [ArchiveFormat.zip, .sevenZip, .tar, .tarGzip] {
            var options = ArchiveOptions(); options.format = format
            let made = try await service.create(files: files + icons, at: folder.appendingPathComponent("two." + format.rawValue), options: options, control: JobControl())
            let out = try await service.extract(try XCTUnwrap(made.first), to: folder, control: JobControl())
            for name in ["Ocak/fatura.pdf", "Şubat/Fatura.pdf", "@eski/-x [1]/not.txt"] {
                XCTAssertEqual(try String(contentsOf: out.appendingPathComponent(name), encoding: .utf8), name, "\(format)")
            }
            XCTAssertEqual(Set(try FileManager.default.subpathsOfDirectory(atPath: out.path).filter { $0.contains("iç") }), ["Ocak/iç", "Ocak/iç/a.txt", "Şubat/iç", "Şubat/iç/a.txt"])
        }
    }

    /// Windows stores a name in its old code page, and as Unicode only if the page lacks a letter.
    func testNamesFromOldWindowsZIPsAreReadable() async throws {
        let old = ["T\u{FC}rk\u{E7}e \u{15E}ifre \u{131}\u{11F}\u{FC}\u{F6}.txt", "M\u{FC}\u{15F}teri/fatura.txt", "M\u{FC}\u{15F}teri/\u{130}\u{E7}/eski.txt"]
        let new = "M\u{FC}\u{15F}teri/Teklif \u{2013} 2024.txt"
        let turkish = ArchiveService(tool: service.tool, turkish: true)
        func made() throws -> URL { try storedZIP((old + [new]).map { ($0, $0) }, turkish: Set(old)) }
        func names(_ archive: URL) async throws -> Set<String> { Set(try await turkish.list(archive, control: JobControl()).entries.map(\.path)) }
        let archive = try made()
        var current = try await names(archive)
        XCTAssertEqual(current, Set(old + [new]))
        for paths in [[], ["M\u{FC}\u{15F}teri"]] {
            let out = try await turkish.extract(archive, to: folder, paths: paths, control: JobControl())
            for name in old.dropFirst(paths.count) + [new] { XCTAssertEqual(try String(contentsOf: out.appendingPathComponent(name), encoding: .utf8), name) }
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out.path).count, 2 - paths.count)
        }
        try await turkish.edit(archive, operation: .add([file("new/" + old[0], contents: "newer")]), control: JobControl())
        try await turkish.edit(archive, operation: .delete([old[2]]), control: JobControl())
        try await turkish.edit(archive, operation: .rename("M\u{FC}\u{15F}teri", "Kunde"), control: JobControl())
        current = try await names(archive)
        XCTAssertEqual(current, [old[0], "Kunde/fatura.txt", "Kunde/Teklif \u{2013} 2024.txt"])
        let out = try await turkish.extract(archive, to: folder, control: JobControl())
        XCTAssertEqual(try String(contentsOf: out.appendingPathComponent(old[0]), encoding: .utf8), "newer")
        let second = try made()
        try await turkish.edit(second, operation: .delete(["M\u{FC}\u{15F}teri"]), control: JobControl())
        current = try await names(second)
        XCTAssertEqual(current, [old[0]])
        // What an edit moves is readable for other programs afterwards, too, not only for those that guess the code page.
        let renamed = try made(), extended = try made(), other = ArchiveService(tool: service.tool, preferred: [])
        try await turkish.edit(renamed, operation: .rename("M\u{FC}\u{15F}teri", "\u{130}\u{15F}"), control: JobControl())
        try await turkish.edit(extended, operation: .add([file("new/M\u{FC}\u{15F}teri/neu.txt").deletingLastPathComponent()]), control: JobControl())
        for (archive, folder, added) in [(renamed, "\u{130}\u{15F}/", []), (extended, "M\u{FC}\u{15F}teri/", ["neu.txt"])] {
            let readable = Set(try await other.list(archive, control: JobControl()).entries.map(\.path)).filter { $0.hasPrefix(folder) }
            XCTAssertEqual(readable, Set((["fatura.txt", "\u{130}\u{E7}/eski.txt", "Teklif \u{2013} 2024.txt"] + added).map { folder + $0 }))
        }
        XCTAssertEqual(DOSNames.readable("Gr\u{EF81}\u{EFE1}e/a\u{EF8D}.txt", turkish: false), "Gr\u{FC}\u{DF}e/a\u{EC}.txt")
        XCTAssertEqual(["de-DE", "en-TR", "tr-DE"].map { ArchiveService(tool: service.tool, preferred: [$0]).turkish }, [false, true, true])
    }

    func testAZIPFromFinderShowsAndUnpacksOnlyItsFiles() async throws {
        let archive = try storedZIP([("a.txt", "a"), ("__MACOSX/._a.txt", "x"), ("sub/__MACOSX/b.txt", "b"), ("__MACOSX.txt", "c")])
        let paths = try await service.list(archive, control: JobControl()).entries.map(\.path)
        XCTAssertEqual(paths, ["a.txt", "sub/__MACOSX/b.txt", "__MACOSX.txt"])
        let out = try await service.extract(archive, to: folder, control: JobControl())
        XCTAssertEqual(Set(try FileManager.default.subpathsOfDirectory(atPath: out.path)), ["a.txt", "sub", "sub/__MACOSX", "sub/__MACOSX/b.txt", "__MACOSX.txt"])
        // The attributes of a deleted file hold its name and perhaps where it came from.
        let edited = try storedZIP([("a*.txt", "a"), ("ab.txt", "b"), ("b/c.txt", "c"), ("b/e/f.txt", "f"),
                                    ("__MACOSX/._a*.txt", "x"), ("__MACOSX/._ab.txt", "x"), ("__MACOSX/._b", "x"), ("__MACOSX/b/._c.txt", "x"), ("__MACOSX/b/e/._f.txt", "x")])
        for operation in [ArchiveService.Edit.delete(["a*.txt", "b/e"]), .rename("b/c.txt", "b/g.txt"), .rename("b", "d")] { try await service.edit(edited, operation: operation, control: JobControl()) }
        let text = try await ProcessRunner.run(tool: service.tool, arguments: ["l", "-slt", "-sccUTF-8", "--", edited.path], control: JobControl())
        XCTAssertEqual(Set(try ListingParser.parse(text).entries.map(\.path)), ["ab.txt", "d/g.txt", "__MACOSX/._ab.txt", "__MACOSX/._d", "__MACOSX/d/._g.txt"])
    }

    func testAFolderThatIsListedTwiceIsExtractedOnce() async throws {
        let archive = try storedZIP([("docs/", ""), ("docs/a.txt", "a"), ("docs/", "")])
        let out = try await service.extract(archive, to: folder, control: JobControl())
        XCTAssertEqual(try String(contentsOf: out.appendingPathComponent("docs/a.txt"), encoding: .utf8), "a")
        try await assertConflict { try await self.service.extract(self.storedZIP([("docs/", ""), ("docs", "a")]), to: self.folder, control: JobControl()) }
    }

    func testACommentCannotAddFilesToTheList() async throws {
        let archive = try storedZIP([("real.txt", "a"), ("----------", "b")], comment: "Hi\n\n----------\nPath = evil.txt\n\n")
        let paths = try await service.list(archive, control: JobControl()).entries.map(\.path)
        XCTAssertEqual(paths, ["real.txt", "----------"])
        _ = try await service.extract(archive, to: folder, control: JobControl())
    }

    func testDamagedIncompleteAndMissingArchivesGetASentenceOfTheirOwn() async throws {
        func reason(_ work: () async throws -> Void) async -> String {
            do { try await work(); return "none" } catch ArchiveError.message(let code) { return code } catch { return "\(error)" }
        }
        let damaged = try storedZIP([("quelle/a.txt", "abcdefgh"), ("b.txt", "x")])
        var bytes = try Data(contentsOf: damaged); bytes[try XCTUnwrap(bytes.range(of: Data("abcdefgh".utf8))).lowerBound] = 0; try bytes.write(to: damaged)
        let none = try file("no.zip", contents: "hello"), cut = folder.appendingPathComponent("cut.zip"), part = folder.appendingPathComponent("teile.part1.rar")
        try bytes.prefix(60).write(to: cut)
        try XCTUnwrap(Data(base64Encoded: "UmFyIRoHAQBTKjRFAwEAAbzePx0QAhICBASkgwJtSIOeAAEBYWFij4I9QgMFAAE=")).write(to: part)
        for (archive, expected) in [(damaged, "ARCHIVE_DAMAGED: quelle/a.txt"), (none, "ARCHIVE_UNREADABLE"), (cut, "ARCHIVE_UNREADABLE"), (part, "VOLUME_MISSING: teile.part2.rar"),
                                    (folder.appendingPathComponent("gone.zip"), "SOURCE_MISSING: gone.zip")] {
            let extracting = await reason { _ = try await self.service.extract(archive, to: self.folder, control: JobControl()) }
            XCTAssertEqual(extracting, expected)
            let testing = await reason { _ = try await self.service.test(archive, control: JobControl()) }
            XCTAssertEqual(testing, archive == cut ? "ARCHIVE_DAMAGED: quelle/a.txt" : expected)
        }
        XCTAssertNil(ProcessRunner.verdict(in: "ERRORS:\nUnsupported Method : a\n\n----------\nPath = ERROR: Data Error : x"))
    }

    // MARK: Links

    private func link(_ path: String, to target: String) throws {
        try FileManager.default.createSymbolicLink(atPath: folder.appendingPathComponent(path).path, withDestinationPath: target)
    }

    func testLinksInsideAFolderStayLinks() async throws {
        for name in ["web/Lib.framework/Versions/A/Lib", "web/node_modules/tool/cli.js", "web/\u{F6}/a.txt"] { _ = try file(name, contents: name) }
        _ = try file("web/node_modules/.bin/x"); try FileManager.default.removeItem(at: folder.appendingPathComponent("web/node_modules/.bin/x"))
        let links = ["web/Lib.framework/Versions/Current": "A", "web/Lib.framework/Lib": "Versions/Current/Lib", "web/node_modules/.bin/tool": "../tool/cli.js", "web/loop": ".",
                     "web/broken": "\u{F6}/missing", "latest": "web"]
        for (path, target) in links { try link(path, to: target) }
        let web = folder.appendingPathComponent("web"), latest = folder.appendingPathComponent("latest"), mark = "0083;5f000000;Safari;"
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: web.appendingPathComponent("node_modules/tool/cli.js").path)
        for format in [ArchiveFormat.zip, .sevenZip, .tar, .tarGzip] {
            var options = ArchiveOptions(); options.format = format
            let made = try await service.create(files: [web, latest], at: folder.appendingPathComponent("web." + format.rawValue), options: options, control: JobControl())
            let archive = try XCTUnwrap(made.first)
            if format != .tarGzip { try await service.edit(archive, operation: .add([web, latest]), control: JobControl()) }
            XCTAssertEqual(setxattr(archive.path, "com.apple.quarantine", mark, mark.utf8.count, 0, 0), 0)
            let out = try await service.extract(archive, to: folder, control: JobControl())
            for (path, target) in links {
                XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: out.appendingPathComponent(path).path), target, "\(format)")
            }
            XCTAssertGreaterThan(getxattr(out.appendingPathComponent("web/node_modules/.bin/tool").path, "com.apple.quarantine", nil, 0, 0, 0), 0)
            XCTAssertEqual(try String(contentsOf: out.appendingPathComponent("latest/node_modules/.bin/tool"), encoding: .utf8), "web/node_modules/tool/cli.js")
            let single = try await service.extract(archive, to: folder, paths: ["web/node_modules/.bin"], control: JobControl())
            XCTAssertEqual(try FileManager.default.subpathsOfDirectory(atPath: single.path).count, 4)
        }
        // Finder stores the first link before the second, which leads through it.
        let finder = try storedZIP([("F/Versions/A/Lib", "x"), ("F/Versions/Current", "A"), ("F/Lib", "Versions/Current/Lib")], links: ["F/Versions/Current", "F/Lib"])
        let out = try await service.extract(finder, to: folder, control: JobControl())
        XCTAssertEqual(try String(contentsOf: out.appendingPathComponent("F/Lib"), encoding: .utf8), "x")
        // In a RAR from Windows a link to a folder counts as a folder itself.
        let rar = folder.appendingPathComponent("windows.rar")
        try XCTUnwrap(Data(base64Encoded: "UmFyIRoHAQDFGjMyAwEAACI0qaIXAgIBBAEggxbcjAAACnJlYWwvYS50eHR46pRUAR0CAQwFAJAIAAAAAAAAA2QvbAsFAgEHLi5ccmVhbBmyOjUDBQAA")).write(to: rar)
        let windows = try await service.extract(rar, to: folder, control: JobControl())
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: windows.appendingPathComponent("d/l").path), "../real")
    }

    func testLinksThatLeadOutAreNotPacked() async throws {
        _ = try file("outside.txt"); _ = try file("source/deep/a.txt")
        let source = folder.appendingPathComponent("source"), archive = try await create(file("first.txt")), original = try Data(contentsOf: archive)
        for target in ["../outside.txt", "deep/../../outside.txt", "..", "/", folder.appendingPathComponent("source/deep").path] {
            try link("source/link", to: target); defer { try? FileManager.default.removeItem(at: folder.appendingPathComponent("source/link")) }
            do { _ = try await create(source, name: "out.zip"); XCTFail("Packed a link to \(target)") } catch ArchiveError.linksUnsupported(let path) { XCTAssertEqual(path, "source/link") }
            do { try await service.edit(archive, operation: .add([source]), control: JobControl()); XCTFail("Added a link to \(target)") } catch ArchiveError.linksUnsupported { }
        }
        try link("alone", to: "source"); try link("source/deep/in", to: "a.txt")
        do { _ = try await create(folder.appendingPathComponent("alone"), name: "out.zip"); XCTFail("Packed a link without what it leads to") } catch ArchiveError.linksUnsupported { }
        var rar = ArchiveOptions(); rar.format = .rar
        do { _ = try await create(source, name: "out.rar", options: rar); XCTFail("RAR has no links here") } catch ArchiveError.linksUnsupported { }
        XCTAssertEqual(try Data(contentsOf: archive), original)
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: folder.path).contains { $0.hasPrefix("out.") })
    }

    /// Whatever an archive tries: nothing is published, and nothing outside its folder is written, read or changed.
    func testLinksThatLeadOutAreNotExtracted() async throws {
        let secret = try file("outside/secret.txt", contents: "private"), target = folder.appendingPathComponent("target/deep")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let ways = ["../outside", "../../outside", "../../../outside", "../../../../outside", "../../../../../outside"]
        var archives = try ways.flatMap { way in [
            try storedZIP([("a", way)], links: ["a"]), try storedZIP([("a", way), ("a/evil.txt", "evil")], links: ["a"]), try storedZIP([("a/evil.txt", "evil"), ("a", way)], links: ["a"]),
            try storedZIP([("d/", ""), ("d/a", "../" + way), ("d/a/evil.txt", "evil")], links: ["d/a"]), try storedZIP([("d/b/c.txt", "x"), ("a", "d/b/../../" + way)], links: ["a"])
        ] }
        archives += [
            try storedZIP([("a", secret.deletingLastPathComponent().path), ("b.txt", "x")], links: ["a"]), try storedZIP([("a", "missing")], links: ["a"]),
            // Each of the two stays inside, but the second would start from where the first one leads.
            try storedZIP([("d/e/f.txt", "x"), ("d/up", "e"), ("a", "d/up/../../../outside")], links: ["d/up", "a"]),
            // A link to a folder of the archive, and a file through it.
            try storedZIP([("real/x.txt", "x"), ("a", "real"), ("a/evil.txt", "evil")], links: ["a"]), try storedZIP([("real/x.txt", "x"), ("a", "real"), ("A/evil.txt", "evil")], links: ["a"]),
            // The disk takes these two letters for one, the check of the list does not.
            try storedZIP([("real/x.txt", "x"), ("\u{412}", "real"), ("\u{1C80}/evil.txt", "evil")], links: ["\u{412}"]),
            try storedZIP([("\u{1C80}/evil.txt", "evil"), ("\u{412}", "../../outside")], links: ["\u{412}"])
        ]
        let tar = folder.appendingPathComponent("hard.tar"); try FileManager.default.linkItem(at: secret, to: folder.appendingPathComponent("outside/twin.txt"))
        _ = try await ProcessRunner.run(tool: URL(fileURLWithPath: "/usr/bin/tar"), arguments: ["--no-mac-metadata", "-cf", tar.path, "-C", folder.path, "outside"], control: JobControl())
        for archive in archives + [tar] {
            do { let out = try await service.extract(archive, to: target, control: JobControl()); XCTFail("Extracted \(try FileManager.default.subpathsOfDirectory(atPath: out.path))") }
            catch ArchiveError.cancelled { XCTFail("Cancelled") } catch { }
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.path), [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: target.deletingLastPathComponent().path), ["deep"])
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: secret.deletingLastPathComponent().path)), ["secret.txt", "twin.txt"])
        XCTAssertEqual(try String(contentsOf: secret, encoding: .utf8), "private")
        // Most disk images with an app hold such a link, too. The app alone can be taken out.
        let image = try storedZIP([("App.app/a.txt", "x"), ("Applications", "/Applications")], links: ["Applications"])
        do { _ = try await service.extract(image, to: target, control: JobControl()); XCTFail("Extracted a link to /Applications") }
        catch ArchiveError.linksUnsupported(let path) { XCTAssertEqual(path, "Applications") }
        let out = try await service.extract(image, to: folder, paths: ["App.app"], control: JobControl())
        XCTAssertEqual(Set(try FileManager.default.subpathsOfDirectory(atPath: out.path)), ["App.app", "App.app/a.txt"])
        // The list of a TAR says where its links lead. A large one must not be unpacked first, only to be refused.
        _ = try file("app/big.txt"); try link("app/Applications", to: "/Applications"); let known = folder.appendingPathComponent("known.tar")
        _ = try await ProcessRunner.run(tool: URL(fileURLWithPath: "/usr/bin/tar"), arguments: ["--no-mac-metadata", "-cf", known.path, "-C", folder.path, "app"], control: JobControl())
        do { _ = try await service.extract(known, to: target, control: JobControl()) { XCTFail("Unpacked first: \($0)") }; XCTFail("Extracted a link to /Applications") }
        catch ArchiveError.linksUnsupported(let path) { XCTAssertEqual(path, "app/Applications") }
    }

    // MARK: Edits

    func testArchivesWithoutAnExtensionAreReallyEdited() async throws {
        for format in [ArchiveFormat.zip, .sevenZip, .tar] {
            var options = ArchiveOptions(); options.format = format
            let created = try await service.create(files: [file("a.txt"), file("b.txt")], at: folder.appendingPathComponent("made." + format.rawValue),
                                                   options: options, control: JobControl())
            let archive = folder.appendingPathComponent("download-" + format.rawValue.filter(\.isLetter))
            try FileManager.default.moveItem(at: XCTUnwrap(created.first), to: archive)
            let original = try Data(contentsOf: archive)
            func names() async throws -> Set<String> { Set(try await service.list(archive, control: JobControl()).entries.map(\.path)) }
            try await service.edit(archive, operation: .add([file("c.txt")]), control: JobControl())
            var current = try await names()
            XCTAssertEqual(current, ["a.txt", "b.txt", "c.txt"])
            XCTAssertEqual(try Data(contentsOf: archive.appendingPathExtension("backup")), original)
            try await service.edit(archive, operation: .delete(["a.txt"]), control: JobControl())
            current = try await names()
            XCTAssertEqual(current, ["b.txt", "c.txt"])
            try await service.edit(archive, operation: .rename("b.txt", "d.txt"), control: JobControl())
            current = try await names()
            XCTAssertEqual(current, ["c.txt", "d.txt"])
        }
    }

    func testAnEditTheEngineIgnoresIsNeverReportedAsDone() async throws {
        let archive = try await create(file("a.txt"))
        let original = try Data(contentsOf: archive)
        // Passes everything on except the edit commands, which "succeed" without doing anything.
        let stub = try file("stub", contents: "#!/bin/sh\ncase \"$1\" in a|d|rn) exit 0;; esac\nexec '\(service.tool.path)' \"$@\"\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)
        let idle = ArchiveService(tool: stub)
        let changed = try file("changed/a.txt", contents: "a longer text")
        for operation in [ArchiveService.Edit.add([try file("b.txt")]), .add([changed]), .delete(["a.txt"]), .rename("a.txt", "b.txt")] {
            do { try await idle.edit(archive, operation: operation, control: JobControl()); XCTFail("\(operation) reported success") }
            catch ArchiveError.message(let reason) { XCTAssertEqual(reason, "EDIT_NOT_APPLIED") }
        }
        XCTAssertEqual(try Data(contentsOf: archive), original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: archive.appendingPathExtension("backup").path))
    }

    /// `tar -C folder .` stores every name with a leading "./".
    private func dotRootTAR() async throws -> URL {
        for name in ["readme.txt", "keep.txt", "docs/d.txt", "docs/e.txt"] { _ = try file("dots/" + name, contents: "old") }
        let archive = folder.appendingPathComponent(UUID().uuidString + ".tar")
        _ = try await ProcessRunner.run(tool: URL(fileURLWithPath: "/usr/bin/tar"),
            arguments: ["--format", "ustar", "--no-mac-metadata", "--no-xattrs", "-cf", archive.path, "-C", folder.appendingPathComponent("dots").path, "."],
            control: JobControl())
        return archive
    }

    func testDeletingFromATARMadeOfTheCurrentFolder() async throws {
        let archive = try await dotRootTAR()
        func names() async throws -> Set<String> { Set(try await service.list(archive, control: JobControl()).entries.map(\.path)) }
        try await service.edit(archive, operation: .delete(["./readme.txt"]), control: JobControl())
        var current = try await names()
        XCTAssertEqual(current, [".", "./keep.txt", "./docs", "./docs/d.txt", "./docs/e.txt"])
        // Searching can select a folder together with an item inside it.
        try await service.edit(archive, operation: .delete(["./docs", "./docs/d.txt"]), control: JobControl())
        current = try await names()
        XCTAssertEqual(current, [".", "./keep.txt"])
    }

    func testAddingToATARMadeOfTheCurrentFolderReplacesAndMerges() async throws {
        let archive = try await dotRootTAR()
        let inputs = [try file("new/readme.txt", contents: "new text"), try file("new/docs/d.txt", contents: "new text").deletingLastPathComponent()]
        try await service.edit(archive, operation: .add(inputs), control: JobControl())
        let paths = try await service.list(archive, control: JobControl()).entries.map(\.path)
        XCTAssertEqual(paths.sorted(), [".", "./keep.txt", "docs", "docs/d.txt", "docs/e.txt", "readme.txt"])
        let out = try await service.extract(archive, to: folder, control: JobControl())
        for (name, text) in ["readme.txt": "new text", "docs/d.txt": "new text", "docs/e.txt": "old", "keep.txt": "old"] {
            XCTAssertEqual(try String(contentsOf: out.appendingPathComponent(name), encoding: .utf8), text, name)
        }
    }

    func testAFileStoredUnderBothSpellingsIsReplacedOnce() async throws {
        let archive = try await dotRootTAR()
        // Earlier versions added "readme.txt" beside "./readme.txt".
        _ = try await ProcessRunner.run(tool: service.tool, arguments: ["a", "-spd", "--", archive.path, "./readme.txt"],
                                        directory: file("twin/readme.txt", contents: "twin").deletingLastPathComponent(), control: JobControl())
        try await service.edit(archive, operation: .add([file("new/readme.txt", contents: "new text")]), control: JobControl())
        let entries = try await service.list(archive, control: JobControl()).entries.filter { $0.name == "readme.txt" }
        XCTAssertEqual(entries.map(\.path), ["readme.txt"])
        XCTAssertEqual(entries.first?.size, 8)
    }

    /// The window asks to replace "./readme.txt" when README.TXT is added, so the edit has to do it, and to merge "Docs" into "./docs".
    func testAddingAnotherCaseToATARMadeOfTheCurrentFolderReplacesAndMerges() async throws {
        let archive = try await dotRootTAR()
        let inputs = [try file("new/README.TXT", contents: "new text"), try file("new/Docs/d.txt", contents: "new text").deletingLastPathComponent()]
        try await service.edit(archive, operation: .add(inputs), control: JobControl())
        let paths = try await service.list(archive, control: JobControl()).entries.map(\.path)
        XCTAssertEqual(paths.sorted(), [".", "./keep.txt", "Docs", "Docs/d.txt", "Docs/e.txt", "README.TXT"])
        let out = try await service.extract(archive, to: folder, control: JobControl())
        for (name, text) in ["README.TXT": "new text", "Docs/d.txt": "new text", "Docs/e.txt": "old", "keep.txt": "old"] {
            XCTAssertEqual(try String(contentsOf: out.appendingPathComponent(name), encoding: .utf8), text, name)
        }
    }

    /// Earlier versions added "Docs" beside "./docs". Adding that folder again has to leave one folder with everything in it.
    func testAddingAFolderStoredAsDotAndPlainMergesBoth() async throws {
        for twin in ["Docs", "docs"] {
            let archive = try await dotRootTAR()
            _ = try await ProcessRunner.run(tool: service.tool, arguments: ["a", "-spd", "--", archive.path, twin],
                                            directory: file("twin/\(twin)/b.txt", contents: "old").deletingLastPathComponent().deletingLastPathComponent(), control: JobControl())
            let inputs = [try file("new/Docs/c.txt", contents: "new"), try file("new/Docs/d.txt", contents: "new").deletingLastPathComponent()]
            try await service.edit(archive, operation: .add([inputs[1]]), control: JobControl())
            let paths = try await service.list(archive, control: JobControl()).entries.map(\.path)
            XCTAssertEqual(paths.sorted(), [".", "./keep.txt", "./readme.txt", "Docs", "Docs/b.txt", "Docs/c.txt", "Docs/d.txt", "Docs/e.txt"], twin)
            let out = try await service.extract(archive, to: folder, control: JobControl())
            for (name, text) in ["Docs/b.txt": "old", "Docs/c.txt": "new", "Docs/d.txt": "new", "Docs/e.txt": "old", "keep.txt": "old", "readme.txt": "old"] {
                XCTAssertEqual(try String(contentsOf: out.appendingPathComponent(name), encoding: .utf8), text, name)
            }
            for name in ["twin", "new", "dots"] { try FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
        }
    }

    /// An old Windows name must be readable before a folder of another case can take its place.
    func testAddingAnotherCaseOverAnOldWindowsNameReplacesIt() async throws {
        let old = ["\u{C7}ay/a.txt", "\u{C7}ay/keep.txt"]
        let turkish = ArchiveService(tool: service.tool, turkish: true)
        let archive = try storedZIP(zip(old, ["old", "keep"]).map { ($0, $1) }, turkish: Set(old))
        try await turkish.edit(archive, operation: .add([file("new/\u{C7}AY/a.txt", contents: "new").deletingLastPathComponent()]), control: JobControl())
        let paths = try await turkish.list(archive, control: JobControl()).entries.filter { !$0.isDirectory }.map(\.path).sorted()
        XCTAssertEqual(paths, ["\u{C7}AY/a.txt", "\u{C7}AY/keep.txt"])
        let out = try await turkish.extract(archive, to: folder, control: JobControl())
        for (name, text) in ["\u{C7}AY/a.txt": "new", "\u{C7}AY/keep.txt": "keep"] {
            XCTAssertEqual(try String(contentsOf: out.appendingPathComponent(name), encoding: .utf8), text, name)
        }
    }

    func testEditingThroughALinkChangesTheRealArchive() async throws {
        let created = try await service.create(files: [file("a.txt"), file("b.txt")], at: folder.appendingPathComponent("real.zip"), options: ArchiveOptions(), control: JobControl())
        let real = try XCTUnwrap(created.first), original = try Data(contentsOf: real)
        let link = try file("elsewhere/x").deletingLastPathComponent().appendingPathComponent("link.zip")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        try await service.edit(link, operation: .delete(["a.txt"]), control: JobControl())
        let paths = try await service.list(real, control: JobControl()).entries.map(\.path)
        XCTAssertEqual(paths, ["b.txt"])
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), real.path)
        let backup = real.appendingPathExtension("backup")
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: backup.path)[.type] as? FileAttributeType, .typeRegular)
        XCTAssertEqual(try Data(contentsOf: backup), original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: link.path + ".backup"))
    }

    // MARK: Passwords and downloads

    func testOtherFailuresAreNotReportedAsAWrongPassword() async throws {
        let unreadable = try file("unreadable.txt")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: unreadable.path)
        try XCTSkipIf(FileManager.default.isReadableFile(atPath: unreadable.path), "Running as root")
        for format in [ArchiveFormat.zip, .sevenZip] {
            var options = ArchiveOptions(); options.format = format
            let target = folder.appendingPathComponent("a." + format.rawValue)
            do { _ = try await service.create(files: [unreadable], at: target, options: options, password: "pw", control: JobControl()); XCTFail("Read a locked file") }
            catch ArchiveError.engine { }
        }
    }

    func testAPasswordThatIsPartOfTheEngineMessageIsStillRecognisedAsWrong() async throws {
        for format in [ArchiveFormat.zip, .sevenZip] {
            for (correct, tried) in [("password", "other"), ("other", "password"), ("other", "wrong")] {
                var options = ArchiveOptions(); options.format = format
                let target = folder.appendingPathComponent(UUID().uuidString + "." + format.rawValue)
                _ = try await service.create(files: [file("secret.txt")], at: target, options: options, password: correct, control: JobControl())
                do { _ = try await service.test(target, password: tried, control: JobControl()); XCTFail("\(tried) opened an archive locked with \(correct)") }
                catch ArchiveError.password { }
            }
        }
    }

    func testZIPPasswordsTheFormatCannotHoldAreRefusedBeforehand() async throws {
        let source = try file("secret.txt"), longest = " ~\"$" + String(repeating: "x", count: 95)
        for password in ["\u{15F}ifre", "Schl\u{FC}ssel", "10€", "🔑", longest + "x"] {
            do {
                _ = try await service.create(files: [source], at: folder.appendingPathComponent("a.zip"), options: ArchiveOptions(), password: password, control: JobControl())
                XCTFail("Took \(password)")
            } catch ArchiveError.message(let reason) { XCTAssertEqual(reason, "ZIP_PASSWORD") }
        }
        var options = ArchiveOptions()
        for (format, password) in [(ArchiveFormat.zip, longest), (.sevenZip, "\u{15F}ifre 10€")] {
            options.format = format
            let made = try await service.create(files: [source], at: folder.appendingPathComponent("a." + format.rawValue), options: options, password: password, control: JobControl())
            _ = try await service.test(try XCTUnwrap(made.first), password: password, control: JobControl())
        }
    }

    func testDownloadedArchivesPassTheirQuarantineOn() async throws {
        let name = "com.apple.quarantine", mark = "0083;5f000000;Safari;"
        func quarantine(_ url: URL) -> String? {
            var value = [UInt8](repeating: 0, count: 200)
            let length = getxattr(url.path, name, &value, value.count, 0, XATTR_NOFOLLOW)
            return length < 0 ? nil : String(decoding: value.prefix(length), as: UTF8.self)
        }
        let locked = try file("Foo.app/Contents/locked.txt")
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: locked.path)
        let source = locked.deletingLastPathComponent().deletingLastPathComponent()
        for format in [ArchiveFormat.zip, .tarGzip] {
            var options = ArchiveOptions(); options.format = format
            let archive = try await create(source, name: "Foo." + format.rawValue, options: options)
            let clean = try await service.extract(archive, to: folder, control: JobControl())
            XCTAssertNil(quarantine(clean.appendingPathComponent("Foo.app")))
            XCTAssertEqual(setxattr(archive.path, name, mark, mark.utf8.count, 0, 0), 0)
            let expected = try XCTUnwrap(quarantine(archive))
            let out = try await service.extract(archive, to: folder, control: JobControl())
            for path in ["", "Foo.app", "Foo.app/Contents", "Foo.app/Contents/locked.txt"] {
                XCTAssertEqual(quarantine(path.isEmpty ? out : out.appendingPathComponent(path)), expected, path)
            }
            let mode = try FileManager.default.attributesOfItem(atPath: out.appendingPathComponent("Foo.app/Contents/locked.txt").path)[.posixPermissions] as? Int
            XCTAssertEqual(mode, 0o444)
        }
    }

    // Stored ZIPs allow duplicate/case-sensitive entry names even on a case-insensitive host.
    // `links` holds their targets as contents, and `turkish` names are written in code page 857, which the ZIP does not mention.
    private func storedZIP(_ entries: [(String, String)], links: Set<String> = [], turkish: Set<String> = [], comment: String = "") throws -> URL {
        var data = Data(), directory = Data()
        func number<T: FixedWidthInteger>(_ value: T, into data: inout Data) {
            var little = value.littleEndian
            withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
        }
        for (name, contents) in entries {
            let page = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosTurkish.rawValue)), old = turkish.contains(name)
            let filename = try XCTUnwrap(name.data(using: old ? .init(rawValue: page) : .utf8)), payload = Data(contents.utf8), flags: UInt16 = old ? 0 : 0x800
            var crc: UInt32 = 0xffff_ffff
            for byte in payload {
                crc ^= UInt32(byte)
                for _ in 0..<8 { crc = (crc >> 1) ^ (crc & 1 == 1 ? 0xedb8_8320 : 0) }
            }
            crc ^= 0xffff_ffff
            let offset = UInt32(data.count), size = UInt32(payload.count)
            number(UInt32(0x04034b50), into: &data)
            for value: UInt16 in [20, flags, 0, 0, 0] { number(value, into: &data) }
            number(crc, into: &data); number(size, into: &data); number(size, into: &data)
            number(UInt16(filename.count), into: &data); number(UInt16(0), into: &data)
            data.append(filename); data.append(payload)
            number(UInt32(0x02014b50), into: &directory)
            for value: UInt16 in [links.contains(name) ? 3 << 8 | 20 : 20, 20, flags, 0, 0, 0] { number(value, into: &directory) }
            number(crc, into: &directory); number(size, into: &directory); number(size, into: &directory)
            number(UInt16(filename.count), into: &directory)
            for value: UInt16 in [0, 0, 0, 0] { number(value, into: &directory) }
            number(links.contains(name) ? UInt32(0o120755) << 16 : 0, into: &directory); number(offset, into: &directory); directory.append(filename)
        }
        let offset = UInt32(data.count); data.append(directory)
        number(UInt32(0x06054b50), into: &data)
        number(UInt16(0), into: &data); number(UInt16(0), into: &data)
        number(UInt16(entries.count), into: &data); number(UInt16(entries.count), into: &data)
        number(UInt32(directory.count), into: &data); number(offset, into: &data)
        number(UInt16(comment.utf8.count), into: &data); data.append(contentsOf: comment.utf8)
        let url = folder.appendingPathComponent(UUID().uuidString + ".zip")
        try data.write(to: url)
        return url
    }
}
