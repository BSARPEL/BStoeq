import AppKit
import SwiftUI
import UniformTypeIdentifiers
import BStoeqCore
import ConvertCore

struct ClipboardPage: View {
    @ObservedObject var box: Toolbox
    @ObservedObject var clipboard: ClipboardMonitor
    @State private var search = ""
    @State private var favoritesOnly = false
    private var shown: [ClipboardItem] {
        let query = search.searchable
        return clipboard.items.filter { (!favoritesOnly || $0.favorite) && (query.isEmpty || clipboard.searchText($0).contains(query) || ($0.app ?? "").matchesSearch(search)) }
    }
    var body: some View {
        ToolCard {
            ToolSwitch(title: box.L("Kopyaladıklarımı sakla"), detail: box.L("Yalnızca bu Mac’te, senin hesabında durur. Parola yöneticilerinin gizli olarak işaretledikleri hiç alınmaz."), isOn: $box.settings.clipboardEnabled)
            if box.settings.clipboardEnabled {
                Stepper(box.L("%d gün sakla", box.settings.clipboardDays), value: $box.settings.clipboardDays, in: 1...30)
                ToolSwitch(title: box.L("Kısayolla aç"), detail: "⌃ ⌘ " + KeyName.letter((9, "V")), isOn: $box.settings.clipboardShortcut)
                HStack { Text(box.L("Alınmayacak uygulamalar")); Spacer(); Button(box.L("Uygulama ekle…"), action: exclude).controlSize(.small) }
                if !box.settings.clipboardExcluded.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 158), spacing: 8)], alignment: .leading, spacing: 8) {
                        ForEach(box.settings.clipboardExcluded, id: \.self) { id in
                            Button { if !NSEvent.endsDoubleClick { box.settings.clipboardExcluded.removeAll { $0 == id } } } label: { Label(Self.name(id), systemImage: "xmark").lineLimit(1).truncationMode(.middle) }
                                .controlSize(.small).help(box.L("Kaldır"))
                        }
                    }
                }
            }
        }
        if box.settings.clipboardEnabled, clipboard.restricted {
            NoticeBar(box: box, notice: ToolNotice(message: UserMessage("Kopyaladıklarını okumak için izin gerekiyor: Sistem Ayarları → Gizlilik ve Güvenlik → Diğer Uygulamalardan Yapıştır."), problem: true, pane: "Privacy_Pasteboard"))
        }
        if clipboard.tooLarge { ToolHint(box.L("Son kopyaladığın saklanmadı, çünkü çok büyük. Metinler en çok 1 MB, görseller 20 MB olabilir.")) }
        if !clipboard.items.isEmpty {
            let shown = shown
            ToolCard {
                HStack(spacing: 12) {
                    TextField(box.L("Geçmişte ara"), text: $search).textFieldStyle(.roundedBorder)
                    Toggle(box.L("Yalnızca yıldızlılar"), isOn: $favoritesOnly).toggleStyle(.checkbox)
                    Button(box.L("Temizle")) { clipboard.clear() }.help(box.L("Yıldızlılar dışındakileri siler."))
                }
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(shown) { item in
                        HStack(spacing: 10) {
                            Button { if clipboard.copy(item) { box.say("Kopyalandı") } else { box.report("Bu öğe artık okunamıyor.") } } label: { row(item).contentShape(Rectangle()) }
                                .buttonStyle(.plain).help(box.L("Panoya geri koy"))
                            Button { clipboard.toggleFavorite(item.id) } label: { Image(systemName: item.favorite ? "star.fill" : "star").frame(width: 22, height: 26).contentShape(Rectangle()) }
                                .accessibilityLabel(box.L(item.favorite ? "Yıldızı kaldır" : "Yıldızla"))
                            Button { if !NSEvent.endsDoubleClick { clipboard.remove(item.id) } } label: { Image(systemName: "trash").frame(width: 22, height: 26).contentShape(Rectangle()) }.accessibilityLabel(box.L("Sil"))
                        }.buttonStyle(.plain).foregroundStyle(.secondary)
                        Divider()
                    }
                }
                if shown.isEmpty { Text(box.L("Eşleşen öğe yok")).foregroundStyle(.secondary) }
            }
        } else if box.settings.clipboardEnabled, !clipboard.restricted { ToolHint(box.L("Bir şey kopyaladığında burada görünür.")) }
    }
    private func row(_ item: ClipboardItem) -> some View {
        HStack(spacing: 11) {
            switch item.content {
            case .text(let text):
                Image(systemName: "text.alignleft").frame(width: 34)
                // Without its blank beginning, which would fill the row on its own.
                let start = text.drop(while: \.isWhitespace).prefix(300).trimmingCharacters(in: .whitespacesAndNewlines)
                Text(start.isEmpty ? box.L("Yalnızca boşluk") : start).lineLimit(2).foregroundStyle(.primary)
            case .image(_, let width, let height):
                if let image = clipboard.thumbnail(item) { Image(nsImage: image).resizable().scaledToFit().frame(width: 34, height: 34) } else { Image(systemName: "photo").frame(width: 34) }
                Text(box.L("Görsel") + " · \(width) × \(height)").foregroundStyle(.primary)
            case .files(let paths):
                Image(systemName: "doc").frame(width: 34)
                Text(paths.map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")).lineLimit(2).foregroundStyle(.primary)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
                Text(item.app ?? "").lineLimit(1)
                TimelineView(.periodic(from: item.date, by: 60)) { time in
                    Text(time.date.timeIntervalSince(item.date) < 60 ? box.L("az önce") : item.date.formatted(Date.RelativeFormatStyle(presentation: .numeric).locale(Locale(identifier: box.localizer.language.rawValue))))
                }
            }.font(.system(size: 9))
        }.padding(.vertical, 8)
    }
    private static func name(_ id: String) -> String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { FileManager.default.displayName(atPath: $0.path) } ?? id
    }
    private func exclude() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications"); panel.allowedContentTypes = [.application]
        guard panel.runModal() == .OK, let id = panel.url.flatMap({ Bundle(url: $0)?.bundleIdentifier }), !box.settings.clipboardExcluded.contains(id) else { return }
        box.settings.clipboardExcluded.append(id)
    }
}

struct TransformPage: View {
    @ObservedObject var box: Toolbox
    @State private var text = ""
    @State private var history: [(before: String, after: String)] = []
    @Environment(\.undoManager) private var undoManager
    var body: some View {
        ToolCard {
            TextEditor(text: $text).font(.system(size: 13)).frame(height: 200).scrollContentBackground(.hidden).padding(8)
                .background(Palette.page, in: RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).stroke(Palette.line)).accessibilityLabel(box.L("Metin"))
            HStack {
                let count = TextTransform.count(text)
                Text(box.L("%d karakter · %d sözcük · %d satır", count.characters, count.words, count.lines)).font(.system(size: 10)).foregroundStyle(.secondary)
                Spacer()
                Button(box.L("Yapıştır")) { if let pasted = NSPasteboard.general.string(forType: .string) { change(pasted) } }
                Button(box.L("Geri al")) { if let last = history.popLast() { replace(last.before) } }.disabled(history.last?.after != text)
                Button(box.L("Kopyala")) { box.copy(text) }.buttonStyle(.borderedProminent).disabled(text.isEmpty)
            }.controlSize(.small)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 158), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(TextTransform.allCases, id: \.self) { transform in
                    Button { change(transform.apply(text, locale: Locale(identifier: box.localizer.language.rawValue))) } label: { Text(box.L(transform.titleKey)).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity) }.disabled(text.isEmpty)
                }
            }
        }
        ToolHint(box.L("Büyük ve küçük harfler uygulamanın dilinin kurallarına göre çevrilir."))
    }
    private func change(_ new: String) {
        guard new != text else { return }
        history.append((text, new)); if history.count > 50 { history.removeFirst() }
        replace(new)
    }
    /// The undo steps of the editor belong to the old text and would reach beyond the end of a shorter one.
    private func replace(_ new: String) { undoManager?.removeAllActions(); text = new }
}

struct UnitPage: View {
    @ObservedObject var box: Toolbox
    @State private var query = ""
    @State private var loading = false
    private var locale: Locale { Locale(identifier: box.localizer.language.rawValue) }
    var body: some View {
        let rates = box.settings.rates, parsed = UnitConverter.parse(query, rates: rates, locale: locale)
        ToolCard {
            TextField(box.L("Örneğin 5 km, 70 kg lb, 100 usd try"), text: $query).textFieldStyle(.roundedBorder).font(.system(size: 16)).accessibilityIdentifier("unit-query")
            if let parsed {
                let currency = parsed.from.quantity == .currency
                if currency, rates == nil {
                    HStack { Text(box.L("Para birimleri için güncel kurlar gerekiyor.")).foregroundStyle(.secondary); Spacer(); ratesButton }
                } else {
                    let results = UnitConverter.results(parsed, rates: rates)
                    // How the text was understood: "1.234" can mean two things.
                    Text(UnitConverter.format(parsed.value, currency: false, locale: locale) + " " + parsed.from.symbol + " =").foregroundStyle(.secondary)
                    if results.isEmpty { Text(box.L("Bu değer çevrilemez.")).foregroundStyle(.secondary) }
                    ForEach(Array(results.enumerated()), id: \.offset) { _, result in
                        let text = UnitConverter.format(result.value, currency: currency, locale: locale)
                        HStack {
                            Text(text).font(.system(size: parsed.to == nil ? 14 : 24, weight: .medium)).monospacedDigit().textSelection(.enabled)
                            Text(result.unit.symbol).foregroundStyle(.secondary); Spacer()
                            Button { box.copy(text) } label: { Image(systemName: "doc.on.doc").contentShape(Rectangle()) }.buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel(box.L("Kopyala"))
                        }
                    }
                }
            } else if !query.trimmingCharacters(in: .whitespaces).isEmpty { Text(box.L("Bir sayı ve birim yaz. İstersen ardına hedef birimi ekle.")).foregroundStyle(.secondary) }
        }
        ToolCard(title: box.L("Döviz kurları")) {
            HStack {
                Text(rates.map { box.L("Avrupa Merkez Bankası, %@", DayText.format($0.day, box.localizer.language)) } ?? box.L("Henüz indirilmedi")).foregroundStyle(.secondary); Spacer(); ratesButton
            }
        }
        ToolHint(box.L("Kurlar yalnızca düğmeye bastığında indirilir. Bunlar günlük referans kurlarıdır; bankanın alım satım fiyatı farklı olabilir."))
    }
    private var ratesButton: some View {
        Button(box.L("Kurları güncelle")) {
            loading = true
            Task {
                await box.attempt {
                    let (data, response) = try await URLSession.shared.data(for: URLRequest(url: ExchangeRates.source, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20))
                    guard (response as? HTTPURLResponse)?.statusCode == 200, let rates = ExchangeRates(xml: data) else { throw ToolError.message("Kurlar okunamadı.") }
                    box.settings.rates = rates
                }
                loading = false
            }
        }.controlSize(.small).disabled(loading)
    }
}

struct LaunchPage: View {
    @ObservedObject var box: Toolbox
    var body: some View {
        ForEach($box.settings.launchSets) { $set in
            ToolCard {
                HStack {
                    TextField(box.L("Grubun adı"), text: $set.name).textFieldStyle(.plain).font(.system(size: 14, weight: .semibold))
                    Button(box.L("Hepsini aç")) { Self.open(set, box) }.buttonStyle(.borderedProminent).disabled(set.items.isEmpty)
                    Button { if !NSEvent.endsDoubleClick { box.settings.launchSets.removeAll { $0.id == set.id } } } label: { Image(systemName: "trash").contentShape(Rectangle()) }
                        .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel(box.L("Sil"))
                }
                ForEach(Array(set.items.enumerated()), id: \.offset) { index, item in
                    HStack(spacing: 10) {
                        if item.hasPrefix("/") { Image(nsImage: NSWorkspace.shared.icon(forFile: item)).resizable().frame(width: 20, height: 20) } else { Image(systemName: "link").frame(width: 20) }
                        Text(item.hasPrefix("/") ? FileManager.default.displayName(atPath: item) : item).lineLimit(1).truncationMode(.middle).help(item)
                        Spacer()
                        Button { if !NSEvent.endsDoubleClick { set.items.remove(at: index) } } label: { Image(systemName: "xmark").contentShape(Rectangle()) }
                            .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel(box.L("Kaldır"))
                    }
                }
                DropZone(text: box.L("Uygulama, dosya veya klasör bırak"), choose: box.L("ya da seçmek için tıkla"), folders: true, multiple: true) { urls in
                    for path in urls.map(\.path) where !set.items.contains(path) { set.items.append(path) }
                }
                AddressRow(box: box, set: $set)
            }
        }
        Button {
            let names = Set(box.settings.launchSets.map(\.name)), free = (1...).first { !names.contains(box.L("Grup %d", $0)) } ?? 1
            box.settings.launchSets.append(LaunchSet(name: box.L("Grup %d", free)))
        } label: { Label(box.L("Yeni grup"), systemImage: "plus") }
    }
    @MainActor static func open(_ set: LaunchSet, _ box: Toolbox) {
        let missing = set.items.filter { item in
            guard let url = LaunchSet.url(item), !url.isFileURL || FileManager.default.fileExists(atPath: url.path) else { return true }
            return !NSWorkspace.shared.open(url)
        }
        if !missing.isEmpty { box.report("Açılamadı: %@", detail: missing.map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")) }
    }
}

/// Every group keeps what is typed for it to itself.
private struct AddressRow: View {
    @ObservedObject var box: Toolbox
    @Binding var set: LaunchSet
    @State private var address = ""
    var body: some View {
        HStack {
            TextField(box.L("Bağlantı ekle: ornek.com"), text: $address).textFieldStyle(.roundedBorder).onSubmit(add)
            Button(box.L("Ekle"), action: add).disabled(address.isEmpty)
        }
    }
    private func add() {
        guard !address.isEmpty else { return }
        guard let item = LaunchSet.item(typed: address) else { box.report("Bu bir web adresi değil."); return }
        if !set.items.contains(item) { set.items.append(item) }
        address = ""
    }
}

struct RecognizePage: View {
    @ObservedObject var box: Toolbox
    var pasteboard = NSPasteboard.general
    @Environment(\.undoManager) private var undoManager
    @State private var text = ""
    @State private var working = false
    @State private var empty = false
    var body: some View {
        ToolCard {
            DropZone(text: box.L("Görseli buraya bırak"), choose: box.L("ya da seçmek için tıkla"), types: [.image], picture: recognize) { urls in recognize { ToolImages.load(urls[0]) } }
            HStack {
                Button { Task { if let image = await box.capture.pickImage() { recognize { image } } } } label: { Label(box.L("Ekrandan alan seç"), systemImage: "rectangle.dashed") }
                Button { if let load = ToolImages.pasteboard(pasteboard) { recognize(load) } else { box.report("Panoda görsel yok.") } } label: { Label(box.L("Panodaki görsel"), systemImage: "doc.on.clipboard") }
                if working { ProgressView().controlSize(.small) }
            }
        }
        if empty { ToolHint(box.L("Bu görselde yazı bulunamadı.")) }
        if !text.isEmpty {
            ToolCard(title: box.L("Tanınan metin")) {
                TextEditor(text: $text).font(.system(size: 13)).frame(height: 220).scrollContentBackground(.hidden).padding(8).background(Palette.page, in: RoundedRectangle(cornerRadius: 8))
                Button(box.L("Kopyala")) { box.copy(text) }.buttonStyle(.borderedProminent)
            }
        }
    }
    private func recognize(_ load: @escaping @Sendable () -> CGImage?) {
        guard !working else { return }
        working = true; empty = false
        Task {
            await box.attempt {
                let found = try await ToolImages.use(load) { try TextRecognition.text(in: $0, isCancelled: { false }) }
                // What was typed into the old text cannot be undone in the new one: AppKit would reach past its end.
                undoManager?.removeAllActions(); text = found; empty = found.isEmpty
            }
            working = false
        }
    }
}

/// A code as large as the page allows. The page is no whole number of bars wide: without smoothing they come out uneven,
/// and nothing can read a long code.
struct BarcodePicture: View {
    let image: CGImage, kind: BarcodeKind
    var body: some View {
        let bars = kind == .code128 || kind == .pdf417
        Image(decorative: image, scale: 1).resizable().interpolation(bars ? .high : .none).scaledToFit().frame(maxWidth: bars ? .infinity : 260, maxHeight: 260).frame(maxWidth: .infinity)
    }
}

struct BarcodeMakerPage: View {
    @ObservedObject var box: Toolbox
    @State private var text = ""
    @State private var kind = BarcodeKind.qr
    var body: some View {
        let image = Barcodes.make(text, kind: kind)
        ToolCard {
            TextField(box.L("Metin veya bağlantı"), text: $text, axis: .vertical).lineLimit(1...4).textFieldStyle(.roundedBorder)
            Picker(box.L("Biçim"), selection: $kind) { ForEach(BarcodeKind.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
            if let image {
                BarcodePicture(image: image, kind: kind)
                HStack {
                    Spacer()
                    Button(box.L("Kopyala")) { NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects([NSImage(cgImage: image, size: .zero)]); box.say("Kopyalandı") }
                    Button(box.L("PNG olarak kaydet…")) { save(image) }.buttonStyle(.borderedProminent)
                    Spacer()
                }
            } else if !text.isEmpty { Text(box.L(kind == .code128 ? "Code 128 en çok 80 karakter alır; Türkçe harf ve emoji içeremez." : "Bu metin seçtiğin biçime sığmıyor.")).foregroundStyle(.secondary) }
        }
    }
    private func save(_ image: CGImage) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]; panel.nameFieldStringValue = kind.rawValue + ".png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        box.attempt {
            guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { throw ToolError.message("Dosya yazılamadı.") }
            try data.write(to: url)
        }
    }
}

struct BarcodeReaderPage: View {
    @ObservedObject var box: Toolbox
    @ObservedObject var camera: CameraTool
    @State private var codes: [ScannedCode] = []
    @State private var none = false
    @State private var live = false
    /// Several pictures may be dropped before the first one is read.
    @State private var reading = 0
    var body: some View {
        ToolCard {
            if live {
                CameraPreview(session: camera.session).frame(height: 300).clipShape(RoundedRectangle(cornerRadius: 10))
                Button(box.L("Kamerayı kapat")) { live = false; camera.stop() }
            } else {
                DropZone(text: box.L("Kod içeren görseli bırak"), choose: box.L("ya da seçmek için tıkla"), types: [.image], picture: read) { urls in read { ToolImages.load(urls[0]) } }
                HStack {
                    Button { live = true; none = false; camera.onCode = { found in codes = found + codes.filter { !found.contains($0) } }; Task { if !(await camera.start(for: .readBarcode)) { live = false } } } label: { Label(box.L("Kamerayla oku"), systemImage: "camera") }
                    Button { Task { if let image = await box.capture.pickImage() { read { image } } } } label: { Label(box.L("Ekrandan alan seç"), systemImage: "rectangle.dashed") }
                    if reading > 0 { ProgressView().controlSize(.small) }
                }
            }
        }.onDisappear { camera.stop(for: .readBarcode) }
        if none { ToolHint(box.L("Bu görselde kod bulunamadı.")) }
        if !codes.isEmpty {
            ToolCard(title: box.L("Okunan kodlar")) {
                ForEach(codes) { code in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(code.text.isEmpty ? box.L("Bu kod metin içermiyor.") : code.text).textSelection(.enabled).lineLimit(4)
                            Text(code.kind).font(.system(size: 9)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if let link = code.link { Button(box.L("Aç")) { NSWorkspace.shared.open(link) }.help(link.absoluteString) }
                        if !code.text.isEmpty { Button(box.L("Kopyala")) { box.copy(code.text) } }
                    }.controlSize(.small)
                }
            }
        }
    }
    private func read(_ load: @escaping @Sendable () -> CGImage?) {
        reading += 1; none = false
        Task {
            await box.attempt { let found = try await ToolImages.use(load) { Barcodes.read($0) }; codes = found + codes.filter { !found.contains($0) }; none = found.isEmpty }
            reading -= 1
        }
    }
}
