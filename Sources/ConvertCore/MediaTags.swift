import AVFoundation
import ImageIO
import UniformTypeIdentifiers

/// The tags of a sound or video file and the date, place and camera of a recording, for the files
/// AVFoundation writes. Its writers drop an item from another format's key space (ID3, Vorbis comments,
/// QuickTime user data) without a word, so each one is written anew under a name MPEG-4 and QuickTime take.
struct MediaTags: @unchecked Sendable {
    var items: [AVMetadataItem] = []
    /// The value of each item, for writers outside AVFoundation: the items hand theirs out only asynchronously.
    var values: [AVMetadataIdentifier: Any] = [:]
    /// When it was recorded: the file's own remark, or its movie header.
    var created: Date?

    private struct Tag {
        let names: [AVMetadataIdentifier]
        var common: AVMetadataKey?
        /// Lowercased identifiers of sources that have no common key.
        var others: Set<String> = []
    }

    private static let texts = [
        Tag(names: [.iTunesMetadataSongName], common: .commonKeyTitle),
        Tag(names: [.iTunesMetadataArtist], common: .commonKeyArtist),
        Tag(names: [.iTunesMetadataAlbum], common: .commonKeyAlbumName),
        Tag(names: [.iTunesMetadataAlbumArtist], others: ["itsk/aart", "id3/tpe2", "vorb/albumartist"]),
        Tag(names: [.iTunesMetadataComposer], others: ["itsk/%a9wrt", "id3/tcom", "vorb/composer"]),
        Tag(names: [.iTunesMetadataUserGenre], others: ["itsk/%a9gen", "id3/tcon", "vorb/genre", "caaf/info-genre"]),
        Tag(names: [.iTunesMetadataReleaseDate], others: ["itsk/%a9day", "id3/tyer", "id3/tdrc", "vorb/date"]),
        Tag(names: [.iTunesMetadataUserComment], others: ["itsk/%a9cmt", "id3/comm", "vorb/comment", "vorb/description", "caaf/info-comments"]),
        Tag(names: [.commonIdentifierLocation], common: .commonKeyLocation),
        // MP4 has no place for the camera but the iTunes one.
        Tag(names: [.commonIdentifierMake, AVMetadataIdentifier(rawValue: "itsk/%A9mak")], common: .commonKeyMake, others: ["itsk/%a9mak"]),
        Tag(names: [.commonIdentifierModel, AVMetadataIdentifier(rawValue: "itsk/%A9mod")], common: .commonKeyModel, others: ["itsk/%a9mod"])
    ]
    /// "3/9" in a text tag, big-endian numbers in `size` bytes in an iTunes one.
    private static let numbers = [
        (name: AVMetadataIdentifier.iTunesMetadataTrackNumber, size: 8, others: ["itsk/trkn", "id3/trck", "vorb/tracknumber"] as Set<String>),
        (name: .iTunesMetadataDiscNumber, size: 6, others: ["itsk/disk", "id3/tpos", "vorb/discnumber"])
    ]

    /// Nothing when the asset has nothing: a missing tag is no reason to fail a conversion.
    static func load(_ asset: AVAsset) async -> MediaTags {
        var tags = MediaTags()
        var written: Set<AVMetadataIdentifier> = []
        func add(_ name: AVMetadataIdentifier, _ value: NSCopying & NSObjectProtocol, _ type: String?) {
            guard written.insert(name).inserted else { return }
            let item = AVMutableMetadataItem()
            item.identifier = name
            item.value = value
            item.dataType = type
            item.extendedLanguageTag = "und"
            tags.items.append(item)
            tags.values[name] = value
        }
        // The remark names the time zone, which the date alone does not.
        var remark: String?
        for item in (try? await asset.load(.metadata)) ?? [] {
            let source = item.identifier?.rawValue.lowercased() ?? ""
            if item.commonKey == .commonKeyArtwork {
                if let picture = try? await item.load(.dataValue), !picture.isEmpty { add(.iTunesMetadataCoverArt, picture as NSData, item.dataType) }
            } else if let number = numbers.first(where: { $0.others.contains(source) }) {
                if source.hasPrefix("itsk/") {
                    if let data = try? await item.load(.dataValue), !data.isEmpty { add(number.name, data as NSData, item.dataType) }
                } else if let text = try? await item.load(.stringValue), let data = Self.number(text, size: number.size) {
                    add(number.name, data as NSData, kCMMetadataBaseDataType_RawData as String)
                }
            } else if let tag = texts.first(where: { ($0.common != nil && $0.common == item.commonKey) || $0.others.contains(source) }) {
                // iTunes keeps its own numbers in ID3 comments that have a name.
                if source == "id3/comm", let name = try? await item.load(.extraAttributes)?[.info] as? String, !name.isEmpty { continue }
                guard let text = try? await item.load(.stringValue), !text.isEmpty else { continue }
                // Vorbis comments may name the place in words; written as a position that would become 0°, 0°.
                if tag.common == .commonKeyLocation, !isPosition(text) { continue }
                for name in tag.names { add(name, text as NSString, nil) }
            } else if item.commonKey == .commonKeyCreationDate, remark == nil {
                remark = try? await item.load(.stringValue)
            }
        }
        if let url = (asset as? AVURLAsset)?.url, let picture = flacPicture(url) { add(.iTunesMetadataCoverArt, picture as NSData, nil) }
        if let item = try? await asset.load(.creationDate), let date = try? await item.load(.dateValue) {
            tags.created = date
            add(.commonIdentifierCreationDate, (remark ?? date.formatted(.iso8601)) as NSString, nil)
        }
        return tags
    }

    /// The picture in a FLAC file, which AVFoundation does not hand out: the front cover, else the first one.
    static func flacPicture(_ url: URL) -> Data? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        func read(_ count: Int) -> Data? {
            guard count > 0 else { return Data() }
            // No block is larger than 16 MB: a damaged length must not read the whole file into memory.
            guard count < 1 << 24, let data = try? file.read(upToCount: count), data.count == count else { return nil }
            return data
        }
        func number(_ size: Int) -> Int? { read(size)?.reduce(0) { $0 << 8 | Int($1) } }
        guard read(4) == Data("fLaC".utf8) else { return nil }
        var first: Data?
        while let type = number(1), let size = number(3), let start = try? file.offset() {
            // Purpose (3 is the front), type, description, 16 bytes about the pixels, picture. The type "-->" announces a web address.
            if type & 0x7F == 6, let purpose = number(4), let name = number(4), let mime = read(name), mime != Data("-->".utf8),
               let text = number(4), read(text + 16) != nil, let length = number(4), length > 0, let picture = read(length) {
                if purpose == 3 { return picture }
                first = first ?? picture
            }
            guard type & 0x80 == 0, (try? file.seek(toOffset: start + UInt64(size))) != nil else { break }
        }
        return first
    }

    /// ISO 6709, as in "+41.0082+028.9784+039.000/".
    static func isPosition(_ text: String) -> Bool {
        text.range(of: #"^[+-]\d+(\.\d+)?[+-]\d+(\.\d+)?"#, options: .regularExpression) != nil
    }

    // MARK: FLAC

    private static let vorbisNames: [AVMetadataIdentifier: String] = [
        .iTunesMetadataSongName: "TITLE", .iTunesMetadataArtist: "ARTIST", .iTunesMetadataAlbum: "ALBUM", .iTunesMetadataAlbumArtist: "ALBUMARTIST",
        .iTunesMetadataComposer: "COMPOSER", .iTunesMetadataUserGenre: "GENRE", .iTunesMetadataReleaseDate: "DATE", .iTunesMetadataUserComment: "COMMENT"]

    /// The tags as Vorbis comments and the cover as a picture block, which AVAudioFile does not write: the file
    /// is written anew beside itself with its frames unchanged, then put in its place. What it already says
    /// (the encoder's name, the channel mask) stays. True when the cover had to be left out: a block holds less
    /// than 16 MiB, and the caller has to say so or the original that holds the only copy goes to the Trash.
    @discardableResult
    func write(intoFLAC url: URL) throws -> Bool {
        var comments: [String] = [], picture: Data?
        for name in items.compactMap(\.identifier) {
            let value = values[name]
            if let field = Self.vorbisNames[name], let text = value as? String {
                comments.append("\(field)=\(text)")
            } else if name == .iTunesMetadataTrackNumber || name == .iTunesMetadataDiscNumber, let data = value as? Data, data.count >= 6 {
                let bytes = [UInt8](data), field = name == .iTunesMetadataTrackNumber ? "TRACK" : "DISC"
                let number = Int(bytes[2]) << 8 | Int(bytes[3]), total = Int(bytes[4]) << 8 | Int(bytes[5])
                if number > 0 { comments.append("\(field)NUMBER=\(number)") }
                if total > 0 { comments.append("\(field)TOTAL=\(total)") }
            } else if name == .iTunesMetadataCoverArt, picture == nil, let data = value as? Data {
                picture = data
            }
        }
        let cover = picture.flatMap(Self.pictureBlock), dropped = picture?.isEmpty == false && cover == nil
        guard !comments.isEmpty || cover != nil else { return dropped }
        let corrupt = CocoaError(.fileReadCorruptFile)
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard try file.read(upToCount: 4) == Data("fLaC".utf8) else { throw corrupt }
        var blocks: [(type: UInt8, body: Data)] = [], vendor = [UInt8]("BStoeq".utf8), kept: [[UInt8]] = []
        let written = Set(comments.map { String($0.prefix { $0 != "=" }) })
        while true {
            guard let head = try file.read(upToCount: 4).map(Array.init), head.count == 4 else { throw corrupt }
            let type = head[0] & 0x7F, size = Int(head[1]) << 16 | Int(head[2]) << 8 | Int(head[3])
            let body = size == 0 ? Data() : try file.read(upToCount: size) ?? Data()
            guard body.count == size else { throw corrupt }
            if type == 4, let found = Self.vorbis([UInt8](body)) {
                vendor = found.vendor
                kept = found.comments.filter { !written.contains(String(decoding: $0.prefix { $0 != UInt8(ascii: "=") }, as: UTF8.self).uppercased()) }
            } else if type != 1, type != 4, type != 6 || cover == nil {
                blocks.append((type, body))
            }
            if head[0] & 0x80 != 0 { break }
        }
        guard blocks.first?.type == 0 else { throw corrupt }
        let entries = kept + comments.map { [UInt8]($0.utf8) }
        var comment = Self.little(vendor.count) + vendor + Self.little(entries.count)
        for entry in entries { comment += Self.little(entry.count) + entry }
        blocks.append((4, Data(comment)))
        if let cover { blocks.append((6, cover)) }
        guard blocks.allSatisfy({ $0.body.count < 1 << 24 }) else { throw corrupt }
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".tags-\(UUID().uuidString).flac")
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard FileManager.default.createFile(atPath: temporary.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let output = try FileHandle(forWritingTo: temporary)
        do {
            var head = Data("fLaC".utf8)
            for (index, block) in blocks.enumerated() {
                head.append((index == blocks.count - 1 ? 0x80 : 0) | block.type)
                head.append(contentsOf: Self.big(block.body.count).suffix(3))
                head.append(block.body)
            }
            try output.write(contentsOf: head)
            while let chunk = try file.read(upToCount: 1 << 20), !chunk.isEmpty { try output.write(contentsOf: chunk) }
            try output.close()
        } catch {
            try? output.close()
            throw error
        }
        _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
        return dropped
    }

    /// The front cover with what ImageIO tells of it; a picture it cannot read keeps an empty type and no size.
    private static func pictureBlock(_ data: Data) -> Data? {
        guard !data.isEmpty, data.count < (1 << 24) - 4096 else { return nil }
        let source = CGImageSourceCreateWithData(data as CFData, nil)
        let properties = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) } as? [CFString: Any] ?? [:]
        let mime = source.flatMap(CGImageSourceGetType).flatMap { UTType($0 as String)?.preferredMIMEType } ?? ""
        func value(_ key: CFString) -> Int { properties[key] as? Int ?? 0 }
        let components = (properties[kCGImagePropertyColorModel] as? String == "Gray" ? 1 : 3) + (properties[kCGImagePropertyHasAlpha] as? Bool == true ? 1 : 0)
        let fields = [value(kCGImagePropertyPixelWidth), value(kCGImagePropertyPixelHeight), value(kCGImagePropertyDepth) * components, 0]
        return Data(big(3) + big(mime.utf8.count) + [UInt8](mime.utf8) + big(0) + fields.flatMap(big) + big(data.count) + [UInt8](data))
    }

    private static func vorbis(_ body: [UInt8]) -> (vendor: [UInt8], comments: [[UInt8]])? {
        var position = 0
        func take(_ count: Int) -> [UInt8]? {
            guard count >= 0, count <= body.count - position else { return nil }
            defer { position += count }
            return Array(body[position..<position + count])
        }
        func number() -> Int? { take(4).map { $0.reversed().reduce(0) { $0 << 8 | Int($1) } } }
        guard let length = number(), let vendor = take(length), let count = number() else { return nil }
        var comments: [[UInt8]] = []
        for _ in 0..<count {
            guard let length = number(), let comment = take(length) else { return nil }
            comments.append(comment)
        }
        return (vendor, comments)
    }

    private static func big(_ value: Int) -> [UInt8] { [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: value >> $0) } }
    private static func little(_ value: Int) -> [UInt8] { [0, 8, 16, 24].map { UInt8(truncatingIfNeeded: value >> $0) } }

    static func number(_ text: String, size: Int) -> Data? {
        let parts = text.split(separator: "/").map { UInt16($0.trimmingCharacters(in: .whitespaces)) ?? 0 }
        guard let number = parts.first, number > 0 else { return nil }
        let total = parts.count > 1 ? parts[1] : 0
        let bytes = [0, 0, UInt8(number >> 8), UInt8(number & 0xFF), UInt8(total >> 8), UInt8(total & 0xFF), 0, 0]
        return Data(bytes.prefix(size))
    }
}
