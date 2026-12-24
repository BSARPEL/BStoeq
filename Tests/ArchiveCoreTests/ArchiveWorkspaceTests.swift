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

    func testReplacePromptRecognisesDotPrefixedEntries() {
        model.listing = ArchiveListing(entries: [ArchiveEntry(path: ".", isDirectory: true), ArchiveEntry(path: "./readme.txt"), ArchiveEntry(path: "docs/a.txt")])
        for (name, expected) in ["readme.txt": true, "docs": true, "a.txt": false] {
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
        for key in ["EDIT_NOT_APPLIED", "This name cannot be used in an archive:"] { XCTAssertNotNil(Localizer.catalog[key], key) }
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
