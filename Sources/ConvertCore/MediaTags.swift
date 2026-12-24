import AVFoundation

/// The tags of a sound or video file and the date, place and camera of a recording, for the files
/// AVFoundation writes. Its writers drop an item from another format's key space (ID3, Vorbis comments,
/// QuickTime user data) without a word, so each one is written anew under a name MPEG-4 and QuickTime take.
struct MediaTags: @unchecked Sendable {
    var items: [AVMetadataItem] = []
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
        if let item = try? await asset.load(.creationDate), let date = try? await item.load(.dateValue) {
            tags.created = date
            add(.commonIdentifierCreationDate, (remark ?? date.formatted(.iso8601)) as NSString, nil)
        }
        return tags
    }

    /// ISO 6709, as in "+41.0082+028.9784+039.000/".
    static func isPosition(_ text: String) -> Bool {
        text.range(of: #"^[+-]\d+(\.\d+)?[+-]\d+(\.\d+)?"#, options: .regularExpression) != nil
    }

    static func number(_ text: String, size: Int) -> Data? {
        let parts = text.split(separator: "/").map { UInt16($0.trimmingCharacters(in: .whitespaces)) ?? 0 }
        guard let number = parts.first, number > 0 else { return nil }
        let total = parts.count > 1 ? parts[1] : 0
        let bytes = [0, 0, UInt8(number >> 8), UInt8(number & 0xFF), UInt8(total >> 8), UInt8(total & 0xFF), 0, 0]
        return Data(bytes.prefix(size))
    }
}
