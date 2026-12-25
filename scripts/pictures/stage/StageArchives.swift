import ArchiveCore
import SwiftUI
import XCTest
@testable import ArchiveWorkspace

/// The archive window with an archive that does not exist.
@MainActor final class StageArchives: XCTestCase {
    func testArchives() async throws {
        _ = NSApplication.shared
        for look in Look.all {
            let folder = try stageFolder(), suite = folder.appendingPathComponent("settings").path, defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set(true, forKey: "archive.importedLegacyPreferences")
            let model = AppModel(language: look.turkish ? .turkish : .english, initialFolder: folder, defaults: defaults, toolURL: URL(fileURLWithPath: "/usr/bin/true")) { _ in }
            defer { model.cleanUp() }
            model.noteRecentDocument = { _ in }

            let root = look.text("/Sample/", "/Örnek/"), day = "2026-09-12 10:30"
            let folders = [look.text("Documents", "Belgeler"), look.text("Images", "Görseller"), look.text("Icons", "Simgeler")]
            let files: [(name: String, size: Int64, packed: Int64)] = [
                (look.text("Read me.md", "Beni oku.md"), 2_300, 800),
                (look.text("Layout samples.pdf", "Düzen örnekleri.pdf"), 1_200_000, 915_000),
                (look.text("Cover.png", "Kapak.png"), 1_700_000, 1_400_000),
                (look.text("Preview.jpg", "Önizleme.jpg"), 790_000, 757_000),
                (look.text("Color palette.pdf", "Renk paleti.pdf"), 63_000, 47_900),
                (look.text("Style guide.pdf", "Stil kılavuzu.pdf"), 2_600_000, 2_000_000),
                (look.text("Typography.pdf", "Tipografi.pdf"), 620_000, 445_000)]
            model.archive = URL(fileURLWithPath: root + look.text("Design kit.zip", "Tasarım kiti.zip"))
            model.favorites = [root + folders[0], root + folders[1]]
            model.recent = [root + look.text("Design kit.zip", "Tasarım kiti.zip"), root + folders[2] + ".7z"]
            model.listing = ArchiveListing(entries: folders.map { ArchiveEntry(path: $0, isDirectory: true, modified: day) }
                                           + files.map { ArchiveEntry(path: $0.name, size: $0.size, packedSize: $0.packed, modified: day) }, metadata: ["Type": "zip"])
            model.selection = [files[4].name]
            try await Camera.window(MainView(model: model), height: 720, "window-archives", look)
        }
    }
}
