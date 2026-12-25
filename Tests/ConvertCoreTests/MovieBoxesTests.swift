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
    private func track(_ kind: String, version: UInt8 = 0, duration: Int = 600, enabled: Bool = false) -> Data {
        box("trak", box("tkhd", Data([0, 0, 0, enabled ? 1 : 0]) + Data(count: 80)) + box("mdia", header("mdhd", version: version, duration: duration)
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

    func testEveryTrackIsNamedExceptTheChapters() throws {
        let tracks = track("vide", enabled: true) + track("soun", enabled: true) + track("soun", duration: 0) + track("text") + track("text", enabled: true) + track("sbtl")
        XCTAssertEqual(MovieBoxes.trackKinds(try fixture.write("a.mov", movie(tracks))), ["vide", "soun", "soun", "text", "sbtl"])
        XCTAssertEqual(MovieBoxes.trackKinds(try fixture.write("b.mov", Data("moov".utf8))), [])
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

    func testTheFrontCoverOfAFLACFileIsFound() throws {
        func block(_ type: UInt8, _ content: Data) -> Data { Data([type]) + big(UInt32(content.count)).suffix(3) + content }
        func picture(_ purpose: UInt32, _ type: String, _ data: Data) -> Data {
            block(6, big(purpose) + big(UInt32(type.utf8.count)) + Data(type.utf8) + big(UInt32(3)) + Data("ön".utf8) + Data(count: 16) + big(UInt32(data.count)) + data)
        }
        let start = Data("fLaC".utf8) + block(0, Data(count: 34)), end = block(0x81, Data()), front = Data([1, 2, 3]), back = Data([4, 5])
        func found(_ blocks: Data) throws -> Data? { MediaTags.flacPicture(try fixture.write("a.flac", start + blocks + end)) }
        XCTAssertEqual(try found(picture(4, "image/png", back) + picture(3, "image/jpeg", front)), front)
        XCTAssertEqual(try found(block(4, Data(count: 9)) + picture(4, "", back)), back)
        XCTAssertNil(try found(picture(3, "-->", Data("https://x.test/a.jpg".utf8))), "an address is no picture")
        for nothing in [Data(), picture(3, "image/png", Data())] { XCTAssertNil(try found(nothing)) }
        for damaged in [Data([6, 0xFF, 0xFF, 0xFF]) + Data(repeating: 0xFF, count: 64), picture(3, "image/png", front).dropLast(2), Data("RIFF".utf8)] {
            XCTAssertNil(MediaTags.flacPicture(try fixture.write("b.flac", Data("fLaC".utf8) + damaged)))
        }
        XCTAssertNil(MediaTags.flacPicture(try fixture.write("c.flac", Data("ID3".utf8) + start)))
    }

    func testOnlyAPositionIsWrittenAsALocation() {
        for text in ["+41.0082+028.9784/", "+41.0082+028.9784+039.000/", "-33-070/"] { XCTAssertTrue(MediaTags.isPosition(text), text) }
        for text in ["Abbey Road Studios", "", "41.0, 28.9", "+41.0082"] { XCTAssertFalse(MediaTags.isPosition(text), text) }
    }
}
