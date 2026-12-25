import CoreGraphics
import Foundation
import Vision

/// Where converters put work that blocks.
public enum ConversionWork {
    private static let queue = DispatchQueue(label: "local.barlet.convert.work", qos: .userInitiated, attributes: .concurrent)

    /// Runs blocking work (ImageIO, PDFKit, text layout, Vision) on a private concurrent queue, off the
    /// Swift concurrency pool, and resumes when it returns or throws. Cancelling the awaiting task does not
    /// end it early: the work stops itself by calling `ConversionContext.checkCancelled()`.
    public static func run<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result { try body() }) }
        }
    }

    /// The same queue for work that cannot fail: the engine's own file work.
    static func detached<T: Sendable>(_ body: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: body()) }
        }
    }
}

/// What Vision has to be given so that it sees all of a picture.
extension CGImage {
    /// Vision takes transparent pixels for black, and dark letters and codes vanish there. A picture with a
    /// transparent background is therefore looked at twice: on white and as it is.
    public var visionReadings: [CGImage] {
        guard ![.none, .noneSkipFirst, .noneSkipLast].contains(alphaInfo) else { return [self] }
        // Every screenshot has an alpha channel; a small copy of it tells whether anything is transparent.
        let sample = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 64, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue)
        sample?.draw(self, in: CGRect(x: 0, y: 0, width: 64, height: 64))
        guard UnsafeRawBufferPointer(start: sample?.data, count: sample == nil ? 0 : 64 * 64).contains(where: { $0 < 250 }),
              let white = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return [self] }
        let area = CGRect(x: 0, y: 0, width: width, height: height)
        white.setFillColor(CGColor(gray: 1, alpha: 1)); white.fill(area); white.draw(self, in: area)
        return [white.makeImage(), self].compactMap { $0 }
    }

    /// Vision shrinks what it looks at, and nothing is left of the letters and codes in a long screenshot. A
    /// picture more than twice as high as wide is cut into parts that overlap, both given in widths; the
    /// areas count from the top left corner.
    public func visionParts(height share: CGFloat, overlap: CGFloat) -> [(image: CGImage, area: CGRect)] {
        let side = CGFloat(max(width, 1000)), whole = CGRect(x: 0, y: 0, width: width, height: height)
        guard whole.height > 2 * side else { return [(self, whole)] }
        return stride(from: 0, to: whole.height - side * overlap, by: side * (share - overlap)).compactMap { top in
            let area = CGRect(x: 0, y: top, width: whole.width, height: side * share).integral.intersection(whole)
            return cropping(to: area).map { ($0, area) }
        }
    }
}

/// Reading text out of a picture, for the OCR tool and for scans without a text layer.
public enum TextRecognition {
    /// Vision stalls the Swift concurrency pool, and several recognitions at once only wait for one
    /// another inside it.
    private static let queue = DispatchQueue(label: "local.barlet.convert.vision", qos: .userInitiated)

    /// A line as Vision read it, with its box in the whole picture, counted from the top left corner.
    private struct Line { let text: String, confidence: Float, box: CGRect, part: Int }

    /// Vision, accurate level; languages: the user's preferred ones that Vision supports, then en-US;
    /// lines top to bottom, joined by line feeds. Empty when the image holds no text. Blocking: call it
    /// inside `ConversionWork.run`. Throws `CancellationError` once `isCancelled` answers true.
    public static func text(in image: CGImage, isCancelled: @escaping @Sendable () -> Bool) throws -> String {
        try queue.sync {
            let request = VNRecognizeTextRequest(), regions = VNDetectTextRectanglesRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.recognitionLanguages = languages(supported: (try? request.supportedRecognitionLanguages()) ?? [])
            request.progressHandler = { request, _, _ in if isCancelled() { request.cancel() } }
            func read(_ part: CGImage, detecting: Bool) throws -> [VNRecognizedTextObservation] {
                if isCancelled() { throw CancellationError() }
                request.automaticallyDetectsLanguage = detecting
                do { try autoreleasepool { try VNImageRequestHandler(cgImage: part, options: [:]).perform([request, regions]) } } catch {
                    if isCancelled() { throw CancellationError() }
                    throw error
                }
                return request.results ?? []
            }
            var lines: [Line] = []
            for (index, part) in image.visionReadings.flatMap({ $0.visionParts(height: 1, overlap: 0.25) }).enumerated() {
                var seen = try read(part.image, detecting: false)
                // Scripts the user's languages do not have, such as Chinese or Arabic, are passed over unless Vision chooses the language
                // itself. It then takes icons for Chinese characters and loses letters such as "ş", so only its lines in such a script are
                // used, and only once it is sure of a word.
                if isIncomplete(seen, regions: regions.results ?? []) {
                    let foreign = try read(part.image, detecting: true).filter { foreignLetters(in: $0) > 0 }
                    if foreign.contains(where: { $0.confidence >= 0.5 && foreignLetters(in: $0) > 1 }) {
                        seen = foreign + seen.filter { line in !foreign.contains { $0.boundingBox.contains(CGPoint(x: line.boundingBox.midX, y: line.boundingBox.midY)) } }
                    }
                }
                lines += found(seen, in: part.area, height: CGFloat(image.height), part: index)
            }
            if isCancelled() { throw CancellationError() }
            return rows(once(lines)).joined(separator: "\n")
        }
    }

    /// Whether text may be left that the user's languages cannot read. Below 0.5 Vision is only guessing.
    private static func isIncomplete(_ lines: [VNRecognizedTextObservation], regions: [VNTextObservation]) -> Bool {
        lines.isEmpty || lines.contains { $0.confidence < 0.5 } || !regions.allSatisfy { region in lines.contains { $0.boundingBox.intersects(region.boundingBox) } }
    }

    private static func foreignLetters(in line: VNRecognizedTextObservation) -> Int {
        line.topCandidates(1).first?.string.matches(of: #/[\p{L}--\p{Script=Latin}--\p{Script=Cyrillic}--\p{Script=Greek}]/#).count ?? 0
    }

    /// Vision's boxes have their origin at the bottom left of the part. A line near a cut may lack a piece;
    /// the next part has it whole, so it counts only there.
    private static func found(_ observations: [VNRecognizedTextObservation], in area: CGRect, height: CGFloat, part: Int) -> [Line] {
        let margin = max(area.width, 1000) / 10
        let whole = (area.minY > 0 ? area.minY + margin : 0)...(area.maxY < height ? area.maxY - margin : height)
        return observations.compactMap { observation in
            let box = observation.boundingBox
            let placed = CGRect(x: box.minX * area.width, y: area.minY + (1 - box.maxY) * area.height, width: box.width * area.width, height: box.height * area.height)
            guard whole.contains(placed.midY), let text = observation.topCandidates(1).first else { return nil }
            return Line(text: text.string, confidence: text.confidence, box: placed, part: part)
        }
    }

    /// A line that two parts or readings show is kept once, the way Vision was surest of it.
    private static func once(_ lines: [Line]) -> [Line] {
        lines.sorted { $0.confidence > $1.confidence }.reduce(into: []) { kept, line in
            let known = kept.contains { other in
                other.part != line.part && abs(other.box.midY - line.box.midY) < min(other.box.height, line.box.height) / 2
                    && min(other.box.maxX, line.box.maxX) - max(other.box.minX, line.box.minX) > min(other.box.width, line.box.width) / 2
            }
            if !known { kept.append(line) }
        }
    }

    /// The preferred languages Vision knows, in the user's order, by exact name, by language and script
    /// ("zh-Hant-TW" and "zh-TW" find "zh-Hant") or by language alone ("tr" finds "tr-TR"), with en-US last
    /// as the common fallback.
    static func languages(supported: [String], preferred: [String] = Locale.preferredLanguages) -> [String] {
        var chosen: [String] = []
        for identifier in preferred {
            let wanted = identifier.replacingOccurrences(of: "_", with: "-")
            let language = wanted.split(separator: "-").first.map(String.init) ?? wanted
            // The full form names the script a region implies: "zh-TW" is "zh-Hant-TW".
            let names = shortened(wanted) + shortened(Locale.Language(identifier: wanted).maximalIdentifier)
            guard let match = names.first(where: supported.contains)
                    ?? supported.first(where: { $0.split(separator: "-").first.map(String.init) == language }),
                  !chosen.contains(match) else { continue }
            chosen.append(match)
        }
        if !chosen.contains("en-US") { chosen.append("en-US") }
        return chosen
    }

    /// "zh-Hant-TW" gives "zh-Hant-TW", "zh-Hant" and "zh".
    private static func shortened(_ identifier: String) -> [String] {
        let parts = identifier.split(separator: "-")
        return parts.indices.reversed().map { parts[...$0].joined(separator: "-") }
    }

    /// A box whose centre is level with the highest box of a row belongs to that row; a row is read left to
    /// right.
    private static func rows(_ lines: [Line]) -> [String] {
        var rows: [[Line]] = []
        for line in lines.sorted(by: { $0.box.midY < $1.box.midY }) {
            if let highest = rows.last?.first, line.box.midY < highest.box.maxY {
                rows[rows.count - 1].append(line)
            } else {
                rows.append([line])
            }
        }
        return rows.flatMap { row in row.sorted { $0.box.minX < $1.box.minX }.map(\.text) }
    }
}

/// Text files do not say how they are encoded; this guesses the way a Turkish Mac user's files need.
public enum TextEncoding {
    /// BOM, strict UTF-8, UTF-16, then Windows-1254, then Windows-1252. A byte order mark is not part
    /// of the result. Nil for data that is no text in any of them (it holds NUL bytes, for one).
    public static func decode(_ data: Data) -> String? {
        let bytes = [UInt8](data.prefix(4))
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { return String(decoding: data.dropFirst(3), as: UTF8.self) }
        if bytes.starts(with: [0xFF, 0xFE, 0x00, 0x00]), data.count % 4 == 0,
           let text = String(data: data.dropFirst(4), encoding: .utf32LittleEndian) { return text }
        if bytes.starts(with: [0x00, 0x00, 0xFE, 0xFF]), data.count % 4 == 0,
           let text = String(data: data.dropFirst(4), encoding: .utf32BigEndian) { return text }
        if bytes.starts(with: [0xFF, 0xFE]) { return utf16(data.dropFirst(2), bigEndian: false) }
        if bytes.starts(with: [0xFE, 0xFF]) { return utf16(data.dropFirst(2), bigEndian: true) }
        // NUL is valid UTF-8, yet no text file holds one: with them the data is UTF-16 without a mark, or not text.
        guard data.contains(0) else {
            return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1254)
                ?? String(data: data, encoding: .windowsCP1252)
        }
        // Some Windows tools pad a file with NULs at its end: valid UTF-8 before them is that text, not UTF-16.
        if let end = data.lastIndex(where: { $0 != 0 }), !data[..<end].contains(0),
           let text = String(data: data[...end], encoding: .utf8) { return text }
        guard data.count % 2 == 0 else { return nil }
        // Mostly Latin text has its zero bytes on one side of the pairs: that side tells the byte order.
        var even = 0, odd = 0
        for (offset, byte) in data.enumerated() where byte == 0 { if offset % 2 == 0 { even += 1 } else { odd += 1 } }
        let text = String(data: data, encoding: odd >= even ? .utf16LittleEndian : .utf16BigEndian)
        return text?.unicodeScalars.contains("\0") == false ? text : nil
    }

    /// Unpaired surrogates are replaced rather than failing a file that announced itself as UTF-16.
    private static func utf16(_ data: Data, bigEndian: Bool) -> String {
        var units: [UInt16] = []
        units.reserveCapacity(data.count / 2)
        var high: UInt8?
        for byte in data {
            guard let first = high else { high = byte; continue }
            units.append(bigEndian ? UInt16(first) << 8 | UInt16(byte) : UInt16(byte) << 8 | UInt16(first))
            high = nil
        }
        return String(decoding: units, as: UTF16.self)
    }
}
