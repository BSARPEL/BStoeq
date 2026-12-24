import Foundation
import Darwin

public struct ArchiveService: Sendable {
    public let tool: URL
    public let rarTool: URL?
    public init(tool: URL, rarTool: URL? = nil) { self.tool = tool; self.rarTool = rarTool }
    private func isCompressedTar(_ archive: URL) -> Bool {
        [".tar.gz", ".tar.bz2", ".tar.xz", ".tgz", ".tbz", ".tbz2", ".txz"].contains { archive.lastPathComponent.lowercased().hasSuffix($0) }
    }
    /// The "important usage" figure includes space macOS can free, but it reads 0 on external
    /// drives and disk images, where only the plain figure is right.
    static func freeSpace(important: Int64?, plain: Int?) -> Int64? { [important, plain.map(Int64.init)].compactMap { $0 }.max() }
    private func freeSpace(at folder: URL) throws -> Int64? {
        let values = try folder.resolvingSymlinksInPath().resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        return Self.freeSpace(important: values.volumeAvailableCapacityForImportantUsage, plain: values.volumeAvailableCapacity)
    }
    public func list(_ archive: URL, password: String = "", control: JobControl) async throws -> ArchiveListing {
        if isCompressedTar(archive) {
            let temporary = try temporaryFolder()
            defer { try? FileManager.default.removeItem(at: temporary) }
            let inner = try await unpackTarLayer(archive, at: temporary, control: control)
            var listing = try await rawList(inner, password: password, control: control)
            listing.metadata["Container"] = archive.pathExtension.uppercased()
            return listing
        }
        return try await rawList(archive, password: password, control: control)
    }
    private func rawList(_ archive: URL, password: String = "", control: JobControl) async throws -> ArchiveListing {
        // Switches must precede --, which allows archive names that start with '-'. Only -spd
        // makes '?' and '*' in a name literal; without it other archives would match too.
        let args = ["l", "-slt", "-sccUTF-8", "-spd", "--", archive.path]
        let result = try await ProcessRunner.run(tool: tool, arguments: args, password: password, control: control)
        var listing = try ListingParser.parse(result)
        if listing.format == "HFS" {
            // The parser has already dropped the carriage return at the end of the first name.
            let hidden = Self.hfsSystemFolders.map { $0.trimmingCharacters(in: .newlines) }
            listing.entries.removeAll { entry in
                let parts = entry.path.split(separator: "/")
                return parts.count > 1 && hidden.contains(String(parts[1]))
            }
        }
        return listing
    }
    /// Bookkeeping folders in the root of every HFS+ volume. Finder never shows them.
    private static let hfsSystemFolders = [".HFS+ Private Directory Data\r", "[HFS+ Private Data]"]
    public func test(_ archive: URL, password: String = "", control: JobControl,
                     output: @escaping @Sendable (String) -> Void = { _ in }) async throws -> String {
        if isCompressedTar(archive) {
            let temporary = try temporaryFolder()
            defer { try? FileManager.default.removeItem(at: temporary) }
            let inner = try await unpackTarLayer(archive, at: temporary, control: control)
            return try await test(inner, password: password, control: control, output: output)
        }
        return try await ProcessRunner.run(tool: tool, arguments: ["t", "-sccUTF-8", "-bsp1", "-spd", "--", archive.path], password: password, control: control, output: output)
    }

    public func hash(_ files: [URL], control: JobControl, output: @escaping @Sendable (String) -> Void = { _ in }) async throws -> String {
        try await ProcessRunner.run(tool: tool, arguments: ["h", "-scrcSHA256", "-spd", "--"] + files.map(\.path), control: control, output: output)
    }

    public func extract(_ archive: URL, to parent: URL, paths: [String] = [], password: String = "",
                        control: JobControl, output: @escaping @Sendable (String) -> Void = { _ in }) async throws -> URL {
        try await extract(archive, downloadedAs: archive, to: parent, paths: paths, password: password, control: control, output: output)
    }
    /// `original` is the file the user has; for a compressed TAR `archive` is the layer unpacked from it.
    private func extract(_ archive: URL, downloadedAs original: URL, to parent: URL, paths: [String], password: String,
                         control: JobControl, output: @escaping @Sendable (String) -> Void) async throws -> URL {
        if isCompressedTar(archive) {
            let temporary = try temporaryFolder()
            defer { try? FileManager.default.removeItem(at: temporary) }
            let inner = try await unpackTarLayer(archive, at: temporary, control: control)
            return try await extract(inner, downloadedAs: original, to: parent, paths: paths, password: password, control: control, output: output)
        }
        let listing = try await list(archive, password: password, control: control)
        try ArchiveSafety.validate(listing.entries)
        let selectedEntries = try entries(matching: paths, in: listing)
        let fm = FileManager.default
        // A linked folder can lead to another disk; its own values describe the disk that holds the link.
        let volume = try parent.resolvingSymlinksInPath().resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
        try ArchiveSafety.validateDestinations(selectedEntries, caseSensitive: volume.volumeSupportsCaseSensitiveNames == true)
        let selectedSize = ArchiveListing(entries: selectedEntries).totalSize
        if let free = try freeSpace(at: parent), selectedSize > free { throw ArchiveError.message("NOT_ENOUGH_SPACE") }
        let stage = parent.appendingPathComponent(".bstoeq-archive-extract-" + UUID().uuidString)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: stage) }
        let content = stage.appendingPathComponent("content")
        try fm.createDirectory(at: content, withIntermediateDirectories: false)
        // -sns- keeps extended attributes in disk images from becoming files named "name:attribute".
        var args = ["x", "-y", "-sccUTF-8", "-bsp1", "-spd", "-sns-", "-o" + content.path]
        if listing.format == "HFS" {
            let volumes = Set(listing.entries.compactMap { $0.path.split(separator: "/").first })
            args += volumes.flatMap { volume in Self.hfsSystemFolders.map { "-x!" + volume + "/" + $0 } }
        }
        if !paths.isEmpty {
            let selections = selectedEntries.map(\.path)
            let file = stage.appendingPathComponent("selections.txt")
            try listFile(selections).write(to: file, atomically: true, encoding: .utf8)
            args += ["-scsUTF-8", "-i@" + file.path]
        }
        args += ["--", archive.path]
        _ = try await ProcessRunner.run(tool: tool, arguments: args, password: password, control: control, output: output)
        try control.check()
        try validateExtractedTree(content)
        // 7-Zip can return success with zero files when a displayed, sanitized name
        // does not match the actual archive entry. Never publish that as extraction success.
        for entry in selectedEntries {
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: content.appendingPathComponent(entry.path).path, isDirectory: &isDirectory),
                  isDirectory.boolValue == entry.isDirectory else { throw ArchiveError.message("INVALID_ARCHIVE_LIST") }
        }
        try copyQuarantine(from: original, to: content)
        let destination = ArchiveSafety.uniqueDestination(parent.appendingPathComponent(Self.folderName(for: archive.lastPathComponent)))
        try fm.moveItem(at: content, to: destination)
        return destination
    }

    /// The folder an archive is extracted into: its name without one archive extension.
    static func folderName(for archive: String) -> String {
        var name = archive
        if name.hasSuffix(".001") { name.removeLast(4) }
        // Longer suffixes first, so that .tar.gz goes as a whole.
        let suffixes = [".tar.gz", ".tar.bz2", ".tar.xz", ".tar.lzma", ".tar.z", ".tgz", ".tbz2", ".tbz", ".txz", ".7z", ".zip", ".rar", ".tar",
                        ".gz", ".bz2", ".xz", ".lzma", ".z", ".cab", ".iso", ".dmg", ".xar", ".arj", ".wim", ".deb", ".rpm", ".jar", ".war", ".cpio", ".lzh"]
        if let suffix = suffixes.first(where: { name.lowercased().hasSuffix($0) }) {
            name.removeLast(suffix.count)
        }
        // Foo.app.zip holds Foo.app. A plain folder of that name would look like a broken app in Finder.
        let packages: Set<String> = ["app", "appex", "bundle", "framework", "plugin", "kext", "pkg", "mpkg", "prefpane", "qlgenerator", "saver", "service",
                                     "pages", "numbers", "key", "rtfd", "download", "playground", "xcodeproj", "xcworkspace", "photoslibrary"]
        if packages.contains((name as NSString).pathExtension.lowercased()) { name = (name as NSString).deletingPathExtension }
        return name.isEmpty ? "Archive" : name
    }

    /// Files from a downloaded archive stay marked as downloaded, as with Archive Utility.
    /// Without the mark macOS skips its first-launch check on an app inside.
    private func copyQuarantine(from archive: URL, to content: URL) throws {
        let name = "com.apple.quarantine"
        let length = getxattr(archive.path, name, nil, 0, 0, 0)
        guard length > 0 else { return }
        var value = [UInt8](repeating: 0, count: length)
        guard getxattr(archive.path, name, &value, length, 0, 0) == length else { throw CocoaError(.fileReadUnknown) }
        // Collected first: some file systems store attributes in extra files beside the items.
        let items = FileManager.default.enumerator(at: content, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
        for item in [content] + items {
            var info = stat()
            guard lstat(item.path, &info) == 0 else { throw POSIXError(POSIXError.Code(rawValue: errno) ?? .EIO) }
            // Read-only files refuse new attributes, even from their owner.
            let locked = info.st_mode & S_IWUSR == 0
            if locked { chmod(item.path, info.st_mode & 0o7777 | S_IWUSR) }
            let failure = setxattr(item.path, name, value, length, 0, XATTR_NOFOLLOW) == 0 ? 0 : errno
            if locked { chmod(item.path, info.st_mode & 0o7777) }
            if failure == ENOTSUP { return }
            // On external drives a "._name" file holds another item's attributes and takes none itself.
            if failure == EPERM && item.lastPathComponent.hasPrefix("._") { continue }
            if failure != 0 { throw POSIXError(POSIXError.Code(rawValue: failure) ?? .EIO) }
        }
    }

    private func entries(matching paths: [String], in listing: ArchiveListing) throws -> [ArchiveEntry] {
        guard !paths.isEmpty else { return listing.entries }
        for path in paths { try ArchiveSafety.validatePath(path) }
        let requested = Set(paths.map { $0[...] })
        var missing = requested
        let selected = listing.entries.filter { entry in
            var path = entry.path[...]
            var included = false
            // A folder selection also covers descendants in archives without explicit directory entries.
            while !path.isEmpty {
                if requested.contains(path) {
                    missing.remove(path)
                    included = true
                }
                guard let separator = path.lastIndex(of: "/") else { break }
                path = path[..<separator]
            }
            return included
        }
        guard missing.isEmpty else { throw ArchiveError.message("ARCHIVE_CHANGED") }
        return selected
    }

    /// 7-Zip trims every line of a list file and then removes one pair of surrounding
    /// quotes. Quoting each name keeps its leading and trailing spaces and its own quotes.
    private func listFile(_ names: [String]) -> String {
        names.map { "\"" + $0 + "\"" }.joined(separator: "\n")
    }

    private func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bstoeq-archive-tar-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        return url
    }
    private func unpackTarLayer(_ archive: URL, at temporary: URL, control: JobControl) async throws -> URL {
        let outer = try await rawList(archive, control: control)
        try ArchiveSafety.validate(outer.entries)
        guard outer.entries.count == 1, let entry = outer.entries.first, !entry.isDirectory else { throw ArchiveError.message("INVALID_ARCHIVE_LIST") }
        if let free = try freeSpace(at: temporary), entry.size > free { throw ArchiveError.message("NOT_ENOUGH_SPACE") }
        _ = try await ProcessRunner.run(tool: tool, arguments: ["x", "-y", "-spd", "-sns-", "-o" + temporary.path, "--", archive.path], control: control)
        try validateExtractedTree(temporary)
        // Streams without an embedded filename use extension-specific names when
        // extracting (.tbz/.txz become .tar), which can differ from the listing fallback.
        let extractedFiles = try FileManager.default.subpathsOfDirectory(atPath: temporary.path).map {
            temporary.appendingPathComponent($0)
        }.filter { try $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true }
        guard extractedFiles.count == 1, let extracted = extractedFiles.first else { throw ArchiveError.message("INVALID_ARCHIVE_LIST") }
        var name = archive.deletingPathExtension().lastPathComponent
        if !name.lowercased().hasSuffix(".tar") { name += ".tar" }
        let inner = temporary.appendingPathComponent(name)
        if inner.standardizedFileURL != extracted.standardizedFileURL { try FileManager.default.moveItem(at: extracted, to: inner) }
        return inner
    }

    private func validateExtractedTree(_ content: URL) throws {
        let fm = FileManager.default
        // Do not publish an unexpected link or device produced by an unsupported archive encoding.
        if let enumerator = fm.enumerator(at: content, includingPropertiesForKeys: [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey]) {
            for case let url as URL in enumerator {
                try ArchiveSafety.validatePath(String(url.path.dropFirst(content.path.count + 1)))
                let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey])
                if values.isSymbolicLink == true || (values.isRegularFile != true && values.isDirectory != true) {
                    throw ArchiveError.linksUnsupported(url.lastPathComponent)
                }
            }
        }
    }

    private func validateDestinationOutsideSources(_ destination: URL, files: [URL]) throws {
        let targetPath = destination.resolvingSymlinksInPath().standardizedFileURL.path
        for file in files {
            guard FileManager.default.fileExists(atPath: file.path) else { throw ArchiveError.message("SOURCE_MISSING: " + file.lastPathComponent) }
            if try file.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
                let sourcePath = file.resolvingSymlinksInPath().standardizedFileURL.path
                let prefix = sourcePath == "/" ? "/" : sourcePath + "/"
                if targetPath == sourcePath || targetPath.hasPrefix(prefix) {
                    throw ArchiveError.message("DESTINATION_INSIDE_SOURCE")
                }
            }
        }
    }

    /// Finder keeps a folder's custom icon in a hidden file with this name. No other system can
    /// use it and its control character would make the archive unreadable, so it stays out.
    private static let iconFile = "Icon\r"
    private func isIconFile(_ url: URL) -> Bool {
        url.lastPathComponent == Self.iconFile && (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
    }

    private func validateSources(_ files: [URL], control: JobControl) throws {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
        func validate(_ url: URL) throws -> Bool {
            try control.check()
            if isIconFile(url) { return false }
            try ArchiveSafety.validatePath(url.lastPathComponent)
            let values = try url.resourceValues(forKeys: Set(keys))
            guard values.isSymbolicLink != true, values.isRegularFile == true || values.isDirectory == true else {
                throw ArchiveError.linksUnsupported(url.lastPathComponent)
            }
            return values.isDirectory == true
        }
        for file in files {
            guard fm.fileExists(atPath: file.path) else { throw ArchiveError.message("SOURCE_MISSING: " + file.lastPathComponent) }
            if try validate(file) {
                var readError: Error?
                guard let enumerator = fm.enumerator(at: file, includingPropertiesForKeys: keys, errorHandler: { _, error in
                    readError = error; return false
                }) else { throw ArchiveError.message("SOURCE_MISSING: " + file.lastPathComponent) }
                for case let child as URL in enumerator { _ = try validate(child) }
                if let readError { throw readError }
            }
        }
    }

    /// The file create() writes. A compressed TAR always gets an extension of its own: 7-Zip would
    /// name it "Backup.gz", which reads as a single packed file. The other formats keep a name
    /// that has any extension and get theirs otherwise, which is also what 7-Zip does.
    public static func destination(_ url: URL, format: ArchiveFormat) -> URL {
        let target = url.standardizedFileURL, name = target.lastPathComponent.lowercased()
        let fits = switch format {
        case .tarGzip: [".tar.gz", ".tgz"].contains(where: name.hasSuffix)
        case .tarBzip: [".tar.bz2", ".tbz", ".tbz2"].contains(where: name.hasSuffix)
        case .tarXZ: [".tar.xz", ".txz"].contains(where: name.hasSuffix)
        case .zip, .sevenZip, .tar, .rar: name.contains(".")
        }
        return fits ? target : target.deletingLastPathComponent().appendingPathComponent(target.lastPathComponent + "." + format.rawValue)
    }
    /// Whether a destination, or a volume that would belong to it, already exists.
    public static func isTaken(_ target: URL, options: ArchiveOptions) throws -> Bool {
        let fm = FileManager.default
        if fm.fileExists(atPath: target.path) { return true }
        guard options.volumeMB > 0 && options.format.supportsVolumes else { return false }
        let siblings = try fm.contentsOfDirectory(at: target.deletingLastPathComponent(), includingPropertiesForKeys: nil)
        let prefix = target.lastPathComponent + "."
        return siblings.contains { url in
            let name = url.lastPathComponent
            guard name.hasPrefix(prefix) else { return false }
            let suffix = name.dropFirst(prefix.count)
            return !suffix.isEmpty && suffix.allSatisfy(\.isNumber)
        }
    }

    public func create(files: [URL], at destination: URL, options: ArchiveOptions, password: String = "",
                       control: JobControl, output: @escaping @Sendable (String) -> Void = { _ in }) async throws -> [URL] {
        guard !files.isEmpty else { throw ArchiveError.message("NO_SELECTION") }
        guard (0...9).contains(options.level), options.volumeMB >= 0, options.volumeMB <= 1_000_000,
              (0...100).contains(options.recoveryPercent) else { throw ArchiveError.message("INVALID_OPTIONS") }
        if !password.isEmpty && (!options.format.supportsPassword || password.contains("\n") || password.contains("\r")) {
            throw ArchiveError.message("INVALID_PASSWORD")
        }
        let fm = FileManager.default
        let target = Self.destination(destination, format: options.format)
        guard try !Self.isTaken(target, options: options) else { throw ArchiveError.message("DESTINATION_EXISTS") }
        try validateDestinationOutsideSources(target, files: files)
        try validateSources(files, control: control)
        let files = files.filter { !isIconFile($0) }
        guard !files.isEmpty else { throw ArchiveError.message("NO_SELECTION") }
        var root = files[0].deletingLastPathComponent().standardizedFileURL
        while !files.allSatisfy({ $0.standardizedFileURL.path.hasPrefix(root.path == "/" ? "/" : root.path + "/") }) {
            root.deleteLastPathComponent()
        }
        let names = try files.map { file -> String in
            let relative = String(file.standardizedFileURL.path.dropFirst(root.path == "/" ? 1 : root.path.count + 1))
            try ArchiveSafety.validatePath(relative)
            return "./" + relative
        }
        let stage = target.deletingLastPathComponent().appendingPathComponent(".bstoeq-archive-create-" + UUID().uuidString)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: stage) }
        let outputFolder = stage.appendingPathComponent("output")
        try fm.createDirectory(at: outputFolder, withIntermediateDirectories: false)
        let result = outputFolder.appendingPathComponent(target.lastPathComponent)
        let inputList = stage.appendingPathComponent("inputs.txt")
        try listFile(names).write(to: inputList, atomically: true, encoding: .utf8)
        let inputArgs = ["-scsUTF-8", "-spd", "-xr!" + Self.iconFile, "-i@" + inputList.path]
        if options.format == .rar {
            guard let rarTool else { throw ArchiveError.message("RAR_ENGINE_REQUIRED") }
            // The optional RAR binary is user supplied and remains outside the app bundle.
            // A plain mask applies to the top folder only, one with a wildcard to the folders below it.
            var args = ["a", "-r", "-y", "-m\(min(options.level, 5))", "-x" + Self.iconFile, "-x*/" + Self.iconFile]
            if options.solid { args += ["-s"] }
            if options.volumeMB > 0 { args += ["-v\(options.volumeMB)m"] }
            if options.recoveryPercent > 0 { args += ["-rr\(options.recoveryPercent)p"] }
            if !password.isEmpty { args += [options.encryptNames ? "-hp" : "-p"] }
            args += ["--", result.path] + names
            _ = try await ProcessRunner.run(tool: rarTool, arguments: args, directory: root, password: password, control: control, output: output)
        } else if [.tarGzip, .tarBzip, .tarXZ].contains(options.format) {
            let intermediate = stage.appendingPathComponent("payload.tar")
            _ = try await ProcessRunner.run(tool: tool, arguments: ["a", "-ttar", "-sccUTF-8", "-bsp1"] + inputArgs +
                ["--", intermediate.path], directory: root, control: control, output: output)
            let format = options.format == .tarGzip ? "gzip" : options.format == .tarBzip ? "bzip2" : "xz"
            _ = try await ProcessRunner.run(tool: tool, arguments: ["a", "-t" + format, "-mx=\(options.level)", "-bsp1", "-spd", "--", result.path, intermediate.path], control: control, output: output)
        } else {
            var args = ["a", "-t" + options.format.rawValue, "-mx=\(options.level)", "-sccUTF-8", "-bsp1"]
            if options.format == .sevenZip { args += ["-ms=" + (options.solid ? "on" : "off")] }
            if options.volumeMB > 0 && options.format.supportsVolumes { args += ["-v\(options.volumeMB)m"] }
            if !password.isEmpty {
                args += ["-p"]
                if options.format == .zip { args += ["-mem=AES256"] }
                if options.format == .sevenZip && options.encryptNames { args += ["-mhe=on"] }
            }
            args += inputArgs + ["--", result.path]
            _ = try await ProcessRunner.run(tool: tool, arguments: args, directory: root, password: password, control: control, output: output)
        }
        try control.check()
        let outputs = try fm.contentsOfDirectory(at: outputFolder, includingPropertiesForKeys: nil).filter {
            $0.lastPathComponent == target.lastPathComponent || $0.lastPathComponent.hasPrefix(target.lastPathComponent + ".") ||
            (options.format == .rar && $0.pathExtension == "rar")
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !outputs.isEmpty else { throw ArchiveError.message("NO_OUTPUT") }
        let targets = outputs.map { target.deletingLastPathComponent().appendingPathComponent($0.lastPathComponent) }
        guard !targets.contains(where: { fm.fileExists(atPath: $0.path) }) else { throw ArchiveError.message("DESTINATION_EXISTS") }
        var published: [URL] = []
        do {
            for (source, destination) in zip(outputs, targets) { try fm.moveItem(at: source, to: destination); published.append(destination) }
        } catch {
            for url in published { try? fm.moveItem(at: url, to: stage.appendingPathComponent(url.lastPathComponent)) }
            throw error
        }
        return targets
    }

    public enum Edit: Sendable { case add([URL]), delete([String]), rename(String, String) }
    public func edit(_ archive: URL, operation: Edit, password: String = "", control: JobControl,
                     output: @escaping @Sendable (String) -> Void = { _ in }) async throws {
        // Work on the real file: copying a link would back up and replace the link instead.
        let archive = archive.resolvingSymlinksInPath()
        let listing = try await list(archive, password: password, control: control)
        guard ["7z", "zip", "tar"].contains(listing.format.lowercased()), !listing.isMultiVolume, !listing.encrypted,
              listing.metadata["Container"] == nil else {
            throw ArchiveError.message("READ_ONLY_FORMAT")
        }
        let fm = FileManager.default
        let stage = archive.deletingLastPathComponent().appendingPathComponent(".bstoeq-archive-edit-" + UUID().uuidString)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: stage) }
        // 7-Zip adds an extension to an archive name without one and would then update another file.
        let copy = stage.appendingPathComponent("archive." + listing.format.lowercased())
        let oldAttributes = try fm.attributesOfItem(atPath: archive.path)
        try fm.copyItem(at: archive, to: copy)
        func engine(_ command: String, _ names: [String], switches: [String] = [], directory: URL? = nil) async throws {
            let path = copy.path.decomposedStringWithCanonicalMapping
            let args = [command, "-spd", "-sccUTF-8"] + switches + (password.isEmpty ? [] : ["-p"]) + ["--", path] + names
            _ = try await ProcessRunner.run(tool: tool, arguments: args, exactArguments: true, directory: directory, password: password, control: control, output: output)
        }
        /// 7-Zip strips "./" from the names it is given, so it finds no stored "./name" to delete.
        /// Only rn matches such names; it gives them one that d can find.
        func remove(_ paths: [String]) async throws {
            let dotted = Dictionary(uniqueKeysWithValues: Set(paths.filter { $0.hasPrefix("./") }).map { ($0, "bstoeq-removed-" + UUID().uuidString) })
            // A folder takes its contents along, so they no longer exist under their own names.
            let roots = dotted.filter { path, _ in
                var parent = path[...]
                while let separator = parent.lastIndex(of: "/") {
                    parent = parent[..<separator]
                    if dotted[String(parent)] != nil { return false }
                }
                return true
            }
            if !roots.isEmpty { try await engine("rn", roots.flatMap { [$0.key, $0.value] }) }
            try await engine("d", paths.filter { dotted[$0] == nil } + roots.values)
        }
        let isDone: (ArchiveListing) -> Bool
        switch operation {
        case .add(let inputs):
            guard let parent = inputs.first?.deletingLastPathComponent() else { throw ArchiveError.message("NO_SELECTION") }
            guard inputs.allSatisfy({ $0.deletingLastPathComponent() == parent }) else { throw ArchiveError.message("SAME_FOLDER_REQUIRED") }
            try validateDestinationOutsideSources(archive, files: inputs)
            try validateSources(inputs, control: control)
            let files = inputs.filter { !isIconFile($0) }
            guard !files.isEmpty else { throw ArchiveError.message("NO_SELECTION") }
            // "./name" and "name" are the same place. The new file replaces the old entry, and a
            // folder is merged into the old one, as 7-Zip does for names without the "./".
            // Strings compare equal whatever form their accents have; the engine needs the stored one.
            var plain: Set<String> = [], dotted: [String: (stored: String, isFolder: Bool)] = [:]
            for entry in listing.entries {
                let parts = entry.path.split(separator: "/", maxSplits: 2).map(String.init)
                if parts.first != ".", let name = parts.first { plain.insert(name) }
                else if parts.count > 1 { dotted[parts[1]] = (parts[1], parts.count > 2 || entry.isDirectory) }
            }
            let names = Set(files.map(\.lastPathComponent))
            let replaced = names.filter { dotted[$0]?.isFolder == false }, merged = names.filter { dotted[$0]?.isFolder == true }
            if let twice = merged.first(where: plain.contains) { throw ArchiveError.message("ARCHIVE_PATH_CONFLICT: ./" + twice) }
            if !replaced.isEmpty { try await remove(replaced.map { "./" + dotted[$0]!.stored }) }
            if !merged.isEmpty { try await engine("rn", merged.flatMap { ["./" + dotted[$0]!.stored, dotted[$0]!.stored] }) }
            // Entries that differ from what is added only in the form of their accents take the form of the new
            // ones first. The engine compares bytes and would otherwise put the new file beside the old one.
            let added = Self.names(of: files)
            for (old, new) in Self.respelled(listing.entries.map { $0.path.hasPrefix("./") ? String($0.path.dropFirst(2)) : $0.path }, like: added) {
                try await engine("rn", [old, new])
            }
            func size(_ file: URL) -> Int64? { (try? fm.attributesOfItem(atPath: file.path))?[.size] as? Int64 }
            let sizes = files.map(size)
            try await engine("a", files.map { "./" + $0.lastPathComponent }, switches: ["-bsp1", "-y", "-xr!" + Self.iconFile], directory: parent)
            isDone = { result in
                let entries = Dictionary(result.entries.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
                var seen = Set<String>()
                // The same name twice cannot be extracted any more.
                guard result.entries.allSatisfy({ added[$0.path] == nil || seen.insert($0.path).inserted }) else { return false }
                return zip(files, sizes).allSatisfy { file, before in
                    guard let entry = entries[file.lastPathComponent] else { return false }
                    // A log can grow while it is being added.
                    guard !entry.isDirectory, let before, let now = size(file) else { return true }
                    return (min(before, now)...max(before, now)).contains(entry.size)
                }
            }
        case .delete(let paths):
            guard !paths.isEmpty else { throw ArchiveError.message("NO_SELECTION") }
            let removed = Set(try entries(matching: paths, in: listing).map(\.path))
            try await remove(paths)
            isDone = { !$0.entries.contains { removed.contains($0.path) } }
        case .rename(let old, let new):
            try ArchiveSafety.validatePath(old); try ArchiveSafety.validatePath(new)
            let moved = listing.entries.filter { $0.path == old || $0.path.hasPrefix(old + "/") }
            guard !moved.isEmpty else { throw ArchiveError.message("NO_SELECTION") }
            guard old != new, !new.hasPrefix(old + "/"), !listing.entries.contains(where: { $0.path == new || $0.path.hasPrefix(new + "/") }) else { throw ArchiveError.message("DESTINATION_EXISTS") }
            let renamed = listing.entries.map { entry -> ArchiveEntry in
                guard entry.path == old || entry.path.hasPrefix(old + "/") else { return entry }
                return ArchiveEntry(path: new + entry.path.dropFirst(old.count), isDirectory: entry.isDirectory)
            }
            try ArchiveSafety.validateDestinations(renamed, caseSensitive: true)
            try await engine("rn", [old, new])
            isDone = { result in
                let paths = Set(result.entries.map(\.path))
                return moved.allSatisfy { !paths.contains($0.path) && paths.contains(new + $0.path.dropFirst(old.count)) }
            }
        }
        // 7-Zip also returns success when no name matched. Never replace the original with an unchanged copy.
        guard isDone(try await list(copy, password: password, control: control)) else { throw ArchiveError.message("EDIT_NOT_APPLIED") }
        _ = try await test(copy, password: password, control: control)
        try control.check()
        let now = try fm.attributesOfItem(atPath: archive.path)
        guard now[.modificationDate] as? Date == oldAttributes[.modificationDate] as? Date,
              now[.size] as? Int64 == oldAttributes[.size] as? Int64 else { throw ArchiveError.message("ARCHIVE_CHANGED") }
        // Keep a discoverable original; edits can be undone in Finder without trusting an in-memory cache.
        let backup = ArchiveSafety.uniqueDestination(archive.appendingPathExtension("backup"))
        try fm.copyItem(at: archive, to: backup)
        _ = try fm.replaceItemAt(archive, withItemAt: copy)
    }

    /// The paths that adding these files stores, each under itself.
    private static func names(of files: [URL]) -> [String: String] {
        var result: [String: String] = [:]
        for file in files {
            let top = file.lastPathComponent
            result[top] = top
            for case let inner as String in FileManager.default.enumerator(atPath: file.path) ?? .init() { result[top + "/" + inner] = top + "/" + inner }
        }
        return result
    }

    /// The renames that give stored paths the spelling of `names`, keyed by any spelling. Folders come before
    /// what is in them, and each old path already has its folders renamed.
    static func respelled(_ paths: [String], like names: [String: String]) -> [(String, String)] {
        var result: [(String, String)] = [], seen = Set<String>()
        for path in paths {
            var stored = "", wanted = ""
            for part in path.split(separator: "/") {
                stored = wanted.isEmpty ? String(part) : wanted + "/" + part
                wanted = names[stored] ?? stored
                if !stored.utf8.elementsEqual(wanted.utf8), seen.insert(stored).inserted { result.append((stored, wanted)) }
            }
        }
        return result
    }

    public func repairRAR(_ archive: URL, to parent: URL, control: JobControl, output: @escaping @Sendable (String) -> Void = { _ in }) async throws -> URL {
        guard let rarTool else { throw ArchiveError.message("RAR_ENGINE_REQUIRED") }
        let fm = FileManager.default
        let destination = ArchiveSafety.uniqueDestination(parent.appendingPathComponent(archive.lastPathComponent + "-repaired"))
        try fm.createDirectory(at: destination, withIntermediateDirectories: false)
        do {
            _ = try await ProcessRunner.run(tool: rarTool, arguments: ["r", "-y", "--", archive.path, destination.path + "/"], control: control, output: output)
            return destination
        } catch { try? fm.removeItem(at: destination); throw error }
    }
}
