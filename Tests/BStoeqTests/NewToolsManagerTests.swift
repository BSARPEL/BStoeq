import SwiftUI
import XCTest
import Darwin
import os
import BStoeqCore
@testable import BStoeq

final class NewToolsManagerTests: XCTestCase {
    private let fm = FileManager.default
    private var home: URL!, trash: URL!

    override func setUpWithError() throws {
        let base = try XCTUnwrap(DiskScanner.canonicalPath(fm.temporaryDirectory.path))
        home = URL(fileURLWithPath: base, isDirectory: true).appendingPathComponent("barlet-tools-\(UUID().uuidString)")
        trash = home.appendingPathComponent(".TestTrash")
        try fm.createDirectory(at: trash, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try fm.removeItem(at: home) }

    @discardableResult
    private func write(_ relative: String, _ value: UInt8, bytes: Int = 20_000, age: Int = 0) throws -> String {
        let url = home.appendingPathComponent(relative)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: value, count: bytes).write(to: url)
        if age > 0 {
            let time = timeval(tv_sec: Int(Date().timeIntervalSince1970) - age * 86_400, tv_usec: 0)
            XCTAssertEqual(utimes(url.path, [time, time]), 0)
        }
        return url.path
    }
    private func mover(deny: String? = nil) -> @Sendable (URL) throws -> Void {
        let trash = trash!
        return { url in
            if url.path == deny { throw CocoaError(.fileWriteNoPermission) }
            try FileManager.default.moveItem(at: url, to: trash.appendingPathComponent(UUID().uuidString + "-" + url.lastPathComponent))
        }
    }
    @MainActor private func settle(_ busy: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(10)
        while busy() {
            guard Date() < deadline else { return XCTFail("Timed out") }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    @MainActor func testDuplicateSelectionAlwaysLeavesOneCopyAndTrashUpdatesGroups() async throws {
        let oldest = try write("Docs/a.bin", 1, age: 9), middle = try write("Docs/b.bin", 1, age: 5)
        let newest = try write("Desk/c.bin", 1, age: 1)
        let pairA = try write("Docs/x.bin", 2, bytes: 5_000, age: 4), pairB = try write("Desk/y.bin", 2, bytes: 5_000, age: 2)
        let manager = DuplicateFinderManager(home: home.path, ownBundle: nil, mountPoints: { [] }, moveToTrash: mover(deny: pairB))
        manager.setMinimumBytes(77)
        XCTAssertEqual(manager.minimumBytes, 1_000_000, "Only offered sizes are accepted")
        manager.setMinimumBytes(1)
        manager.scan(home.appendingPathComponent("missing").path)
        XCTAssertEqual(manager.phase, .idle)
        XCTAssertNotNil(manager.problem)
        manager.scan(home.path)
        XCTAssertEqual(manager.phase, .scanning)
        XCTAssertNil(manager.problem)
        try await settle { manager.phase == .scanning }
        XCTAssertEqual(manager.groups.map { $0.files.map(\.path) }, [[oldest, middle, newest], [pairA, pairB]])
        XCTAssertEqual(manager.scannedFiles, 5)
        XCTAssertTrue(manager.selection.isEmpty)
        manager.trashSelection()
        XCTAssertEqual(manager.phase, .ready)

        let big = manager.groups[0]
        manager.toggle(big.files[0], in: big)
        manager.toggle(big.files[1], in: big)
        XCTAssertTrue(manager.isLastKept(big.files[2], in: big))
        manager.toggle(big.files[2], in: big)
        XCTAssertEqual(manager.selection, [oldest, middle], "The last unselected copy cannot be selected")
        manager.selectAllButOldest()
        XCTAssertEqual(manager.selection, [middle, newest, pairB])
        XCTAssertEqual(manager.selectedBytes, big.files[1].bytes + big.files[2].bytes + manager.groups[1].files[1].bytes)

        manager.trashSelection()
        XCTAssertEqual(manager.phase, .trashing)
        manager.scan(home.path)
        manager.toggle(big.files[1], in: big)
        try await settle { manager.phase == .trashing }
        let report = try XCTUnwrap(manager.report)
        XCTAssertEqual(report.movedCount, 2)
        XCTAssertEqual(report.failedCount, 1)
        XCTAssertFalse(report.wasStopped)
        XCTAssertEqual(manager.groups.map { $0.files.map(\.path) }, [[pairA, pairB]], "A failed copy stays for another try")
        XCTAssertTrue(manager.selection.isEmpty)
        XCTAssertTrue(fm.fileExists(atPath: oldest))
        XCTAssertFalse(fm.fileExists(atPath: middle))
        XCTAssertTrue(fm.fileExists(atPath: pairB))

        manager.close()
        XCTAssertEqual(manager.phase, .idle)
        XCTAssertNil(manager.folder)
        manager.scan(home.path)
        manager.cancelScan()
        XCTAssertEqual(manager.phase, .idle)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(manager.groups.isEmpty, "A cancelled scan delivers nothing")
    }

    @discardableResult
    private func makeApp(_ name: String, id: String) throws -> URL {
        let root = home.appendingPathComponent("SharedApplications/\(name).app")
        let binary = root.appendingPathComponent("Contents/MacOS/fixture")
        try fm.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 37, count: 30_000).write(to: binary)
        XCTAssertEqual(chmod(binary.path, 0o755), 0)
        let values: [String: Any] = ["CFBundlePackageType": "APPL", "CFBundleIdentifier": id, "CFBundleExecutable": "fixture",
                                     "CFBundleName": name, "CFBundleVersion": "1", "CFBundleShortVersionString": "1.0"]
        try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0)
            .write(to: root.appendingPathComponent("Contents/Info.plist"))
        return root
    }

    @MainActor func testUninstallReviewsSelectsExactMatchesAndRefusesRunningApps() async throws {
        let app = try makeApp("Sketch", id: "org.example.sketch")
        try makeApp("Other", id: "org.example.other")
        let support = URL(fileURLWithPath: try write("Library/Application Support/org.example.sketch/db", 3)).deletingLastPathComponent().path
        let preferences = try write("Library/Preferences/org.example.sketch.plist", 4, bytes: 2_000)
        let named = URL(fileURLWithPath: try write("Library/Caches/Sketch/blob", 5)).deletingLastPathComponent().path
        let group = URL(fileURLWithPath: try write("Library/Group Containers/A1B2C3D4E5.org.example.sketch/db", 7)).deletingLastPathComponent().path
        let foreign = try write("Library/Preferences/org.example.other.plist", 6, bytes: 2_000)
        let open = OSAllocatedUnfairLock(initialState: true)
        let manager = AppUninstallManager(home: home.path, applicationsRoot: home.appendingPathComponent("SharedApplications").path,
                                          running: { RunningAppSnapshot(identifiers: open.withLock { $0 } ? ["org.example.sketch"] : []) },
                                          moveToTrash: mover())
        manager.refresh()
        XCTAssertEqual(manager.phase, .listing)
        try await settle { manager.phase == .listing }
        XCTAssertEqual(manager.apps.map(\.name), ["Other", "Sketch"])
        XCTAssertEqual(manager.runningApps, [app.path])
        manager.uninstall()
        XCTAssertEqual(manager.phase, .list)

        let sketch = manager.apps[1]
        manager.inspect(sketch)
        manager.inspect(manager.apps[0])
        XCTAssertEqual(manager.current?.id, sketch.id)
        try await settle { manager.phase == .inspecting }
        XCTAssertEqual(manager.phase, .review)
        let plan = try XCTUnwrap(manager.plan)
        XCTAssertEqual(Set(plan.leftovers.map(\.path)), [support, preferences, group, named])
        XCTAssertEqual(manager.selection, [support, preferences], "What another app may use as well is left for the user to tick")
        XCTAssertTrue(manager.isCurrentRunning)
        manager.toggle(plan.leftovers.first { $0.path == preferences }!)
        XCTAssertEqual(manager.selection, [support])

        manager.uninstall()
        try await settle { manager.phase == .removing }
        XCTAssertEqual(manager.report?.outcome, .running)
        XCTAssertEqual(manager.phase, .review)
        XCTAssertTrue(fm.fileExists(atPath: app.path))
        XCTAssertTrue(fm.fileExists(atPath: support))

        open.withLock { $0 = false }
        manager.refreshRunning()
        XCTAssertFalse(manager.isCurrentRunning)
        manager.uninstall()
        try await settle { manager.phase == .removing }
        let report = try XCTUnwrap(manager.report)
        XCTAssertEqual(report.outcome, .moved)
        XCTAssertEqual(report.movedCount, 2)
        XCTAssertGreaterThanOrEqual(report.movedBytes, 50_000)
        XCTAssertTrue(report.failedPaths.isEmpty)
        XCTAssertEqual(manager.phase, .list)
        XCTAssertEqual(manager.apps.map(\.name), ["Other"])
        XCTAssertNil(manager.plan)
        XCTAssertFalse(fm.fileExists(atPath: app.path))
        XCTAssertFalse(fm.fileExists(atPath: support))
        XCTAssertTrue([preferences, group, named, foreign].allSatisfy(fm.fileExists(atPath:)))

        manager.inspect(manager.apps[0])
        manager.back()
        XCTAssertEqual(manager.phase, .list)
        XCTAssertNil(manager.current)
    }

    /// The app leaves the list with its bundle, so what stayed behind must stay reachable.
    @MainActor func testLeftoversThatCouldNotBeMovedStayForAnotherTry() async throws {
        try makeApp("Sketch", id: "org.example.sketch")
        let support = URL(fileURLWithPath: try write("Library/Application Support/org.example.sketch/db", 3)).deletingLastPathComponent().path
        let caches = URL(fileURLWithPath: try write("Library/Caches/org.example.sketch/blob", 4)).deletingLastPathComponent().path
        let denied = OSAllocatedUnfairLock(initialState: Set([support])), move = mover()
        let open = OSAllocatedUnfairLock(initialState: false)
        let manager = AppUninstallManager(home: home.path, applicationsRoot: home.appendingPathComponent("SharedApplications").path,
                                          running: { RunningAppSnapshot(identifiers: open.withLock { $0 } ? ["org.example.sketch"] : []) },
                                          moveToTrash: { url in
            if denied.withLock({ $0.contains(url.path) }) { throw CocoaError(.fileWriteNoPermission) }
            try move(url)
        })
        manager.refresh()
        try await settle { manager.phase == .listing }
        manager.inspect(manager.apps[0])
        try await settle { manager.phase == .inspecting }
        manager.uninstall()
        try await settle { manager.phase == .removing }
        XCTAssertEqual(manager.phase, .leftovers)
        XCTAssertEqual(manager.remaining.map(\.path), [support])
        XCTAssertEqual(manager.selection, [support])
        XCTAssertEqual(manager.report?.movedCount, 2)
        let left = try XCTUnwrap(manager.remaining.first)
        XCTAssertEqual(manager.selectedBytes, left.bytes)
        XCTAssertTrue(manager.apps.isEmpty)
        XCTAssertFalse(fm.fileExists(atPath: caches))

        manager.toggle(left)
        manager.retryLeftovers()
        XCTAssertEqual(manager.phase, .leftovers, "Nothing ticked, nothing to do")
        manager.toggle(left)
        open.withLock { $0 = true }
        manager.retryLeftovers()
        try await settle { manager.phase == .removing }
        XCTAssertEqual(manager.report?.outcome, .running)
        XCTAssertEqual(manager.remaining.map(\.path), [support])

        open.withLock { $0 = false }
        denied.withLock { $0 = [] }
        manager.retryLeftovers()
        try await settle { manager.phase == .removing }
        XCTAssertEqual(manager.phase, .list)
        XCTAssertTrue(manager.remaining.isEmpty)
        XCTAssertNil(manager.plan)
        XCTAssertEqual(manager.report?.leftoversOnly, true)
        XCTAssertEqual(manager.report?.movedCount, 1)
        XCTAssertLessThan(try XCTUnwrap(manager.report).movedBytes, 50_000, "The app itself is not counted again")
        XCTAssertFalse(fm.fileExists(atPath: support))
    }

    @MainActor func testStoppingAfterTheAppMovedKeepsTheRestForAnotherTry() async throws {
        try makeApp("Sketch", id: "org.example.sketch")
        let support = URL(fileURLWithPath: try write("Library/Application Support/org.example.sketch/db", 3)).deletingLastPathComponent().path
        let preferences = try write("Library/Preferences/org.example.sketch.plist", 4, bytes: 2_000)
        let entered = expectation(description: "The app is being moved"), proceed = DispatchSemaphore(value: 0), move = mover()
        let manager = AppUninstallManager(home: home.path, applicationsRoot: home.appendingPathComponent("SharedApplications").path,
                                          running: { RunningAppSnapshot() }, moveToTrash: { url in
            if url.pathExtension == "app" {
                entered.fulfill()
                guard proceed.wait(timeout: .now() + 5) == .success else { throw CocoaError(.userCancelled) }
            }
            try move(url)
        })
        manager.refresh()
        try await settle { manager.phase == .listing }
        manager.inspect(manager.apps[0])
        try await settle { manager.phase == .inspecting }
        manager.uninstall()
        await fulfillment(of: [entered], timeout: 5)
        manager.stopRemoving()
        proceed.signal()
        try await settle { manager.phase == .removing }
        XCTAssertEqual(manager.report?.wasStopped, true)
        XCTAssertEqual(manager.phase, .leftovers)
        XCTAssertEqual(Set(manager.remaining.map(\.path)), [support, preferences])

        // One at a time; the other waits.
        manager.toggle(try XCTUnwrap(manager.remaining.first { $0.path == preferences }))
        manager.retryLeftovers()
        try await settle { manager.phase == .removing }
        XCTAssertEqual(manager.remaining.map(\.path), [preferences])
        XCTAssertEqual(manager.report?.wasStopped, false)
        XCTAssertFalse(fm.fileExists(atPath: support))
        manager.stop()
        XCTAssertEqual(manager.phase, .list)
        XCTAssertTrue(manager.remaining.isEmpty && manager.selection.isEmpty)
        XCTAssertNil(manager.report)
        XCTAssertNil(manager.plan)
        XCTAssertTrue(fm.fileExists(atPath: preferences))
    }

    @MainActor func testDuplicateTotalsAndNotesTellWhatWouldNotFreeSpace() async throws {
        let original = try write("Docs/a.bin", 1, bytes: 300_000, age: 9)
        let clone = home.appendingPathComponent("Docs/b.bin").path
        guard clonefile(original, clone, 0) == 0 else { throw XCTSkip("This file system makes no clones") }
        let copy = try write("Docs/c.bin", 2, bytes: 200_000, age: 8), linked = try write("Docs/d.bin", 2, bytes: 200_000, age: 2)
        try fm.linkItem(atPath: linked, toPath: trash.appendingPathComponent("other-name").path)
        try write("Disk/e.bin", 2, bytes: 200_000)
        let mount = home.appendingPathComponent("Disk").path
        let manager = DuplicateFinderManager(home: home.path, ownBundle: nil, mountPoints: { [mount] }, moveToTrash: mover())
        manager.scan(home.path)
        try await settle { manager.phase == .scanning }
        XCTAssertTrue(manager.groups.isEmpty)
        XCTAssertEqual(manager.skipped, 1)
        XCTAssertEqual(manager.tooSmall, 4, "All of them are smaller than the preset limit")
        manager.close()
        XCTAssertEqual(manager.tooSmall, 0)
        manager.setMinimumBytes(1)
        manager.scan(home.path)
        try await settle { manager.phase == .scanning }
        XCTAssertEqual(manager.groups.count, 2)
        XCTAssertEqual(manager.tooSmall, 0)
        XCTAssertEqual(manager.reclaimable, 0)
        manager.selectAllButOldest()
        XCTAssertEqual(manager.selectedCount, 2)
        XCTAssertEqual(manager.selectedBytes, 0)
        let notes = Dictionary(uniqueKeysWithValues: manager.groups.flatMap { group in
            group.files.map { ($0.path, DuplicatesView.storageNote($0, in: group)) }
        })
        XCTAssertEqual(notes[copy], .some(nil))
        for path in [original, clone, linked] {
            let key = try XCTUnwrap(try XCTUnwrap(notes[path]), path)
            XCTAssertNotNil(Localizer.catalog[key], key)
        }
        XCTAssertNotEqual(notes[clone], notes[linked])
        manager.trashSelection()
        try await settle { manager.phase == .trashing }
        XCTAssertEqual(manager.report?.movedCount, 2)
        XCTAssertEqual(manager.report?.movedBytes, 0)

        let english = Localizer(language: .english)
        XCTAssertNil(DuplicatesView.skippedNote(0, english))
        XCTAssertEqual(DuplicatesView.skippedNote(1, english), "Not compared, kept only in the cloud or on another disk · 1 item")
        XCTAssertEqual(DuplicatesView.skippedNote(4, english), "Not compared, kept only in the cloud or on another disk · 4 items")
        let limit = DiskView.bytes(1_000_000, language: .english)
        XCTAssertNil(DuplicatesView.tooSmallNote(0, below: 1_000_000, english))
        XCTAssertEqual(DuplicatesView.tooSmallNote(1, below: 1_000_000, english), "Not compared, smaller than \(limit) · 1 file")
        XCTAssertEqual(DuplicatesView.tooSmallNote(4, below: 1_000_000, english), "Not compared, smaller than \(limit) · 4 files")
    }

    /// A row reacts over its whole width, not only on its box and its texts.
    @MainActor func testRowsReactOnTheirEmptyMiddle() async throws {
        let suite = NSTemporaryDirectory() + "local.barlet.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let model = AppModel(defaults: defaults)
        defer { model.stop(); defaults.removePersistentDomain(forName: suite) }
        model.update { $0.language = .english }
        func click(_ view: some View, at heights: [CGFloat]) async throws {
            let page = ClickableWindow(view.frame(width: 1400, height: 700, alignment: .top), width: 1400, height: 700)
            defer { page.close() }
            try await Task.sleep(nanoseconds: 500_000_000)
            for y in heights { try await page.click(1000, y) }
        }

        let oldest = try write("Docs/a.bin", 1, age: 9)
        try write("Docs/b.bin", 1, age: 2)
        let finder = DuplicateFinderManager(home: home.path, ownBundle: nil, mountPoints: { [] }, moveToTrash: mover())
        finder.setMinimumBytes(1)
        finder.scan(home.appendingPathComponent("Docs").path)
        try await settle { finder.phase == .scanning }
        try await click(DuplicatesView(model: model, finder: finder), at: [261])
        XCTAssertEqual(finder.selection, [oldest])

        let app = try makeApp("Sketch", id: "org.example.sketch"), applications = app.deletingLastPathComponent().path
        try write("Library/Caches/org.example.sketch/blob", 3)
        let uninstaller = AppUninstallManager(home: home.path, applicationsRoot: applications, running: { RunningAppSnapshot() }, moveToTrash: mover())
        uninstaller.refresh()
        try await settle { uninstaller.phase == .listing }
        uninstaller.inspect(uninstaller.apps[0])
        try await settle { uninstaller.phase == .inspecting }
        XCTAssertEqual(uninstaller.selection.count, 1)
        try await click(UninstallView(model: model, uninstaller: uninstaller), at: [177])
        XCTAssertTrue(uninstaller.selection.isEmpty)

        let date = Date().addingTimeInterval(400 * 86_400)
        let cache = CacheCleanupManager(home: home.path, applicationsRoot: applications, running: { RunningAppSnapshot() }, now: { date },
                                        lastUsed: { _ in date.addingTimeInterval(-200 * 86_400) }, moveToTrash: mover())
        cache.scan()
        try await settle { cache.phase == .scanning }
        // The first click opens the list of folders.
        try await click(CacheCleanupView(model: model, cache: cache), at: [373, 408, 563])
        XCTAssertEqual(cache.selection, ["org.example.sketch"])
        XCTAssertEqual(cache.appSelection, [app.path])
    }

    @MainActor func testPermissionsReadOnlyWhatWasAskedAboutAndRememberIt() async throws {
        let suite = NSTemporaryDirectory() + "local.barlet.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for name in ["Desktop", "Documents"] {
            try fm.createDirectory(at: home.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        let closed = home.appendingPathComponent("Documents").path
        XCTAssertEqual(chmod(closed, 0), 0)
        defer { _ = chmod(closed, 0o700) }
        let probe = try write("probe.db", 1, bytes: 10)
        XCTAssertEqual(chmod(probe, 0), 0)

        let manager = PermissionsManager(home: home.path, defaults: defaults, fullDiskProbes: [probe])
        manager.refresh()
        try await settle { manager.fullDisk == .unknown }
        XCTAssertEqual(manager.fullDisk, .denied)
        XCTAssertTrue(manager.folders.isEmpty, "A folder nobody asked about is not touched")
        XCTAssertEqual(manager.state(of: .desktop), .unknown)

        manager.check(.desktop)
        manager.check(.desktop)
        manager.check(.documents)
        manager.check(.downloads)
        XCTAssertEqual(manager.checking, [.desktop, .documents, .downloads])
        try await settle { !manager.checking.isEmpty }
        XCTAssertEqual(manager.state(of: .desktop), .granted)
        XCTAssertEqual(manager.state(of: .documents), .denied)
        XCTAssertEqual(manager.state(of: .downloads), .unknown, "A missing folder gives no answer")

        // Another launch reads the folders already asked about, and Full Disk Access covers them all.
        XCTAssertEqual(chmod(probe, 0o600), 0)
        let relaunched = PermissionsManager(home: home.path, defaults: defaults, fullDiskProbes: [probe])
        XCTAssertTrue(relaunched.folders.isEmpty)
        relaunched.refresh()
        try await settle { relaunched.fullDisk == .unknown }
        XCTAssertEqual(relaunched.fullDisk, .granted)
        XCTAssertEqual(relaunched.folders[.documents], .denied)
        XCTAssertEqual(relaunched.folders[.desktop], .granted)
        XCTAssertEqual(relaunched.state(of: .documents), .granted)
    }
}
