import AppKit
import ConvertCore
import FanCore
import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import BStoeq
@testable import BStoeqCore

/// The pages of the settings window and the pieces of the menu bar, filled with made-up files, apps and temperatures.
/// make.sh puts this file into a copy of the project; it does not belong to the tests of the app.
@MainActor final class StagePictures: ToolboxTestCase {
    /// `home` in this folder plays the home folder.
    private var base: URL!
    private var suites: [String] = []

    override func setUp() async throws {
        try await super.setUp()
        base = try stageFolder()
        try FileManager.default.createDirectory(at: base.appendingPathComponent("home"), withIntermediateDirectories: true)
        SampleApps.folder = base.path
    }
    override func tearDown() async throws {
        for suite in suites { UserDefaults.standard.removePersistentDomain(forName: suite) }
        try await super.tearDown()
    }

    // MARK: Helpers

    private func language(_ look: Look) -> AppLanguage { look.turkish ? .turkish : .english }
    private func path(_ inside: String) -> String { base.appendingPathComponent(inside).path }
    private func dress(_ model: AppModel, _ look: Look) { model.update { $0.language = self.language(look); $0.appearance = look.dark ? "dark" : "light" } }

    /// An app with fresh settings that shows one page.
    private func model(_ page: String, _ look: Look, disk: DiskScanManager? = nil, downloads: MediaDownloadManager? = nil) throws -> AppModel {
        let suite = path("settings-" + UUID().uuidString); suites.append(suite)
        let model = AppModel(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)), downloads: downloads, disk: disk)
        model.selection = page; model.trusted = true; dress(model, look)
        return model
    }
    private func shoot(_ model: AppModel, height: CGFloat = 822, _ name: String, _ look: Look, settle: () async throws -> Void = {}) async throws {
        try await Camera.window(SettingsView(model: model), height: height, "window-" + name, look, settle: settle)
    }
    private func wait(_ what: String, until done: () -> Bool) async throws {
        for _ in 0..<1500 { if done() { return }; try await Task.sleep(nanoseconds: 20_000_000) }
        XCTFail("still waiting for \(what)")
    }

    /// A file of this size. Its space is only reserved, nothing is written.
    private func file(_ inside: String, _ size: Int, daysOld: Double = 0) throws {
        let url = base.appendingPathComponent(inside), day = Date().addingTimeInterval(-daysOld * 86_400)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url); defer { try? handle.close() }
        var space = fstore_t(fst_flags: UInt32(F_ALLOCATEALL), fst_posmode: F_PEOFPOSMODE, fst_offset: 0, fst_length: off_t(size), fst_bytesalloc: 0)
        XCTAssertNotEqual(fcntl(handle.fileDescriptor, F_PREALLOCATE, &space), -1, "The pictures need about 25 GB of free space for a moment.")
        try handle.truncate(atOffset: UInt64(size))
        try FileManager.default.setAttributes([.modificationDate: day, .creationDate: day], ofItemAtPath: url.path)
    }

    // MARK: Menu bar

    private func fillMenuBar(_ model: AppModel, _ look: Look) {
        let ids = SampleApps.all.map(\.id)
        model.owners = Set(ids)
        model.apps = ids.map { BarApp(id: $0, name: SampleApps.name($0, turkish: look.turkish), icon: SampleApps.icon($0), running: true) }
        model.update { preferences in
            for (place, id) in ids.enumerated() {
                preferences.assignments[id] = place < 4 ? .visible : place < 9 ? .hidden : .alwaysHidden
                preferences.names[id] = SampleApps.name(id, turkish: look.turkish)
            }
        }
        let system = "com.apple.controlcenter"
        let shown: [(id: String, name: String, own: String?)] = ids.prefix(4).map { ($0, SampleApps.name($0, turkish: look.turkish), nil) }
            + [(AppModel.bundleID, "BStoeq", nil), (AppModel.bundleID, "BStoeq", ClimateBar.identifier),
               (system, "Wi-Fi", "com.apple.menuextra.wifi"), (system, "Battery", "com.apple.menuextra.battery"), (system, "Clock", "com.apple.menuextra.clock")]
        model.menuLayout.items = shown.enumerated().map { place, item in
            MenuBarLayoutItem(id: "\(place)", bundleID: item.id, name: item.name, pid: 0, frame: CGRect(x: 900 + 30 * CGFloat(place), y: 0, width: 30, height: 24),
                              screenIndex: 0, systemIdentifier: item.own, movable: item.own == nil)
        }
    }
    func testMenu() async throws {
        for look in Look.all {
            let model = try model("menu", look); fillMenuBar(model, look)
            try await shoot(model, height: 846, "menu", look)
        }
    }
    func testPanel() async throws {
        for look in Look.all {
            let model = try model("menu", look); fillMenuBar(model, look); model.update { $0.revealMode = .bar }; model.expanded = true
            let panel = RevealPanelView(model: model).frame(maxWidth: .infinity, maxHeight: .infinity).preferredColorScheme(look.dark ? .dark : .light)
            try await Camera.piece(panel, NSSize(width: 260, height: 92), "panel", look)
        }
    }
    func testShortcuts() async throws {
        for look in Look.all { try await shoot(model("shortcuts", look), "shortcuts", look) }
    }

    // MARK: Files

    func testDisk() async throws {
        for look in Look.all {
            let projects = look.text("Projects", "Projeler"), game = look.text("Game", "Oyun"), assets = look.text("Assets.zip", "Kaynaklar.zip")
            let root = look.text("home/Sample", "home/Örnek")
            for (name, size) in [(look.text("Movies/Holiday 2026.mov", "Filmler/Tatil 2026.mov"), 11_200_000_000), (look.text("Movies/Birthday.mp4", "Filmler/Doğum günü.mp4"), 680_000_000),
                                 ("\(projects)/\(game)/build/output.bin", 1_300_000_000), ("\(projects)/\(game)/\(assets)", 240_000_000),
                                 ("\(projects)/\(game)/" + look.text("Music.wav", "Müzik.wav"), 92_000_000), ("\(projects)/\(game)/" + look.text("Notes.md", "Notlar.md"), 8_000),
                                 ("\(projects)/" + look.text("Website/images.tar", "Web sitesi/images.tar"), 310_000_000), ("\(projects)/" + look.text("Slides.pdf", "Sunum.pdf"), 48_000_000),
                                 (look.text("Music/Album.flac", "Müzik/Album.flac"), 420_000_000), (look.text("Documents/Thesis.pdf", "Belgeler/Tez.pdf"), 36_000_000),
                                 (look.text("Reading list.txt", "Okunacaklar.txt"), 9_000)] { try file("\(root)/\(name)", size) }
            defer { try? FileManager.default.removeItem(atPath: path(root)) }
            let disk = DiskScanManager(home: path("home"), ownBundle: nil, mountPoints: { [] }, moveToTrash: { _ in }), model = try model("disk", look, disk: disk)
            model.update { $0.diskLayout = .columns }
            func ready() async throws { try await wait("the disk page") { disk.phase == .finished && !disk.loading } }
            func row(_ name: String) throws -> DiskRow { try XCTUnwrap(disk.rows.first { $0.name == name }) }
            disk.scan(DiskTarget(path: path(root), name: look.text("Sample", "Örnek"), kind: .folder)); try await ready()
            disk.open(try row(projects)); try await ready()
            disk.open(try row(game)); try await ready()
            disk.toggle(try row(assets))
            try await shoot(model, "disk", look)
        }
    }
    func testDuplicates() async throws {
        for look in Look.all {
            let root = look.text("home/Copies", "home/Kopyalar"), film = look.text("Holiday 2026", "Tatil 2026"), photo = look.text("Beach", "Sahil"), bill = look.text("Invoice March", "Fatura Mart")
            let desktop = look.text("Desktop", "Masaüstü"), downloads = look.text("Downloads", "İndirilenler")
            for (name, size, days) in [(look.text("Movies", "Filmler") + "/\(film).mov", 1_240_000_000, 90.0), ("\(desktop)/\(film)" + look.text(" copy", " kopyası") + ".mov", 1_240_000_000, 12),
                                       (look.text("Pictures", "Fotoğraflar") + "/\(photo).heic", 6_300_000, 200), ("\(downloads)/\(photo) (1).heic", 6_300_000, 30), ("\(desktop)/\(photo) 2.heic", 6_300_000, 8),
                                       (look.text("Documents", "Belgeler") + "/\(bill).pdf", 2_100_000, 280), ("\(downloads)/\(bill) (2).pdf", 2_100_000, 270)] { try file("\(root)/\(name)", size, daysOld: days) }
            defer { try? FileManager.default.removeItem(atPath: path(root)) }
            let model = try model("duplicates", look), finder = DuplicateFinderManager(home: path("home"), ownBundle: nil, mountPoints: { [] }, moveToTrash: { _ in })
            model.duplicates = finder; finder.scan(path(root)); try await wait("the duplicates") { finder.phase == .ready }; finder.selectAllButOldest()
            try await shoot(model, "duplicates", look)
        }
    }
    func testUninstall() async throws {
        for (place, app) in SampleApps.all.prefix(8).enumerated() {
            let bundle = "Applications/\(app.english).app"
            let info = ["CFBundleIdentifier": app.id, "CFBundleName": app.english, "CFBundleExecutable": "main", "CFBundleShortVersionString": "\(place + 1).\(place * 7 % 10)", "CFBundlePackageType": "APPL"]
            try file("\(bundle)/Contents/MacOS/main", 41_000_000 + place * 27_300_000)
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: base.appendingPathComponent("\(bundle)/Contents/Info.plist"))
            NSWorkspace.shared.setIcon(SampleApps.icon(app.id), forFile: path(bundle))
        }
        let id = "com.example.notebook"
        for (name, size) in [("Application Support/\(id)/Library.db", 312_000_000), ("Caches/\(id)/thumbnails.bin", 148_000_000), ("Preferences/\(id).plist", 24_000),
                             ("Saved Application State/\(id).savedState/window.data", 96_000), ("HTTPStorages/\(id)/data.db", 1_300_000), ("Logs/\(id)/today.log", 420_000),
                             ("Application Support/Notebook/Templates.bin", 5_200_000)] { try file("home/Library/\(name)", size) }
        for look in Look.all {
            let model = try model("uninstall", look), manager = AppUninstallManager(home: path("home"), applicationsRoot: path("Applications"), moveToTrash: { _ in })
            model.uninstaller = manager; manager.refresh(); try await wait("the list of apps") { manager.phase == .list }
            manager.inspect(try XCTUnwrap(manager.apps.first { $0.bundleIdentifier == id })); try await wait("the data of the app") { manager.phase == .review }
            try await shoot(model, "uninstall", look)
        }
    }
    func testCleanup() async throws {
        for (name, size) in [("Library/Caches/com.example.musicbox/covers.bin", 1_430_000_000), ("Library/Caches/com.example.paint/previews.bin", 612_000_000),
                             ("Library/Caches/com.example.notebook/thumbnails.bin", 148_000_000), ("Library/Logs/DiagnosticReports/report.ips", 22_000_000),
                             ("Downloads/Installer 4.2.dmg", 730_000_000)] { try file("home/\(name)", size, daysOld: 60) }
        for look in Look.all {
            let later = Date().addingTimeInterval(80 * 86_400), model = try model("cache", look)
            let cache = CacheCleanupManager(home: path("home"), applicationsRoot: path("none"), running: { RunningAppSnapshot() }, now: { later }, lastUsed: { _ in nil }, moveToTrash: { _ in })
            model.cache = cache; cache.scan(); try await wait("the cleanup page") { cache.phase == .ready }
            try await shoot(model, "cleanup", look)
        }
    }

    // MARK: Converter and downloads

    /// A picture file; `noise` makes it as large as a photo.
    private func photo(_ name: String, width: Int, noise: Bool = false) throws -> URL {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: width * 3 / 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 0.45, green: 0.36, blue: 0.86, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: width, height: width))
        if noise, let data = context.data {
            var seed: UInt32 = 7
            for place in stride(from: 0, to: context.bytesPerRow * context.height, by: 4) {
                seed = seed &* 1_664_525 &+ 1_013_904_223; data.storeBytes(of: UInt8(truncatingIfNeeded: seed >> 24), toByteOffset: place, as: UInt8.self)
            }
        }
        let url = base.appendingPathComponent(name), type = try XCTUnwrap(UTType(filenameExtension: url.pathExtension)).identifier as CFString
        let target = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type, 1, nil))
        CGImageDestinationAddImage(target, try XCTUnwrap(context.makeImage()), nil); XCTAssertTrue(CGImageDestinationFinalize(target))
        return url
    }
    func testConverter() async throws {
        for look in Look.all {
            let model = try model("converter", look), converter = model.converter
            let jpeg = try XCTUnwrap(TargetCatalog.target(id: "jpg")), merged = try XCTUnwrap(TargetCatalog.target(id: "pdf.merge"))
            // Two finished conversions and two files that wait for a click.
            let old = try (1...3).map { try photo(look.text("Photo", "Fotoğraf") + " \($0).png", width: 60) }
            for (files, target) in [(Array(old.prefix(2)), merged), (old, jpeg)] {
                let before = converter.history.count
                XCTAssertNotNil(converter.start(files, target: target, origin: .page)); try await wait("a conversion") { converter.history.count > before }
            }
            // Otherwise the page would say how long this drawing took.
            for (place, minutes) in [5.0, 27].enumerated() { converter.history[place].date = Date().addingTimeInterval(-60 * minutes) }
            converter.add([try photo(look.text("Itinerary.png", "Gezi planı.png"), width: 620, noise: true), try photo(look.text("Boarding pass.heic", "Biniş kartı.heic"), width: 520, noise: true)])
            converter.targetID = merged.id
            try await shoot(model, "converter", look)

            // The ring as it opens at the pointer while three photos are dragged onto JPEG.
            let dragged = try (1...3).map { try photo(look.text("Shot", "Kare") + " \($0).heic", width: 80) }, ring = DonutView.Model()
            ring.reset(faces: converter.faces(for: dragged), count: dragged.count, localizer: model.localizer, scheme: look.dark ? .dark : .light)
            let place = try XCTUnwrap(ring.slices.firstIndex { $0.id == jpeg.id }), slice = ring.slices[place]
            ring.setHover(.slice(place)); ring.setShown(true)
            ring.setStatus(model.localizer.text("%d dosya → %@", arguments: [dragged.count, slice.titleIsKey ? model.localizer.text(slice.title) : slice.title]), note: nil)
            try await Camera.piece(DonutView(model: ring), NSSize(width: DonutView.side, height: DonutView.side), "ring", look)
        }
    }
    func testDownloads() async throws {
        let tools = MediaTools(ytDlp: URL(fileURLWithPath: "/usr/bin/true"), ffmpeg: URL(fileURLWithPath: "/usr/bin/true")), folder = base!
        func item(_ title: String, _ kind: MediaKind, _ change: (inout DownloadItem) -> Void) -> DownloadItem {
            let address = URL(string: "https://www.example.com/")!
            var item = DownloadItem(request: MediaDownloadRequest(url: address, kind: kind, quality: .best, audioFormat: .mp3, destination: folder))
            item.title = title; change(&item)
            return item
        }
        for look in Look.all {
            let downloads = MediaDownloadManager(workingRoot: base.appendingPathComponent("work"), locateTools: { tools })
            downloads.items = [item(look.text("Mountain walk, part 1", "Dağ yürüyüşü, 1. bölüm"), .video) { $0.state = .running; $0.fraction = 0.38; $0.speed = 18_400_000; $0.eta = 42 },
                               item(look.text("Piano practice", "Piyano alıştırması"), .audio) { $0.state = .processing },
                               item(look.text("Lecture 3: Waves", "Ders 3: Dalgalar"), .video) { $0.state = .finished },
                               item(look.text("Garden tour", "Bahçe turu"), .video) { $0.state = .finished }]
            try await shoot(model("downloads", look, downloads: downloads), height: 880, "downloads", look)
        }
    }

    // MARK: Toolbox and temperatures

    private func measure(_ climate: ClimateTool) {
        var sensors: [Sensor] = [], values: [String: Double] = [:]
        for (group, degrees) in [(SensorGroup.performance, [71.0, 66, 64, 68, 61, 63]), (.efficiency, [54, 49]), (.gpu, [50, 48]), (.memory, [44]), (.storage, [38]), (.battery, [31])] {
            for (place, value) in degrees.enumerated() { let key = "\(group)\(place)"; sensors.append(Sensor(keys: [key], group: group, number: place + 1)); values[key] = value }
        }
        var measured = ClimateReader.Snapshot(); measured.sensors = values
        measured.climate = Climate(sensors: values, averageCPU: 62, highestCPU: 71, averageGPU: 49)
        measured.fans = [Fan(id: 0, speed: 3749, lowest: 1350, highest: 5349, forced: true, target: 3749), Fan(id: 1, speed: 4049, lowest: 1458, highest: 5777, forced: true, target: 4049)]
        climate.show(sensors); climate.take(measured, at: Date())
    }
    /// Measures until the fans, which exist only in the test, follow the rule.
    private func holdFans(_ climate: ClimateTool) async throws {
        for _ in 0..<200 {
            measure(climate); try await Task.sleep(nanoseconds: 50_000_000)
            if climate.fanState == .holding { measure(climate); return }
        }
        XCTFail("the fans do not follow: \(climate.fanState)")
    }
    func testToolbox() async throws {
        for look in Look.all {
            language = language(look); box.stop(); box = make()
            let model = try model("toolbox", look); model.toolbox = box
            box.climate.refreshInstallation(); box.climate.settings.alerts.shutdown = false; box.start(); try await holdFans(box.climate)
            try await shoot(model, height: 846, "toolbox", look) { try await self.holdFans(self.box.climate) }
            model.selection = "climate"
            try await shoot(model, "climate", look) { try await self.holdFans(self.box.climate) }

            // What stands in the menu bar, four pixels per point
            let item = ClimateBarPicture.image(box.climate.barContent), size = NSSize(width: ceil(item.size.width), height: ceil(item.size.height))
            try Camera.save(try drawing(size, scale: 4, look) { item.draw(in: NSRect(origin: .zero, size: size)) }, "item", look)
            try await holdFans(box.climate); try drawFanMenu(look)
        }
    }
    private func drawing(_ size: NSSize, scale: CGFloat, _ look: Look, _ draw: () -> Void) throws -> NSBitmapImageRep {
        let picture = try Camera.bitmap(size, scale: scale)
        NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: picture); look.appearance.performAsCurrentDrawingAppearance(draw)
        return picture
    }
    /// The item in the menu bar with its open menu. macOS draws a menu only while it is open, so it appears on the screen for a moment.
    private func drawFanMenu(_ look: Look) throws {
        let menu = ClimateMenu(box: box, standalone: true); menu.menu.appearance = look.appearance
        var last: NSBitmapImageRep?, rows: NSBitmapImageRep?
        // Only the list: the view of the whole window would put a white ground below it.
        func list(_ view: NSView?) -> NSView? { view.flatMap { "\(type(of: $0))".hasSuffix("MenuRepresentation") ? $0 : $0.subviews.lazy.compactMap(list).first } }
        // A click elsewhere closes the menu too early.
        for _ in 0..<3 where rows == nil {
            var tries = 0
            let timer = Timer(timeInterval: 0.3, repeats: true) { _ in
                MainActor.assumeIsolated {
                    if let view = list(menu.menu.items.first?.view?.window?.contentView), let picture = try? Camera.picture(of: view, scale: 2, look) {
                        if let last, Camera.same(last, picture) { rows = picture }
                        last = picture
                    }
                    tries += 1; if rows != nil || tries == 15 { menu.menu.cancelTracking() }
                }
            }
            RunLoop.main.add(timer, forMode: .common); defer { timer.invalidate() }
            // In the other half of the screen than the pointer, which would mark a row
            let screen = try XCTUnwrap(NSScreen.main).frame, left = NSEvent.mouseLocation.x > screen.midX
            menu.menu.popUp(positioning: nil, at: NSPoint(x: (left ? screen.minX : screen.midX) + 40, y: screen.maxY - 60), in: nil)
        }
        let list = try XCTUnwrap(rows, "The menu did not open. The screen has to be on and unlocked.")

        let edge: CGFloat = 24, item = ClimateBarPicture.image(box.climate.barContent), size = NSSize(width: list.size.width + 2 * edge, height: list.size.height + 34 + 2 * edge)
        try Camera.save(try drawing(size, scale: 2, look) {
            let ground = NSRect(origin: NSPoint(x: edge, y: edge), size: list.size), shadow = NSShadow()
            shadow.shadowBlurRadius = 14; shadow.shadowOffset = NSSize(width: 0, height: -4); shadow.shadowColor = NSColor(white: 0, alpha: look.dark ? 0.5 : 0.25)
            NSGraphicsContext.saveGraphicsState(); shadow.set(); NSColor(white: look.dark ? 0.17 : 0.975, alpha: 1).setFill()
            NSBezierPath(roundedRect: ground, xRadius: 11, yRadius: 11).fill(); NSGraphicsContext.restoreGraphicsState()
            let open = NSRect(x: edge, y: size.height - edge - 26, width: item.size.width + 16, height: 26)
            NSColor(white: look.dark ? 0.3 : 0.86, alpha: 1).setFill(); NSBezierPath(roundedRect: open, xRadius: 7, yRadius: 7).fill()
            item.draw(in: NSRect(x: open.minX + 8, y: open.midY - item.size.height / 2, width: item.size.width, height: item.size.height))
            list.draw(in: ground, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }, "fanmenu", look)
    }
}
