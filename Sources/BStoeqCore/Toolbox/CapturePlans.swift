import CoreGraphics
import Foundation

public enum CaptureFormat: String, Codable, CaseIterable, Sendable { case png, jpg, pdf }

/// The arguments of macOS's own `screencapture` for the three kinds of picture.
public enum ScreenshotPlan {
    public enum Kind: Sendable { case area, window, screens(Int) }
    /// `files` is what the tool writes, one per screen; empty when the picture goes to the clipboard.
    public static func arguments(_ kind: Kind, format: CaptureFormat, delay: Int, toClipboard: Bool, shadow: Bool, files: [String]) -> [String] {
        var arguments = ["-t", format.rawValue]
        switch kind {
        case .area: arguments += ["-i", "-s"]
        case .window: arguments += ["-i", "-w"] + (shadow ? [] : ["-o"])
        case .screens: if delay > 0 { arguments += ["-T", String(min(60, delay))] }
        }
        return arguments + (toClipboard ? ["-c"] : files)
    }

    /// A name no other file has: "Ekran görüntüsü 2026-12-24 16.30.12.png", then "… 2.png".
    public static func freeURL(in folder: URL, name: String, date: Date = Date(), extension ext: String, reserved: Set<String> = [],
                               exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let base = name.replacingOccurrences(of: "/", with: "-") + " " + formatter.string(from: date)
        var url = folder.appendingPathComponent(base + "." + ext), number = 2
        while exists(url.path) || reserved.contains(url.path) { url = folder.appendingPathComponent("\(base) \(number).\(ext)"); number += 1 }
        return url
    }
}

/// The screen a screen recording films.
public enum RecordPlan {
    /// The page keeps the screen chosen when it opened, and hides its picker once only one is left. A screen unplugged
    /// or closed since then would fail every start, so the main screen, or else the first one there is, takes its place.
    public static func display(_ chosen: CGDirectDisplayID, among online: [CGDirectDisplayID], main: CGDirectDisplayID) -> CGDirectDisplayID? {
        online.contains(chosen) ? chosen : online.contains(main) ? main : online.first
    }
}

public struct GIFPlan: Equatable, Sendable {
    public static let maximumFrames = 900
    public var times: [Double]
    /// Seconds each frame stays. GIF counts in hundredths, so 15 frames a second really are 14.3.
    public var delay: Double
    public init(start: Double, end: Double, framesPerSecond: Int, duration: Double) {
        let start = min(max(0, start), max(0, duration)), end = min(max(start, end), max(0, duration))
        delay = (100 / Double(min(50, max(1, framesPerSecond)))).rounded() / 100
        let count = min(Self.maximumFrames, max(1, Int(((end - start) / delay).rounded(.down))))
        let step = delay
        times = (0..<count).map { start + Double($0) * step }
    }
    /// Never larger than the video; even a one pixel high strip keeps a pixel.
    public static func size(width: Int, source: CGSize) -> CGSize {
        guard source.width > 0, source.height > 0 else { return CGSize(width: 1, height: 1) }
        let width = min(CGFloat(max(1, width)), source.width)
        return CGSize(width: width.rounded(), height: max(1, (source.height * width / source.width).rounded()))
    }
}

public struct DisplayChoice: Equatable, Hashable, Sendable {
    public var width: Int, height: Int, pixelWidth: Int, refresh: Double
    public init(width: Int, height: Int, pixelWidth: Int, refresh: Double) { self.width = width; self.height = height; self.pixelWidth = pixelWidth; self.refresh = refresh }
    public var sharp: Bool { pixelWidth > width }
    /// One entry per size: the sharp one before the plain one, then the highest refresh rate; largest first.
    /// The index points into the given list.
    public static func distinct(_ modes: [DisplayChoice], current: DisplayChoice?) -> [(index: Int, mode: DisplayChoice)] {
        var best: [String: Int] = [:]
        for (index, mode) in modes.enumerated() where mode.width >= 640 && mode.height >= 360 {
            let key = "\(mode.width)x\(mode.height)"
            guard let old = best[key] else { best[key] = index; continue }
            if modes[old] == current { continue }
            if mode == current || (mode.sharp, mode.refresh) > (modes[old].sharp, modes[old].refresh) { best[key] = index }
        }
        return best.values.map { ($0, modes[$0]) }.sorted { ($0.1.width, $0.1.height) > ($1.1.width, $1.1.height) }
    }
}
private func > (a: (Bool, Double), b: (Bool, Double)) -> Bool { a.0 != b.0 ? a.0 : a.1 > b.1 }
