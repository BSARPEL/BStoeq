import XCTest
import SwiftUI
import ArchiveCore
@testable import ArchiveWorkspace

@MainActor final class ArchiveWorkspaceTests: XCTestCase {
    private var folder: URL!
    private var defaults: UserDefaults!
    private var suite = ""
    private var model: AppModel!
    private var recentDocuments: [URL] = []
    private let tool = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources/Tools/7zz")

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("bstoeq-workspace-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // A path keeps the settings file in the temporary folder instead of ~/Library/Preferences.
        suite = folder.appendingPathComponent("defaults").path
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.set(true, forKey: "archive.importedLegacyPreferences")
        model = AppModel(language: .english, initialFolder: folder, defaults: defaults, toolURL: tool) { _ in }
        model.noteRecentDocument = { [weak self] in self?.recentDocuments.append($0) }
        model.revealAfterExtract = false
    }
    override func tearDown() async throws {
        model.cleanUp(); model = nil
        defaults.removePersistentDomain(forName: suite)
        try FileManager.default.removeItem(at: folder)
    }
    private func file(_ name: String, contents: String = "original") throws -> URL {
        let url = folder.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: url)
        return url
    }
    private func zip(_ sources: [URL], name: String) async throws -> URL {
        let outputs = try await ArchiveService(tool: tool).create(files: sources, at: folder.appendingPathComponent(name), options: ArchiveOptions(), control: JobControl())
        return try XCTUnwrap(outputs.first)
    }
    private func finish(_ what: String, line: UInt = #line) async throws {
        let limit = Date().addingTimeInterval(30)
        while model.busy {
            guard Date() < limit else { XCTFail("\(what) did not finish", line: line); throw CancellationError() }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
    private func path(_ url: URL?) -> String? { url?.resolvingSymlinksInPath().standardizedFileURL.path }

    /// Opens outer.zip and then inner.zip inside it, as a double-click does.
    private func openNested() async throws {
        let inner = try await zip([file("a.txt")], name: "work/inner.zip")
        let outer = try await zip([inner], name: "outer.zip")
        try FileManager.default.removeItem(at: folder.appendingPathComponent("work"))
        model.open(outer)
        try await finish("Opening the outer archive")
        model.enter(try XCTUnwrap(model.rows.first { $0.name == "inner.zip" }))
        try await finish("Opening the nested archive")
        XCTAssertNil(model.error)
        XCTAssertEqual(model.archive?.lastPathComponent, "inner.zip")
        XCTAssertEqual(model.listing.entries.map(\.path), ["a.txt"])
    }

    func testNestedArchivesSaveBesideTheOuterArchive() async throws {
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("work"), withIntermediateDirectories: true)
        try await openNested()
        XCTAssertEqual(model.recent.map { URL(fileURLWithPath: $0).lastPathComponent }, ["outer.zip"])
        XCTAssertEqual(recentDocuments.map(\.lastPathComponent), ["outer.zip"])
        model.addFavorite()
        XCTAssertEqual(model.favorites, [])
        model.prepareExtract()
        XCTAssertEqual(path(URL(fileURLWithPath: model.extractParent)), path(folder))
        model.sheet = nil
        model.archiveAction("quickExtract")
        try await finish("Extracting")
        XCTAssertNil(model.error)
        model.convert()
        try await finish("Preparing the conversion")
        XCTAssertEqual(path(URL(fileURLWithPath: model.createDestination).deletingLastPathComponent()), path(folder))
        model.sheet = nil
        // Closing the nested archive must not leave the user in the temporary folder.
        model.up()
        XCTAssertEqual(path(model.folder), path(folder))
        XCTAssertFalse(model.isArchive)
        model.cleanUp()
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("inner/a.txt"), encoding: .utf8), "original")
    }

    func testNestedArchivesAreReadOnly() async throws {
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("work"), withIntermediateDirectories: true)
        try await openNested()
        XCTAssertFalse(model.canEdit)
        let archive = try XCTUnwrap(model.archive), before = try Data(contentsOf: archive)
        model.edit(.delete(["a.txt"]))
        try await finish("The refused edit")
        XCTAssertEqual(try Data(contentsOf: archive), before)
        model.open(folder.appendingPathComponent("outer.zip"))
        try await finish("Opening the outer archive again")
        XCTAssertTrue(model.canEdit)
    }

    func testLinkedFoldersCanBeBrowsed() async throws {
        _ = try file("target/sub/inside.txt")
        _ = try file("home/plain.txt")
        let home = folder.appendingPathComponent("home"), link = home.appendingPathComponent("linkdir")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder.appendingPathComponent("target"))
        try FileManager.default.createSymbolicLink(at: home.appendingPathComponent("broken"), withDestinationURL: folder.appendingPathComponent("missing"))
        model.loadFolder(home)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: model.rows.map { ($0.name, $0.directory) }), ["linkdir": true, "plain.txt": false, "broken": false])
        let row = try XCTUnwrap(model.rows.first { $0.name == "linkdir" })
        XCTAssertEqual(row.url?.lastPathComponent, "linkdir")
        model.enter(row)
        XCTAssertNil(model.error)
        XCTAssertEqual(model.rows.map(\.name), ["sub"])
        model.enter(try XCTUnwrap(model.rows.first))
        XCTAssertEqual(model.rows.map(\.name), ["inside.txt"])
        model.up(); model.up()
        XCTAssertEqual(path(model.folder), path(home))
    }

    func testCreatedArchiveOpensWithItsConfirmation() async throws {
        model.prepareCreate([try file("a.txt")])
        model.create()
        try await finish("Creating")
        XCTAssertNil(model.error)
        XCTAssertEqual(model.archive?.lastPathComponent, "a.txt.zip")
        XCTAssertEqual(model.message?.key, "Archive created")
        XCTAssertEqual(model.message?.detail, "a.txt.zip")
    }

    func testTakenNamesAreAvoidedAndKeepTheSheetOpen() async throws {
        let source = try file("report.txt"), taken = try file("report.txt.zip")
        _ = try file("report.txt 2.tar.gz")
        _ = try file("report.txt.tar.gz")
        model.prepareCreate([source])
        XCTAssertEqual(URL(fileURLWithPath: model.createDestination).lastPathComponent, "report.txt 2.zip")
        model.createDestination = folder.appendingPathComponent("report.txt.zip").path
        model.createOptions.format = .tarGzip
        model.createFormatChanged(from: .zip)
        XCTAssertEqual(URL(fileURLWithPath: model.createDestination).lastPathComponent, "report.txt 3.tar.gz")
        model.createOptions.format = .zip

        // 7-Zip completes "bare" to "bare.zip", which is taken as well.
        for destination in [taken.path, folder.appendingPathComponent("bare").path] {
            _ = try file("bare.zip")
            model.createDestination = destination
            model.createPassword = "pw"; model.confirmPassword = "pw"
            model.create()
            XCTAssertFalse(model.busy)
            XCTAssertEqual(model.sheet, .create)
            XCTAssertEqual(model.createPassword, "pw")
            XCTAssertEqual(model.createError?.key, "DESTINATION_EXISTS")
        }
        model.createDestination = folder.appendingPathComponent("free.zip").path
        XCTAssertNil(model.createError)
        model.create()
        try await finish("Creating")
        XCTAssertEqual(model.archive?.lastPathComponent, "free.zip")
    }

    func testARefusedNameIsNotDescribedAsAnExtractionProblem() async throws {
        model.prepareCreate([try file("tab\there.txt")])
        model.create()
        try await finish("Creating")
        XCTAssertEqual(model.error?.key, "This name cannot be used in an archive:")
        XCTAssertEqual(model.error?.detail, "tab\there.txt")
    }

    func testAPasswordThatAZIPCannotHoldIsRefusedInTheSheet() async throws {
        model.prepareCreate([try file("a.txt")])
        model.createPassword = "\u{15F}ifre"
        XCTAssertEqual(model.passwordProblem, "ZIP_PASSWORD")
        model.confirmPassword = "\u{15F}ifre"; model.create()
        XCTAssertFalse(model.busy)
        XCTAssertEqual([model.sheet?.rawValue, model.createPassword], ["create", "\u{15F}ifre"])
        let format = model.createOptions.format
        model.createOptions.format = .sevenZip; model.createFormatChanged(from: format)
        XCTAssertNil(model.passwordProblem)
        model.confirmPassword = ""
        XCTAssertNil(model.passwordProblem)
        model.confirmPassword = "x"
        XCTAssertEqual(model.passwordProblem, "Passwords do not match")
    }

    func testOnlyAPasswordThatWasTriedIsCalledWrong() async throws {
        let locked = try await locked("locked.7z")
        model.open(locked)
        try await finish("Opening")
        XCTAssertEqual(model.sheet, .password)
        XCTAssertFalse(model.passwordTried)
        model.passwordInput = "wrong"; model.acceptPassword()
        try await finish("The wrong password")
        XCTAssertEqual(model.sheet, .password)
        XCTAssertTrue(model.passwordTried)
        model.passwordInput = "pw"; model.acceptPassword()
        try await finish("The right password")
        XCTAssertEqual(model.archive?.lastPathComponent, "locked.7z")
        model.open(locked)
        try await finish("Opening again")
        XCTAssertFalse(model.passwordTried)
    }
    private func locked(_ name: String) async throws -> URL {
        var options = ArchiveOptions(); options.format = .sevenZip
        let made = try await ArchiveService(tool: tool).create(files: [file("konto.txt")], at: folder.appendingPathComponent(name), options: options, password: "pw", control: JobControl())
        return try XCTUnwrap(made.first)
    }

    func testAllPartsOfASplitArchiveOpenIt() async throws {
        let big = folder.appendingPathComponent("big.bin"); try Data((0..<1_200_000).map { _ in UInt8.random(in: 0...255) }).write(to: big)
        var options = ArchiveOptions(); options.volumeMB = 1
        let parts = try await ArchiveService(tool: tool).create(files: [big], at: folder.appendingPathComponent("parts.zip"), options: options, control: JobControl())
        XCTAssertEqual(parts.map(\.pathExtension), ["001", "002"])
        model.receive(parts.reversed()); try await finish("Opening the parts")
        XCTAssertNil(model.sheet); XCTAssertEqual(model.archive?.lastPathComponent, "parts.zip.001"); XCTAssertEqual(model.listing.entries.map(\.path), ["big.bin"]); XCTAssertNil(model.message, "it is one archive")
        // Without the first part they are files like any others.
        model.loadFolder(folder); model.receive([parts[1]]); XCTAssertEqual(model.sheet, .create); model.sheet = nil
        // Other programs name the last part "a.zip" and the ones before it "a.z01"; numbered pictures are no archive at all.
        let last = try await ArchiveService(tool: tool).create(files: [try file("small.txt")], at: folder.appendingPathComponent("classic.zip"), options: ArchiveOptions(), control: JobControl())
        let others = try ["classic.z01", "classic.z02"].map { try file($0) }, pictures = try ["photo.001", "photo.002"].map { try file($0) }
        model.receive(others + last); try await finish("Opening the last part"); XCTAssertNil(model.sheet); XCTAssertEqual(model.archive?.lastPathComponent, "classic.zip"); XCTAssertNil(model.message)
        model.loadFolder(folder); model.receive(pictures); XCTAssertEqual(model.sheet, .create)
    }

    /// macOS asks the user as soon as somebody reads the clipboard, and nobody has asked for anything yet.
    func testDrawingTheWindowDoesNotReadTheClipboard() async throws {
        final class Provider: NSObject, NSPasteboardItemDataProvider {
            let url: URL; var asked = 0
            init(_ url: URL) { self.url = url }
            func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) { asked += 1; item.setString(url.absoluteString, forType: type) }
        }
        let board = NSPasteboard(name: .init("bstoeq-" + UUID().uuidString)); model.pasteboard = board
        defer { board.releaseGlobally() }
        let provider = try Provider(file("source.txt")), item = NSPasteboardItem(); item.setDataProvider(provider, forTypes: [.fileURL])
        board.clearContents(); board.writeObjects([item])
        let empty = folder.appendingPathComponent("empty"); try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        model.loadFolder(empty); XCTAssertTrue(model.rows.isEmpty)
        let view = NSHostingView(rootView: MainView(model: model)); view.frame = NSRect(x: 0, y: 0, width: 1180, height: 780); view.layoutSubtreeIfNeeded()
        view.cacheDisplay(in: view.bounds, to: try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds)))
        XCTAssertTrue(model.canPaste); XCTAssertEqual(provider.asked, 0)
        model.pasteFiles(); try await finish("Pasting"); XCTAssertNil(model.error); XCTAssertEqual(provider.asked, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: empty.path), ["source.txt"])
    }

    func testUnlockedCopiesDoNotOutliveTheirUse() async throws {
        let session = model.session, board = NSPasteboard(name: .init("bstoeq-" + UUID().uuidString)); model.pasteboard = board
        defer { board.releaseGlobally() }
        func check(_ expected: [String], _ what: String, line: UInt = #line) async throws {
            func left() -> [String] { ((try? FileManager.default.subpathsOfDirectory(atPath: session.path)) ?? []).filter { $0.contains(".") }.sorted() }
            for _ in 0..<200 where left() != expected { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertEqual(left(), expected, what, line: line)
        }
        let archive = try await locked("locked.7z")
        for finishing in [true, false] {
            model.open(archive, password: "pw"); try await finish("Opening")
            model.convert(); try await finish("Unpacking")
            model.isOpen = false; model.isOpen = true
            try await check(["locked/konto.txt"], "The dialog still needs it")
            if finishing { model.create(); try await finish("Creating"); XCTAssertNil(model.error) } else { model.sheet = nil }
            try await check([], finishing ? "The new archive is made" : "Nothing was made of it")
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("locked-converted.zip").path))

        model.selection = ["konto.txt"]; model.copySelection(); try await finish("Copying")
        model.isOpen = false
        try await Task.sleep(for: .milliseconds(100))
        try await check(["locked/konto.txt"], "The clipboard leads there")
        model.isOpen = true; board.clearContents()
        model.refresh(); model.isOpen = false
        XCTAssertTrue(model.busy)
        try await finish("Reading it again")
        try await check([], "The window closed during an operation")

        try FileManager.default.createDirectory(at: folder.appendingPathComponent("work"), withIntermediateDirectories: true)
        model.isOpen = true; try await openNested(); model.isOpen = false
        try await Task.sleep(for: .milliseconds(100))
        try await check(["outer/inner.zip"], "The open archive is still needed")
        model.isOpen = true; model.up(); model.isOpen = false
        try await check([], "The nested archive was left")
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("outer.zip").path))
    }

    func testSeveralArchivesOpenTheFirstByName() async throws {
        let first = try await zip([file("a.txt")], name: "eins 2.zip"), second = try await zip([file("b.txt")], name: "eins 10.zip")
        model.receive([second, first])
        try await finish("Opening")
        XCTAssertNil(model.sheet)
        XCTAssertEqual(model.archive?.lastPathComponent, "eins 2.zip")
        XCTAssertEqual([model.message?.key, model.message?.detail], ["Only one archive is shown at a time", "eins 2.zip"])
        model.receive([first])
        try await finish("Opening one")
        XCTAssertNil(model.message)
        model.receive([first, try file("a.txt")])
        XCTAssertEqual(model.sheet, .create)
    }

    func testAMissingArchiveLeavesTheRecentOnes() async throws {
        let gone = folder.appendingPathComponent("gone.zip")
        model.recent = [gone.path, "/other.zip"]
        model.open(gone)
        try await finish("Opening")
        XCTAssertEqual(model.recent, ["/other.zip"])
        XCTAssertEqual(model.error?.text(using: Localizer(language: .german).text), "Die Quelle konnte nicht gelesen werden:\ngone.zip")
        for code in ["VOLUME_MISSING", "ARCHIVE_DAMAGED"] { XCTAssertFalse(Localizer(language: .turkish).text(code + ": a").contains("_"), code) }
    }

    func testALinkIsNotShownWithoutWhatItLeadsTo() async throws {
        let source = try file("web/a.txt").deletingLastPathComponent()
        try FileManager.default.createSymbolicLink(atPath: source.appendingPathComponent("latest").path, withDestinationPath: "a.txt")
        model.open(try await zip([source], name: "web.zip"))
        try await finish("Opening")
        model.archiveFolder = "web"
        model.enter(try XCTUnwrap(model.rows.first { $0.name == "latest" }))
        try await finish("Unpacking the link")
        XCTAssertEqual([model.error?.key, model.error?.detail], ["SOURCE_MISSING: latest", nil])
    }

    func testRowsAreSortedOnceUntilSomethingChanges() {
        model.archive = folder.appendingPathComponent("big.zip")
        model.listing = ArchiveListing(entries: (0..<5000).map { ArchiveEntry(path: "dir/Datei \($0 * 7919 % 5000).txt", size: Int64($0)) } + [ArchiveEntry(path: "z.txt")])
        let clock = ContinuousClock()
        XCTAssertEqual(model.rows.map(\.name), ["dir", "z.txt"])
        model.archiveFolder = "dir"
        let first = clock.measure { XCTAssertEqual(model.rows.count, 5000) }
        XCTAssertLessThan(clock.measure { for _ in 0..<20 { _ = model.rows } }, first)
        XCTAssertEqual(model.rows.first?.name, "Datei 0.txt")
        model.ascending = false
        XCTAssertEqual(model.rows.first?.name, "Datei 4999.txt")
        model.columnSort = [KeyPathComparator(\.size)]
        XCTAssertEqual(model.rows.map(\.size), Array(0..<5000))
        model.sortKey = "size"
        XCTAssertEqual(model.rows.first?.size, 4999)
        XCTAssertTrue(model.columnSort.isEmpty)
        model.search = "Datei 77.txt"
        XCTAssertEqual(model.rows.map(\.id), ["dir/Datei 77.txt"])
        model.selection = ["dir/Datei 77.txt"]
        XCTAssertEqual(model.selectedRows.map(\.name), ["dir/Datei 77.txt"])
        model.loadFolder(folder)
        XCTAssertFalse(model.rows.contains { $0.name.hasPrefix("Datei") })
        model.files = [FileRow(id: "x", name: "x", size: 0, packed: 0, directory: false, modified: "", crc: "", encrypted: false, url: nil)]
        XCTAssertEqual(model.rows.map(\.name), ["x"])
    }

    /// The window lies behind the desktop picture. A sheet would pull it back onto the screen from outside.
    func testAnAlertComesInFrontOfAnOpenSheet() async throws {
        _ = NSApplication.shared
        _ = try file("a.txt")
        model.loadFolder(folder); model.selection = [try XCTUnwrap(model.rows.first { $0.name == "a.txt" }).id]
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 780), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.level = .init(Int(CGWindowLevelForKey(.minimumWindow)))
        window.contentView = NSHostingView(rootView: MainView(model: model))
        window.orderBack(nil)
        defer { window.close() }
        func wait(_ condition: () -> Bool) async throws { for _ in 0..<100 where !condition() { try await Task.sleep(for: .milliseconds(30)) } }
        model.prepareRename()
        try await wait { window.attachedSheet != nil }
        model.newName = "a/b"; model.rename()
        try await wait { window.attachedSheet?.attachedSheet != nil }
        XCTAssertEqual(model.sheet, .rename)
        XCTAssertNotNil(window.attachedSheet?.attachedSheet, "The alert is hidden behind the sheet")
        model.error = nil
        try await wait { window.attachedSheet?.attachedSheet == nil }
        let sheet = window.attachedSheet
        model.sheet = nil; model.error = "DESTINATION_EXISTS"
        try await wait { window.attachedSheet != nil && window.attachedSheet !== sheet }
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertNotNil(window.attachedSheet, "An error that comes while the sheet closes stays on the window")
        XCTAssertNotNil(model.error)
        model.error = nil
        try await wait { window.attachedSheet == nil }
    }

    func testReplacePromptRecognisesDotPrefixedEntries() {
        model.listing = ArchiveListing(entries: [ArchiveEntry(path: ".", isDirectory: true), ArchiveEntry(path: "./readme.txt"), ArchiveEntry(path: "docs/a.txt")])
        for (name, expected) in ["readme.txt": true, "docs": true, "a.txt": false, "README.TXT": true, "Docs": true] {
            XCTAssertEqual(model.hasEntries(matching: [URL(fileURLWithPath: "/x/" + name)]), expected, name)
        }
    }

    func testADamagedRARCanBeRepairedWithoutOpeningIt() async throws {
        let arguments = folder.appendingPathComponent("arguments.txt")
        // Failing keeps the test from opening Finder; only the arguments matter.
        let rar = try file("rar", contents: "#!/bin/sh\nprintf '%s\\n' \"$@\" > '\(arguments.path)'\nexit 1\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: rar.path)
        let damaged = try file("damaged/broken.rar", contents: "Rar!")
        model.open(damaged)
        try await finish("Opening")
        XCTAssertFalse(model.isArchive)
        model.error = nil
        model.repair(damaged)
        XCTAssertEqual(model.sheet, .settings)
        model.sheet = nil; model.rarPath = rar.path
        model.repair(damaged)
        try await finish("Repairing")
        XCTAssertEqual(try String(contentsOf: arguments, encoding: .utf8).split(separator: "\n").map(String.init),
                       ["r", "-y", "--", damaged.path, damaged.path + "-repaired/"])
    }

    func testEveryKeyHasThreeTranslations() {
        for (key, values) in Localizer.catalog {
            for language in AppLanguage.allCases { XCTAssertFalse((values[language.rawValue] ?? "").isEmpty, "\(language): \(key)") }
        }
        for key in ["EDIT_NOT_APPLIED", "ZIP_PASSWORD", "VOLUME_MISSING", "ARCHIVE_DAMAGED", "ARCHIVE_UNREADABLE", "This name cannot be used in an archive:", "Only one archive is shown at a time",
                    "ZIP, 7z and TAR take links only if they lead to something in the same archive:",
                    "This archive contains a hard link or a link that leads out of its folder:"] { XCTAssertNotNil(Localizer.catalog[key], key) }
    }

    /// A sidebar place opens from the empty end of its row too, not only from its icon and its name.
    func testSidebarPlacesReactOnTheirEmptyPart() async throws {
        _ = NSApplication.shared
        let pinned = folder.appendingPathComponent("x")
        try FileManager.default.createDirectory(at: pinned, withIntermediateDirectories: true)
        model.favorites = [pinned.path]
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 780), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: MainView(model: model))
        window.orderFrontRegardless()
        defer { window.close() }
        try await Task.sleep(nanoseconds: 500_000_000)
        for _ in 0..<100 where model.busy { try await Task.sleep(nanoseconds: 20_000_000) }
        // Up the right end of the column to the favorite, the lowest row there is; what lies above is not touched.
        for y in stride(from: 430.0, through: 374, by: -8) where model.folder.path != pinned.path {
            let point = NSPoint(x: 180, y: 780 - y)
            func event(_ type: NSEvent.EventType) throws -> NSEvent {
                try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
            }
            NSApp.postEvent(try event(.leftMouseUp), atStart: false)
            window.sendEvent(try event(.leftMouseDown))
            while let next = NSApp.nextEvent(matching: .any, until: nil, inMode: .default, dequeue: true) { NSApp.sendEvent(next) }
            try await Task.sleep(nanoseconds: 60_000_000)
        }
        XCTAssertEqual(model.folder.path, pinned.path)
    }
}
