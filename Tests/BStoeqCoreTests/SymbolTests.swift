import Foundation
import XCTest

/// Apple lets some of its SF Symbols stand only for its own products and features, for example `safari` and `video` (FaceTime).
final class SymbolTests: XCTestCase {
    /// Used for exactly what Apple reserves it for: the row of the Accessibility permission.
    private let allowed: Set<String> = ["accessibility"]

    func testNoReservedSymbolIsUsed() throws {
        let glyphs = URL(fileURLWithPath: "/System/Library/CoreServices/CoreGlyphs.bundle/Contents/Resources")
        func names(_ file: String) throws -> [String: String] {
            let url = glyphs.appendingPathComponent(file)
            guard let data = try? Data(contentsOf: url) else { throw XCTSkip("this macOS keeps the list elsewhere") }
            return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String])
        }
        let reserved = try names("symbol_restrictions.strings"), aliases = try names("name_aliases.strings")
        XCTAssertNotNil(reserved["safari"])
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources")
        var seen = 0
        for module in ["BStoeq", "BStoeqCore", "ArchiveWorkspace"] {
            let files = try XCTUnwrap(FileManager.default.enumerator(at: root.appendingPathComponent(module), includingPropertiesForKeys: nil))
            for case let file as URL in files where file.pathExtension == "swift" {
                for match in try String(contentsOf: file, encoding: .utf8).matches(of: #/"([a-z0-9][a-z0-9.]*)"/#) {
                    let name = String(match.1); seen += 1
                    if let rule = reserved[aliases[name] ?? name], !allowed.contains(name) { XCTFail("\(file.lastPathComponent): \(name). \(rule)") }
                }
            }
        }
        XCTAssertGreaterThan(seen, 500, "the sources were not found")
    }
}
