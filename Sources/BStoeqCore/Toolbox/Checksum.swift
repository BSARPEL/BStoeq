import CryptoKit
import Foundation

public enum ChecksumAlgorithm: String, CaseIterable, Sendable {
    case crc32 = "CRC32", md5 = "MD5", sha1 = "SHA-1", sha256 = "SHA-256", sha512 = "SHA-512"
}

public enum Checksum {
    /// All digests of a file in one pass. Blocking; call it off the main thread.
    public static func file(_ url: URL, progress: (Double) -> Void = { _ in },
                            isCancelled: () -> Bool = { false }) throws -> [ChecksumAlgorithm: String] {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let total = Double((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        var md5 = Insecure.MD5(), sha1 = Insecure.SHA1(), sha256 = SHA256(), sha512 = SHA512(), crc = CRC32()
        var done = 0.0
        while true {
            if isCancelled() { throw CancellationError() }
            let more = try autoreleasepool { () -> Bool in
                guard let data = try handle.read(upToCount: 4 << 20), !data.isEmpty else { return false }
                md5.update(data: data); sha1.update(data: data); sha256.update(data: data); sha512.update(data: data); crc.update(data)
                done += Double(data.count)
                return true
            }
            if !more { break }
            if total > 0 { progress(min(1, done / total)) }
        }
        return [.crc32: String(format: "%08x", crc.value), .md5: hex(md5.finalize()), .sha1: hex(sha1.finalize()),
                .sha256: hex(sha256.finalize()), .sha512: hex(sha512.finalize())]
    }

    private static func hex<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    /// The algorithm whose digest the text holds, or nil. Pages and tools write labels, names, quotes and spaces around and into a digest,
    /// so the computed ones are looked for in the text. The strongest comes first, as a page may show several.
    public static func match(_ text: String, in digests: [ChecksumAlgorithm: String]) -> ChecksumAlgorithm? {
        let lower = text.lowercased(), joined = lower.filter { !$0.isWhitespace }, digits = lower.filter(\.isHexDigit)
        for algorithm in ChecksumAlgorithm.allCases.reversed() where algorithm != .crc32 {
            if let digest = digests[algorithm], digits.contains(digest) || text.contains(base64(digest)) { return algorithm }
        }
        // Eight digits can be part of a name, and a file with a given CRC32 is easily made: beside a longer digest, which then differs, they prove nothing.
        let runs = [lower, joined].flatMap { $0.split { !$0.isHexDigit } }
        return !runs.contains { $0.count >= 32 } && runs.contains { $0 == digests[.crc32] ?? "" } ? .crc32 : nil
    }
    /// The way web pages and package managers write a digest ("sha256-…="), without the filling at the end.
    private static func base64(_ digest: String) -> String {
        Data(stride(from: 0, to: digest.count, by: 2).compactMap { UInt8(digest.dropFirst($0).prefix(2), radix: 16) }).base64EncodedString().replacingOccurrences(of: "=", with: "")
    }
}

struct CRC32 {
    private static let table: [UInt32] = (0..<256).map { index in
        (0..<8).reduce(UInt32(index)) { value, _ in value & 1 == 1 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1 }
    }
    private var state: UInt32 = 0xFFFF_FFFF
    var value: UInt32 { ~state }
    mutating func update(_ data: Data) {
        var crc = state
        data.withUnsafeBytes { bytes in
            Self.table.withUnsafeBufferPointer { table in
                for byte in bytes { crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
            }
        }
        state = crc
    }
}
