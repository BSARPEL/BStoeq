import Foundation

/// Writes temperatures and speeds as a table that any spreadsheet opens. Values are Celsius and rounds per minute.
public final class ClimateLog {
    private let folder: URL, rotation: ClimateLogSettings.Rotation, isoDates: Bool, started: Date
    private var columns: [String] = []
    private var file: URL?
    /// The first and the last column in the user's language.
    public var titles = (date: "Date", alert: "Alert")
    public private(set) var failed = false

    public init(folder: URL, rotation: ClimateLogSettings.Rotation, isoDates: Bool = false, started: Date = Date()) {
        self.folder = folder; self.rotation = rotation; self.isoDates = isoDates; self.started = started
    }

    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = format; return formatter
    }
    private static let plain = formatter("yyyy-MM-dd HH:mm:ss"), iso = formatter("yyyy-MM-dd'T'HH:mm:ssXXXXX")
    private func stamp(_ now: Date) -> String { (isoDates ? Self.iso : Self.plain).string(from: now) }
    private static let day = formatter("yyyy-MM-dd"), moment = formatter("yyyy-MM-dd HH-mm-ss")
    public func url(at now: Date) -> URL {
        let suffix = switch rotation { case .never: ""; case .start: " " + Self.moment.string(from: started); case .daily: " " + Self.day.string(from: now) }
        return folder.appendingPathComponent("BStoeq Climate\(suffix).csv")
    }
    static func field(_ text: String) -> String {
        // A spreadsheet would run a text that begins like a formula.
        let safe = text.first.map { "=+-@\t".contains($0) } == true && Double(text) == nil ? "'" + text : text
        return safe.contains(where: { ",\"\n\r".contains($0) }) ? "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : safe
    }

    /// One row; `alert` says what was too hot at that moment, and nil leaves its column out.
    public func add(_ values: [(name: String, value: Double?)], alert: String? = nil, at now: Date) {
        append(at: now, header: values.map(\.name) + (alert == nil ? [] : [titles.alert]), line: values.map { $0.value.map { String(format: "%.1f", $0) } ?? "" } + (alert.map { [$0] } ?? []))
    }
    /// A message between two rows stands in the last column, too.
    public func alert(_ text: String, at now: Date) {
        let header = columns.last == titles.alert ? columns : columns + [titles.alert]
        append(at: now, header: header, line: Array(repeating: "", count: header.count - 1) + [text])
    }

    private func append(at now: Date, header: [String], line: [String]) {
        let target = url(at: now)
        do {
            var text = ""
            // The first lines of a file and every change of the sensors name the columns.
            if target != file || header != columns || !FileManager.default.fileExists(atPath: target.path) {
                text = ([titles.date] + header).map(Self.field).joined(separator: ",") + "\n"
            }
            text += ([stamp(now)] + line).map(Self.field).joined(separator: ",") + "\n"
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: target.path) { try Data().write(to: target, options: .withoutOverwriting) }
            let handle = try FileHandle(forWritingTo: target); defer { try? handle.close() }
            let end = try handle.seekToEnd()
            // A full disk must not leave half a row behind, to which the next one would stick.
            do { try handle.write(contentsOf: Data(text.utf8)) } catch { try? handle.truncate(atOffset: end); throw error }
            file = target; columns = header; failed = false
        } catch { file = nil; failed = true }
    }
}
