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

    func testBuildScriptPutsARelativeOutputFolderInTheCallersFolder() async throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("bstoeq-build-output-" + UUID().uuidString)
        defer { try? fm.removeItem(at: folder) }
        let project = folder.appendingPathComponent("project"), caller = folder.appendingPathComponent("caller"), tools = folder.appendingPathComponent("tools")
        let licenses = project.appendingPathComponent("Resources/Licenses")
        for directory in [project.appendingPathComponent("scripts"), licenses, caller, tools] { try fm.createDirectory(at: directory, withIntermediateDirectories: true) }
        try Data("{}".utf8).write(to: licenses.appendingPathComponent("SHA256.json"))
        // A stand-in for swift builds nothing, so the script stops at the first copy, after it has made the output folder.
        let swift = tools.appendingPathComponent("swift")
        try Data("#!/bin/sh\ncase \"$*\" in *--show-bin-path*) echo /nonexistent-bin;; esac\n".utf8).write(to: swift)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: swift.path)
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let script = project.appendingPathComponent("scripts/build.sh")
        try fm.copyItem(at: root.appendingPathComponent("scripts/build.sh"), to: script)
        let path = tools.path + ":" + (ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin")
        do {
            _ = try await ProcessRunner.run(tool: URL(fileURLWithPath: "/usr/bin/env"), arguments: ["PATH=" + path, "BSTOEQ_OUTPUT_DIR=rel-out", "/bin/zsh", script.path],
                                            directory: caller, control: JobControl())
            XCTFail("Built without a helper")
        } catch ArchiveError.engine {}
        XCTAssertTrue(fm.fileExists(atPath: caller.appendingPathComponent("rel-out").path))
        XCTAssertFalse(fm.fileExists(atPath: project.appendingPathComponent("rel-out").path))
    }

    func testTheInstallGuideShowsTheWayPastGatekeeperForTheSetupFile() throws {
        let docs = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("docs")
        // The double-clicked script is unsigned, so a quarantined copy is stopped like the app itself.
        for (page, button) in [("INSTALL.md", "Open Anyway"), ("INSTALL.tr.md", "Yine de Aç")] {
            let text = try String(contentsOf: docs.appendingPathComponent(page), encoding: .utf8)
            let paragraph = try XCTUnwrap(text.components(separatedBy: "\n\n").first { $0.contains("**BStoeq Kur.command**") }, page)
            XCTAssertTrue(paragraph.contains(button), page)
        }
    }
}
