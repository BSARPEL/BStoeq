import AppKit

/// Made-up apps for the pictures. Every icon is drawn here; none belongs to a real app.
enum SampleApps {
    typealias Tone = (red: CGFloat, green: CGFloat, blue: CGFloat)
    static let all: [(id: String, english: String, turkish: String, top: Tone, bottom: Tone)] = [
        ("com.example.cloud", "Cloud", "Bulut", (0.40, 0.72, 0.99), (0.18, 0.49, 0.95)),
        ("com.example.notebook", "Notebook", "Defter", (1.00, 0.80, 0.33), (0.97, 0.58, 0.14)),
        ("com.example.musicbox", "Music box", "Müzik kutusu", (0.84, 0.64, 0.48), (0.60, 0.39, 0.26)),
        ("com.example.weather", "Weather", "Hava durumu", (0.36, 0.83, 0.92), (0.13, 0.56, 0.80)),
        ("com.example.chat", "Chat", "Sohbet", (1.00, 0.50, 0.63), (0.89, 0.23, 0.46)),
        ("com.example.keys", "Keys", "Anahtarlar", (0.55, 0.59, 0.67), (0.29, 0.32, 0.40)),
        ("com.example.planner", "Planner", "Ajanda", (1.00, 0.55, 0.45), (0.89, 0.27, 0.25)),
        ("com.example.paint", "Paint", "Boya", (0.76, 0.56, 0.99), (0.49, 0.31, 0.89)),
        ("com.example.clock", "Clock", "Saat", (0.42, 0.48, 0.88), (0.20, 0.25, 0.62)),
        ("com.example.mailbox", "Mailbox", "Posta kutusu", (0.70, 0.82, 0.38), (0.42, 0.60, 0.16)),
        ("com.example.shield", "Shield", "Kalkan", (0.32, 0.82, 0.70), (0.06, 0.55, 0.47)),
        ("com.example.backup", "Backup", "Yedek", (1.00, 0.68, 0.36), (0.93, 0.43, 0.14))]

    static func name(_ id: String, turkish: Bool) -> String {
        all.first { $0.id == id }.map { turkish ? $0.turkish : $0.english } ?? id
    }

    /// The temporary folder of a test. In a picture its `home` is the home folder and everything else lies at the root of the disk.
    nonisolated(unsafe) static var folder = ""
    static func shown(_ path: String) -> String {
        path.replacingOccurrences(of: folder + "/home", with: "~").replacingOccurrences(of: folder, with: "")
    }

    static func icon(_ id: String, side: CGFloat = 256) -> NSImage? {
        guard let app = all.first(where: { $0.id == id }) else { return nil }
        return NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            func color(_ tone: Tone) -> NSColor { NSColor(srgbRed: tone.red, green: tone.green, blue: tone.blue, alpha: 1) }
            let margin = side * 0.06, corner = side * 0.21
            let tile = NSBezierPath(roundedRect: rect.insetBy(dx: margin, dy: margin), xRadius: corner, yRadius: corner)
            NSGradient(starting: color(app.bottom), ending: color(app.top))!.draw(in: tile, angle: 90)
            drawFigure(id, in: rect)
            return true
        }
    }

    /// The white figure of an icon, on a grid of 100 × 100 with y upwards.
    private static func drawFigure(_ id: String, in rect: NSRect) {
        let unit = rect.width / 100
        func at(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: rect.minX + x * unit, y: rect.minY + y * unit) }
        func area(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> NSRect {
            NSRect(origin: at(x, y), size: NSSize(width: width * unit, height: height * unit))
        }
        func disk(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) -> NSBezierPath {
            NSBezierPath(ovalIn: area(x - radius, y - radius, 2 * radius, 2 * radius))
        }
        func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, corner: CGFloat) -> NSBezierPath {
            NSBezierPath(roundedRect: area(x, y, width, height), xRadius: corner * unit, yRadius: corner * unit)
        }
        func outline(_ path: NSBezierPath, _ width: CGFloat) { path.lineWidth = width * unit; path.stroke() }
        func line(_ width: CGFloat, _ points: (CGFloat, CGFloat)...) {
            let path = NSBezierPath(); path.lineCapStyle = .round; path.lineJoinStyle = .round
            path.move(to: at(points[0].0, points[0].1)); for point in points.dropFirst() { path.line(to: at(point.0, point.1)) }
            outline(path, width)
        }
        func triangle(_ a: NSPoint, _ b: NSPoint, _ c: NSPoint) { let path = NSBezierPath(); path.move(to: a); path.line(to: b); path.line(to: c); path.close(); path.fill() }
        NSColor.white.set()
        switch id {
        case "com.example.cloud":
            disk(37, 47, 13).fill(); disk(53, 55, 17).fill(); disk(67, 46, 11).fill(); box(26, 34, 51, 17, corner: 8).fill()
        case "com.example.notebook":
            box(28, 62, 44, 7, corner: 3.5).fill(); box(28, 46, 44, 7, corner: 3.5).fill(); box(28, 30, 28, 7, corner: 3.5).fill()
        case "com.example.musicbox":
            disk(38, 34, 9).fill(); disk(65, 39, 9).fill(); line(6, (44, 36), (44, 68), (71, 73), (71, 41))
        case "com.example.weather":
            disk(50, 50, 14).fill()
            for turn in 0..<8 { let angle = CGFloat(turn) * .pi / 4; line(5, (50 + cos(angle) * 22, 50 + sin(angle) * 22), (50 + cos(angle) * 28, 50 + sin(angle) * 28)) }
        case "com.example.chat":
            box(26, 38, 48, 34, corner: 12).fill(); triangle(at(36, 44), at(34, 27), at(52, 40))
        case "com.example.keys":
            outline(disk(39, 58, 11), 7); line(7, (47, 50), (69, 28)); line(6, (60, 37), (67, 44))
        case "com.example.planner":
            outline(box(28, 28, 44, 43, corner: 7), 6); box(28, 57, 44, 10, corner: 1).fill(); disk(41, 43, 4.5).fill(); disk(58, 43, 4.5).fill()
        case "com.example.paint":
            let drop = NSBezierPath(); drop.move(to: at(50, 77))
            drop.curve(to: at(70, 43), controlPoint1: at(58, 64), controlPoint2: at(70, 54))
            drop.curve(to: at(30, 43), controlPoint1: at(70, 17), controlPoint2: at(30, 17))
            drop.curve(to: at(50, 77), controlPoint1: at(30, 54), controlPoint2: at(42, 64)); drop.fill()
        case "com.example.clock":
            outline(disk(50, 50, 23), 6); line(6, (50, 64), (50, 50), (60, 44))
        case "com.example.mailbox":
            outline(box(25, 33, 50, 35, corner: 6), 6); line(6, (28, 63), (50, 48), (72, 63))
        case "com.example.shield":
            let shield = NSBezierPath(); shield.move(to: at(50, 77))
            shield.curve(to: at(72, 68), controlPoint1: at(57, 72), controlPoint2: at(64, 69))
            shield.curve(to: at(50, 24), controlPoint1: at(72, 46), controlPoint2: at(66, 31))
            shield.curve(to: at(28, 68), controlPoint1: at(34, 31), controlPoint2: at(28, 46))
            shield.curve(to: at(50, 77), controlPoint1: at(36, 69), controlPoint2: at(43, 72)); shield.fill()
        default:
            let circle = NSBezierPath(); circle.lineCapStyle = .round
            circle.appendArc(withCenter: at(50, 50), radius: 21 * unit, startAngle: 60, endAngle: 350); outline(circle, 7)
            triangle(at(58, 80), at(74, 66), at(55, 58))
        }
    }
}
