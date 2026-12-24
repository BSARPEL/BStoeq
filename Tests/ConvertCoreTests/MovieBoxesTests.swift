import Foundation
import XCTest
@testable import ConvertCore

/// Movies built box by box: only the headers MovieBoxes reads.
final class MovieBoxesTests: XCTestCase {
    private var fixture: ConversionFixture!
    override func setUpWithError() throws { fixture = try ConversionFixture(area: "boxes") }
    override func tearDownWithError() throws { fixture.remove() }

    private func big<T: FixedWidthInteger>(_ value: T) -> Data { withUnsafeBytes(of: value.bigEndian) { Data($0) } }
    private func box(_ type: String, _ content: Data, wide: Bool = false) -> Data {
        wide ? big(UInt32(1)) + Data(type.utf8) + big(UInt64(content.count + 16)) + content : big(UInt32(content.count + 8)) + Data(type.utf8) + content
    }
    /// Version and flags, creation, modification, timescale, duration.
    private func header(_ type: String, version: UInt8 = 0, duration: Int) -> Data {
        let start = Data([version, 0, 0, 0])
        return box(type, version == 1 ? start + big(UInt64(7)) + big(UInt64(8)) + big(UInt32(600)) + big(UInt64(duration))
                       : start + big(UInt32(7)) + big(UInt32(8)) + big(UInt32(600)) + big(UInt32(duration)))
    }
    private func track(_ kind: String, version: UInt8 = 0, duration: Int = 600) -> Data {
        box("trak", box("tkhd", Data(count: 84)) + box("mdia", header("mdhd", version: version, duration: duration)
                                                            + box("hdlr", Data(count: 8) + Data(kind.utf8) + Data(count: 12))))
    }
    private func movie(_ tracks: Data, version: UInt8 = 0) -> Data { box("moov", header("mvhd", version: version, duration: 600) + tracks) }

    func testASoundTrackWithContentIsFound() throws {
        let kind = box("ftyp", Data("mp42".utf8)), media = box("mdat", Data(count: 100), wide: true)
        func hasSound(_ data: Data) throws -> Bool { MovieBoxes.hasSound(try fixture.write("a.mp4", data)) }
        XCTAssertTrue(try hasSound(kind + media + movie(track("vide") + track("soun"))))
        XCTAssertTrue(try hasSound(kind + movie(track("soun", version: 1)) + media))
        XCTAssertFalse(try hasSound(kind + media + movie(track("vide"))))
        XCTAssertFalse(try hasSound(kind + movie(track("vide") + track("soun", duration: 0))), "an empty track is no sound")
    }

    func testDamagedAndForeignFilesHaveNoSoundAndAreLeftAlone() throws {
        let whole = movie(track("vide") + track("soun"))
        for data in [Data(), Data("moov".utf8), Data(repeating: 0xFF, count: 64), Data(repeating: 0, count: 64), whole.prefix(whole.count - 40)] {
            let url = try fixture.write("b.mp4", data)
            XCTAssertFalse(MovieBoxes.hasSound(url))
            MovieBoxes.setCreationDate(Date(timeIntervalSince1970: 1_577_934_245), of: url)
            XCTAssertEqual(try Data(contentsOf: url), data)
        }
    }

    func testOnlyTheCreationTimeOfTheMovieHeaderIsChanged() throws {
        let date = Date(timeIntervalSince1970: 1_577_934_245), seconds = 1_577_934_245 + 2_082_844_800
        for version in [UInt8(0), 1] {
            let before = box("mdat", Data(count: 64)) + movie(track("vide"), version: version)
            let url = try fixture.write("c.mp4", before)
            MovieBoxes.setCreationDate(date, of: url)
            let old = Data([version, 0, 0, 0]) + (version == 1 ? big(UInt64(7)) : big(UInt32(7)))
            let new = Data([version, 0, 0, 0]) + (version == 1 ? big(UInt64(seconds)) : big(UInt32(seconds)))
            var expected = before
            expected.replaceSubrange(try XCTUnwrap(expected.firstRange(of: old)), with: new)
            XCTAssertEqual(try Data(contentsOf: url), expected)
        }
    }

    func testOnlyAPositionIsWrittenAsALocation() {
        for text in ["+41.0082+028.9784/", "+41.0082+028.9784+039.000/", "-33-070/"] { XCTAssertTrue(MediaTags.isPosition(text), text) }
        for text in ["Abbey Road Studios", "", "41.0, 28.9", "+41.0082"] { XCTAssertFalse(MediaTags.isPosition(text), text) }
    }
}
