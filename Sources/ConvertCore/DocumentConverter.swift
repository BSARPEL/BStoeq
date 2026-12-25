import AppKit
import Foundation

/// Word, OpenDocument, RTF, HTML, web archives, plain text and Markdown into PDF, DOCX, RTF, ODT, HTML and
/// plain text, with AppKit's text system alone. A document is read, laid out and written inside one
/// blocking call: AppKit text objects cannot leave it. Nothing here needs the main thread or a running
/// `NSApplication` (printing through `NSPrintOperation` would: its text view crashes off the main thread).
public struct DocumentConverter: Converter {
    public init() {}

    private static let readable: Set<String> = ["docx", "doc", "rtf", "rtfd", "odt", "html", "webarchive", "txt", "md"]
    private static let writable: Set<String> = ["pdf", "docx", "rtf", "odt", "html", "txt"]
    /// AppKit's Word and OpenDocument readers drop every picture and ignore the style sheet.
    private static let simplified: Set<String> = ["doc", "docx", "odt"]
    private static let margin: CGFloat = 56

    public func availability(of target: ConversionTarget, for source: FileFormat, in environment: ConversionEnvironment) -> TargetAvailability {
        Self.claims(target, source) ? .available : .unsupported
    }

    public func note(for target: ConversionTarget, source: FileFormat) -> String? {
        guard Self.claims(target, source) else { return nil }
        if Self.simplified.contains(source.id) { return "Görseller aktarılmaz; yazı biçimleri sadeleşebilir." }
        // Markdown pictures keep only their alt text; those of an RTFD reach a PDF but no other format.
        return source.id == "md" || (source.id == "rtfd" && target.id != "pdf") ? "Görseller aktarılmaz." : nil
    }

    public func convert(_ request: ConversionRequest, context: ConversionContext) async throws -> [URL] {
        guard let source = request.sources.first, let format = request.formats.first else { throw ConversionFailure("Bu belge okunamadı.") }
        let output = request.outputURL(), target = request.outputFormat.id, paper = request.options.paper.size
        try await ConversionWork.run {
            try context.checkCancelled()
            let document = try Self.read(source, format: format.id)
            let text = document.text
            try context.checkCancelled()
            let visible = text.string.unicodeScalars.contains { $0 != "\u{FFFC}" && !CharacterSet.whitespacesAndNewlines.contains($0) }
            guard visible else { throw ConversionFailure("Belge boş.") }
            Self.replacePrivateFonts(in: text)
            context.progress(0.1)
            var lostPictures = document.lostPictures
            if target == "pdf" {
                try Self.layOut(text, background: document.background, paper: paper, to: output, context: context)
                try PDFConverter.checkWhole(output)
            } else {
                // Every writer here either drops pictures or links them as "file:///name" that leads nowhere.
                if Self.removeAttachments(from: text) { lostPictures = true }
                try Self.write(text, background: document.background, as: target, to: output)
            }
            // Said only when it happened: the engine then keeps the original, the only copy of the pictures.
            if lostPictures { context.note("Görseller aktarılmaz.") }
            if document.lostNotes { context.note("Bazı metinler aktarılmadı: dipnotlar, üst ve alt bilgiler, açıklamalar veya metin kutuları.") }
        }
        return [output]
    }

    private static func claims(_ target: ConversionTarget, _ source: FileFormat) -> Bool {
        target.kind == .convert && target.format == target.id && writable.contains(target.id) && readable.contains(source.id) && target.id != source.id
    }

    // MARK: Reading

    private struct Document {
        let text: NSMutableAttributedString
        /// The page colour the document asks for; nil for plain paper.
        var background: NSColor?
        /// The document had pictures that its reader left out.
        var lostPictures = false
        /// The same for text beside the body.
        var lostNotes = false
    }

    private static func read(_ url: URL, format: String) throws -> Document {
        let unreadable = ConversionFailure("Bu belge okunamadı.")
        typealias Option = NSAttributedString.DocumentReadingOptionKey
        // Lists come with their markers in the text, the form TextKit 1 draws and every writer keeps.
        var options: [Option: Any] = [.textKit1ListMarkerFormatDocumentOption: true]
        var attributes: NSDictionary?
        var background: NSColor? { attributes?[NSAttributedString.DocumentAttributeKey.backgroundColor.rawValue] as? NSColor }
        switch format {
        case "txt", "md":
            guard let data = try? Data(contentsOf: url), let text = TextEncoding.decode(data) else { throw unreadable }
            let styled = format == "md" ? MarkdownRenderer.read(text) : (text: MarkdownRenderer.plainText(text), hadPictures: false)
            return Document(text: NSMutableAttributedString(attributedString: styled.text), lostPictures: styled.hadPictures)
        case "html":
            guard let data = try? Data(contentsOf: url) else { throw unreadable }
            options[.documentType] = NSAttributedString.DocumentType.html
            // Relative pictures and style sheets resolve next to the file; WebKit's importer fetches nothing remote.
            options[.baseURL] = url.deletingLastPathComponent()
            if let encoding = htmlEncoding(of: data) { options[.textEncodingName] = encoding }
            guard let text = try? NSMutableAttributedString(data: data, options: options, documentAttributes: &attributes) else { throw unreadable }
            return Document(text: text, background: background, lostPictures: hasPlaceholders(text) || data.range(of: Data("<svg".utf8)) != nil)
        case "webarchive":
            options[.documentType] = NSAttributedString.DocumentType.webArchive
            // Unlike a page read from data, an archive is loaded like a web page: what it does not hold
            // itself would be fetched from its server.
            let offline = OfflineLoading()
            options[.webResourceLoadDelegate] = offline
            guard let text = withExtendedLifetime(offline, { try? NSMutableAttributedString(url: url, options: options, documentAttributes: &attributes) }) else { throw unreadable }
            let archive = (try? PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)) as? [String: Any]
            let page = (archive?["WebMainResource"] as? [String: Any])?["WebResourceData"] as? Data
            return Document(text: text, background: background, lostPictures: hasPlaceholders(text) || page?.range(of: Data("<svg".utf8)) != nil)
        case "rtf": options[.documentType] = NSAttributedString.DocumentType.rtf
        case "rtfd": options[.documentType] = NSAttributedString.DocumentType.rtfd
        case "doc": options[.documentType] = NSAttributedString.DocumentType.docFormat
        case "docx": options[.documentType] = NSAttributedString.DocumentType.officeOpenXML
        default: options[.documentType] = NSAttributedString.DocumentType.openDocument
        }
        let lostPictures = holdsUnreadPictures(url, format: format), lostNotes = holdsUnreadNotes(url, format: format)
        if let text = try? NSMutableAttributedString(url: url, options: options, documentAttributes: &attributes) {
            return Document(text: text, background: background, lostPictures: lostPictures, lostNotes: lostNotes)
        }
        // Many ".doc" files are RTF that Word saved under its own extension.
        if format == "doc" {
            options[.documentType] = NSAttributedString.DocumentType.rtf
            if let text = try? NSMutableAttributedString(url: url, options: options, documentAttributes: &attributes) {
                return Document(text: text, background: background, lostPictures: lostPictures)
            }
        }
        throw unreadable
    }

    /// For a picture on the web or a missing one WebKit puts a small question mark, the only attachment with an image of its own.
    private static func hasPlaceholders(_ text: NSAttributedString) -> Bool {
        var found = false
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, _, stop in
            if (value as? NSTextAttachment)?.image != nil { found = true; stop.pointee = true }
        }
        return found
    }

    /// Whether the file holds pictures that AppKit's reader for its format leaves out without a word: media in a
    /// Word or OpenDocument package, `\pict` groups in RTF. An old Word file cannot be asked, so it counts as one that does.
    private static func holdsUnreadPictures(_ url: URL, format: String) -> Bool {
        if format == "doc" { return true }
        guard ["docx", "odt", "rtf"].contains(format), let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return false }
        if format == "rtf" { return data.range(of: Data(#"\pict"#.utf8)) != nil }
        // The entries of the ZIP directory: a signature, 42 more bytes with the name's length at 28, the name.
        let signature = Data([0x50, 0x4B, 0x01, 0x02])
        var from = data.startIndex
        while let entry = data.range(of: signature, in: from..<data.endIndex) {
            from = entry.upperBound
            guard data.endIndex - entry.lowerBound > 46 else { break }
            let length = Int(data[entry.lowerBound + 28]) | Int(data[entry.lowerBound + 29]) << 8
            let name = String(decoding: data[entry.lowerBound + 46 ..< min(data.endIndex, entry.lowerBound + 46 + length)], as: UTF8.self)
            // A name that ends in a slash is only the folder.
            if name.hasPrefix(format == "odt" ? "Pictures/" : "word/media/"), !name.hasSuffix("/") { return true }
        }
        return false
    }

    /// Whether the file holds footnotes, headers, footers or comments: AppKit's readers leave them out without a word, too.
    /// Word writes the parts for them also when there is nothing but separator lines in them, so their text counts.
    private static func holdsUnreadNotes(_ url: URL, format: String) -> Bool {
        guard ["docx", "odt", "rtf"].contains(format), let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return false }
        if format == "rtf" {
            return ["footnote", "annotation", "shptxt", "header", "headerl", "headerr", "headerf", "footer", "footerl", "footerr", "footerf"].contains { word in
                let mark = Data("\\\(word)".utf8)
                var from = data.startIndex
                while let found = data.range(of: mark, in: from..<data.endIndex) {
                    // "\headery" is only a distance.
                    if found.upperBound == data.endIndex || !(0x61...0x7A).contains(data[found.upperBound]) { return true }
                    from = found.upperBound
                }
                return false
            }
        }
        func number(_ offset: Int, _ bytes: Int) -> Int { offset + bytes <= data.count ? (0..<bytes).reduce(0) { $0 | Int(data[offset + $1]) << (8 * $1) } : 0 }
        var from = 0
        while let entry = data.range(of: Data([0x50, 0x4B, 0x01, 0x02]), in: from..<data.count) {
            from = entry.upperBound
            guard data.count - entry.lowerBound > 46 else { break }
            let name = String(decoding: data[entry.lowerBound + 46 ..< min(data.count, entry.lowerBound + 46 + number(entry.lowerBound + 28, 2))], as: UTF8.self)
            let marks: [String]
            if format == "docx" { marks = name.wholeMatch(of: #/word/(footnotes|endnotes|comments|header\d*|footer\d*)\.xml/#) == nil ? [] : ["<w:t>", "<w:t "] }
            else { marks = name == "content.xml" ? ["<text:note ", "<office:annotation"] : name == "styles.xml" ? ["<style:header>", "<style:footer>"] : [] }
            guard !marks.isEmpty else { continue }
            let packed = number(entry.lowerBound + 20, 4), local = number(entry.lowerBound + 42, 4), start = local + 30 + number(local + 26, 2) + number(local + 28, 2)
            guard start + packed <= data.count else { continue }
            let stored = data.subdata(in: start ..< start + packed)
            let part = number(entry.lowerBound + 10, 2) == 0 ? stored : (try? (stored as NSData).decompressed(using: .zlib) as Data) ?? Data()
            if marks.contains(where: { part.range(of: Data($0.utf8)) != nil }) { return true }
        }
        return false
    }

    /// The encoding for a page that does not name its own: WebKit would guess Latin-1. A byte order mark
    /// speaks for itself, and so does a charset the page declares (`<meta charset>` or `http-equiv`): an
    /// encoding passed here would override it.
    private static func htmlEncoding(of data: Data) -> String? {
        let head = [UInt8](data.prefix(3))
        if head.starts(with: [0xEF, 0xBB, 0xBF]) || head.starts(with: [0xFF, 0xFE]) || head.starts(with: [0xFE, 0xFF]) { return nil }
        // The declaration sits in the head; any ASCII-compatible encoding spells it in plain bytes.
        let start = String(decoding: data.prefix(2048).map { $0 < 0x80 ? $0 : 0x20 }, as: UTF8.self).lowercased()
        if start.range(of: #"<meta[^>]*charset\s*=\s*["']?[a-z0-9_-]+"#, options: .regularExpression) != nil { return nil }
        return String(data: data, encoding: .utf8) != nil ? "utf-8" : "windows-1254"
    }

    /// A document made on a Mac can carry the system font, whose private name (".AppleSystemUIFont…") no
    /// other reader has. It becomes Helvetica Neue, or Menlo when it was the fixed-pitch one.
    private static func replacePrivateFonts(in text: NSMutableAttributedString) {
        text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let font = value as? NSFont, font.fontName.hasPrefix(".") else { return }
            let traits = font.fontDescriptor.symbolicTraits
            guard let replacement = MarkdownRenderer.font(size: font.pointSize, bold: traits.contains(.bold), italic: traits.contains(.italic),
                                                          code: traits.contains(.monoSpace)) else { return }
            text.addAttribute(.font, value: replacement, range: range)
        }
    }

    // MARK: Writing

    private static func write(_ text: NSMutableAttributedString, background: NSColor?, as target: String, to url: URL) throws {
        let range = NSRange(location: 0, length: text.length)
        // The page colour goes along where AppKit writes one: light text would be lost on white paper.
        var page: [NSAttributedString.DocumentAttributeKey: Any] = [:]
        page[.backgroundColor] = background
        let data: Data
        switch target {
        case "txt":
            data = Data(text.string.replacingOccurrences(of: "\u{2028}", with: "\n").replacingOccurrences(of: "\u{2029}", with: "\n").utf8)
        case "html":
            page[.documentType] = NSAttributedString.DocumentType.html
            page[.characterEncoding] = String.Encoding.utf8.rawValue
            data = try text.data(from: range, documentAttributes: page)
        case "rtf":
            page[.documentType] = NSAttributedString.DocumentType.rtf
            data = try text.data(from: range, documentAttributes: page)
        case "docx": data = try text.data(from: range, documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML])
        default: data = try text.data(from: range, documentAttributes: [.documentType: NSAttributedString.DocumentType.openDocument])
        }
        try data.write(to: url, options: .withoutOverwriting)
    }

    /// Whether there were any.
    private static func removeAttachments(from text: NSMutableAttributedString) -> Bool {
        let string = text.string as NSString, length = text.length
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length), options: .reverse) { value, range, _ in
            guard value != nil else { return }
            for location in (range.location..<NSMaxRange(range)).reversed() where string.character(at: location) == 0xFFFC {
                text.deleteCharacters(in: NSRange(location: location, length: 1))
            }
        }
        return text.length < length
    }

    // MARK: PDF

    /// TextKit 1 off screen: one text container per page, each drawn into its own page of a PDF context.
    /// It runs on any thread (also several at once), keeps tables, pictures and links, and the PDF's text
    /// stays searchable. A form feed in the text (a page break from Word) starts a new page by itself.
    private static func layOut(_ text: NSMutableAttributedString, background: NSColor?, paper: CGSize, to url: URL, context: ConversionContext) throws {
        let area = CGSize(width: paper.width - 2 * margin, height: paper.height - 2 * margin)
        fitAttachments(in: text, to: area)
        // TextKit 1 keeps a table row on one page; a row taller than a page would be cut at its edge and its
        // text lost. Such a document is set without table blocks instead: every cell still reads in order.
        if overflowsPage(text, area: area) { flattenTables(in: text) }
        let storage = NSTextStorage(attributedString: text)
        let layout = NSLayoutManager()
        // Background layout would schedule work on the main run loop.
        layout.backgroundLayoutEnabled = false
        storage.addLayoutManager(layout)
        var box = CGRect(origin: .zero, size: paper)
        guard let pdf = CGContext(url as CFURL, mediaBox: &box, nil) else { throw CocoaError(.fileWriteUnknown, userInfo: [NSURLErrorKey: url]) }
        defer { pdf.closePDF() }
        let glyphs = layout.numberOfGlyphs
        var laidOut = 0, pages = 0
        // A line taller than a page is clipped to its page rather than holding up the rest, so every page
        // takes glyphs; the page limit only guards against a layout that would not end.
        while laidOut < glyphs, pages < 100_000 {
            try context.checkCancelled()
            let container = NSTextContainer(size: area)
            container.lineFragmentPadding = 0
            layout.addTextContainer(container)
            let range = layout.glyphRange(for: container)
            if range.length == 0, pages > 0 { break }
            pdf.beginPDFPage(nil)
            if let background { pdf.setFillColor(background.cgColor); pdf.fill(box) }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: pdf, flipped: true)
            pdf.saveGState()
            pdf.translateBy(x: margin, y: paper.height - margin)
            pdf.scaleBy(x: 1, y: -1)
            layout.drawBackground(forGlyphRange: range, at: .zero)
            layout.drawGlyphs(forGlyphRange: range, at: .zero)
            pdf.restoreGState()
            NSGraphicsContext.restoreGraphicsState()
            pdf.endPDFPage()
            pages += 1
            laidOut = max(laidOut, NSMaxRange(range))
            context.progress(0.1 + 0.9 * Double(laidOut) / Double(max(glyphs, 1)))
        }
    }

    /// Whether a table row is taller than a page. TextKit 1 never splits a row: one that does not fit is
    /// cut at the page's edge (any other line simply moves to the next page). Each cell is measured on one
    /// endless page; a cell is never taller than its row, so a tall cell is enough to know.
    private static func overflowsPage(_ text: NSAttributedString, area: CGSize) -> Bool {
        var cells: [ObjectIdentifier: (block: NSTextBlock, range: NSRange)] = [:]
        text.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let style = value as? NSParagraphStyle else { return }
            for block in style.textBlocks where block is NSTextTableBlock {
                let key = ObjectIdentifier(block)
                cells[key] = (block, cells[key].map { NSUnionRange($0.range, range) } ?? range)
            }
        }
        guard !cells.isEmpty else { return false }
        let storage = NSTextStorage(attributedString: text)
        let layout = NSLayoutManager()
        layout.backgroundLayoutEnabled = false
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: CGSize(width: area.width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        layout.ensureLayout(for: container)
        return cells.values.contains { cell in
            let glyphs = layout.glyphRange(forCharacterRange: cell.range, actualCharacterRange: nil)
            return layout.boundingRect(forGlyphRange: glyphs, in: container).height > area.height - 1
        }
    }

    private static func flattenTables(in text: NSMutableAttributedString) {
        text.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let style = value as? NSParagraphStyle, !style.textBlocks.isEmpty,
                  let plain = style.mutableCopy() as? NSMutableParagraphStyle else { return }
            plain.textBlocks = []
            plain.paragraphSpacing = max(plain.paragraphSpacing, 4)
            text.addAttribute(.paragraphStyle, value: plain, range: range)
        }
    }

    /// A picture larger than the text area is shown whole, scaled down to fit it.
    private static func fitAttachments(in text: NSMutableAttributedString, to area: CGSize) {
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            guard let attachment = value as? NSTextAttachment, let cell = attachment.attachmentCell else { return }
            let size = cell.cellSize()
            guard size.width > area.width || size.height > area.height, size.width > 0, size.height > 0,
                  let image = (cell as? NSCell)?.image?.copy() as? NSImage else { return }
            let scale = min(area.width / size.width, area.height / size.height)
            image.size = NSSize(width: (size.width * scale).rounded(.down), height: (size.height * scale).rounded(.down))
            attachment.attachmentCell = NSTextAttachmentCell(imageCell: image)
        }
    }
}

/// The resource load delegate of a web archive's reader: it answers every load from the archive and the
/// cache, never from the network. The protocol belongs to the old WebKit view and is deprecated as a whole,
/// while the reading option is not; the reader asks for the method by its selector.
private final class OfflineLoading: NSObject {
    @objc(webView:resource:willSendRequest:redirectResponse:fromDataSource:)
    func load(_ sender: AnyObject?, resource: AnyObject?, request: NSURLRequest?, redirect: URLResponse?, dataSource: AnyObject?) -> NSURLRequest? {
        guard let request = request?.mutableCopy() as? NSMutableURLRequest else { return nil }
        request.cachePolicy = .returnCacheDataDontLoad
        return request
    }
}
