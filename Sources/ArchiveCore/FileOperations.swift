import Foundation
import Darwin

/// File-browser operations never replace existing items and keep unfinished copies hidden.
public enum FileOperations {
    public static func validateName(_ name: String) throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              name != ".", name != "..", !name.contains("/"), !name.contains(":"),
              !name.contains("\\"), !name.unicodeScalars.contains(where: ArchiveSafety.isForbidden) else {
            throw ArchiveError.message("INVALID_FILE_NAME")
        }
    }

    public static func rename(_ source: URL, to name: String) throws -> URL {
        try validateName(name)
        let destination = source.deletingLastPathComponent().appendingPathComponent(name)
        if source.lastPathComponent == name { return source }
        if itemExists(destination) {
            // A case-only rename addresses the same entry on most Mac volumes.
            // Confirm its identity so a different file can never be replaced.
            var before = stat(), after = stat()
            let sameEntry = source.withUnsafeFileSystemRepresentation { sourcePath in
                destination.withUnsafeFileSystemRepresentation { destinationPath in
                    guard let sourcePath, let destinationPath,
                          lstat(sourcePath, &before) == 0, lstat(destinationPath, &after) == 0 else { return false }
                    return before.st_dev == after.st_dev && before.st_ino == after.st_ino
                }
            }
            let caseSensitive = try source.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]).volumeSupportsCaseSensitiveNames
            guard sameEntry, caseSensitive == false,
                  source.lastPathComponent.compare(name, options: .caseInsensitive) == .orderedSame else {
                throw ArchiveError.message("DESTINATION_EXISTS")
            }
        }
        try FileManager.default.moveItem(at: source, to: destination)
        return destination
    }

    public static func copy(_ sources: [URL], to folder: URL, control: JobControl) throws -> [URL] {
        let fm = FileManager.default
        try control.check()
        guard !sources.isEmpty else { return [] }
        let root = folder.resolvingSymlinksInPath().standardizedFileURL
        for source in sources {
            let values = try source.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            let resolved = source.resolvingSymlinksInPath().standardizedFileURL
            if values.isDirectory == true && values.isSymbolicLink != true &&
                root.pathComponents.starts(with: resolved.pathComponents) {
                throw ArchiveError.message("CANNOT_COPY_INTO_SELF")
            }
        }
        let stage = folder.appendingPathComponent(".bstoeq-archive-copy-" + UUID().uuidString)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        /// A copy takes along what protects its original: "Locked" in Finder, missing rights, the rule of macOS that nobody may delete folders such as Documents.
        /// With any of these it can be neither moved nor removed. What a link leads to is never touched.
        func release(_ item: URL) {
            var info = stat()
            guard lstat(item.path, &info) == 0 else { return }
            if info.st_flags & UInt32(UF_IMMUTABLE) != 0 { lchflags(item.path, info.st_flags & ~UInt32(UF_IMMUTABLE)) }
            if let empty = acl_init(0) { acl_set_link_np(item.path, ACL_TYPE_EXTENDED, empty); acl_free(UnsafeMutableRawPointer(empty)) }
            if info.st_mode & S_IFMT == S_IFDIR { chmod(item.path, info.st_mode & 0o7777 | S_IRWXU) }
        }
        defer {
            for case let item as URL in fm.enumerator(at: stage, includingPropertiesForKeys: nil) ?? .init() { release(item) }
            try? fm.removeItem(at: stage)
        }
        var published: [URL] = []
        do {
            for (index, source) in sources.enumerated() {
                try control.check()
                let temporary = stage.appendingPathComponent(String(index))
                try fm.copyItem(at: source, to: temporary)
                try control.check()
                let isDirectory = try temporary.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
                let destination = uniqueDestination(folder.appendingPathComponent(source.lastPathComponent), isDirectory: isDirectory)
                do { try fm.moveItem(at: temporary, to: destination) } catch { release(temporary); try fm.moveItem(at: temporary, to: destination) }
                published.append(destination)
            }
            return published
        } catch {
            for (index, url) in published.enumerated() { try? fm.moveItem(at: url, to: stage.appendingPathComponent(String(index))) }
            throw error
        }
    }

    private static func itemExists(_ url: URL) -> Bool {
        var info = stat()
        return url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return false }
            return lstat(path, &info) == 0
        }
    }

    public static func uniqueDestination(_ url: URL, isDirectory: Bool) -> URL {
        guard itemExists(url) else { return url }
        // A package loses what makes it an app or a document without its extension, and "backup.tar (2).gz" is no TAR any more.
        let last = url.pathExtension, inner = url.deletingPathExtension().pathExtension
        let ext = isDirectory ? (ArchiveService.packageExtensions.contains(last.lowercased()) ? last : "")
            : inner.lowercased() == "tar" && !last.isEmpty ? inner + "." + last : last
        let base = ext.isEmpty ? url.lastPathComponent : String(url.lastPathComponent.dropLast(ext.count + 1))
        func candidate(_ suffix: String) -> URL {
            url.deletingLastPathComponent().appendingPathComponent(base + " (" + suffix + ")" + (ext.isEmpty ? "" : "." + ext))
        }
        for index in 2...100_000 {
            let next = candidate(String(index))
            if !itemExists(next) { return next }
        }
        return candidate(UUID().uuidString)
    }

}
