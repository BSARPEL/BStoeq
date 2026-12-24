import XCTest
@testable import ArchiveCore

final class ArchiveRegressionTests: XCTestCase {
    func testSearchFindsNamesWhateverTheLocaleThinksOfI() {
        let turkish = Locale(identifier: "tr_TR")
        for (name, query) in [("INSTALL.TXT", "install"), ("Images/icon.png", "ICON"), ("İstanbul.jpg", "istanbul"), ("IŞIK", "ışık")] {
            XCTAssertTrue(name.matchesSearch(query, locale: turkish), name)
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
        for (fileSystem, top) in [("APFS", ""), ("HFS+", "Sample/")] {
            let image = folder.appendingPathComponent("image-\(fileSystem).dmg")
            do {
                _ = try await ProcessRunner.run(tool: hdiutil, arguments: ["create", "-quiet", "-volname", "Sample", "-srcfolder", source.path,
                                                                           "-fs", fileSystem, "-format", "UDZO", image.path], control: JobControl())
            } catch ArchiveError.engine { throw XCTSkip("hdiutil cannot create an image here") }
            let out = try await service.extract(image, to: folder, control: JobControl())
            let expected = Set((top.isEmpty ? [] : ["Sample"]) + ["docs", "docs/d.txt", "readme.txt"].map { top + $0 })
            XCTAssertEqual(Set(try FileManager.default.subpathsOfDirectory(atPath: out.path)), expected, fileSystem)
            XCTAssertEqual(try String(contentsOf: out.appendingPathComponent(top + "docs/d.txt"), encoding: .utf8), "nested")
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

    func testExactArgumentsReachTheToolByteForByte() async throws {
        let arguments = ["plain", "\u{F6}'\"$(x)`%s\\n", "$HOME *", "o\u{308}"] + (1...12).map { "n\($0)" }
        let printed = try await ProcessRunner.run(tool: URL(fileURLWithPath: "/usr/bin/printf"), arguments: ["%s|"] + arguments,
                                                  exactArguments: true, control: JobControl())
        XCTAssertTrue(printed.utf8.elementsEqual((arguments.joined(separator: "|") + "|").utf8), printed)
        XCTAssertNil(ProcessRunner.shellArguments(tool: URL(fileURLWithPath: "/usr/bin/printf"), arguments: ["a", "o\u{308}"]))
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
    private func storedZIP(_ entries: [(String, String)]) throws -> URL {
        var data = Data(), directory = Data()
        func number<T: FixedWidthInteger>(_ value: T, into data: inout Data) {
            var little = value.littleEndian
            withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
        }
        for (name, contents) in entries {
            let filename = Data(name.utf8), payload = Data(contents.utf8)
            var crc: UInt32 = 0xffff_ffff
            for byte in payload {
                crc ^= UInt32(byte)
                for _ in 0..<8 { crc = (crc >> 1) ^ (crc & 1 == 1 ? 0xedb8_8320 : 0) }
            }
            crc ^= 0xffff_ffff
            let offset = UInt32(data.count), size = UInt32(payload.count)
            number(UInt32(0x04034b50), into: &data)
            for value: UInt16 in [20, 0x800, 0, 0, 0] { number(value, into: &data) }
            number(crc, into: &data); number(size, into: &data); number(size, into: &data)
            number(UInt16(filename.count), into: &data); number(UInt16(0), into: &data)
            data.append(filename); data.append(payload)
            number(UInt32(0x02014b50), into: &directory)
            for value: UInt16 in [20, 20, 0x800, 0, 0, 0] { number(value, into: &directory) }
            number(crc, into: &directory); number(size, into: &directory); number(size, into: &directory)
            number(UInt16(filename.count), into: &directory)
            for value: UInt16 in [0, 0, 0, 0] { number(value, into: &directory) }
            number(UInt32(0), into: &directory); number(offset, into: &directory); directory.append(filename)
        }
        let offset = UInt32(data.count); data.append(directory)
        number(UInt32(0x06054b50), into: &data)
        number(UInt16(0), into: &data); number(UInt16(0), into: &data)
        number(UInt16(entries.count), into: &data); number(UInt16(entries.count), into: &data)
        number(UInt32(directory.count), into: &data); number(offset, into: &data); number(UInt16(0), into: &data)
        let url = folder.appendingPathComponent(UUID().uuidString + ".zip")
        try data.write(to: url)
        return url
    }
}
