import SwiftUI
import XCTest
import BStoeqCore
@testable import BStoeq

/// Drives the real process plumbing with a stand-in for yt-dlp. No network is used.
/// The stand-in writes into the folder it is given with `--paths`, which is the
/// manager's private working folder; the manager moves the result to the destination.
final class MediaDownloadManagerTests: XCTestCase {
    private var directory: URL!
    private var destination: URL { directory.appendingPathComponent("hedef", isDirectory: true) }
    private var workingRoot: URL { directory.appendingPathComponent("work", isDirectory: true) }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("barlet-download-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: directory) }

    private func tool(_ name: String, _ script: String) throws -> URL {
        let url = directory.appendingPathComponent(name)
        try Data(("#!/bin/sh\n" + script + "\n").utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    @MainActor private func makeManager(_ ytDlp: URL, maxConcurrent: Int = 3) -> MediaDownloadManager {
        MediaDownloadManager(maxConcurrent: maxConcurrent, workingRoot: workingRoot,
                             locateTools: { MediaTools(ytDlp: ytDlp, ffmpeg: nil) })
    }

    @MainActor private func add(_ link: String, to manager: MediaDownloadManager, kind: MediaKind = .audio,
                                wholePlaylist: Bool = false) -> UserMessage? {
        manager.enqueue(link, kind: kind, quality: .best, audioFormat: .mp3, destination: destination, wholePlaylist: wholePlaylist)
    }

    @MainActor private func wait(_ manager: MediaDownloadManager, seconds: Double = 20,
                                 until done: @MainActor (MediaDownloadManager) -> Bool) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while !done(manager) {
            guard Date() < deadline else { XCTFail("Timed out: \(manager.items.map(\.state)) lookups \(manager.lookups.count)"); return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
    /// Wait for every job to end, then run the assertions on the main actor.
    @MainActor private func settled(_ manager: MediaDownloadManager,
                                    _ check: @MainActor (MediaDownloadManager) throws -> Void) async throws {
        try await wait(manager) { !$0.items.isEmpty && $0.activeCount == 0 }
        try check(manager)
    }

    private func names(in folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    /// Lists a playlist with --flat-playlist; otherwise "downloads" one entry into the
    /// working folder. The file is named from the output template with the title
    /// `title` (a shell expression that may use $id), and holds the video's id.
    private func playlistTool(entries: String = "", title: String = "T-$id", failing: String = "") throws -> URL {
        try tool("yt-dlp", #"""
        flat=0
        for a in "$@"; do [ "$a" = "--flat-playlist" ] && flat=1; done
        while [ $# -gt 0 ]; do
          case "$1" in --paths) shift; work="$1";; --output) shift; out="$1";; --) shift; link="$1";; esac
          shift
        done
        if [ $flat = 1 ]; then
          echo "WARNING: [youtube:tab] YouTube said: INFO - 1 unavailable video is hidden" >&2
        \#(entries)
          exit 0
        fi
        id="${link##*=}"
        echo "$id" >> '\#(directory.path)/order.txt'
        \#(failing)
        name="$(printf '%s' "$out" | sed "s/%(title).150B/\#(title)/; s/%(ext)s/mp3/")"
        echo "BARLET-PROGRESS|finished|1|1|NA|NA|NA"
        printf '%s' "$id" > "$work/$name"
        echo "BARLET-FILE|$work/$name"
        """#)
    }

    // MARK: Single downloads

    func testEquivalentActiveDownloadsShareAQueueEntry() async throws {
        let fake = try tool("yt-dlp", "exec sleep 30")
        let manager = await MainActor.run {
            let manager = makeManager(fake, maxConcurrent: 1)
            let sameVideo = "https://www.youtube.com/watch?v=vid00000001"
            XCTAssertNil(add(sameVideo, to: manager))
            let duplicate = manager.enqueue("https://music.youtube.com/watch?v=vid00000001", kind: .audio,
                quality: .p480, audioFormat: .mp3, destination: destination)
            XCTAssertEqual(duplicate, UserMessage("Bu bağlantı zaten indiriliyor."))
            XCTAssertNil(add(sameVideo, to: manager, kind: .video))
            XCTAssertEqual(manager.items.count, 2)
            let cancelled = manager.items[0].id
            manager.cancel(cancelled)
            XCTAssertNil(add(sameVideo, to: manager, kind: .video))
            manager.retry(cancelled)
            XCTAssertEqual(manager.activeCount, 2)
            XCTAssertEqual(manager.notice, UserMessage("Bu bağlantı zaten indiriliyor."))
            manager.cancelAll()
            return manager
        }
        try await wait(manager) { $0.activeCount == 0 }
    }

    func testToolDiscoverySkipsDirectoriesNamedLikeExecutables() throws {
        let shadow = directory.appendingPathComponent("shadow", isDirectory: true)
        try FileManager.default.createDirectory(at: shadow.appendingPathComponent("yt-dlp"), withIntermediateDirectories: true)
        let binary = try tool("yt-dlp", "exit 0")
        let tools = MediaTools.locate(in: [shadow.path, directory.path])
        XCTAssertEqual(tools.ytDlp?.standardizedFileURL.path, binary.standardizedFileURL.path)
    }

    func testSuccessfulDownloadIsMovedToTheDestinationAndMarked() async throws {
        // Echo the option terminator and link back so the test proves how they were passed.
        let fake = try tool("yt-dlp", #"""
        while [ $# -gt 0 ]; do
          case "$1" in --paths) shift; work="$1";; --) shift; link="$1";; esac
          shift
        done
        echo "[youtube] noise that must be ignored"
        echo "BARLET-META|137+140|Türkçe Başlık şğü"
        echo "BARLET-PROGRESS|downloading|50|100|NA|2048|4"
        echo "BARLET-PROGRESS|finished|100|100|NA|NA|NA"
        echo "BARLET-PROGRESS|downloading|5|10|NA|1024|1" >&2
        echo "BARLET-PROGRESS|finished|10|10|NA|NA|NA"
        printf '%s' "$link" > "$work/Türkçe Başlık şğü.mp4"
        : > "$work/Türkçe Başlık şğü.f137.mp4.part"
        printf 'BARLET-FILE|%s' "$work/Türkçe Başlık şğü.mp4"
        """#)
        let manager = await MainActor.run {
            let manager = makeManager(fake)
            XCTAssertNil(add("https://youtu.be/vid00000002?si=x", to: manager, kind: .video))
            XCTAssertEqual(manager.activeCount, 1)
            XCTAssertEqual(add("https://www.youtube.com/watch?v=vid00000002", to: manager, kind: .video)?.key, "Bu bağlantı zaten indiriliyor.")
            return manager
        }
        try await settled(manager) { manager in
            let item = try XCTUnwrap(manager.items.first)
            XCTAssertEqual(item.state, .finished)
            XCTAssertFalse(item.alreadyPresent)
            XCTAssertEqual(item.title, "Türkçe Başlık şğü")
            XCTAssertEqual(item.fraction, 1)
            let file = try XCTUnwrap(item.file)
            XCTAssertEqual(file.deletingLastPathComponent().standardizedFileURL.path, self.destination.standardizedFileURL.path)
            XCTAssertEqual(file.lastPathComponent, "Türkçe Başlık şğü.mp4")
            XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "https://www.youtube.com/watch?v=vid00000002")
            // Only the finished file reaches the user's folder; it carries its origin.
            XCTAssertEqual(self.names(in: self.destination), ["Türkçe Başlık şğü.mp4"])
            XCTAssertEqual(FileOrigin.key(of: file), "vid00000002|video|best|plain")
            XCTAssertFalse(FileManager.default.fileExists(atPath: manager.workingDirectory(for: item.id).path))
            XCTAssertEqual(manager.activeCount, 0)
            XCTAssertTrue(manager.hasClearableItems)
            manager.clearFinished()
            XCTAssertTrue(manager.items.isEmpty)
        }
    }

    func testFailureShowsTheDownloaderErrorAndCanBeRetried() async throws {
        let fake = try tool("yt-dlp", #"""
        echo "WARNING: ignored" >&2
        echo "ERROR: [youtube] vid00000002: Video unavailable" >&2
        exit 1
        """#)
        let manager = await MainActor.run {
            let manager = makeManager(fake)
            XCTAssertNil(add("https://youtu.be/vid00000002", to: manager))
            return manager
        }
        try await settled(manager) { manager in
            let item = try XCTUnwrap(manager.items.first)
            XCTAssertEqual(item.state, .failed(UserMessage("İndirme başarısız: %@", detail: "[youtube] vid00000002: Video unavailable")))
            XCTAssertNil(item.file)
            manager.retry(item.id)
            XCTAssertTrue(manager.items[0].isActive)
        }
    }

    func testCancelStopsTheProcessAndQueuedItemsNeverStart() async throws {
        let marker = directory.appendingPathComponent("started")
        // Leave the partial files a real download has on disk when it is stopped.
        let fake = try tool("yt-dlp", #"""
        while [ $# -gt 0 ]; do case "$1" in --paths) shift; work="$1";; esac; shift; done
        echo x >> '\#(marker.path)'
        printf '%s' "$work" > '\#(directory.path)/working-path'
        touch "$work/Uzun video.f137.mp4.part" "$work/Uzun video.f137.mp4.ytdl"
        echo 'BARLET-META|18|Uzun video'
        exec sleep 30
        """#)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let unrelated = ["notlar.part", "Uzun video.mp4.part", "Uzun video.mp4"]
        for name in unrelated { try Data().write(to: destination.appendingPathComponent(name)) }
        let manager = await MainActor.run {
            let manager = makeManager(fake, maxConcurrent: 1)
            XCTAssertNil(add("https://youtu.be/aaaaaaaaaaa", to: manager, kind: .video))
            XCTAssertNil(add("https://youtu.be/bbbbbbbbbbb", to: manager, kind: .video))
            XCTAssertEqual(manager.items.map(\.state), [.queued, .running])
            return manager
        }
        try await wait(manager) { $0.items.last?.title == "Uzun video" }
        await MainActor.run { manager.cancelAll() }
        try await wait(manager) { $0.activeCount == 0 }
        try await MainActor.run {
            XCTAssertEqual(manager.items.map(\.state), [.cancelled, .cancelled])
            XCTAssertEqual(try String(contentsOf: marker, encoding: .utf8), "x\n")
            // The working folder with the partial files is gone; the user's folder,
            // including files that merely look like partial downloads, is untouched.
            let working = try String(contentsOf: self.directory.appendingPathComponent("working-path"), encoding: .utf8)
            XCTAssertEqual(working, manager.workingDirectory(for: manager.items[1].id).path)
            XCTAssertFalse(FileManager.default.fileExists(atPath: working))
            XCTAssertEqual(self.names(in: self.destination), unrelated.sorted())
            manager.remove(manager.items[0].id)
            XCTAssertEqual(manager.items.count, 1)
        }
    }

    func testInvalidLinksAndMissingToolsAreReportedWithoutStartingAnything() async throws {
        let fake = try tool("yt-dlp", "exit 0")
        await MainActor.run {
            var tools = MediaTools()
            let manager = MediaDownloadManager(workingRoot: workingRoot, locateTools: { tools })
            XCTAssertEqual(add("https://vimeo.com/123456", to: manager)?.key, "Bu geçerli bir YouTube bağlantısı değil.")
            XCTAssertNotNil(add("https://youtu.be/vid00000002", to: manager))
            XCTAssertTrue(manager.items.isEmpty)
            // Installing the tool later is picked up without restarting the app.
            tools = MediaTools(ytDlp: fake, ffmpeg: nil)
            manager.refreshTools()
            XCTAssertEqual(manager.tools.ytDlp, fake)

            XCTAssertEqual(MediaTools.locate(in: [self.directory.path]), MediaTools(ytDlp: fake, ffmpeg: nil))
            XCTAssertEqual(MediaTools.locate(in: ["/nonexistent-barlet-tools"]), MediaTools())
            XCTAssertEqual(DownloadsView.clock(65), "1:05")
            XCTAssertEqual(DownloadsView.clock(3725), "1:02:05")
        }
    }

    /// Only the best quality comes in formats that QuickTime cannot open, and only when ffmpeg can put it together.
    @MainActor func testOnlyTheBestQualityCarriesAHint() throws {
        _ = NSApplication.shared
        let defaults = try XCTUnwrap(UserDefaults(suiteName: directory.appendingPathComponent("settings").path)), fake = try tool("yt-dlp", "exit 0")
        func height(_ kind: MediaKind, _ quality: VideoQuality, ffmpeg: URL?) -> CGFloat {
            let manager = MediaDownloadManager(workingRoot: workingRoot, locateTools: { MediaTools(ytDlp: fake, ffmpeg: ffmpeg) })
            let model = AppModel(defaults: defaults, downloads: manager)
            model.update { $0.downloadKind = kind; $0.videoQuality = quality }
            return NSHostingView(rootView: DownloadsView(model: model, downloads: manager).frame(width: 712)).fittingSize.height
        }
        XCTAssertGreaterThan(height(.video, .best, ffmpeg: fake), height(.video, .p1080, ffmpeg: fake))
        XCTAssertEqual(height(.audio, .best, ffmpeg: fake), height(.audio, .p1080, ffmpeg: fake))
        XCTAssertEqual(height(.video, .best, ffmpeg: nil), height(.video, .p1080, ffmpeg: nil))
    }

    // MARK: Names, existing files and the origin mark

    func testAnExistingFileWithTheSameNameIsNeitherSkippedOverNorTouched() async throws {
        // Every video is called "Ortak" by this stand-in.
        let fake = try playlistTool(title: "Ortak")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let mine = destination.appendingPathComponent("Ortak.mp3")
        try Data("the user's own file".utf8).write(to: mine)
        let before = try FileManager.default.attributesOfItem(atPath: mine.path)[.modificationDate] as? Date
        let manager = await MainActor.run { () -> MediaDownloadManager in
            let manager = makeManager(fake, maxConcurrent: 1)
            XCTAssertNil(add("https://youtu.be/aaaaaaaaaaa", to: manager))
            XCTAssertNil(add("https://youtu.be/bbbbbbbbbbb", to: manager))
            return manager
        }
        try await settled(manager) { manager in
            XCTAssertEqual(manager.items.map(\.state), [.finished, .finished])
            // The user's file is byte for byte and date for date what it was, unmarked.
            XCTAssertEqual(try String(contentsOf: mine, encoding: .utf8), "the user's own file")
            XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: mine.path)[.modificationDate] as? Date, before)
            XCTAssertNil(FileOrigin.key(of: mine))
            // Both videos arrived, each under the next free name, each holding its own content.
            XCTAssertEqual(self.names(in: self.destination), ["Ortak 2.mp3", "Ortak 3.mp3", "Ortak.mp3"])
            XCTAssertEqual(try String(contentsOf: self.destination.appendingPathComponent("Ortak 2.mp3"), encoding: .utf8), "aaaaaaaaaaa")
            XCTAssertEqual(try String(contentsOf: self.destination.appendingPathComponent("Ortak 3.mp3"), encoding: .utf8), "bbbbbbbbbbb")
            XCTAssertEqual(manager.items.map { $0.file?.lastPathComponent }, ["Ortak 3.mp3", "Ortak 2.mp3"])
        }
    }

    func testAVideoAlreadyInTheFolderIsRecognisedByItsMarkEvenAfterRenaming() async throws {
        let fake = try playlistTool()
        let first = await MainActor.run { () -> MediaDownloadManager in
            let manager = makeManager(fake)
            XCTAssertNil(add("https://youtu.be/aaaaaaaaaaa", to: manager))
            return manager
        }
        try await settled(first) { _ in }
        // The user renames the file; the mark travels with it.
        let renamed = destination.appendingPathComponent("Benim adım.mp3")
        try FileManager.default.moveItem(at: destination.appendingPathComponent("T-aaaaaaaaaaa.mp3"), to: renamed)
        try FileManager.default.removeItem(at: directory.appendingPathComponent("order.txt"))

        let second = await MainActor.run { () -> MediaDownloadManager in
            let manager = makeManager(fake)
            XCTAssertNil(add("https://youtu.be/aaaaaaaaaaa", to: manager))
            return manager
        }
        try await settled(second) { manager in
            // Recognised before any process starts.
            XCTAssertFalse(FileManager.default.fileExists(atPath: self.directory.appendingPathComponent("order.txt").path))
            XCTAssertEqual(manager.items.map(\.state), [.finished])
            XCTAssertTrue(manager.items[0].alreadyPresent)
            XCTAssertEqual(manager.items[0].file?.lastPathComponent, "Benim adım.mp3")
            // The same video in another form is a different file and is fetched.
            XCTAssertNil(manager.enqueue("https://youtu.be/aaaaaaaaaaa", kind: .audio, quality: .best, audioFormat: .m4a, destination: self.destination))
        }
        try await settled(second) { manager in
            XCTAssertEqual(manager.items.map(\.state), [.finished, .finished])
            XCTAssertFalse(manager.items[0].alreadyPresent)
            XCTAssertEqual(self.names(in: self.destination), ["Benim adım.mp3", "T-aaaaaaaaaaa.mp3"])
            // The stand-in ran once, for the M4A request only.
            XCTAssertEqual(try String(contentsOf: self.directory.appendingPathComponent("order.txt"), encoding: .utf8), "aaaaaaaaaaa\n")
        }
    }

    /// Finder does not show a name that begins with a dot, so the download would seem to have vanished.
    func testATitleThatBeginsWithADotGivesAVisibleFile() async throws {
        for (name, wanted) in [("...Baby One More Time.mp4", "Baby One More Time.mp4"), (". . a.b.mkv", "a.b.mkv"), ("mp4.mp4", "mp4.mp4"),
                               ("....mp4", "vid00000001.mp4"), ("..webm", "vid00000001.webm"),
                               // What yt-dlp makes of the titles "..." and "." when ffmpeg merges or converts.
                               ("....mkv.mkv", "vid00000001.mkv"), ("..webm.mp3", "vid00000001.mp3")] {
            let file = directory.appendingPathComponent(name)
            try Data().write(to: file)
            let final = try await withCheckedThrowingContinuation { continuation in
                DownloadMover().move(file, to: destination, key: "vid00000001|video|best") { continuation.resume(with: $0) }
            }
            XCTAssertEqual(final.lastPathComponent, wanted)
        }
        try FileManager.default.removeItem(at: destination)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        // An earlier version left this one hidden: that is no reason not to fetch it again.
        let hidden = destination.appendingPathComponent(".38 Special.mp3")
        try Data().write(to: hidden)
        FileOrigin.mark(hidden, key: "aaaaaaaaaaa|audio|mp3|plain")
        let fake = try playlistTool(title: ".38 Special")
        let manager = await MainActor.run { () -> MediaDownloadManager in
            let manager = makeManager(fake)
            XCTAssertNil(add("https://youtu.be/aaaaaaaaaaa", to: manager))
            return manager
        }
        try await settled(manager) { manager in
            XCTAssertFalse(manager.items[0].alreadyPresent)
            XCTAssertEqual(manager.items[0].file?.lastPathComponent, "38 Special.mp3")
            XCTAssertEqual(self.names(in: self.destination), [".38 Special.mp3", "38 Special.mp3"])
        }
    }

    func testOriginMarkRoundTripsAndUnmarkedFilesHaveNone() throws {
        let file = directory.appendingPathComponent("dosya.mp3")
        try Data().write(to: file)
        XCTAssertNil(FileOrigin.key(of: file))
        FileOrigin.mark(file, key: "abc|audio|mp3")
        XCTAssertEqual(FileOrigin.key(of: file), "abc|audio|mp3")
        // Unmarked files are left out; of two files with one mark, the first name is taken.
        try Data().write(to: directory.appendingPathComponent("başka.mp3"))
        let twin = directory.appendingPathComponent("a.mp3")
        try Data().write(to: twin)
        FileOrigin.mark(twin, key: "abc|audio|mp3")
        XCTAssertEqual(FileOrigin.files(in: directory).mapValues(\.lastPathComponent), ["abc|audio|mp3": "a.mp3"])
        XCTAssertTrue(FileOrigin.files(in: directory.appendingPathComponent("yok")).isEmpty)
        XCTAssertNil(FileOrigin.key(of: directory.appendingPathComponent("yok.mp3")))
    }

    func testAReportedPathOutsideTheWorkingFolderIsNotMoved() async throws {
        let outside = directory.appendingPathComponent("dışarıda.mp3")
        try Data("not ours".utf8).write(to: outside)
        // The stand-in claims a file elsewhere; the real result is in the working folder.
        let fake = try tool("yt-dlp", #"""
        while [ $# -gt 0 ]; do case "$1" in --paths) shift; work="$1";; esac; shift; done
        printf 'real' > "$work/Gerçek.mp3"
        echo 'BARLET-FILE|\#(outside.path)'
        """#)
        let manager = await MainActor.run { () -> MediaDownloadManager in
            let manager = makeManager(fake)
            XCTAssertNil(add("https://youtu.be/aaaaaaaaaaa", to: manager))
            return manager
        }
        try await settled(manager) { manager in
            XCTAssertEqual(manager.items.map(\.state), [.finished])
            XCTAssertEqual(manager.items[0].file?.lastPathComponent, "Gerçek.mp3")
            XCTAssertEqual(self.names(in: self.destination), ["Gerçek.mp3"])
            XCTAssertEqual(try String(contentsOf: outside, encoding: .utf8), "not ours")
        }

        // A run that reports success but leaves nothing behind is a failure, not "done".
        let empty = try tool("yt-dlp-empty", "exit 0")
        let second = await MainActor.run { () -> MediaDownloadManager in
            let manager = makeManager(empty)
            XCTAssertNil(add("https://youtu.be/bbbbbbbbbbb", to: manager))
            return manager
        }
        try await settled(second) { manager in
            XCTAssertEqual(manager.items[0].state, .failed(UserMessage("İndirilen dosya bulunamadı.")))
        }
    }

    // MARK: Delivery

    /// Holds a delivery in the middle of its copy, as a slow disk would.
    private final class Gate: @unchecked Sendable {
        let entered = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        func pass() { entered.signal(); release.wait() }
    }

    @MainActor private func makeManager(_ ytDlp: URL, maxConcurrent: Int = 3, mover: DownloadMover) -> MediaDownloadManager {
        MediaDownloadManager(maxConcurrent: maxConcurrent, workingRoot: workingRoot, mover: mover,
                             locateTools: { MediaTools(ytDlp: ytDlp, ffmpeg: nil) })
    }

    func testACopyToAnotherVolumeLeavesTheMainThreadFreeAndKeepsItsSlot() async throws {
        let fake = try playlistTool(), gate = Gate()
        let mover = DownloadMover(isSameVolume: { _, _ in false }, copy: { from, to in
            XCTAssertFalse(Thread.isMainThread)
            gate.pass()
            try FileManager.default.copyItem(at: from, to: to)
        })
        let manager = await MainActor.run { () -> MediaDownloadManager in
            let manager = makeManager(fake, maxConcurrent: 1, mover: mover)
            XCTAssertNil(add("https://youtu.be/aaaaaaaaaaa", to: manager))
            XCTAssertNil(add("https://youtu.be/bbbbbbbbbbb", to: manager))
            return manager
        }
        try await wait(manager) { $0.items[1].isDelivering }
        await MainActor.run {
            XCTAssertEqual(gate.entered.wait(timeout: .now() + 10), .success)
            XCTAssertEqual(manager.items.map(\.state), [.queued, .processing])
            XCTAssertEqual(manager.activeCount, 2)
            // Nothing visible stands in the folder before it is complete.
            XCTAssertEqual(self.names(in: self.destination).filter { !$0.hasPrefix(".") }, [])
            XCTAssertEqual(add("https://youtu.be/aaaaaaaaaaa", to: manager)?.key, "Bu bağlantı zaten indiriliyor.")
            // The file is already complete, so cancelling neither loses it nor frees its slot.
            manager.cancel(manager.items[1].id)
            manager.cancelAll()
            XCTAssertEqual(manager.items.map(\.state), [.cancelled, .processing])
            manager.discardStaleWorkingFiles()
            manager.retry(manager.items[0].id)
            XCTAssertEqual(manager.items.map(\.state), [.queued, .processing])
        }
        gate.release.signal(); gate.release.signal()
        try await settled(manager) { manager in
            XCTAssertEqual(manager.items.map(\.state), [.finished, .finished])
            XCTAssertFalse(manager.items.contains { $0.isDelivering })
            XCTAssertEqual(self.names(in: self.destination), ["T-aaaaaaaaaaa.mp3", "T-bbbbbbbbbbb.mp3"])
            let file = try XCTUnwrap(manager.items[1].file)
            XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "aaaaaaaaaaa")
            XCTAssertEqual(FileOrigin.key(of: file), "aaaaaaaaaaa|audio|mp3|plain")
            XCTAssertEqual(self.names(in: self.workingRoot), [])
        }
    }

    func testQuittingDuringACopyLeavesNothingInTheFolder() async throws {
        let fake = try playlistTool(), gate = Gate()
        let mover = DownloadMover(isSameVolume: { _, _ in false }, copy: { from, to in
            try FileManager.default.copyItem(at: from, to: to)
            gate.pass()
        })
        let manager = await MainActor.run { () -> MediaDownloadManager in
            let manager = makeManager(fake, mover: mover)
            // The second one waits for the first to be copied.
            for id in ["aaaaaaaaaaa", "bbbbbbbbbbb"] { XCTAssertNil(add("https://youtu.be/\(id)", to: manager)) }
            return manager
        }
        try await wait(manager) { $0.items.allSatisfy(\.isDelivering) }
        await MainActor.run {
            XCTAssertEqual(gate.entered.wait(timeout: .now() + 10), .success)
            XCTAssertEqual(self.names(in: self.destination).count, 1)
            manager.stop()
            // The process may end right here.
            XCTAssertFalse(FileManager.default.fileExists(atPath: self.destination.path))
        }
        gate.release.signal()
        try await settled(manager) { manager in
            XCTAssertTrue(manager.items.allSatisfy(\.isFailed))
            XCTAssertFalse(FileManager.default.fileExists(atPath: self.destination.path))
        }
    }

    func testAFailedCopyIsReportedAndCleanedUpAndKeepsTheDownload() async throws {
        let fake = try playlistTool()
        let mover = DownloadMover(isSameVolume: { _, _ in false }, copy: { _, to in
            try Data("half".utf8).write(to: to)
            throw CocoaError(.fileWriteOutOfSpace)
        })
        let manager = await MainActor.run { () -> MediaDownloadManager in
            let manager = makeManager(fake, mover: mover)
            XCTAssertNil(add("https://youtu.be/aaaaaaaaaaa", to: manager))
            return manager
        }
        try await settled(manager) { manager in
            XCTAssertEqual(manager.items[0].state, .failed(UserMessage("Dosya kayıt klasörüne taşınamadı: %@",
                                                                       detail: CocoaError(.fileWriteOutOfSpace).localizedDescription)))
            XCTAssertNil(manager.items[0].file)
            XCTAssertEqual(self.names(in: self.destination), [])
            XCTAssertEqual(self.names(in: manager.workingDirectory(for: manager.items[0].id)), ["T-aaaaaaaaaaa.mp3"])
        }
    }

    /// A name that is taken is never reused: the newcomer gets a number.
    func testDeliveredFilesTakeAFreeName() async throws {
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        for name in ["Şarkı.mp3", "Şarkı 2.mp3", "Dosya", "a.b.mp4"] {
            try Data("mine".utf8).write(to: destination.appendingPathComponent(name))
        }
        for (sameVolume, expected) in [(true, ["Yeni.mp3", "Şarkı 3.mp3", "Dosya 2", "a.b 2.mp4"]),
                                       (false, ["Yeni 2.mp3", "Şarkı 4.mp3", "Dosya 3", "a.b 3.mp4"])] {
            let mover = DownloadMover(isSameVolume: { _, _ in sameVolume })
            for (name, wanted) in zip(["Yeni.mp3", "Şarkı.mp3", "Dosya", "a.b.mp4"], expected) {
                let file = directory.appendingPathComponent(name)
                try Data("new".utf8).write(to: file)
                let final = try await withCheckedThrowingContinuation { continuation in
                    mover.move(file, to: destination, key: "k") { continuation.resume(with: $0) }
                }
                XCTAssertEqual(final.lastPathComponent, wanted)
                XCTAssertEqual(FileOrigin.key(of: final), "k")
            }
        }
        XCTAssertEqual(names(in: destination).count, 12)
        XCTAssertEqual(try String(contentsOf: destination.appendingPathComponent("Şarkı.mp3"), encoding: .utf8), "mine")
    }

    // MARK: Queue behaviour

    func testCancelPressedAfterTheDownloadSucceededStillDeliversTheFile() async throws {
        let go = directory.appendingPathComponent("go"), order = directory.appendingPathComponent("order.txt")
        let fake = try playlistTool(failing: "while [ ! -e '\(go.path)' ]; do sleep 0.05; done")
        let manager = await MainActor.run { () -> MediaDownloadManager in
            let manager = makeManager(fake)
            XCTAssertNil(add("https://youtu.be/aaaaaaaaaaa", to: manager))
            return manager
        }
        try await wait(manager) { _ in FileManager.default.fileExists(atPath: order.path) }
        try await MainActor.run {
            try Data().write(to: go)
            // The process has exited successfully; its result is still waiting for the main queue.
            Thread.sleep(forTimeInterval: 2.5)
            manager.cancel(manager.items[0].id)
        }
        try await settled(manager) { manager in
            XCTAssertEqual(manager.items.map(\.state), [.finished])
            XCTAssertEqual(self.names(in: self.destination), ["T-aaaaaaaaaaa.mp3"])
        }
    }

    func testRetryFailedLeavesCancelledDownloadsAloneAndClearingKeepsFailures() async throws {
        let fake = try tool("yt-dlp", #"""
        for a in "$@"; do link="$a"; done
        case "$link" in *bbbbbbbbbbb) echo 'ERROR: [youtube] b: Video unavailable' >&2; exit 1;; esac
        exec sleep 30
        """#)
        let manager = await MainActor.run { () -> MediaDownloadManager in
            let manager = makeManager(fake)
            XCTAssertNil(add("https://youtu.be/aaaaaaaaaaa", to: manager))
            XCTAssertNil(add("https://youtu.be/bbbbbbbbbbb", to: manager))
            return manager
        }
        try await wait(manager) { $0.failedCount == 1 }
        await MainActor.run { manager.cancel(manager.items[1].id) }
        try await wait(manager) { $0.activeCount == 0 }
        await MainActor.run {
            XCTAssertTrue(manager.items[0].isFailed)
            XCTAssertEqual(manager.items[1].state, .cancelled)
            let failedWork = manager.workingDirectory(for: manager.items[0].id)
            XCTAssertTrue(FileManager.default.fileExists(atPath: failedWork.path))

            // What the user stopped on purpose stays stopped.
            manager.retryFailed()
            XCTAssertTrue(manager.items[0].isActive)
            XCTAssertEqual(manager.items[1].state, .cancelled)
        }
        try await wait(manager) { $0.activeCount == 0 }
        await MainActor.run {
            // Tidying up removes what is done or abandoned, not what can still be retried.
            let failed = manager.items[0].id
            manager.clearFinished()
            XCTAssertEqual(manager.items.map(\.id), [failed])
            XCTAssertTrue(FileManager.default.fileExists(atPath: manager.workingDirectory(for: failed).path))
            XCTAssertFalse(manager.hasClearableItems)
            manager.remove(failed)
            XCTAssertTrue(manager.items.isEmpty)
            XCTAssertFalse(FileManager.default.fileExists(atPath: manager.workingDirectory(for: failed).path))
        }
    }

    func testTransientFailuresAreRetriedOnceAndPermanentOnesAreNot() async throws {
        // The first attempt of every video fails with a server error; the second works.
        let flaky = try playlistTool(entries: "echo 'BARLET-ENTRY|vid00000001|a'\necho 'BARLET-ENTRY|vid00000002|b'", failing: #"""
        if [ ! -e '\#(directory.path)'/seen-$id ]; then : > '\#(directory.path)'/seen-$id; echo "ERROR: unable to download video data: HTTP Error 503: Service Unavailable" >&2; exit 1; fi
        """#)
        let manager = await MainActor.run { () -> MediaDownloadManager in
            let manager = makeManager(flaky)
            XCTAssertNil(add("https://www.youtube.com/playlist?list=PLtestlist0001", to: manager))
            return manager
        }
        try await wait(manager, seconds: 30) { $0.lookups.isEmpty && $0.items.count == 2 && $0.activeCount == 0 }
        await MainActor.run {
            XCTAssertEqual(manager.items.map(\.state), [.finished, .finished])
            for permanent in ["[youtube] x: Video unavailable", "[youtube] x: This video is unavailable",
                              "[youtube] x: Video unavailable. This video is not available",
                              "[youtube] x: Private video. Sign in if you've been granted access",
                              "[youtube:tab] PLx: The playlist does not exist."] {
                XCTAssertTrue(MediaDownloadManager.isPermanentFailure(permanent), permanent)
            }
            // A struggling server or connection is not a missing video.
            for transient in ["unable to download video data: HTTP Error 503: Service Unavailable",
                              "unable to download video data: timed out", "HTTP Error 500: Internal Server Error",
                              "[Errno 28] No space left on device"] {
                XCTAssertFalse(MediaDownloadManager.isPermanentFailure(transient), transient)
            }
            XCTAssertFalse(MediaDownloadManager.isPermanentFailure(nil))
        }

        // A stubborn failure stops after the second attempt and can be retried by hand.
        let always = try tool("yt-dlp-always", "echo x >> '\(directory.path)/attempts'\necho 'ERROR: HTTP Error 503: Service Unavailable' >&2\nexit 1")
        let second = await MainActor.run { () -> MediaDownloadManager in
            let manager = makeManager(always)
            XCTAssertNil(add("https://youtu.be/vid00000002", to: manager))
            return manager
        }
        try await settled(second) { manager in
            XCTAssertTrue(manager.items[0].isFailed)
            XCTAssertEqual(manager.failedCount, 1)
            XCTAssertEqual(try String(contentsOf: self.directory.appendingPathComponent("attempts"), encoding: .utf8), "x\nx\n")
            manager.retryFailed()
            XCTAssertTrue(manager.items[0].isActive)
        }
    }

    func testStaleWorkingFoldersAreSweptButLiveOnesAreKept() async throws {
        let stale = workingRoot.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: stale, withIntermediateDirectories: true)
        try Data("leftover".utf8).write(to: stale.appendingPathComponent("eski.mp4.part"))
        let fake = try tool("yt-dlp", "echo 'ERROR: [youtube] a: Video unavailable' >&2\nexit 1")
        let manager = await MainActor.run { () -> MediaDownloadManager in
            let manager = makeManager(fake)
            XCTAssertNil(add("https://youtu.be/aaaaaaaaaaa", to: manager))
            return manager
        }
        try await settled(manager) { manager in
            let live = manager.workingDirectory(for: manager.items[0].id)
            XCTAssertTrue(FileManager.default.fileExists(atPath: live.path))
            manager.discardStaleWorkingFiles()
            XCTAssertFalse(FileManager.default.fileExists(atPath: stale.path))
            // The failed row is still in the list and may be resumed.
            XCTAssertTrue(FileManager.default.fileExists(atPath: live.path))
        }
        // A manager whose working root does not exist yet has nothing to do.
        await MainActor.run {
            MediaDownloadManager(workingRoot: directory.appendingPathComponent("yok"), locateTools: { MediaTools() }).discardStaleWorkingFiles()
        }
    }

    // MARK: Playlists

    func testPlaylistBecomesOneDownloadPerVideoInItsOwnFolder() async throws {
        var lines = ""
        for index in 1...12 {
            let id = String(format: "vid%08d", index)
            lines += "echo 'BARLET-LIST|12|Yaz: Akşam/Sabah $HOME'\necho 'BARLET-ENTRY|\(id)|Şarkı \(index)'\n"
        }
        // A repeated entry and a malformed one must not create extra downloads.
        lines += "echo 'BARLET-ENTRY|vid00000003|Şarkı 3 yine'\necho 'BARLET-ENTRY|--bad|x'\n"
        let fake = try playlistTool(entries: lines)
        let manager = await MainActor.run { () -> MediaDownloadManager in
            let manager = makeManager(fake, maxConcurrent: 1)
            let link = "https://www.youtube.com/watch?v=vid00000005&list=PLtestlist0001"
            XCTAssertNil(add(link, to: manager, wholePlaylist: true))
            XCTAssertEqual(manager.lookups.count, 1)
            XCTAssertEqual(manager.activeCount, 1)
            XCTAssertEqual(add(link, to: manager, wholePlaylist: true)?.key, "Bu bağlantı zaten indiriliyor.")
            // The same list as video is another request and is listed as well.
            XCTAssertNil(add(link, to: manager, kind: .video, wholePlaylist: true))
            XCTAssertEqual(manager.lookups.count, 2)
            manager.cancel(manager.lookups[0].id)
            return manager
        }
        try await wait(manager, seconds: 30) { $0.lookups.isEmpty && $0.items.count == 12 && $0.activeCount == 0 }
        try await MainActor.run {
            XCTAssertEqual(manager.finishedCount, 12)
            XCTAssertEqual(manager.failedCount, 0)
            XCTAssertNil(manager.notice)
            XCTAssertEqual(manager.items.map(\.title), (1...12).map { "Şarkı \($0)" })
            XCTAssertTrue(manager.items.allSatisfy { $0.playlistTitle == "Yaz: Akşam/Sabah $HOME" })
            // The folder is named literally; nothing in the title is expanded or followed.
            XCTAssertEqual(self.names(in: self.destination), ["Yaz- Akşam-Sabah $HOME"])
            let folder = self.destination.appendingPathComponent("Yaz- Akşam-Sabah $HOME")
            // Named after the title alone: no position, no identifier.
            XCTAssertEqual(self.names(in: folder), (1...12).map { String(format: "T-vid%08d.mp3", $0) })
            // With one slot the videos are fetched in playlist order.
            let order = try String(contentsOf: self.directory.appendingPathComponent("order.txt"), encoding: .utf8)
            XCTAssertEqual(order.split(separator: "\n").map(String.init), (1...12).map { String(format: "vid%08d", $0) })
            XCTAssertEqual(manager.items[4].file?.lastPathComponent, "T-vid00000005.mp3")
            XCTAssertEqual(manager.items.map(\.request.position), (1...12).map { PlaylistPosition(index: $0, count: 12) })
            // Finished downloads leave no working folder behind.
            XCTAssertEqual(self.names(in: self.workingRoot), [])
        }

        // Running the same list again fetches nothing: every video is recognised.
        try FileManager.default.removeItem(at: directory.appendingPathComponent("order.txt"))
        let again = await MainActor.run { () -> MediaDownloadManager in
            let manager = makeManager(fake)
            XCTAssertNil(add("https://www.youtube.com/playlist?list=PLtestlist0001", to: manager))
            return manager
        }
        try await wait(again, seconds: 30) { $0.lookups.isEmpty && $0.items.count == 12 && $0.activeCount == 0 }
        await MainActor.run {
            XCTAssertTrue(again.items.allSatisfy { $0.state == .finished && $0.alreadyPresent })
            XCTAssertFalse(FileManager.default.fileExists(atPath: self.directory.appendingPathComponent("order.txt").path))
            XCTAssertEqual(self.names(in: self.destination.appendingPathComponent("Yaz- Akşam-Sabah $HOME")).count, 12)
        }
    }

    private final class Listings: @unchecked Sendable {
        private let lock = NSLock()
        private var folders: [String] = []
        private var onMain = false
        var all: [String] { lock.withLock { folders } }
        var ranOnMain: Bool { lock.withLock { onMain } }
        func record(_ folder: URL) { lock.withLock { folders.append(folder.lastPathComponent); onMain = onMain || Thread.isMainThread } }
    }

    @MainActor private func makeManager(_ ytDlp: URL, maxConcurrent: Int = 3, markedFiles: @escaping @Sendable (URL) -> [String: URL]) -> MediaDownloadManager {
        MediaDownloadManager(maxConcurrent: maxConcurrent, workingRoot: workingRoot, markedFiles: markedFiles,
                             locateTools: { MediaTools(ytDlp: ytDlp, ffmpeg: nil) })
    }

    func testAPlaylistReadsItsFolderOnceAndAwayFromTheMainThread() async throws {
        let folder = destination.appendingPathComponent("PLtestlist0001")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var lines = ""
        for index in 1...100 {
            let id = String(format: "vid%08d", index)
            lines += "echo 'BARLET-ENTRY|\(id)|Şarkı \(index)'\n"
            // Two are missing: one was never saved, one is replaced after the folder was read.
            guard index != 40 else { continue }
            let file = folder.appendingPathComponent("\(id).mp3")
            try Data(id.utf8).write(to: file)
            FileOrigin.mark(file, key: "\(id)|audio|mp3|plain")
        }
        let fake = try playlistTool(entries: lines), listings = Listings()
        let manager = await MainActor.run { () -> MediaDownloadManager in
            let manager = makeManager(fake, markedFiles: { folder in
                listings.record(folder)
                let files = FileOrigin.files(in: folder)
                try? FileManager.default.removeItem(at: folder.appendingPathComponent("vid00000070.mp3"))
                return files
            })
            XCTAssertNil(add("https://www.youtube.com/playlist?list=PLtestlist0001", to: manager))
            return manager
        }
        try await wait(manager, seconds: 30) { $0.lookups.isEmpty && $0.items.count == 100 && $0.activeCount == 0 }
        try await MainActor.run {
            XCTAssertEqual(listings.all, ["PLtestlist0001"])
            XCTAssertFalse(listings.ranOnMain)
            XCTAssertEqual(manager.finishedCount, 100)
            XCTAssertEqual(manager.items.indices.filter { !manager.items[$0].alreadyPresent }, [39, 69])
            XCTAssertEqual(manager.items[0].file?.lastPathComponent, "vid00000001.mp3")
            let fetched = try String(contentsOf: self.directory.appendingPathComponent("order.txt"), encoding: .utf8)
            XCTAssertEqual(Set(fetched.split(separator: "\n").map(String.init)), ["vid00000040", "vid00000070"])
        }
    }

    func testASingleDownloadReadsItsFolderAwayFromTheMainThread() async throws {
        let fake = try playlistTool(), gate = Gate(), listings = Listings()
        let manager = await MainActor.run { () -> MediaDownloadManager in
            let manager = makeManager(fake, maxConcurrent: 2, markedFiles: { folder in
                listings.record(folder)
                if !Thread.isMainThread { gate.pass() }
                return [:]
            })
            for id in ["aaaaaaaaaaa", "bbbbbbbbbbb", "ccccccccccc"] { XCTAssertNil(add("https://youtu.be/\(id)", to: manager)) }
            // While its folder is being read, a download has its slot, and the same video is not taken twice.
            XCTAssertEqual(manager.items.map(\.state), [.queued, .running, .running])
            XCTAssertEqual(add("https://youtu.be/aaaaaaaaaaa", to: manager)?.key, "Bu bağlantı zaten indiriliyor.")
            // Cancelling does not wait for a slow disk and makes room for the next one.
            manager.cancel(manager.items[2].id)
            XCTAssertEqual(manager.items.map(\.state), [.running, .running, .cancelled])
            return manager
        }
        for _ in 0..<3 { gate.release.signal() }
        try await settled(manager) { manager in
            XCTAssertFalse(listings.ranOnMain)
            XCTAssertEqual(manager.items.map(\.state), [.finished, .finished, .cancelled])
            XCTAssertEqual(self.names(in: self.destination), ["T-bbbbbbbbbbb.mp3", "T-ccccccccccc.mp3"])
        }
    }

    func testACancelledDownloadThatIsTriedAgainIsStartedOnce() async throws {
        let fake = try playlistTool(failing: "sleep 0.3"), gate = Gate()
        let manager = await MainActor.run { () -> MediaDownloadManager in
            let manager = makeManager(fake, markedFiles: { _ in
                if !Thread.isMainThread { gate.pass() }
                return [:]
            })
            XCTAssertNil(add("https://youtu.be/aaaaaaaaaaa", to: manager))
            // The folder is being read twice now.
            manager.cancel(manager.items[0].id); manager.retry(manager.items[0].id)
            return manager
        }
        for _ in 0..<2 { gate.release.signal() }
        try await settled(manager) { manager in
            XCTAssertEqual(manager.items.map(\.state), [.finished])
            XCTAssertEqual(try String(contentsOf: self.directory.appendingPathComponent("order.txt"), encoding: .utf8), "aaaaaaaaaaa\n")
        }
    }

    func testAVideoThatArrivesWhileItsListIsReadAgainIsNotFetchedTwice() async throws {
        let go = directory.appendingPathComponent("go")
        let fake = try playlistTool(entries: "echo 'BARLET-ENTRY|vid00000001|a'", failing: "while [ ! -e '\(go.path)' ]; do sleep 0.05; done")
        let gate = Gate(), listings = Listings()
        let manager = await MainActor.run { () -> MediaDownloadManager in
            let manager = makeManager(fake, markedFiles: { folder in
                listings.record(folder)
                let files = FileOrigin.files(in: folder)
                if listings.all.count == 2 { gate.pass() }
                return files
            })
            XCTAssertNil(add("https://www.youtube.com/playlist?list=PLtestlist0001", to: manager))
            return manager
        }
        try await wait(manager) { $0.items.count == 1 && $0.items[0].state == .running }
        await MainActor.run { XCTAssertNil(add("https://www.youtube.com/playlist?list=PLtestlist0001", to: manager)) }
        _ = await withCheckedContinuation { c in DispatchQueue.global().async { c.resume(returning: gate.entered.wait(timeout: .now() + 20)) } }
        try Data().write(to: go)
        try await wait(manager) { $0.items[0].state == .finished }
        gate.release.signal()
        try await wait(manager) { $0.lookups.isEmpty && $0.activeCount == 0 }
        await MainActor.run {
            XCTAssertEqual(self.names(in: self.destination.appendingPathComponent("PLtestlist0001")), ["T-vid00000001.mp3"])
            XCTAssertEqual(manager.items.filter(\.alreadyPresent).count, 1)
        }
    }

    func testAListCanBeCancelledWhileItsFolderIsBeingRead() async throws {
        let fake = try playlistTool(entries: "echo 'BARLET-ENTRY|vid00000001|a'"), gate = Gate()
        let manager = await MainActor.run { () -> MediaDownloadManager in
            let manager = makeManager(fake, markedFiles: { _ in gate.pass(); return [:] })
            XCTAssertNil(add("https://www.youtube.com/playlist?list=PLtestlist0001", to: manager))
            return manager
        }
        let entered = await withCheckedContinuation { continuation in
            DispatchQueue.global().async { continuation.resume(returning: gate.entered.wait(timeout: .now() + 20)) }
        }
        XCTAssertEqual(entered, .success)
        await MainActor.run {
            // Still shown and still counted until its videos take its place.
            XCTAssertEqual(manager.lookups.count, 1)
            XCTAssertEqual(manager.activeCount, 1)
            manager.cancelAll()
            XCTAssertTrue(manager.lookups.isEmpty)
        }
        gate.release.signal()
        try await Task.sleep(nanoseconds: 300_000_000)
        await MainActor.run { XCTAssertTrue(manager.items.isEmpty) }
    }

    func testAListThatBringsNothingLeavesNoFolderBehind() async throws {
        let folder = destination.appendingPathComponent("PLtestlist0001"), stuck = "exec sleep 30"
        @MainActor func start(_ behaviour: String, in target: URL? = nil) async throws -> MediaDownloadManager {
            let manager = makeManager(try playlistTool(entries: "echo 'BARLET-ENTRY|vid00000001|a'\necho 'BARLET-ENTRY|vid00000002|b'", failing: behaviour))
            XCTAssertNil(manager.enqueue("https://www.youtube.com/playlist?list=PLtestlist0001", kind: .audio, quality: .best, audioFormat: .mp3, destination: target ?? destination))
            try await wait(manager) { $0.items.count == 2 && (behaviour != stuck || $0.items.allSatisfy(\.isRunning)) }
            return manager
        }
        try await settled(start("echo 'ERROR: [youtube] a: Video unavailable' >&2; exit 1")) { manager in
            XCTAssertEqual(manager.failedCount, 2)
            XCTAssertEqual(self.names(in: self.destination), [])
        }
        // The same place as /private/var/…, a spelling that macOS shortens once a folder exists.
        let long = URL(fileURLWithPath: try XCTUnwrap(directory.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath)).appendingPathComponent("hedef")
        for target in [destination, long] {
            let cancelled = try await start(stuck, in: target)
            await MainActor.run {
                XCTAssertEqual(self.names(in: self.destination), ["PLtestlist0001"])
                cancelled.cancelAll()
            }
            try await settled(cancelled) { _ in XCTAssertEqual(self.names(in: self.destination), []) }
            let quit = try await start(stuck, in: target)
            await MainActor.run {
                quit.stop()
                // The process may end right here.
                XCTAssertEqual(self.names(in: self.destination), [])
            }
        }
        // What has arrived stays where it is, and so does an empty folder that was there before.
        try await settled(start("[ $id = vid00000001 ] || { echo 'ERROR: [youtube] b: Video unavailable' >&2; exit 1; }")) { _ in
            XCTAssertEqual(self.names(in: folder), ["T-vid00000001.mp3"])
        }
        try FileManager.default.removeItem(at: folder.appendingPathComponent("T-vid00000001.mp3"))
        let own = try await start(stuck)
        await MainActor.run { own.cancelAll() }
        try await settled(own) { _ in XCTAssertEqual(self.names(in: self.destination), ["PLtestlist0001"]) }
    }

    func testVideosOfOneListThatShareATitleAreAllKept() async throws {
        let fake = try playlistTool(entries: """
        echo 'BARLET-ENTRY|vid00000001|Aynı Başlık'
        echo 'BARLET-ENTRY|vid00000002|Farklı'
        echo 'BARLET-ENTRY|vid00000003|Aynı Başlık'
        """, title: "Ortak")
        let manager = await MainActor.run { () -> MediaDownloadManager in
            let manager = makeManager(fake)
            XCTAssertNil(add("https://www.youtube.com/playlist?list=PLtestlist0001", to: manager))
            return manager
        }
        try await wait(manager, seconds: 30) { $0.lookups.isEmpty && $0.items.count == 3 && $0.activeCount == 0 }
        try await MainActor.run {
            XCTAssertEqual(manager.finishedCount, 3)
            let folder = self.destination.appendingPathComponent("PLtestlist0001")
            XCTAssertEqual(self.names(in: folder), ["Ortak 2.mp3", "Ortak 3.mp3", "Ortak.mp3"])
            // Three files, three different videos: none replaced another.
            let contents = try self.names(in: folder).map { try String(contentsOf: folder.appendingPathComponent($0), encoding: .utf8) }
            XCTAssertEqual(Set(contents), ["vid00000001", "vid00000002", "vid00000003"])
        }
    }

    func testSingleVideoIsTakenFromAPlaylistLinkWhenTheWholeListIsNotWanted() async throws {
        let fake = try playlistTool(entries: "echo 'BARLET-ENTRY|vid00000001|x'")
        let manager = await MainActor.run { () -> MediaDownloadManager in
            let manager = makeManager(fake)
            XCTAssertNil(add("https://www.youtube.com/watch?v=vid00000005&list=PLtestlist0001", to: manager, wholePlaylist: false))
            XCTAssertTrue(manager.lookups.isEmpty)
            XCTAssertEqual(manager.items.count, 1)
            XCTAssertNil(manager.items[0].request.position)
            return manager
        }
        try await settled(manager) { manager in
            XCTAssertEqual(manager.items.map(\.state), [.finished])
            XCTAssertEqual(manager.items[0].file?.lastPathComponent, "T-vid00000005.mp3")
        }
    }

    func testEmptyAndUnreadablePlaylistsAreReported() async throws {
        let empty = try playlistTool()
        let manager = await MainActor.run { () -> MediaDownloadManager in
            let manager = makeManager(empty)
            XCTAssertNil(add("https://www.youtube.com/playlist?list=PLtestlist0001", to: manager, kind: .video))
            return manager
        }
        try await wait(manager) { $0.lookups.first?.failure != nil }
        await MainActor.run {
            XCTAssertEqual(manager.lookups[0].failure?.key, "Bu oynatma listesinde indirilebilir video bulunamadı.")
            XCTAssertTrue(manager.items.isEmpty)
            XCTAssertEqual(manager.activeCount, 0)
            manager.clearFinished()
            XCTAssertTrue(manager.lookups.isEmpty)
        }

        let broken = try tool("yt-dlp-broken", "echo 'ERROR: [youtube:tab] PLx: The playlist does not exist.' >&2\nexit 1")
        let second = await MainActor.run { () -> MediaDownloadManager in
            let manager = makeManager(broken)
            XCTAssertNil(add("https://www.youtube.com/playlist?list=PLtestlist0001", to: manager, kind: .video))
            return manager
        }
        try await wait(second) { $0.lookups.first?.failure != nil }
        await MainActor.run {
            XCTAssertEqual(second.lookups[0].failure, UserMessage("Oynatma listesi okunamadı: %@", detail: "[youtube:tab] PLx: The playlist does not exist."))
        }
    }

    func testLongListsAndRepeatedListsSayWhatHappened() async throws {
        // The list reports 800 videos but only the first ones are handed over.
        let long = try playlistTool(entries: """
        echo 'BARLET-LIST|800|Uzun liste'
        echo 'BARLET-ENTRY|vid00000001|a'
        echo 'BARLET-LIST|800|Uzun liste'
        echo 'BARLET-ENTRY|vid00000002|b'
        """, failing: "exec sleep 30")
        let manager = await MainActor.run { () -> MediaDownloadManager in
            let manager = makeManager(long)
            XCTAssertNil(add("https://www.youtube.com/playlist?list=PLtestlist0001", to: manager))
            return manager
        }
        try await wait(manager) { $0.lookups.isEmpty && $0.items.count == 2 }
        await MainActor.run {
            XCTAssertEqual(YtDlpCommand.playlistLimit, 500)
            XCTAssertEqual(manager.notice, UserMessage("Bu liste çok uzun; yalnızca ilk 500 video sıraya alındı (toplam %@).", detail: "800"))
            // Pasting the list again while all of it is still running adds nothing, and says so.
            XCTAssertNil(add("https://www.youtube.com/playlist?list=PLtestlist0001", to: manager))
            XCTAssertNil(manager.notice)
        }
        try await wait(manager) { $0.lookups.isEmpty }
        await MainActor.run {
            XCTAssertEqual(manager.items.count, 2)
            XCTAssertEqual(manager.notice, UserMessage("Bu bağlantı zaten indiriliyor."))
            manager.cancelAll()
        }
        try await wait(manager) { $0.activeCount == 0 }
    }
}
