import XCTest
import AppKit
import Darwin
import BStoeqCore
import ConvertCore
@testable import BStoeq

final class ConvertAppRegressionTests: XCTestCase {
    private let fm = FileManager.default
    private var root: URL!, trash: URL!, fallback: URL!
    private var suite = "", defaults: UserDefaults!

    override func setUpWithError() throws {
        let base = try XCTUnwrap(DiskScanner.canonicalPath(fm.temporaryDirectory.path))
        root = URL(fileURLWithPath: base, isDirectory: true).appendingPathComponent("barlet-convert-app-\(UUID().uuidString)")
        trash = root.appendingPathComponent(".TestTrash"); fallback = root.appendingPathComponent(".Downloads")
        for folder in [trash!, fallback!] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        suite = NSTemporaryDirectory() + "local.barlet.convert-app.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }
    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suite)
        try? fm.removeItem(at: root)
    }

    private typealias Body = @Sendable (ConversionRequest, ConversionContext) async throws -> [URL]
    /// Turns PNG into anything else by running `body`.
    private struct Stand: Converter {
        let body: Body
        func availability(of target: ConversionTarget, for source: FileFormat, in environment: ConversionEnvironment) -> TargetAvailability {
            source.id == "png" && target.id != source.id ? .available : .unsupported
        }
        func convert(_ request: ConversionRequest, context: ConversionContext) async throws -> [URL] { try await body(request, context) }
    }
    private final class Box<Value: Sendable>: @unchecked Sendable {
        private let lock = NSLock(); private var stored: Value
        init(_ value: Value) { stored = value }
        var value: Value { get { lock.withLock { stored } } set { lock.withLock { stored = newValue } } }
        func change(_ body: (inout Value) -> Void) { lock.withLock { body(&stored) } }
    }
    @discardableResult
    private func write(_ relative: String) throws -> URL {
        let url = root.appendingPathComponent(relative)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("data".utf8).write(to: url)
        return url
    }
    private static func output(_ request: ConversionRequest) throws -> [URL] {
        let url = request.outputURL()
        try Data("out".utf8).write(to: url)
        return [url]
    }
    @MainActor private func settle(_ what: String = "the condition", until done: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(10)
        while !done() {
            guard Date() < deadline else { return XCTFail("Timed out waiting for \(what)") }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    /// A retry of a watched folder's job is recorded as a watch job, so a second retry still never trashes the
    /// original and still writes into the rule's results folder.
    @MainActor func testSecondRetryOfAWatchJobKeepsTheRuleFolderAndNeverTrashes() async throws {
        let failures = Box(2), seen = Box<[String]>([])
        let stand = Stand { request, _ in
            seen.change { $0.append("\(request.options.location) trash=\(request.options.trashOriginals)") }
            var fail = false
            failures.change { if $0 > 0 { $0 -= 1; fail = true } }
            if fail { throw ConversionFailure("Dönüştürülemedi: %@", detail: "x") }
            return try Self.output(request)
        }
        var stored = ConversionOptions(); stored.trashOriginals = true
        let settings = ConverterSettings(options: stored), trash = trash!
        let manager = ConverterManager(defaults: defaults, settings: { settings }, detect: { ConversionEnvironment() },
                                       converters: [stand], fallbackFolder: fallback, archiveTool: nil,
                                       moveToTrash: { try FileManager.default.moveItem(at: $0, to: trash.appendingPathComponent($0.lastPathComponent)) })
        let photo = try write("watched/photo.png")
        var ruleOptions = stored
        ruleOptions.location = .subfolder("Dönüştürülenler"); ruleOptions.trashOriginals = false
        _ = try XCTUnwrap(manager.start([photo], target: try XCTUnwrap(TargetCatalog.target(id: "jpg")), origin: .watch, options: ruleOptions))
        try await settle { manager.history.count == 1 }
        manager.retry(manager.history[0])
        try await settle { manager.history.count == 2 }
        XCTAssertEqual(manager.history[0].origin, .watch, "A retried watch job stays a watch job in the history")
        manager.retry(manager.history[0])
        try await settle { manager.history.count == 3 }
        XCTAssertEqual(seen.value.last, "subfolder(\"Dönüştürülenler\") trash=false")
        XCTAssertTrue(fm.fileExists(atPath: photo.path), "The watched original must not be trashed by a second retry")
        XCTAssertTrue(fm.fileExists(atPath: root.appendingPathComponent("watched/Dönüştürülenler/photo.jpg").path))
        // Shown on the page that started it, recorded as the watched folder's.
        XCTAssertEqual(manager.activities.first?.origin, .page)
    }

    /// A failed watch job has no outputs to read the results folder from; the rule's own name is used, not
    /// today's word for it.
    @MainActor func testRetryOfAFailedWatchJobUsesTheRulesResultsFolderAfterALanguageChange() async throws {
        let failing = Box(true)
        let stand = Stand { request, _ in
            if failing.value { throw ConversionFailure("Dönüştürülemedi: %@", detail: "x") }
            return try Self.output(request)
        }
        let photo = try write("watched/photo.png")
        let watched = photo.deletingLastPathComponent()
        let settings = ConverterSettings(watch: [WatchRule(folder: watched.path, targetID: "png", outputFolder: "Other"),
                                                 WatchRule(folder: watched.path, targetID: "jpg", outputFolder: "Dönüştürülenler")])
        let manager = ConverterManager(defaults: defaults, settings: { settings }, localize: { $0 == "Dönüştürülenler" ? "Converted" : $0 },
                                       detect: { ConversionEnvironment() }, converters: [stand], fallbackFolder: fallback, archiveTool: nil)
        var ruleOptions = ConversionOptions()
        ruleOptions.location = .subfolder("Dönüştürülenler")
        _ = try XCTUnwrap(manager.start([photo], target: try XCTUnwrap(TargetCatalog.target(id: "jpg")), origin: .watch, options: ruleOptions))
        try await settle { manager.history.count == 1 }
        failing.value = false
        manager.retry(manager.history[0])
        try await settle { manager.history.count == 2 }
        let names = (try? fm.contentsOfDirectory(atPath: watched.path))?.sorted() ?? []
        XCTAssertTrue(fm.fileExists(atPath: watched.appendingPathComponent("Dönüştürülenler/photo.jpg").path),
                      "The retry writes into the rule's results folder; the watched folder holds \(names)")
    }

    /// A retry cancelled before it got to its file gives the file back to the record it came from; while it
    /// waits, that record does not offer it again.
    @MainActor func testCancellingARetryBeforeItStartsKeepsTheFailedFileRetryable() async throws {
        let failing = Box(true), gate = Box(false)
        let stand = Stand { request, context in
            if request.sources[0].lastPathComponent == "hold.png" {
                try await ConversionWork.run { while !gate.value { try context.checkCancelled(); usleep(5_000) } }
            } else if failing.value { throw ConversionFailure("Dönüştürülemedi: %@", detail: "x") }
            return try Self.output(request)
        }
        let manager = ConverterManager(defaults: defaults, settings: { ConverterSettings() }, detect: { ConversionEnvironment() },
                                       converters: [stand], limiter: ConversionLimiter(media: 1, other: 1),
                                       fallbackFolder: fallback, archiveTool: nil)
        let jpg = try XCTUnwrap(TargetCatalog.target(id: "jpg"))
        let photo = try write("in/photo.png")
        _ = try XCTUnwrap(manager.start([photo], target: jpg, origin: .page))
        try await settle { manager.history.count == 1 }
        let failed = manager.history[0]
        // Something else holds the only slot, so the retry waits.
        let hold = try XCTUnwrap(manager.start([try write("in/hold.png")], target: jpg, origin: .page))
        try await Task.sleep(for: .milliseconds(100))
        failing.value = false
        manager.retry(failed)
        let retryJob = try XCTUnwrap(manager.activities.first { $0.phase != .finished && $0.id != hold })
        XCTAssertEqual(manager.history.first { $0.id == failed.id }?.retryable(), [], "A file being retried is not offered twice")
        manager.cancel(retryJob.id)
        try await settle { manager.activities.first { $0.id == retryJob.id }?.phase == .finished }
        gate.value = true
        try await settle { manager.activities.allSatisfy { $0.phase == .finished } }
        let restored = try XCTUnwrap(manager.history.first { $0.id == failed.id })
        XCTAssertEqual(restored.retryable(), [photo])
        XCTAssertEqual(restored.failedSources, failed.failedSources)
        XCTAssertEqual(restored.problems, failed.problems)
        // Kept across a relaunch too.
        let reloaded = ConverterManager(defaults: defaults, detect: { ConversionEnvironment() }, converters: [], archiveTool: nil)
        XCTAssertEqual(reloaded.history.first { $0.id == failed.id }?.failedSources, [photo.path])
    }

    /// Two retries of one record wait at once, each with its own file; both are cancelled. Whichever settles
    /// second used to put the record back as its own snapshot saw it, which dropped what the first gave back.
    @MainActor func testTwoCancelledRetriesOfOneRecordBothGiveTheirFileBackFirstSettlingFirst() async throws {
        try await overlappingRetries(cancellingFirstFirst: true)
    }
    @MainActor func testTwoCancelledRetriesOfOneRecordBothGiveTheirFileBackSecondSettlingFirst() async throws {
        try await overlappingRetries(cancellingFirstFirst: false)
    }
    @MainActor private func overlappingRetries(cancellingFirstFirst: Bool) async throws {
        let gate = Box(false)
        let stand = Stand { request, context in
            guard request.sources[0].lastPathComponent == "hold.png" else { throw ConversionFailure("Dönüştürülemedi: %@", detail: "x") }
            try await ConversionWork.run { while !gate.value { try context.checkCancelled(); usleep(5_000) } }
            return try Self.output(request)
        }
        let manager = ConverterManager(defaults: defaults, settings: { ConverterSettings() }, detect: { ConversionEnvironment() },
                                       converters: [stand], limiter: ConversionLimiter(media: 1, other: 1),
                                       fallbackFolder: fallback, archiveTool: nil)
        let jpg = try XCTUnwrap(TargetCatalog.target(id: "jpg"))
        let a = try write("in/a.png"), b = try write("in/b.png")
        _ = try XCTUnwrap(manager.start([a, b], target: jpg, origin: .page))
        try await settle { manager.history.count == 1 }
        let failed = manager.history[0]
        XCTAssertEqual(failed.failedSources, [a.path, b.path])
        // Something else holds the only slot, so both retries wait.
        let hold = try XCTUnwrap(manager.start([try write("in/hold.png")], target: jpg, origin: .page))
        try await Task.sleep(for: .milliseconds(100))
        // b is on a disk that is away at the first retry and back for the second.
        let away = root.appendingPathComponent("b.away")
        try fm.moveItem(at: b, to: away)
        manager.retry(failed)
        let first = try XCTUnwrap(manager.activities.first { $0.phase != .finished && $0.id != hold })
        try fm.moveItem(at: away, to: b)
        manager.retry(try XCTUnwrap(manager.history.first { $0.id == failed.id }))
        let second = try XCTUnwrap(manager.activities.first { $0.phase != .finished && $0.id != hold && $0.id != first.id })
        XCTAssertEqual(manager.history.first { $0.id == failed.id }?.failedSources, [])
        for job in cancellingFirstFirst ? [first, second] : [second, first] {
            manager.cancel(job.id)
            try await settle { manager.activities.first { $0.id == job.id }?.phase == .finished }
        }
        gate.value = true
        try await settle { manager.activities.allSatisfy { $0.phase == .finished } }
        let restored = try XCTUnwrap(manager.history.first { $0.id == failed.id })
        XCTAssertEqual(restored.failedSources, [a.path, b.path], "both cancelled retries give their file back")
        XCTAssertEqual(restored.problems, failed.problems)
        let reloaded = ConverterManager(defaults: defaults, detect: { ConversionEnvironment() }, converters: [], archiveTool: nil)
        XCTAssertEqual(reloaded.history.first { $0.id == failed.id }?.failedSources, [a.path, b.path])
    }

    /// A retry that got to its file leaves the old record without it: the new record is where it lives now.
    @MainActor func testAFinishedRetryStillTakesTheFileFromTheOldRecord() async throws {
        let failing = Box(true)
        let stand = Stand { request, _ in
            if failing.value { throw ConversionFailure("Dönüştürülemedi: %@", detail: "x") }
            return try Self.output(request)
        }
        let manager = ConverterManager(defaults: defaults, settings: { ConverterSettings() }, detect: { ConversionEnvironment() },
                                       converters: [stand], fallbackFolder: fallback, archiveTool: nil)
        let photo = try write("in/photo.png"), other = try write("in/other.png")
        _ = try XCTUnwrap(manager.start([photo, other], target: try XCTUnwrap(TargetCatalog.target(id: "jpg")), origin: .page))
        try await settle { manager.history.count == 1 }
        let failed = manager.history[0]
        failing.value = false
        manager.retry(failed)
        try await settle { manager.history.count == 2 }
        XCTAssertEqual(manager.history.first { $0.id == failed.id }?.failedSources, [])
        XCTAssertEqual(manager.history.first { $0.id == failed.id }?.problems, [])
        XCTAssertEqual(manager.history[0].converted, 2)
    }

    /// A record retried from the page changes in place under the same id; a card that asked before must ask again.
    @MainActor func testRetryableCacheAsksAgainOnceTheRecordLostItsFailedFiles() throws {
        let photo = try write("in/photo.png")
        var record = ConversionRecord(date: Date(), origin: .watch, targetID: "jpg", targetTitle: "JPG", titleIsKey: false,
                                      sources: [photo.path], outputs: [],
                                      problems: [.init(source: photo.path, key: "Dönüştürülemedi: %@", detail: "x", failed: true)])
        var cache = RetryableCache()
        XCTAssertTrue(cache.answer(for: record))
        record.failedSources = []; record.problems = []
        XCTAssertFalse(cache.answer(for: record), "A card must not offer a retry the record no longer has")
        // Given back by a cancelled retry: offered again.
        record.failedSources = [photo.path]
        XCTAssertTrue(cache.answer(for: record))
        cache.keep([])
        try fm.removeItem(at: photo)
        XCTAssertFalse(cache.answer(for: record), "A record that left the history is asked afresh")
    }

    /// The ring saves where the output settings say; its intro and the page's third step say the same.
    func testRingTextsNameTheSaveLocation() {
        let tr = Localizer(language: .turkish)
        XCTAssertEqual(ConversionCardPolicy.ringResultStep(location: .besideSource, localizer: tr),
                       "Sonuç özgün dosyanın yanına kaydedilir; vazgeçmek için ortaya bırak.")
        XCTAssertEqual(ConversionCardPolicy.ringResultStep(location: .subfolder("Çıktılar"), localizer: tr),
                       "Sonuç özgün dosyanın yanındaki “Çıktılar” klasörüne kaydedilir; vazgeçmek için ortaya bırak.")
        let folder = NSHomeDirectory() + "/Sonuçlar"
        XCTAssertEqual(ConversionCardPolicy.ringResultStep(location: .folder(folder), localizer: tr),
                       "Sonuç ~/Sonuçlar klasörüne kaydedilir; vazgeçmek için ortaya bırak.")
        XCTAssertTrue(ConversionCardPolicy.ringIntro(glyph: "⌥", location: .besideSource, localizer: tr).contains("sonuç özgün dosyanın yanına kaydedilir"))
        let sub = ConversionCardPolicy.ringIntro(glyph: "⌥", location: .subfolder("Çıktılar"), localizer: tr)
        XCTAssertTrue(sub.hasPrefix("Dosya sürüklerken ⌥ tuşuna"), sub)
        XCTAssertTrue(sub.contains("yanındaki “Çıktılar” klasörüne"), sub)
        XCTAssertTrue(ConversionCardPolicy.ringIntro(glyph: "⇧", location: .folder(folder), localizer: tr).contains("sonuç ~/Sonuçlar klasörüne"))
        // Every language names the place.
        for language in [AppLanguage.english, .german] {
            let localizer = Localizer(language: language)
            XCTAssertTrue(ConversionCardPolicy.ringResultStep(location: .subfolder("Çıktılar"), localizer: localizer).contains("Çıktılar"))
            XCTAssertTrue(ConversionCardPolicy.ringIntro(glyph: "⌥", location: .folder(folder), localizer: localizer).contains("~/Sonuçlar"))
        }
    }
}
