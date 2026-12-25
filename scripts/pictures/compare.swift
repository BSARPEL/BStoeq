// Moves the new pictures that look different from the old ones to docs/images and names them.
// Two versions of Chrome shade the grounds a little differently. Without this step every run would rewrite every file.
import AppKit

let drawn = URL(fileURLWithPath: CommandLine.arguments[1]), kept = URL(fileURLWithPath: CommandLine.arguments[2])

/// Four bytes per pixel, the colors multiplied by the opacity: what lies under a clear pixel does not count.
func pixels(_ file: URL) -> (size: [Int], bytes: [UInt8])? {
    guard let source = CGImageSourceCreateWithURL(file as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
    var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
    let complete = bytes.withUnsafeMutableBytes { memory -> Bool in
        guard let context = CGContext(data: memory.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height)); return true
    }
    return complete ? ([image.width, image.height], bytes) : nil
}

/// Two drawings of the same content had at most 3 clear differences, and their squares of 32 × 32 pixels were at most 1.5 lighter or darker.
func looksDifferent(_ new: URL, _ old: URL) -> Bool {
    guard let new = pixels(new) else { fputs("\(new.path) cannot be read.\n", stderr); exit(1) }
    guard let old = pixels(old), new.size == old.size else { return true }
    // The last squares of a row and of a column take the rest, too.
    let width = new.size[0], height = new.size[1], columns = max(width / 32, 1), rows = max(height / 32, 1)
    var sums = [Int](repeating: 0, count: columns * rows * 4), sizes = [Int](repeating: 0, count: columns * rows), clear = 0
    for y in 0..<height {
        for x in 0..<width {
            let square = min(y / 32, rows - 1) * columns + min(x / 32, columns - 1), place = (y * width + x) * 4
            sizes[square] += 1
            for color in 0..<4 {
                let distance = Int(new.bytes[place + color]) - Int(old.bytes[place + color])
                sums[square * 4 + color] += distance; if abs(distance) > 16 { clear += 1 }
            }
        }
    }
    return clear > 40 || sums.indices.contains { abs(sums[$0]) > 2 * sizes[$0 / 4] }
}

let names = try FileManager.default.contentsOfDirectory(atPath: drawn.path).filter { $0.hasSuffix(".webp") || $0.hasSuffix(".png") }.sorted()
var different = [Bool](repeating: false, count: names.count)
different.withUnsafeMutableBufferPointer { results in
    nonisolated(unsafe) let results = results
    DispatchQueue.concurrentPerform(iterations: names.count) { results[$0] = looksDifferent(drawn.appendingPathComponent(names[$0]), kept.appendingPathComponent(names[$0])) }
}
let changed = zip(names, different).filter(\.1).map(\.0)
for name in changed {
    let place = kept.appendingPathComponent(name)
    try? FileManager.default.removeItem(at: place); try FileManager.default.moveItem(at: drawn.appendingPathComponent(name), to: place)
}
print("\(names.count) pictures drawn, \(changed.count) of them look different now" + (changed.isEmpty ? "." : ":")); changed.forEach { print("  docs/images/\($0)") }
