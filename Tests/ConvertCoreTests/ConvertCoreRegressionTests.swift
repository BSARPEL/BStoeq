import AVFoundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import ConvertCore

/// Defects of the converters themselves, each with the input that showed it: what a result lost without a word
/// while the original went to the Trash, and damaged files that brought the whole app down.
final class ConvertCoreRegressionTests: XCTestCase {
    private var fixture: ConversionFixture!
    override func setUpWithError() throws { fixture = try ConversionFixture(area: "core-regression") }
    override func tearDownWithError() throws { fixture.remove() }

    private let trashing = ConversionOptions(trashOriginals: true)
    private static let usual71 = [kAudioChannelLabel_Left, kAudioChannelLabel_Right, kAudioChannelLabel_Center, kAudioChannelLabel_LFEScreen,
                                  kAudioChannelLabel_RearSurroundLeft, kAudioChannelLabel_RearSurroundRight,
                                  kAudioChannelLabel_LeftSurround, kAudioChannelLabel_RightSurround]
    private static let surround51 = [kAudioChannelLabel_Left, kAudioChannelLabel_Right, kAudioChannelLabel_Center, kAudioChannelLabel_LFEScreen,
                                     kAudioChannelLabel_LeftSurround, kAudioChannelLabel_RightSurround]

    // MARK: Surround

    /// Apple Lossless has no place for a rear and a side pair: they were mixed together, two channels came out
    /// silent, and the original went to the Trash.
    func testUsualSevenOneToALACIsNotedAndKeepsTheOriginal() async throws {
        let source = try writeSpeakers("in/yedi.wav", Self.usual71)
        let result = await fixture.engine([MediaConverter()]).run(try fixture.job([source], target: "alac", options: trashing), moveToTrash: fixture.moveToTrash)
        XCTAssertEqual(result.converted, 1, "\(result.outcomes)")
        XCTAssertEqual(result.notices, [MediaConverter.channelsNote])
        XCTAssertTrue(fixture.trashed.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }

    /// AAC takes 5.1 and 7.1 with inner front speakers: they used to be mixed down to stereo without a word.
    /// The usual 7.1 has no AAC layout either, and says so.
    func testSurroundStaysSurroundInM4AAndEachSpeakerKeepsItsSound() async throws {
        let wide = [kAudioChannelLabel_Left, kAudioChannelLabel_Right, kAudioChannelLabel_Center, kAudioChannelLabel_LFEScreen,
                    kAudioChannelLabel_LeftCenter, kAudioChannelLabel_RightCenter, kAudioChannelLabel_LeftSurround, kAudioChannelLabel_RightSurround]
        for (name, speakers) in [("alti.wav", Self.surround51), ("genis.wav", wide)] {
            let source = try writeSpeakers(name, speakers)
            let url = try await MediaConverter().convert(try fixture.request([source], target: "m4a"), context: fixture.context())[0]
            let result = try levels(url)
            XCTAssertEqual(result.count, speakers.count, name)
            for (index, speaker) in speakers.enumerated() {
                XCTAssertEqual(result[speaker] ?? 0, Self.level(index), accuracy: 0.02, "\(name): speaker \(speaker)")
            }
        }
        XCTAssertEqual(fixture.notes, [])
        let usual = try writeSpeakers("yedi.wav", Self.usual71)
        _ = try await MediaConverter().convert(try fixture.request([usual], target: "m4a"), context: fixture.context())
        XCTAssertEqual(fixture.notes, [MediaConverter.channelsNote])
    }

    /// A ringtone stays stereo, and says so, so the original stays where it is.
    func testASurroundRingtoneIsNotedAsStereo() async throws {
        let source = try writeSpeakers("in/alti.wav", Self.surround51)
        let result = await fixture.engine([MediaConverter()]).run(try fixture.job([source], target: "m4r", options: trashing), moveToTrash: fixture.moveToTrash)
        XCTAssertEqual(result.converted, 1, "\(result.outcomes)")
        XCTAssertEqual(result.notices, [MediaConverter.stereoNote])
        XCTAssertTrue(fixture.trashed.isEmpty)
    }

    /// Channels that name no speaker used to lose all but the first two in AAC.
    func testUnnamedChannelsAllReachAnM4A() async throws {
        let source = try writeSpeakers("discrete.wav", Array(repeating: kAudioChannelLabel_Unknown, count: 6),
                                       layout: SpeakerLayout.data(kAudioChannelLayoutTag_DiscreteInOrder | 6))
        let url = try await MediaConverter().convert(try fixture.request([source], target: "m4a"), context: fixture.context())[0]
        XCTAssertEqual(try AVAudioFile(forReading: url).fileFormat.channelCount, 6)
        XCTAssertEqual(fixture.notes, [])
    }

    // MARK: Tags

    /// FLAC results had no tags and no cover, and the tagged original went to the Trash.
    func testAFLACKeepsTheTagsAndTheCoverOfItsSource() async throws {
        let (song, cover) = try await taggedSong("in/şarkı.m4a")
        let plain = try await MediaConverter().convert(try fixture.request([song], target: "flac", options: ConversionOptions(keepMetadata: false)),
                                                       context: fixture.context())[0]
        let bare = try await texts(plain)
        XCTAssertFalse(bare.contains { $0.contains("Şarkı") }, "\(bare)")
        XCTAssertNil(MediaTags.flacPicture(plain))
        let result = await fixture.engine([MediaConverter()]).run(try fixture.job([song], target: "flac", options: trashing), moveToTrash: fixture.moveToTrash)
        let flac = try XCTUnwrap(result.outputs.first, "\(result.outcomes)")
        let found = try await texts(flac)
        for text in ["TITLE=Şarkı", "ARTIST=Kişi", "ALBUM=Albüm", "GENRE=Caz", "TRACKNUMBER=3", "TRACKTOTAL=9"] {
            XCTAssertTrue(found.contains { $0.hasSuffix(text) }, "\(text) in \(found)")
        }
        XCTAssertTrue(found.contains { $0.contains("VENDOR") }, "the encoder's own comments stay: \(found)")
        XCTAssertEqual(MediaTags.flacPicture(flac), cover)
        XCTAssertEqual(try samples(flac).count, 2 * 88_200, "every frame of both channels is still there")
        XCTAssertEqual(fixture.trashed.map(\.lastPathComponent), ["şarkı.m4a"], "complete, so the original goes")
        // Tagged again, it keeps one set of comments.
        let back = await MediaTags.load(AVURLAsset(url: flac))
        XCTAssertEqual(back.values[.iTunesMetadataSongName] as? String, "Şarkı")
        try back.write(intoFLAC: flac)
        let twice = try await texts(flac)
        XCTAssertEqual(twice.filter { $0.hasSuffix("TITLE=Şarkı") }.count, 1, "\(twice)")
        XCTAssertEqual(MediaTags.flacPicture(flac), cover)
    }

    /// A FLAC block holds less than 16 MiB: a bigger cover was left out without a word, and the original that
    /// held the only copy went to the Trash.
    func testAFLACWithoutRoomForTheCoverIsNotedAndKeepsTheOriginal() async throws {
        let (song, cover) = try await taggedSong("in/büyük.m4a", padding: 1 << 24)
        let loaded = await MediaTags.load(AVURLAsset(url: song))
        XCTAssertEqual(loaded.values[.iTunesMetadataCoverArt] as? Data, cover, "the whole cover is read")
        let result = await fixture.engine([MediaConverter()]).run(try fixture.job([song], target: "flac", options: trashing), moveToTrash: fixture.moveToTrash)
        let flac = try XCTUnwrap(result.outputs.first, "\(result.outcomes)")
        XCTAssertNil(MediaTags.flacPicture(flac))
        let found = try await texts(flac)
        XCTAssertTrue(found.contains { $0.hasSuffix("TITLE=Şarkı") }, "the other tags still arrive: \(found)")
        XCTAssertEqual(result.notices, [MediaConverter.coverNote])
        XCTAssertTrue(fixture.trashed.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: song.path))
    }

    /// WAV and AIFF hold no tags: the result says so, and the tagged original stays.
    func testAWAVOfATaggedSongIsNotedAndKeepsTheOriginal() async throws {
        let (song, _) = try await taggedSong("in/şarkı.m4a")
        for target in ["wav", "aiff"] {
            let result = await fixture.engine([MediaConverter()]).run(try fixture.job([song], target: target, options: trashing), moveToTrash: fixture.moveToTrash)
            XCTAssertEqual(result.converted, 1, "\(target): \(result.outcomes)")
            XCTAssertEqual(result.notices, [MediaConverter.untaggedNote], target)
        }
        XCTAssertTrue(fixture.trashed.isEmpty)
        // An M4A without tags still states when it was written: nothing to lose, nothing said.
        let untagged = try writeSpeakers("plain.wav", [kAudioChannelLabel_Left, kAudioChannelLabel_Right])
        let m4a = try await MediaConverter().convert(try fixture.request([untagged], target: "m4a"), context: fixture.context())[0]
        _ = try await MediaConverter().convert(try fixture.request([m4a], target: "aiff"), context: fixture.context())
        XCTAssertEqual(fixture.notes, [])
    }

    // MARK: Chapters

    /// The writer leaves the chapter track out: the result has to say so, or the original goes to the Trash.
    func testAVideoWithChaptersIsNotedAndKeepsTheOriginal() async throws {
        let environment = ConversionEnvironment.detect(in: ["/opt/homebrew/bin", "/usr/local/bin"])
        guard let ffmpeg = environment.ffmpeg else { throw XCTSkip("ffmpeg is not installed") }
        let chapters = try fixture.write("chapters.txt", Data(";FFMETADATA1\n[CHAPTER]\nTIMEBASE=1/1000\nSTART=0\nEND=1000\ntitle=Bir\n[CHAPTER]\nTIMEBASE=1/1000\nSTART=1000\nEND=2000\ntitle=Iki\n".utf8))
        let film = fixture.url("in/bölümlü.mp4")
        try FileManager.default.createDirectory(at: film.deletingLastPathComponent(), withIntermediateDirectories: true)
        let made = try await ToolProcess.run(ffmpeg, arguments: ["-hide_banner", "-nostdin", "-loglevel", "error", "-f", "lavfi", "-i", "testsrc=s=160x90:r=10:d=2",
                                                                 "-f", "lavfi", "-i", "sine=d=2", "-i", chapters.path, "-map", "0", "-map", "1", "-map_metadata", "2",
                                                                 "-map_chapters", "2", "-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "aac", film.path])
        XCTAssertEqual(made.status, 0, made.stderrTail)
        let locales = try await AVURLAsset(url: film).load(.availableChapterLocales)
        XCTAssertFalse(locales.isEmpty, "the fixture has chapters")
        for target in ["mov", "mute"] {
            let result = await fixture.engine([MediaConverter()]).run(try fixture.job([film], target: target, options: trashing), moveToTrash: fixture.moveToTrash)
            XCTAssertEqual(result.converted, 1, "\(target): \(result.outcomes)")
            XCTAssertEqual(result.notices, [MediaConverter.chaptersNote], target)
        }
        XCTAssertTrue(fixture.trashed.isEmpty)
    }

    // MARK: Damaged files

    /// An hour field this long overflowed the sum of milliseconds and took the app down.
    func testAnEndlessHourFieldIsNoTimingLine() async throws {
        let srt = try fixture.write("bozuk.srt", Data("""
        1
        9999999999999:00:00,000 --> 9999999999999:00:01,000
        Bozuk

        2
        00:00:02,000 --> 00:00:03,500
        Sağlam

        """.utf8))
        let url = try await SubtitleConverter().convert(try fixture.request([srt], target: "vtt"), context: fixture.context())[0]
        let text = String(decoding: try Data(contentsOf: url), as: UTF8.self)
        XCTAssertTrue(text.contains("00:00:02.000 --> 00:00:03.500\nSağlam"), text)
        XCTAssertFalse(text.contains("9999999999999"), text)
    }

    /// Row number Int.min: one less overflowed and took the app down.
    func testTheSmallestRowNumberDoesNotStopTheWorkbook() async throws {
        let book = try writeWorkbook("in/satırlar.xlsx", rows: """
        <row r="-9223372036854775808"><c r="A1" t="inlineStr"><is><t>bozuk</t></is></c></row><row r="2"><c r="A2" t="inlineStr"><is><t>sağlam</t></is></c></row>
        """)
        let url = try await DataConverter().convert(try fixture.request([book], target: "csv"), context: fixture.context())[0]
        let text = String(decoding: try Data(contentsOf: url), as: UTF8.self)
        XCTAssertTrue(text.contains("sağlam"), text)
    }

    // MARK: Fixtures

    private static func level(_ index: Int) -> Double { 0.05 + 0.05 * Double(index) }

    /// One second at 48 kHz with a level of its own on every channel, so a channel on the wrong speaker, or two mixed, shows.
    private func writeSpeakers(_ name: String, _ speakers: [AudioChannelLabel], layout: Data? = nil) throws -> URL {
        let url = fixture.url(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: speakers.count,
                                       AVLinearPCMBitDepthKey: 16, AVChannelLayoutKey: layout ?? SpeakerLayout.data(speakers)]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 48_000))
        buffer.frameLength = 48_000
        for channel in speakers.indices {
            for frame in 0..<48_000 { buffer.floatChannelData![channel][frame] = Float(Self.level(channel)) * sinf(Float(frame) * 2 * .pi * 60 / 48_000) }
        }
        try file.write(from: buffer)
        file.close()
        return url
    }

    /// The level of each speaker the file names.
    private func levels(_ url: URL) throws -> [AudioChannelLabel: Double] {
        let file = try AVAudioFile(forReading: url)
        let speakers = SpeakerLayout.speakers(of: try XCTUnwrap(file.processingFormat.channelLayout).layout)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let data = try XCTUnwrap(buffer.floatChannelData), middle = Int(buffer.frameLength) / 4..<Int(buffer.frameLength) * 3 / 4
        return Dictionary(uniqueKeysWithValues: speakers.enumerated().map { index, label in
            (label, (2 * middle.reduce(0) { $0 + Double(data[index][$1] * data[index][$1]) } / Double(middle.count)).squareRoot())
        })
    }

    private func samples(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        return (0..<Int(buffer.format.channelCount)).flatMap { channel in (0..<Int(buffer.frameLength)).map { buffer.floatChannelData![channel][$0] } }
    }

    /// Every tag AVFoundation reads as text, with its identifier.
    private func texts(_ url: URL) async throws -> [String] {
        var texts: [String] = []
        for item in try await AVURLAsset(url: url).load(.metadata) {
            if let text = try? await item.load(.stringValue) { texts.append("\(item.identifier?.rawValue ?? "?")=\(text)") }
        }
        return texts
    }

    /// Two seconds of stereo in an M4A with a title, an artist, an album, a genre, track 3 of 9 and a PNG cover,
    /// followed by `padding` zero bytes that image readers pass over.
    private func taggedSong(_ name: String, padding: Int = 0) async throws -> (URL, Data) {
        let wav = fixture.url("song-\(UUID().uuidString).wav")
        let file = try AVAudioFile(forWriting: wav, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100,
                                                                                  AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16])
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 88_200))
        buffer.frameLength = 88_200
        for channel in 0..<2 { for frame in 0..<88_200 { buffer.floatChannelData![channel][frame] = 0.3 * sinf(Float(frame) * 0.03) } }
        try file.write(from: buffer)
        file.close()
        let plain = try await MediaConverter().convert(try fixture.request([wav], target: "alac"), context: fixture.context())[0]
        let context = try XCTUnwrap(CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: 0.9, green: 0.2, blue: 0.1, alpha: 1); context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        let cover = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(cover, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        cover.append(Data(count: padding))
        let url = fixture.url(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let session = try XCTUnwrap(AVAssetExportSession(asset: AVURLAsset(url: plain), presetName: AVAssetExportPresetPassthrough))
        func item(_ identifier: AVMetadataIdentifier, _ value: NSCopying & NSObjectProtocol, _ type: String? = nil) -> AVMetadataItem {
            let item = AVMutableMetadataItem()
            item.identifier = identifier; item.value = value; item.dataType = type; item.extendedLanguageTag = "und"
            return item
        }
        session.metadata = [item(.iTunesMetadataSongName, "Şarkı" as NSString), item(.iTunesMetadataArtist, "Kişi" as NSString),
                            item(.iTunesMetadataAlbum, "Albüm" as NSString), item(.iTunesMetadataUserGenre, "Caz" as NSString),
                            item(.iTunesMetadataTrackNumber, Data([0, 0, 0, 3, 0, 9, 0, 0]) as NSData, kCMMetadataBaseDataType_RawData as String),
                            item(.iTunesMetadataCoverArt, cover, kCMMetadataBaseDataType_PNG as String)]
        try await session.export(to: url, as: .m4a)
        return (url, cover as Data)
    }

    /// A workbook of one sheet whose sheet data is `rows`, zipped by the system's zip.
    private func writeWorkbook(_ name: String, rows: String) throws -> URL {
        let parts = try fixture.folder("parts-\(UUID().uuidString)")
        for path in ["_rels", "xl/_rels", "xl/worksheets"] { try FileManager.default.createDirectory(at: parts.appendingPathComponent(path), withIntermediateDirectories: true) }
        func write(_ path: String, _ text: String) throws { try Data(text.utf8).write(to: parts.appendingPathComponent(path)) }
        let header = #"<?xml version="1.0" encoding="UTF-8"?>"#
        try write("[Content_Types].xml", header + #"<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/></Types>"#)
        try write("_rels/.rels", header + #"<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>"#)
        try write("xl/workbook.xml", header + #"<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Sayfa" sheetId="1" r:id="rId1"/></sheets></workbook>"#)
        try write("xl/_rels/workbook.xml.rels", header + #"<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/></Relationships>"#)
        try write("xl/worksheets/sheet1.xml", header + #"<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>"# + rows + "</sheetData></worksheet>")
        let url = fixture.url(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = parts
        zip.arguments = ["-q", "-r", "-X", url.path, "."]
        try zip.run(); zip.waitUntilExit()
        XCTAssertEqual(zip.terminationStatus, 0)
        return url
    }
}
