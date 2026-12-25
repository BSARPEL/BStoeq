import CoreGraphics
import Foundation

/// Where a window can be put on its screen.
public enum WindowRegion: String, CaseIterable, Sendable {
    case leftHalf, rightHalf, topHalf, bottomHalf
    case topLeft, topRight, bottomLeft, bottomRight
    case leftThird, middleThird, rightThird, leftTwoThirds, rightTwoThirds
    case maximize, center

    /// Localization key.
    public var titleKey: String {
        switch self {
        case .leftHalf: "Sol yarı"
        case .rightHalf: "Sağ yarı"
        case .topHalf: "Üst yarı"
        case .bottomHalf: "Alt yarı"
        case .topLeft: "Sol üst köşe"
        case .topRight: "Sağ üst köşe"
        case .bottomLeft: "Sol alt köşe"
        case .bottomRight: "Sağ alt köşe"
        case .leftThird: "Sol üçte bir"
        case .middleThird: "Orta üçte bir"
        case .rightThird: "Sağ üçte bir"
        case .leftTwoThirds: "Sol üçte iki"
        case .rightTwoThirds: "Sağ üçte iki"
        case .maximize: "Ekranı kapla"
        case .center: "Ortala"
        }
    }

    /// The part of the screen, from the top left corner, in fractions; nil keeps the window's size.
    public var unit: CGRect? {
        let third = 1.0 / 3
        return switch self {
        case .leftHalf: CGRect(x: 0, y: 0, width: 0.5, height: 1)
        case .rightHalf: CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
        case .topHalf: CGRect(x: 0, y: 0, width: 1, height: 0.5)
        case .bottomHalf: CGRect(x: 0, y: 0.5, width: 1, height: 0.5)
        case .topLeft: CGRect(x: 0, y: 0, width: 0.5, height: 0.5)
        case .topRight: CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5)
        case .bottomLeft: CGRect(x: 0, y: 0.5, width: 0.5, height: 0.5)
        case .bottomRight: CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)
        case .leftThird: CGRect(x: 0, y: 0, width: third, height: 1)
        case .middleThird: CGRect(x: third, y: 0, width: third, height: 1)
        case .rightThird: CGRect(x: 2 * third, y: 0, width: third, height: 1)
        case .leftTwoThirds: CGRect(x: 0, y: 0, width: 2 * third, height: 1)
        case .rightTwoThirds: CGRect(x: third, y: 0, width: 2 * third, height: 1)
        case .maximize: CGRect(x: 0, y: 0, width: 1, height: 1)
        case .center: nil
        }
    }

    /// Key code and label of the shortcut, always with Control and Option.
    public var key: (code: UInt32, label: String) {
        switch self {
        case .leftHalf: (123, "←")
        case .rightHalf: (124, "→")
        case .topHalf: (126, "↑")
        case .bottomHalf: (125, "↓")
        case .topLeft: (32, "U")
        case .topRight: (34, "I")
        case .bottomLeft: (38, "J")
        case .bottomRight: (40, "K")
        case .leftThird: (2, "D")
        case .middleThird: (3, "F")
        case .rightThird: (5, "G")
        case .leftTwoThirds: (14, "E")
        case .rightTwoThirds: (17, "T")
        case .maximize: (36, "↩")
        case .center: (8, "C")
        }
    }

    /// The frame inside `area` (the usable part of a screen); both count from the top left corner of the main screen.
    /// Edges are rounded, not sizes, so that neighbours meet without a gap.
    public func frame(in area: CGRect, window: CGSize) -> CGRect {
        guard let unit else {
            let size = CGSize(width: min(window.width, area.width), height: min(window.height, area.height))
            return CGRect(x: (area.midX - size.width / 2).rounded(), y: (area.midY - size.height / 2).rounded(), width: size.width, height: size.height)
        }
        let left = (area.minX + unit.minX * area.width).rounded(), right = (area.minX + unit.maxX * area.width).rounded()
        let top = (area.minY + unit.minY * area.height).rounded(), bottom = (area.minY + unit.maxY * area.height).rounded()
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    /// Where a window goes that refused to get as small as its place: nothing of it may hang over the edge of the screen.
    public static func origin(of window: CGRect, inside area: CGRect) -> CGPoint {
        CGPoint(x: max(area.minX, min(window.minX, area.maxX - window.width)), y: max(area.minY, min(window.minY, area.maxY - window.height)))
    }

    /// The region for a window dropped with the pointer at an edge of `screen` (from the top left corner), or nil.
    public static func snap(pointer: CGPoint, screen: CGRect, margin: CGFloat = 6) -> WindowRegion? {
        guard screen.insetBy(dx: -1, dy: -1).contains(pointer) else { return nil }
        let left = pointer.x <= screen.minX + margin, right = pointer.x >= screen.maxX - margin
        let top = pointer.y <= screen.minY + margin, bottom = pointer.y >= screen.maxY - margin
        let corner = min(180, screen.height / 5)
        if left || right {
            if pointer.y <= screen.minY + corner { return left ? .topLeft : .topRight }
            if pointer.y >= screen.maxY - corner { return left ? .bottomLeft : .bottomRight }
            return left ? .leftHalf : .rightHalf
        }
        if top { return .maximize }
        if bottom {
            let position = (pointer.x - screen.minX) / max(1, screen.width)
            return position < 1.0 / 3 ? .leftThird : position < 2.0 / 3 ? .middleThird : .rightThird
        }
        return nil
    }

    /// Cocoa counts from the bottom left corner of the main screen, windows of other apps from its top left.
    public static func flip(_ rect: CGRect, mainHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: mainHeight - rect.maxY, width: rect.width, height: rect.height)
    }
}
