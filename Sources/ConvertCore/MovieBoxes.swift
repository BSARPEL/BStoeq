import Foundation

/// The two things in an MP4 or QuickTime file that AVFoundation does not give access to: tracks whose codec it
/// does not know, which it leaves out of the track list, and the creation time in the movie header.
enum MovieBoxes {
    /// Whether the movie has a sound track with something in it.
    static func hasSound(_ url: URL) -> Bool {
        guard let file = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? file.close() }
        return movie(file).filter { $0.type == "trak" }.contains { track in
            let media = children(of: track, in: file).filter { $0.type == "mdia" }.flatMap { children(of: $0, in: file) }
            guard let handler = media.first(where: { $0.type == "hdlr" }), let header = media.first(where: { $0.type == "mdhd" }),
                  bytes(handler.start + 8, 4, file) == Data("soun".utf8), let version = bytes(header.start, 1, file)?.first,
                  let duration = version == 1 ? bytes(header.start + 24, 8, file) : bytes(header.start + 16, 4, file) else { return false }
            return duration.contains { $0 != 0 }
        }
    }

    /// What each track holds, by its handler: "vide", "soun", "sbtl"… A text track that is switched off only names
    /// the chapters and is left out.
    static func trackKinds(_ url: URL) -> [String] {
        guard let file = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? file.close() }
        return movie(file).filter { $0.type == "trak" }.compactMap { track in
            let parts = children(of: track, in: file)
            let media = parts.filter { $0.type == "mdia" }.flatMap { children(of: $0, in: file) }
            guard let handler = media.first(where: { $0.type == "hdlr" }), let kind = bytes(handler.start + 8, 4, file) else { return nil }
            let flags = parts.first { $0.type == "tkhd" }.flatMap { bytes($0.start + 3, 1, file)?.first } ?? 1
            return kind == Data("text".utf8) && flags & 1 == 0 ? nil : String(decoding: kind, as: UTF8.self)
        }
    }

    /// AVAssetWriter and an export stamp the movie header with the time of the run, which photo libraries
    /// take for the day the video was made. A file that cannot be changed keeps that time.
    static func setCreationDate(_ date: Date, of url: URL) {
        let seconds = date.timeIntervalSince1970 + 2_082_844_800 // counted from 1904
        guard seconds > 0, seconds < Double(UInt32.max), let file = try? FileHandle(forUpdating: url) else { return }
        defer { try? file.close() }
        guard let header = movie(file).first(where: { $0.type == "mvhd" }), let version = bytes(header.start, 1, file)?.first else { return }
        let time = version == 1 ? withUnsafeBytes(of: UInt64(seconds).bigEndian) { Data($0) } : withUnsafeBytes(of: UInt32(seconds).bigEndian) { Data($0) }
        guard (try? file.seek(toOffset: header.start + 4)) != nil else { return }
        try? file.write(contentsOf: time)
    }

    /// `start` and `end` enclose the content, without the box's own header.
    private struct Box { let type: String, start: UInt64, end: UInt64 }

    private static func movie(_ file: FileHandle) -> [Box] {
        guard let size = try? file.seekToEnd() else { return [] }
        return boxes(from: 0, to: size, in: file).first { $0.type == "moov" }.map { children(of: $0, in: file) } ?? []
    }

    private static func children(of box: Box, in file: FileHandle) -> [Box] { boxes(from: box.start, to: box.end, in: file) }

    private static func boxes(from start: UInt64, to end: UInt64, in file: FileHandle) -> [Box] {
        var found: [Box] = [], position = start
        while end - position >= 8, let head = bytes(position, 8, file) {
            var length = number(head.prefix(4)), content = position + 8
            if length == 1, let wide = bytes(content, 8, file) { length = number(wide); content += 8 } else if length == 0 { length = end - position }
            guard length >= content - position, length <= end - position else { break }
            found.append(Box(type: String(decoding: head.suffix(4), as: UTF8.self), start: content, end: position + length))
            position += length
        }
        return found
    }

    private static func bytes(_ offset: UInt64, _ count: Int, _ file: FileHandle) -> Data? {
        guard (try? file.seek(toOffset: offset)) != nil, let data = try? file.read(upToCount: count), data.count == count else { return nil }
        return data
    }

    private static func number(_ data: Data) -> UInt64 { data.reduce(0) { $0 << 8 | UInt64($1) } }
}
