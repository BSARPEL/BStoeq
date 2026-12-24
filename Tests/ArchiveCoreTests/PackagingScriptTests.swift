import XCTest
@testable import ArchiveCore

final class PackagingScriptTests: XCTestCase {
    func testRelativePathsBelongToTheCallersFolder() async throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("bstoeq-packaging-" + UUID().uuidString)
        defer { try? fm.removeItem(at: folder) }
        let project = folder.appendingPathComponent("project/scripts"), caller = folder.appendingPathComponent("caller")
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
        // An incomplete app is found and then refused, so the scripts stop before they build anything.
        try fm.createDirectory(at: caller.appendingPathComponent("BStoeq.app"), withIntermediateDirectories: true)
        let scripts = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("scripts")
        for name in ["package-dmg.sh", "package-installer.sh"] {
            let copy = project.appendingPathComponent(name)
            try fm.copyItem(at: scripts.appendingPathComponent(name), to: copy)
            do {
                _ = try await ProcessRunner.run(tool: URL(fileURLWithPath: "/usr/bin/env"), arguments: ["BSTOEQ_OUTPUT_DIR=out-" + name, "/bin/zsh", copy.path, "BStoeq.app"],
                                                directory: caller, control: JobControl())
                XCTFail("Packaged an incomplete app")
            } catch ArchiveError.engine(_, let output) {
                XCTAssertTrue(output.contains("Kaynak, BStoeq.app adlı uygulama paketi olmalı."), output)
            }
            XCTAssertTrue(fm.fileExists(atPath: caller.appendingPathComponent("out-" + name).path))
        }
    }
}
