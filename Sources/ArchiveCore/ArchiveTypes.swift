import Foundation

public enum ArchiveFormat: String, CaseIterable, Codable, Sendable {
    case zip, sevenZip = "7z", tar, tarGzip = "tar.gz", tarBzip = "tar.bz2", tarXZ = "tar.xz", rar
    public var supportsPassword: Bool { self == .zip || self == .sevenZip || self == .rar }
    public var supportsVolumes: Bool { self == .zip || self == .sevenZip || self == .rar }
}

public struct ArchiveOptions: Codable, Equatable, Sendable {
    public var format: ArchiveFormat = .zip
    public var level = 5
    public var solid = true
    public var encryptNames = true
    public var volumeMB = 0
    public var recoveryPercent = 0
    public init() {}
}

public struct ArchiveEntry: Identifiable, Hashable, Sendable {
    public var id: String { path }
    public let path: String
    /// The name the archive holds and the engine asks for. It differs from `path` where `DOSNames` had to read it.
    public let stored: String
    public let size: Int64
    public let packedSize: Int64
    public let isDirectory: Bool
    public let modified: String
    public let crc: String
    public let encrypted: Bool
    public let isLink: Bool
    /// Empty also where the list does not tell: ZIP, 7z and HFS lists only say that something is a link.
    public let linkTarget: String
    public let isHardLink: Bool
    public var name: String { (path as NSString).lastPathComponent }
    public init(path: String, stored: String? = nil, size: Int64 = 0, packedSize: Int64 = 0, isDirectory: Bool = false,
                modified: String = "", crc: String = "", encrypted: Bool = false, isLink: Bool = false, linkTarget: String = "", isHardLink: Bool = false) {
        self.path = path; self.stored = stored ?? path; self.size = size; self.packedSize = packedSize; self.isDirectory = isDirectory
        self.modified = modified; self.crc = crc; self.encrypted = encrypted; self.isLink = isLink; self.linkTarget = linkTarget; self.isHardLink = isHardLink
    }
}

public struct ArchiveListing: Sendable {
    public var entries: [ArchiveEntry]
    public var metadata: [String: String]
    /// Whether a ZIP holds Finder's attribute files, which `entries` leaves out.
    var hasFinderFiles = false
    public var totalSize: Int64 { entries.reduce(0) { $0.addingReportingOverflow($1.size).overflow ? Int64.max : $0 + $1.size } }
    public var encrypted: Bool { entries.contains(where: \.encrypted) }
    public var format: String { metadata["Type"] ?? "" }
    public var isMultiVolume: Bool { metadata["Volumes"] != nil || metadata["Multivolume"] == "+" || metadata["Type"] == "Split" }
    public init(entries: [ArchiveEntry] = [], metadata: [String: String] = [:]) { self.entries = entries; self.metadata = metadata }

    public func children(of directory: String, search: String = "") -> [ArchiveEntry] {
        if !search.isEmpty {
            // The guide promises a search by name: a folder whose name matches must not bring along everything in it.
            return entries.filter { $0.path != "." && $0.name.matchesSearch(search) }
        }
        // tar -C folder -cf archive.tar . records the root as ".". Hide that extra
        // navigation level while keeping the exact stored names for engine selections.
        let usesDotRoot = directory.isEmpty && entries.allSatisfy { $0.path == "." || $0.path.hasPrefix("./") }
        let prefix = usesDotRoot ? "./" : (directory.isEmpty ? "" : directory + "/")
        var result: [String: ArchiveEntry] = [:]
        for entry in entries where entry.path.hasPrefix(prefix) {
            let remainder = String(entry.path.dropFirst(prefix.count))
            guard !remainder.isEmpty else { continue }
            let name = remainder.split(separator: "/", maxSplits: 1).first.map(String.init) ?? remainder
            let path = prefix + name
            if remainder.contains("/") {
                if result[path] == nil { result[path] = ArchiveEntry(path: path, isDirectory: true) }
            } else { result[path] = entry }
        }
        return result.values.sorted { a, b in
            if a.isDirectory != b.isDirectory { return a.isDirectory }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }
}

public enum ArchiveError: LocalizedError {
    case message(String)
    case engine(Int32, String)
    case password
    case unsafePath(String)
    case linksUnsupported(String)
    case cancelled
    public var errorDescription: String? {
        switch self {
        case .message(let value): return value
        case .engine(let code, let output): return "7-Zip (\(code))\n\(output)"
        case .password: return "PASSWORD_REQUIRED"
        case .unsafePath(let path): return "UNSAFE_PATH: \(path)"
        case .linksUnsupported(let path): return "LINK_UNSUPPORTED: \(path)"
        case .cancelled: return "CANCELLED"
        }
    }
}

/// Windows packs ZIP names in the code page of its command line without saying which. 7-Zip keeps every byte it
/// cannot read as a character from U+EF80 to U+EFFF.
enum DOSNames {
    /// Works on each part of a path by itself, so that a list and the unpacked files get the same names.
    static func readable(_ path: String, turkish: Bool) -> String {
        guard path.unicodeScalars.contains(where: isRaw) else { return path }
        let page = CFStringEncoding((turkish ? CFStringEncodings.dosTurkish : .dosLatin1).rawValue)
        let encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(page))
        return path.components(separatedBy: "/").map { name in
            guard name.unicodeScalars.contains(where: isRaw) else { return name }
            let bytes = name.unicodeScalars.flatMap { isRaw($0) ? [UInt8($0.value - 0xEF00)] : Array(String($0).utf8) }
            return String(bytes: bytes, encoding: encoding) ?? name
        }.joined(separator: "/")
    }
    private static func isRaw(_ scalar: Unicode.Scalar) -> Bool { (0xEF80...0xEFFF).contains(scalar.value) }
}

public enum ListingParser {
    public static func parse(_ text: String, turkish: Bool = false) throws -> ArchiveListing {
        // 7-Zip ends its lines with "\n" alone here. A carriage return is part of a name, as in Finder's "Icon\r", and has to stay for
        // the engine to find it again. Only a list whose own lines end in "\r\n" loses one per line.
        let normalized = text.contains("\r\n----------\r\n") ? text.replacingOccurrences(of: "\r\n", with: "\n") : text
        // The last one: an archive's comment comes before it and can hold such a line, too.
        guard let divider = normalized.range(of: "\n----------\n", options: .backwards) else {
            throw ArchiveError.message("INVALID_ARCHIVE_LIST")
        }
        func fields(_ block: String) -> [String: String] {
            var values: [String: String] = [:]
            for line in block.components(separatedBy: "\n") {
                if let r = line.range(of: " = ") { values[String(line[..<r.lowerBound])] = String(line[r.upperBound...]) }
            }
            return values
        }
        let metadata = fields(String(normalized[..<divider.lowerBound]))
        let entries = String(normalized[divider.upperBound...]).components(separatedBy: "\n\n").compactMap { block -> ArchiveEntry? in
            let f = fields(block)
            let streamFormats = ["gzip", "bzip2", "xz", "lzma", "Z"]
            // A .Z file stores no original size, only the packed one.
            let implicitName = streamFormats.contains(metadata["Type"] ?? "") && (f["Size"] ?? f["Packed Size"]) != nil
                ? ((metadata["Path"] ?? "Archive") as NSString).lastPathComponent : nil
            guard let stored = f["Path"] ?? implicitName.map(streamOutputName), !stored.isEmpty else { return nil }
            let attr = f["Attributes"] ?? ""
            let mode = f["Mode"] ?? ""
            let path = metadata["Type"] == "zip" ? DOSNames.readable(stored, turkish: turkish) : stored
            return ArchiveEntry(path: path, stored: stored, size: max(0, Int64(f["Size"] ?? "") ?? 0),
                packedSize: max(0, Int64(f["Packed Size"] ?? "") ?? 0),
                isDirectory: f["Folder"] == "+" || attr.hasPrefix("D") || mode.hasPrefix("d"),
                modified: f["Modified"] ?? "", crc: f["CRC"] ?? "", encrypted: f["Encrypted"] == "+",
                isLink: !(f["Symbolic Link"] ?? "").isEmpty || mode.hasPrefix("l") || attr.contains(" lrwx"), linkTarget: f["Symbolic Link"] ?? "",
                isHardLink: !(f["Hard Link"] ?? "").isEmpty)
        }
        return ArchiveListing(entries: entries, metadata: metadata)
    }
    /// The name 7-Zip gives the file in a stream that stores none. Selections and the check
    /// after extraction use it, so it has to match exactly.
    private static func streamOutputName(_ archive: String) -> String {
        let name = archive as NSString
        if name.pathExtension.isEmpty { return archive + "~" }
        return name.deletingPathExtension + (name.pathExtension.lowercased() == "taz" ? ".tar" : "")
    }
}

public enum ArchiveSafety {
    public static func validatePath(_ path: String) throws {
        let portable = path.replacingOccurrences(of: "\\", with: "/")
        let components = portable.components(separatedBy: "/")
        if path.isEmpty || portable.hasPrefix("/") || components.contains("..") || isDrive(components[0]) ||
            path.unicodeScalars.contains(where: isForbidden) {
            throw ArchiveError.unsafePath(path)
        }
    }
    /// Emoji are joined, Persian words parted and WhatsApp names marked with invisible characters that do no harm.
    /// The two that turn the reading direction around can make a program look like a picture.
    static func isForbidden(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.generalCategory == .control || scalar == "\u{202D}" || scalar == "\u{202E}"
    }
    /// "C:" at the start is a Windows drive. Any other colon is part of a name: Finder shows it as "/".
    private static func isDrive(_ component: String) -> Bool {
        component.count == 2 && component.hasSuffix(":") && component.first?.isASCII == true && component.first?.isLetter == true
    }
    /// Symbolic links may pass only where `validateLink` looks at them before anything is published.
    public static func validate(_ entries: [ArchiveEntry], symbolicLinks: Bool = false) throws {
        for entry in entries {
            try validatePath(entry.path)
            if entry.isHardLink || entry.isLink && !symbolicLinks { throw ArchiveError.linksUnsupported(entry.path) }
        }
    }
    /// A link has to lead to one of the `roots`, the names in the archive's top folder, or to something in them. ".." may
    /// only stand at its start, where it climbs real folders: after a name it would start from wherever another link leads.
    static func validateLink(_ path: String, to target: String, roots: Set<String>) throws {
        let steps = target.split(separator: "/").filter { $0 != "." }, up = steps.prefix { $0 == ".." }.count
        let folders = path.split(separator: "/").dropLast()
        let place = folders.dropLast(up) + steps.dropFirst(up)
        guard !target.isEmpty, !target.hasPrefix("/"), up <= folders.count, let root = place.first, roots.contains(String(root)),
              (try? validatePath(place.joined(separator: "/"))) != nil else { throw ArchiveError.linksUnsupported(path) }
    }
    /// Reject archive paths that would overwrite one another on the destination volume.
    public static func validateDestinations(_ entries: [ArchiveEntry], caseSensitive: Bool) throws {
        var destinations: [String: Bool] = [:]
        func key(_ path: String) -> String {
            let normalized = path.precomposedStringWithCanonicalMapping
            return caseSensitive ? normalized : normalized.folding(options: [.caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        }
        for entry in entries {
            try validatePath(entry.path)
            let components = entry.path.replacingOccurrences(of: "\\", with: "/").split(separator: "/").filter { $0 != "." }
            guard !components.isEmpty else {
                if entry.isDirectory { continue }
                throw ArchiveError.unsafePath(entry.path)
            }
            // A folder that is listed twice overwrites nothing. A link never counts as one, so nothing can go through it.
            let destination = key(components.joined(separator: "/")), isFolder = entry.isDirectory && !entry.isLink
            if let earlier = destinations[destination], !(earlier && isFolder) { throw ArchiveError.message("ARCHIVE_PATH_CONFLICT: " + entry.path) }
            destinations[destination] = isFolder
        }
        for entry in entries {
            let components = entry.path.replacingOccurrences(of: "\\", with: "/").split(separator: "/").filter { $0 != "." }
            guard components.count > 1 else { continue }
            for count in 1..<components.count {
                if destinations[key(components.prefix(count).joined(separator: "/"))] == false {
                    throw ArchiveError.message("ARCHIVE_PATH_CONFLICT: " + entry.path)
                }
            }
        }
    }
    public static func uniqueDestination(_ url: URL) -> URL {
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) { return url }
        for index in 2...100_000 {
            let next = url.deletingLastPathComponent().appendingPathComponent(url.lastPathComponent + " (\(index))")
            if !fm.fileExists(atPath: next.path) { return next }
        }
        return url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
    }
}
