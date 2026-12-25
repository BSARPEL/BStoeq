import Foundation
import IOKit

/// A value of the system management controller with the type the controller gives it.
public struct SMCValue: Equatable, Sendable {
    public var type: String, bytes: [UInt8]
    public init(type: String, bytes: [UInt8]) { self.type = type; self.bytes = bytes }

    private var big: UInt64 { bytes.prefix(8).reduce(0) { $0 << 8 | UInt64($1) } }
    /// nil for types that hold no number.
    public var number: Double? {
        switch type {
        case "flt ": return bytes.count == 4 ? Double(Float(bitPattern: UInt32(big).byteSwapped)) : nil
        case "ui8 ", "ui16", "ui32", "flag": return bytes.isEmpty ? nil : Double(big)
        case "si8 ": return bytes.count == 1 ? Double(Int8(bitPattern: bytes[0])) : nil
        case "sp78": return bytes.count == 2 ? Double(Int16(bitPattern: UInt16(big))) / 256 : nil
        case "fpe2": return bytes.count == 2 ? Double(big) / 4 : nil
        case "ioft": return bytes.count == 8 ? Double(big.byteSwapped) / 65536 : nil
        default: return nil
        }
    }
    /// The bytes for a number in the given type; only the types fans use.
    public static func encode(_ number: Double, type: String) -> SMCValue? {
        guard number.isFinite, number >= 0 else { return nil }
        switch type {
        case "flt ":
            let bits = Float(number).bitPattern
            return SMCValue(type: type, bytes: (0..<4).map { UInt8(truncatingIfNeeded: bits >> (8 * $0)) })
        case "ui8 ": return number < 256 ? SMCValue(type: type, bytes: [UInt8(number)]) : nil
        case "fpe2":
            guard number < 16384 else { return nil }
            let raw = UInt16(number * 4); return SMCValue(type: type, bytes: [UInt8(raw >> 8), UInt8(raw & 255)])
        default: return nil
        }
    }
}

/// Reading and writing by key. Tests put a stand-in here, so no test ever touches a real fan.
public protocol SMCAccess: AnyObject {
    func read(_ key: String) -> SMCValue?
    /// Needs root.
    func write(_ key: String, _ value: SMCValue) -> Bool
    func keys() -> [String]
}

public final class SMC: SMCAccess {
    private struct Version { var major: UInt8 = 0, minor: UInt8 = 0, build: UInt8 = 0, reserved: UInt8 = 0, release: UInt16 = 0 }
    private struct Limits { var version: UInt16 = 0, length: UInt16 = 0, cpu: UInt32 = 0, gpu: UInt32 = 0, memory: UInt32 = 0 }
    private struct KeyInfo { var size: UInt32 = 0, type: UInt32 = 0, attributes: UInt8 = 0, pad0: UInt8 = 0, pad1: UInt8 = 0, pad2: UInt8 = 0 }
    private struct Message {
        var key: UInt32 = 0, version = Version(), pad: UInt16 = 0, limits = Limits(), info = KeyInfo()
        var result: UInt8 = 0, status: UInt8 = 0, command: UInt8 = 0, index: UInt32 = 0
        var bytes: (UInt64, UInt64, UInt64, UInt64) = (0, 0, 0, 0)
    }
    private enum Command { static let read: UInt8 = 5, write: UInt8 = 6, keyAt: UInt8 = 8, info: UInt8 = 9 }
    private var connection: io_connect_t = 0
    private var known: [UInt32: KeyInfo] = [:]
    private let lock = NSLock()

    /// nil when this Mac has no such controller.
    public init?() {
        // The controller expects exactly this layout.
        guard MemoryLayout<Message>.stride == 80 else { return nil }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else { return nil }
    }
    deinit { IOServiceClose(connection) }

    static func code(_ key: String) -> UInt32? { key.utf8.count == 4 ? key.utf8.reduce(0) { $0 << 8 | UInt32($1) } : nil }
    static func text(_ code: UInt32) -> String { String(decoding: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: code >> UInt32($0)) }, as: UTF8.self) }

    private func call(_ message: Message) -> Message? {
        var input = message, output = Message(), size = MemoryLayout<Message>.stride
        guard IOConnectCallStructMethod(connection, 2, &input, MemoryLayout<Message>.stride, &output, &size) == KERN_SUCCESS, output.result == 0 else { return nil }
        return output
    }
    private func info(_ code: UInt32) -> KeyInfo? {
        if let known = known[code] { return known }
        var message = Message(); message.key = code; message.command = Command.info
        guard let info = call(message)?.info, info.size > 0, info.size <= 32 else { return nil }
        known[code] = info; return info
    }
    public func read(_ key: String) -> SMCValue? {
        lock.lock(); defer { lock.unlock() }
        guard let code = Self.code(key), let info = info(code) else { return nil }
        var message = Message(); message.key = code; message.info.size = info.size; message.command = Command.read
        guard let answer = call(message) else { return nil }
        return SMCValue(type: Self.text(info.type), bytes: withUnsafeBytes(of: answer.bytes) { Array($0.prefix(Int(info.size))) })
    }
    public func write(_ key: String, _ value: SMCValue) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let code = Self.code(key), let info = info(code), Int(info.size) == value.bytes.count, Self.text(info.type) == value.type else { return false }
        var message = Message(); message.key = code; message.info.size = info.size; message.command = Command.write
        withUnsafeMutableBytes(of: &message.bytes) { for (index, byte) in value.bytes.enumerated() { $0[index] = byte } }
        return call(message) != nil
    }
    public func keys() -> [String] {
        guard let count = read("#KEY")?.number else { return [] }
        lock.lock(); defer { lock.unlock() }
        return (0..<UInt32(min(count, 20000))).compactMap { index in
            var message = Message(); message.command = Command.keyAt; message.index = index
            return call(message).map { Self.text($0.key) }
        }
    }
}
