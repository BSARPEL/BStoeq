import AppKit
import AVFoundation
import CryptoKit
import CoreImage.CIFilterBuiltins
import DiskArbitration
import ImageIO
import LocalAuthentication
import Security
import UniformTypeIdentifiers
import Vision
import ArchiveCore
import BStoeqCore
import ConvertCore

enum ToolImages {
    static func load(_ url: URL) -> CGImage? { CGImageSourceCreateWithURL(url as CFURL, nil).flatMap(load) }
    static func load(_ data: Data) -> CGImage? { CGImageSourceCreateWithData(data as CFData, nil).flatMap(load) }
    private static func load(_ source: CGImageSource) -> CGImage? {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let sides = [kCGImagePropertyPixelWidth, kCGImagePropertyPixelHeight].map { properties?[$0] as? Double ?? 8000 }
        // The number of pixels is limited, not the longest side: a long screenshot shrunk to 8000 pixels cannot be read any more.
        let longest = max(sides[0], sides[1]) * min(1, 8000 / (sides[0] * sides[1]).squareRoot())
        // Turned the way the camera held it; codes and text are found only upright.
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                               kCGImageSourceThumbnailMaxPixelSize: Int(longest.rounded(.up))] as CFDictionary)
    }
    /// Loads a picture and works on it in the background: decoding a large one takes a second.
    static func use<T: Sendable>(_ load: @escaping @Sendable () -> CGImage?, _ work: @escaping @Sendable (CGImage) throws -> T) async throws -> T {
        try await ConversionWork.run {
            guard let image = load() else { throw ToolError.message("Görsel okunamadı.") }
            return try work(image)
        }
    }
    /// How to load the picture that was copied, nil without one. Beside a copied file the Finder puts its icon, so only the file itself counts then.
    static func pasteboard(_ pasteboard: NSPasteboard) -> (@Sendable () -> CGImage?)? {
        if let files = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !files.isEmpty {
            return files.first { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true }.map { file in { @Sendable in load(file) } }
        }
        guard let image = NSImage(pasteboard: pasteboard)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return { image }
    }
}

struct ScannedCode: Identifiable, Hashable, Sendable {
    var id: String { kind + text }
    /// The text is empty when the code holds something else.
    let kind: String, text: String
    /// Only pages, mail and phone numbers can be opened from a code; anything else is just shown.
    var link: URL? {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), ["http", "https", "mailto", "tel"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return url
    }
}

enum BarcodeKind: String, CaseIterable, Identifiable {
    case qr = "QR", code128 = "Code 128", pdf417 = "PDF417", aztec = "Aztec"
    var id: String { rawValue }
}

enum Barcodes {
    /// Drawn with whole pixels per module so that it stays sharp in print; nil when the text does not fit the format.
    static func make(_ text: String, kind: BarcodeKind, side: CGFloat = 1024) -> CGImage? {
        guard !text.isEmpty else { return nil }
        let image: CIImage?
        switch kind {
        case .qr: let filter = CIFilter.qrCodeGenerator(); filter.message = Data(text.utf8); filter.correctionLevel = "M"; image = filter.outputImage
        case .code128:
            // Code 128 knows ASCII only and grows with every character.
            guard let data = text.data(using: .ascii), data.count <= 80 else { return nil }
            let filter = CIFilter.code128BarcodeGenerator(); filter.message = data; filter.quietSpace = 10; filter.barcodeHeight = 60; image = filter.outputImage
        case .pdf417: let filter = CIFilter.pdf417BarcodeGenerator(); filter.message = latin(text); image = filter.outputImage
        case .aztec: let filter = CIFilter.aztecCodeGenerator(); filter.message = latin(text); filter.correctionLevel = 23; image = filter.outputImage
        }
        guard let image, image.extent.width > 0 else { return nil }
        let scale = max(1, (side / max(image.extent.width, image.extent.height)).rounded(.down)), margin = 4 * scale
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let area = scaled.extent.insetBy(dx: -margin, dy: -margin)
        return CIContext().createCGImage(scaled.composited(over: CIImage(color: .white).cropped(to: area)), from: area)
    }
    /// Aztec and PDF417 mean Latin-1 unless told otherwise; what does not fit is written as UTF-8, which readers guess.
    private static func latin(_ text: String) -> Data { text.data(using: .isoLatin1) ?? Data(text.utf8) }
    /// The other way round: UTF-8 that was taken for Latin-1.
    static func repaired(_ text: String) -> String {
        guard text.contains(where: { !$0.isASCII }), let bytes = text.data(using: .isoLatin1), let better = String(data: bytes, encoding: .utf8) else { return text }
        return better
    }
    static func read(_ image: CGImage) -> [ScannedCode] {
        var seen = Set<ScannedCode>()
        // Parts that share as much as the picture is wide: one of them shows the whole code, however large it is.
        return image.visionReadings.flatMap { $0.visionParts(height: 2, overlap: 1) }.flatMap { part in autoreleasepool { read(VNImageRequestHandler(cgImage: part.image)) } }.filter { seen.insert($0).inserted }
    }
    static func read(_ handler: VNImageRequestHandler) -> [ScannedCode] {
        let request = VNDetectBarcodesRequest()
        try? handler.perform([request])
        var seen = Set<ScannedCode>()
        return (request.results ?? []).compactMap { found in
            // A code can hold bytes that are no text, as tickets do.
            (found.payloadStringValue ?? found.payloadData.map { _ in "" }).map { ScannedCode(kind: found.symbology.rawValue.replacingOccurrences(of: "VNBarcodeSymbology", with: ""), text: repaired($0)) }
        }.filter { seen.insert($0).inserted }
    }
}

struct GIFJob: Sendable {
    var source: URL, start: Double, end: Double, framesPerSecond: Int, width: Int, caption: String, loops: Bool
    /// ImageIO keeps every picture until a GIF is complete: gigabytes for a long one, which is therefore made in parts with at most this many bytes of pictures.
    var partSize = 100e6

    /// The picture of a video and how long it lasts.
    static func open(_ asset: AVURLAsset) async throws -> (track: AVAssetTrack, duration: Double) {
        guard let (tracks, duration) = try? await asset.load(.tracks, .duration) else {
            try Task.checkCancellation()
            // macOS itself only says that it cannot open the file, not what helps.
            throw ToolError.message("Bu video okunamadı. MKV ve WebM gibi biçimleri önce Dönüştürücü’de MP4’e çevir.")
        }
        guard let track = tracks.first(where: { $0.mediaType == .video }) else { throw ToolError.message("Bu dosyada görüntü yok.") }
        return (track, duration.seconds)
    }

    /// Writes the GIF beside the video and returns it. The file appears only when it is complete.
    func run(progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let folder = source.deletingLastPathComponent(), name = source.deletingPathExtension().lastPathComponent
        try ToolError.check(folder)
        let asset = AVURLAsset(url: source), (track, duration) = try await Self.open(asset)
        let (natural, transform) = try await track.load(.naturalSize, .preferredTransform)
        let turned = CGRect(origin: .zero, size: natural).applying(transform)
        let plan = GIFPlan(start: start, end: end, framesPerSecond: framesPerSecond, duration: duration)
        let size = GIFPlan.size(width: width, source: CGSize(width: abs(turned.width), height: abs(turned.height)))
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true; generator.maximumSize = size
        generator.requestedTimeToleranceBefore = CMTime(seconds: plan.delay / 2, preferredTimescale: 600); generator.requestedTimeToleranceAfter = generator.requestedTimeToleranceBefore

        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("bstoeq-" + UUID().uuidString + ".gif")
        defer { try? FileManager.default.removeItem(at: temporary) }
        try Data().write(to: temporary)
        let file = try FileHandle(forWritingTo: temporary), atOnce = max(1, Int(partSize / (size.width * size.height * 4)))
        let frame = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: plan.delay, kCGImagePropertyGIFUnclampedDelayTime: plan.delay]] as CFDictionary
        var written = 0
        for first in stride(from: 0, to: plan.times.count, by: atOnce) {
            let times = plan.times[first...].prefix(atOnce), before = written, data = NSMutableData()
            guard let part = CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, times.count, nil) else { throw ToolError.message("GIF yazılamadı.") }
            if loops { CGImageDestinationSetProperties(part, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary) }
            for time in times {
                try Task.checkCancellation()
                // The last moment of a video often holds no frame of its own.
                guard let image = try? await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image else { continue }
                CGImageDestinationAddImage(part, Self.caption(caption, on: image) ?? image, frame)
                written += 1; progress(Double(written) / Double(plan.times.count))
            }
            guard written > before else { continue }
            guard CGImageDestinationFinalize(part) else { throw ToolError.message("GIF yazılamadı.") }
            // The first part stays as it is, except for the byte that ends a GIF.
            try file.write(contentsOf: before == 0 ? (data as Data).dropLast() : Self.frames(of: data as Data))
        }
        guard written > 0 else { throw ToolError.message("GIF yazılamadı.") }
        try file.write(contentsOf: [0x3B]); try file.close()
        try Task.checkCancellation()
        var target = folder.appendingPathComponent(name + ".gif"), number = 2
        while FileManager.default.fileExists(atPath: target.path) { target = folder.appendingPathComponent("\(name) \(number).gif"); number += 1 }
        try FileManager.default.moveItem(at: temporary, to: target)
        return target
    }

    /// The frames of a finished GIF. Each brings along the colours that all of them shared there, so that it can stand in another one.
    private static func frames(of gif: Data) throws -> Data {
        var rest = [UInt8](gif)[...], frames = Data()
        func take(_ count: Int) throws -> [UInt8] {
            guard rest.count >= count else { throw ToolError.message("GIF yazılamadı.") }
            defer { rest = rest.dropFirst(count) }
            return Array(rest.prefix(count))
        }
        func colors(_ flags: UInt8) throws -> [UInt8] { flags & 0x80 == 0 ? [] : try take(3 << (Int(flags & 7) + 1)) }
        /// Pieces of up to 255 bytes with their length in front; an empty one is the last.
        func pieces() throws -> [UInt8] {
            var all: [UInt8] = [], length: UInt8
            repeat { length = try take(1)[0]; all.append(length); all += try take(Int(length)) } while length > 0
            return all
        }
        let screen = try take(13), shared = try colors(screen[10])
        while true {
            switch try take(1)[0] {
            case 0x21:
                let kind = try take(1), content = try pieces()
                // Only how long the next frame stays; whether the GIF loops is said once, at its beginning.
                if kind == [0xF9] { frames += [0x21, 0xF9] + content }
            case 0x2C:
                let place = try take(9), own = try colors(place[8])
                frames += [0x2C] + place[..<8] + (own.isEmpty ? [place[8] | 0x80 | screen[10] & 7] + shared : [place[8]] + own)
                frames += try take(1) + pieces()
            case 0x3B: return frames
            default: throw ToolError.message("GIF yazılamadı.")
            }
        }
    }

    /// White letters with a dark edge at the lower border, as large as fits. What would be hard to read in one line takes several, up to half of the picture.
    static func caption(_ text: String, on image: CGImage) -> CGImage? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                                     space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let width = CGFloat(image.width), height = CGFloat(image.height), room = CGSize(width: width * 0.92, height: .greatestFiniteMagnitude)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var size = max(10, height / 9)
        func styled() -> NSAttributedString {
            let paragraph = NSMutableParagraphStyle(); paragraph.alignment = .center
            return NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size, weight: .bold), .foregroundColor: NSColor.white,
                                                                 .strokeColor: NSColor.black, .strokeWidth: -4, .paragraphStyle: paragraph])
        }
        func lines() -> CGFloat { styled().boundingRect(with: room, options: .usesLineFragmentOrigin).height.rounded(.up) }
        while size > max(8, height / 18), styled().size().width > room.width { size *= 0.92 }
        while size > 1, lines() > height / 2 { size *= 0.92 }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        styled().draw(with: CGRect(x: width * 0.04, y: height * 0.04, width: room.width, height: lines()), options: .usesLineFragmentOrigin)
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }
}

/// AES-256 through the archive engine: the result opens on Windows as well, with 7-Zip.
enum FileVault {
    static let service = "BStoeq"

    static func encrypt(_ files: [URL], password: String, tool: URL, control: JobControl) async throws -> URL {
        guard let first = files.first else { throw ToolError.message("Önce dosya ekle.") }
        guard !password.isEmpty else { throw ToolError.message("Parola boş olamaz.") }
        var options = ArchiveOptions(); options.format = .sevenZip; options.encryptNames = true; options.level = 3
        let name = files.count == 1 ? first.lastPathComponent : first.deletingLastPathComponent().lastPathComponent
        let target = FileOperations.uniqueDestination(first.deletingLastPathComponent().appendingPathComponent(name + ".7z"), isDirectory: false)
        let service = ArchiveService(tool: tool)
        let made = try await service.create(files: files, at: target, options: options, password: password, control: control)
        // The user may delete the originals next, so prove that the password opens the result.
        do { _ = try await service.test(made[0], password: password, control: control) } catch {
            try? FileManager.default.removeItem(at: made[0]); throw error
        }
        return made[0]
    }
    /// `turkish` when the app speaks Turkish, for names in old ZIPs.
    static func decrypt(_ archive: URL, password: String, tool: URL, control: JobControl, turkish: Bool = false) async throws -> URL {
        let parent = archive.deletingLastPathComponent(), fm = FileManager.default, service = ArchiveService(tool: tool, turkish: turkish)
        // An archive without a password opens with any; that is no decryption. One with hidden names refuses to be listed.
        if let listing = try? await service.list(archive, password: "", control: control), !listing.encrypted { throw ToolError.message("Bu arşiv parolalı değil.") }
        let folder = try await service.extract(archive, to: parent, password: password, control: control)
        // One file goes beside its archive, not into a folder that has the file's own name.
        guard let items = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil), items.count == 1 else { return folder }
        let aside = parent.appendingPathComponent(".bstoeq-" + UUID().uuidString)
        guard (try? fm.moveItem(at: folder, to: aside)) != nil else { return folder }
        let isFolder = (try? aside.appendingPathComponent(items[0].lastPathComponent).resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
        let target = FileOperations.uniqueDestination(parent.appendingPathComponent(items[0].lastPathComponent), isDirectory: isFolder)
        do { try fm.moveItem(at: aside.appendingPathComponent(items[0].lastPathComponent), to: target) } catch { try fm.moveItem(at: aside, to: folder); return folder }
        try? fm.removeItem(at: aside)
        return target
    }

    /// What the user can do something about, in words; nil for the rest.
    static func reason(_ error: Error, beside file: URL) -> ToolError? {
        switch error {
        case CocoaError.fileWriteNoPermission, CocoaError.fileWriteVolumeReadOnly: .unwritable(file.deletingLastPathComponent())
        default: UserMessage(archive: error).map { .message($0.key, detail: $0.detail) }
        }
    }

    /// Names an archive by what is in it, so that moving and renaming do no harm and two archives of one name stay apart.
    /// The size, the head and the encrypted tail are unique; reading all of a large file would hold up the page.
    static func account(for archive: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: archive) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd(), size > 0, (try? handle.seek(toOffset: 0)) != nil, let head = try? handle.read(upToCount: 32),
              (try? handle.seek(toOffset: size > 4096 ? size - 4096 : 0)) != nil, let tail = try? handle.read(upToCount: 4096) else { return nil }
        return SHA256.hash(data: Data("\(size)|".utf8) + head + tail).map { String(format: "%02x", $0) }.joined()
    }
    private static func query(_ archive: URL) -> [CFString: Any]? {
        account(for: archive).map { [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: $0] }
    }
    /// false when the keychain did not take it.
    static func remember(_ password: String, for archive: URL) -> Bool {
        guard var item = query(archive) else { return false }
        SecItemDelete(item as CFDictionary)
        item[kSecValueData] = Data(password.utf8); item[kSecAttrLabel] = "BStoeq: " + archive.lastPathComponent
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
    static func hasPassword(for archive: URL) -> Bool { query(archive).map { SecItemCopyMatching($0 as CFDictionary, nil) == errSecSuccess } ?? false }
    /// Touch ID or the login password first: whoever sits at an open Mac must not get the files for free.
    static func savedPassword(for archive: URL, reason: String) async throws -> String? {
        let context = LAContext()
        do { guard try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) else { return nil } }
        catch let error as LAError where [.userCancel, .appCancel, .systemCancel].contains(error.code) { throw ToolError.cancelled }
        guard var item = query(archive) else { return nil }
        item[kSecReturnData] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(item as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}

struct MountedVolume: Identifiable, Equatable, Sendable {
    enum Kind: Sendable { case external, network }
    var id: String { url.path }
    let url: URL, name: String, kind: Kind, size: Int64
    /// The same for all volumes of one disk.
    let disk: String

    /// What can be ejected; never the system's own volumes. Hidden ones are not offered, but one in use keeps its disk from being ejected.
    static func all(hidden: Bool = false) -> [MountedVolume] {
        let session = DASessionCreate(nil)
        let keys: Set<URLResourceKey> = [.volumeLocalizedNameKey, .volumeIsEjectableKey, .volumeIsRemovableKey, .volumeIsLocalKey, .volumeIsInternalKey, .volumeIsRootFileSystemKey, .volumeTotalCapacityKey]
        return (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys), options: hidden ? [] : [.skipHiddenVolumes]) ?? []).compactMap { url in
            guard let values = try? url.resourceValues(forKeys: keys), values.volumeIsRootFileSystem != true, url.path != "/" else { return nil }
            let local = values.volumeIsLocal ?? true
            guard !local || values.volumeIsEjectable == true || values.volumeIsRemovable == true || values.volumeIsInternal == false else { return nil }
            let disk = session.flatMap { DADiskCreateFromVolumePath(nil, $0, url as CFURL) }.flatMap(DADiskCopyDescription) as? [CFString: Any]
            return MountedVolume(url: url, name: values.volumeLocalizedName ?? url.lastPathComponent, kind: local ? .external : .network, size: Int64(values.volumeTotalCapacity ?? 0),
                                 disk: disk?[kDADiskDescriptionDevicePathKey] as? String ?? url.path)
        }
    }
    /// Returns what stays mounted on their disks. The errors do not tell: macOS ejects a disk with all its volumes at once, so the next one is gone already,
    /// and what is in use can be another volume than the one asked for. A disk that holds the image of another goes only after it, hence the repetition.
    static func eject(_ list: [MountedVolume], mounted: () -> [MountedVolume] = { all(hidden: true) },
                      eject: (MountedVolume) async throws -> Void = { try await $0.eject() }) async -> [MountedVolume] {
        let disks = Set(list.map(\.disk))
        var left = list, before = Int.max
        while !left.isEmpty, left.count < before {
            before = left.count
            for volume in left { try? await eject(volume) }
            left = mounted().filter { disks.contains($0.disk) }
        }
        return left
    }
    func eject() async throws {
        let url = url
        // NSWorkspace leaves an APFS disk image attached, and that keeps the disk with its file in use.
        if kind == .external { return try await FileManager.default.unmountVolume(at: url, options: [.allPartitionsAndEjectDisk, .withoutUI]) }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async { continuation.resume(with: Result { try NSWorkspace.shared.unmountAndEjectDevice(at: url) }) }
        }
    }
}

/// Display modes. A change lasts until it is confirmed, so a picture the screen cannot show goes away by itself, even if BStoeq should not live that long.
@MainActor final class DisplayTool: ObservableObject {
    struct Display: Identifiable { let id: CGDirectDisplayID; let name: String; let modes: [(mode: CGDisplayMode, choice: DisplayChoice)]; let current: DisplayChoice? }
    @Published private(set) var displays: [Display] = []
    @Published private(set) var revertsAt: Date?
    private var previous: (display: CGDirectDisplayID, mode: CGDisplayMode, new: CGDisplayMode)?
    private var timer: Timer?
    private unowned let box: Toolbox
    init(box: Toolbox) { self.box = box }

    private static func choice(_ mode: CGDisplayMode) -> DisplayChoice { DisplayChoice(width: mode.width, height: mode.height, pixelWidth: mode.pixelWidth, refresh: mode.refreshRate) }
    func refresh() {
        displays = NSScreen.screens.compactMap { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return nil }
            let options = [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary
            let modes = ((CGDisplayCopyAllDisplayModes(id, options) as? [CGDisplayMode]) ?? []).filter { $0.isUsableForDesktopGUI() }
            let current = CGDisplayCopyDisplayMode(id).map(Self.choice)
            return Display(id: id, name: screen.localizedName, modes: DisplayChoice.distinct(modes.map(Self.choice), current: current).map { (modes[$0.index], $0.mode) }, current: current)
        }
    }
    static func set(_ mode: CGDisplayMode, on display: CGDirectDisplayID, for duration: CGConfigureOption) -> Bool {
        var configuration: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&configuration) == .success else { return false }
        guard CGConfigureDisplayWithDisplayMode(configuration, display, mode, nil) == .success else { CGCancelDisplayConfiguration(configuration); return false }
        return CGCompleteDisplayConfiguration(configuration, duration) == .success
    }
    func choose(_ mode: CGDisplayMode, on display: CGDirectDisplayID) {
        guard previous == nil, let old = CGDisplayCopyDisplayMode(display) else { return }
        guard Self.set(mode, on: display, for: .forAppOnly) else { box.report("Çözünürlük değiştirilemedi."); return }
        previous = (display, old, mode); revertsAt = Date().addingTimeInterval(15)
        let timer = Timer(timeInterval: 15, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.revert() } }
        RunLoop.main.add(timer, forMode: .common); self.timer = timer
        refresh()
    }
    func keep() {
        guard let previous else { return }
        end(); _ = Self.set(previous.new, on: previous.display, for: .permanently); refresh()
    }
    func revert() {
        guard let previous else { return }
        end(); _ = Self.set(previous.mode, on: previous.display, for: .forSession); refresh()
    }
    private func end() { timer?.invalidate(); timer = nil; previous = nil; revertsAt = nil }
}
