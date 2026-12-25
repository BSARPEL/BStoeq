import AppKit
import BStoeqCore
import FanCore
import SwiftUI

/// What the temperature item in the menu bar shows, worked out apart from drawing it.
struct ClimateBarContent: Equatable {
    enum Tint { case plain, warm, hot, mark }
    struct Piece: Equatable { var text: String; var tint = Tint.plain }
    var lines: [[Piece]] = []
    var icon = true
    /// The type on a single line; two lines always use the small one.
    var size: CGFloat = 12
    /// BStoeq holds the fans.
    var held = false
    var redMark = true

    var text: String { lines.map { $0.map(\.text).joined() }.joined(separator: "\n") + (held ? " ●" : "") }
    /// Without colours the system can tint all of it, for every screen and every wallpaper.
    var plain: Bool { !(held && redMark) && !lines.joined().contains { $0.tint != .plain } }
}

extension ClimateTool {
    var barContent: ClimateBarContent {
        let bar = settings.bar, unit = bar.short ? "" : settings.unit
        var result = ClimateBarContent(icon: bar.icon, size: bar.small || bar.stacked ? 12 : NSFont.menuBarFont(ofSize: 0).pointSize, held: fanState == .holding, redMark: bar.redMark)
        let temperatures = bar.temperatures.map { trigger -> ClimateBarContent.Piece in
            // Nothing old: a dash until the first measurement and while the sensor sleeps.
            guard current, let value = snapshot.climate.value(trigger), value > 0 else { return .init(text: "–" + unit) }
            return .init(text: "\(settings.number(value))\(unit)", tint: bar.colors ? Heat(value, settings).map { $0 == .hot ? .hot : .warm } ?? .plain : .plain)
        }
        // Until the first measurement it keeps the place of the fans, which almost every Mac has.
        let speed = barSpeed != nil || !measured && bar.fan != .hidden ? [ClimateBarContent.Piece(text: ((current ? barSpeed.map { "\(Int($0.rounded()))" } : nil) ?? "–") + (bar.short ? "" : " RPM"))] : []
        func line(_ pieces: [ClimateBarContent.Piece]) -> [ClimateBarContent.Piece] { Array(pieces.map { [$0] }.joined(separator: [.init(text: bar.short ? " " : " / ")])) }
        if !bar.stacked { result.lines = [line(temperatures + speed)] }
        // Without a fan speed the second temperature takes the second line.
        else { result.lines = speed.isEmpty ? temperatures.map { [$0] } : [line(temperatures), speed] }
        result.lines.removeAll(where: \.isEmpty)
        return result
    }
    /// The speed the menu bar shows; nil when none is wanted or this Mac has no such fan.
    private var barSpeed: Double? {
        let fans = snapshot.fans
        switch settings.bar.fan {
        case .hidden: return nil
        case .fastest: return fans.map(\.speed).max()
        case .average: return fans.isEmpty ? nil : fans.map(\.speed).reduce(0, +) / Double(fans.count)
        case .fan(let id): return fans.first { $0.id == id }?.speed
        }
    }
    func name(_ trigger: FanTrigger) -> String {
        switch trigger {
        case .always: box.L("Her zaman")
        case .anySensor: box.L("En sıcak algılayıcı")
        case .averageCPU: box.L("İşlemci, ortalama")
        case .highestCPU: box.L("En sıcak işlemci çekirdeği")
        case .sensor(let id): name(id)
        }
    }
    /// Says where each number comes from.
    var barHelp: String {
        guard current else { return box.L("Sıcaklık ve fan") + " · " + box.L("Ölçülüyor…") }
        var lines = settings.bar.temperatures.map { trigger -> String in
            guard let value = snapshot.climate.value(trigger), value > 0 else { return name(trigger) + ": —" }
            var title = name(trigger)
            if trigger == .anySensor, let hottest = snapshot.climate.sensors.max(by: { $0.value < $1.value }) { title += " (" + name(hottest.key) + ")" }
            return title + ": " + settings.degrees(value)
        }
        if let speed = barSpeed {
            let title = switch settings.bar.fan { case .fastest: box.L("En hızlı fan"); case .fan(let id): name(fan: id); default: box.L(snapshot.fans.count > 1 ? "Fanların ortalaması" : "Fan") }
            lines.append("\(title): \(Int(speed.rounded())) rpm")
        }
        if fanState == .holding { lines.append("● " + box.L("Fanları BStoeq yönetiyor")) }
        return lines.joined(separator: "\n")
    }
}

/// Draws the item as one picture, so that it sits in the middle of every menu bar, high or low.
enum ClimateBarPicture {
    static let height: CGFloat = 22, small: CGFloat = 9, mark: CGFloat = 8.5
    /// The sign that BStoeq holds the fans; the same on a light and on a dark menu bar.
    static let red = NSColor(srgbRed: 0.94, green: 0.42, blue: 0.34, alpha: 1)
    private static let symbolSize: CGFloat = 16.5
    private static func ink(_ appearance: NSAppearance) -> NSColor {
        [.darkAqua, .vibrantDark].contains(appearance.bestMatch(from: [.aqua, .vibrantLight, .darkAqua, .vibrantDark]) ?? .aqua) ? .white : .black
    }
    private static func string(_ pieces: [ClimateBarContent.Piece], size: CGFloat, ink: NSColor) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for piece in pieces {
            let color: NSColor = switch piece.tint { case .plain, .mark: ink; case .warm: .systemOrange; case .hot: .systemRed }
            result.append(NSAttributedString(string: piece.text, attributes: [.font: NSFont.systemFont(ofSize: size), .foregroundColor: color]))
        }
        return result
    }
    /// As if every digit were the widest one: the neighbours in the menu bar must not move with every measurement.
    private static func room(_ pieces: [ClimateBarContent.Piece], size: CGFloat) -> CGFloat {
        let text = pieces.map(\.text).joined()
        return (0...9).map { digit in string([.init(text: String(text.map { $0.isNumber ? Character("\(digit)") : $0 }))], size: size, ink: .black).size().width }.max() ?? 0
    }

    static func image(_ content: ClimateBarContent, atLeast width: CGFloat = 0) -> NSImage {
        let size = content.lines.count > 1 ? small : content.size, held = content.held ? 3 + mark : 0
        let symbol = NSImage(systemSymbolName: "thermometer.medium", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: symbolSize, weight: .regular))
        // The picture of the symbol has room on its left that the item does not need.
        let icon = content.icon || content.lines.isEmpty ? symbol?.size ?? .zero : .zero, trim: CGFloat = icon == .zero ? 0 : 2
        let left = icon == .zero ? 0 : icon.width - trim + (content.lines.isEmpty ? 0 : 4)
        let rooms = content.lines.map { room($0, size: size) }
        let image = NSImage(size: NSSize(width: max(width, ceil(left + max(rooms.max() ?? 0, (rooms.last ?? 0) + held))), height: height), flipped: false) { _ in
            let ink = content.plain ? NSColor.black : ink(.currentDrawing()), cap = NSFont.systemFont(ofSize: size).capHeight
            // Whole points: small type gets blurred between two rows of an ordinary screen.
            let bases: [CGFloat] = content.lines.count > 1 ? [13, 2] : [((height - cap) / 2).rounded()]
            if icon != .zero, let tinted = symbol?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: symbolSize, weight: .regular).applying(.init(paletteColors: [ink]))) {
                tinted.draw(in: NSRect(x: -trim, y: (height - icon.height) / 2 - (content.lines.count > 1 ? 1 : 0), width: icon.width, height: icon.height))
            }
            let lines = content.lines.prefix(bases.count).map { string($0, size: size, ink: ink) }
            for (line, base) in zip(lines, bases) { line.draw(with: NSRect(x: left, y: base, width: 0, height: 0), options: []) }
            if content.held {
                let x = left + (lines.last?.size().width ?? 0) + 3 + mark / 2, y = bases[max(0, lines.count - 1)] + cap / 2, half = mark / 2
                (content.redMark ? red : ink).setFill(); NSBezierPath(ovalIn: NSRect(x: x - half, y: y - half, width: mark, height: mark)).fill()
            }
            return true
        }
        image.isTemplate = content.plain; image.cacheMode = .never
        return image
    }
}

/// Temperatures and fan speed as an item of their own in the menu bar, with everything else in the menu below it.
@MainActor final class ClimateBar: NSObject {
    /// How to tell BStoeq's two items apart.
    static let identifier = "bstoeq-climate", mainIdentifier = "bstoeq-control"
    /// macOS remembers under this name where the user has moved the item.
    private static let place = "Barlet.Climate"
    private let box: Toolbox
    private var climate: ClimateTool { box.climate }
    private var item: NSStatusItem?
    private var shown: ClimateBarContent?, help: String?
    /// The item does not shrink before it looks different: from 100 to 99 degrees and back would push the neighbours around.
    private var widest: CGFloat = 0, look: ClimateSettings?
    let menu: ClimateMenu
    private var inside: ClimateMenu?
    private var search: Task<Void, Never>?
    private var screens: NSObjectProtocol?
    /// Which of BStoeq's items can be seen; nil when nobody can tell.
    var visibleItems: () async -> Set<String>? = { await MenuBarLayoutController.ownItems() }
    var pause: Duration = .seconds(10)
    var trusted: () -> Bool = { AXIsProcessTrusted() }
    private var told = false, able = false

    init(box: Toolbox) {
        self.box = box; menu = ClimateMenu(box: box, standalone: true)
        super.init()
        screens = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.lookForItem() } }
    }
    var openSettings: (() -> Void)? { didSet { menu.openSettings = openSettings } }

    var button: NSStatusBarButton? { item?.button }
    var picture: NSImage? { button?.image }
    func owns(_ window: NSWindow?) -> Bool { window != nil && item?.button?.window === window }

    func update() {
        menu.refresh(); inside?.refresh()
        // A Mac that reports nothing, such as a virtual one, has nothing to show.
        guard climate.settings.bar.on, !(climate.measured && climate.sensors.isEmpty && climate.snapshot.fans.isEmpty) else { remove(); return }
        if item == nil {
            let fresh = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            fresh.autosaveName = Self.place; fresh.behavior = []; fresh.isVisible = true; fresh.menu = menu.menu
            fresh.button?.imagePosition = .imageOnly; fresh.button?.setAccessibilityIdentifier(Self.identifier)
            item = fresh; shown = nil; help = nil; widest = 0; lookForItem()
        }
        // Without the permission nobody can look; it may come later.
        let now = climate.settings.bar.tellsWhenHidden && trusted()
        if now != able { able = now; if now { lookForItem() } }
        guard let button else { return }
        let content = climate.barContent, text = climate.barHelp
        if content != shown {
            if let shown, (shown.icon, shown.size, shown.lines.count) != (content.icon, content.size, content.lines.count) { lookForItem() }
            if look?.bar != climate.settings.bar || look?.fahrenheit != climate.settings.fahrenheit || shown?.held != content.held { look = climate.settings; widest = 0 }
            let picture = ClimateBarPicture.image(content, atLeast: widest); widest = picture.size.width
            shown = content; button.image = picture
        }
        let name = box.L("Sıcaklık ve fan"), label = text.isEmpty ? name : name + ": " + text.replacingOccurrences(of: "\n", with: ", ")
        if label != help { help = label; button.toolTip = text.isEmpty ? name : text; button.setAccessibilityLabel(label) }
    }
    private func remove() {
        search?.cancel(); search = nil
        guard item != nil else { return }
        let key = "NSStatusItem Preferred Position " + Self.place, spot = UserDefaults.standard.object(forKey: key)
        autoreleasepool { if let item { NSStatusBar.system.removeStatusItem(item) }; item = nil; shown = nil }
        // macOS forgets the place as soon as nobody holds the item any more, so it is only written back now.
        if let spot { UserDefaults.standard.set(spot, forKey: key) }
    }
    func stop() { remove(); if let screens { NotificationCenter.default.removeObserver(screens) }; screens = nil }
    /// The same menu inside BStoeq's own one.
    func submenu() -> NSMenu { let fresh = ClimateMenu(box: box, standalone: false); inside = fresh; return fresh.menu }
    /// For the shortcut.
    func openMenu() { if let button = item?.button { button.performClick(nil) } else { box.openLink?("climate") } }

    /// macOS does not say when an item has no room, for example beside the camera housing. So BStoeq looks whether both of its items are there.
    private func lookForItem() {
        search?.cancel()
        guard item != nil, climate.settings.bar.tellsWhenHidden else { return }
        search = Task { [weak self] in
            // Missing twice, because the menu bar takes its time after a start and after a screen was plugged in.
            var missing = 0
            for _ in 0..<10 where missing < 2 {
                guard let pause = self?.pause else { return }
                try? await Task.sleep(for: pause)
                guard !Task.isCancelled, let items = await self?.visibleItems() else { return }
                if items.contains(Self.identifier) { self?.told = false; return }
                // Without the other one the whole menu bar is out of sight, as in full screen.
                if items.contains(Self.mainIdentifier) { missing += 1 }
            }
            guard missing >= 2 else { return }
            guard let self, !Task.isCancelled, item != nil, climate.settings.bar.tellsWhenHidden, !told else { return }
            told = true
            box.time.raise(ToolAlert(symbol: "menubar.rectangle", titleKey: "Menü çubuğunda yer kalmadı", name: box.L("Sıcaklık simgesi görünmüyor. Birkaç simgeyi gizleyerek ya da ⌘ tuşuyla sürükleyerek yer açabilirsin."),
                                     choices: [.init(titleKey: "Menü çubuğunu düzenle…") { [weak self] in self?.box.openLink?("menu") }]))
        }
    }
}

/// The menu of the item: the fans, every temperature, the ways to the page.
@MainActor final class ClimateMenu: NSObject, NSMenuDelegate {
    /// Where macOS begins an indented entry; the parts that BStoeq draws itself stand in the same line.
    static let width: CGFloat = 322, indent: CGFloat = 28
    private let box: Toolbox
    private let standalone: Bool
    private var climate: ClimateTool { box.climate }
    let menu = NSMenu()
    private var fans: NSMenuItem?
    private var rows: [(id: String, item: NSMenuItem)] = []
    private var open = false
    var openSettings: (() -> Void)?

    init(box: Toolbox, standalone: Bool) {
        self.box = box; self.standalone = standalone
        super.init()
        menu.autoenablesItems = false; menu.delegate = self
    }

    func menuNeedsUpdate(_ menu: NSMenu) { if !open { climate.refreshInstallation(); fill() } }
    func menuWillOpen(_ menu: NSMenu) { open = true; climate.menuOpen = true }
    func menuDidClose(_ menu: NSMenu) { open = false; climate.menuOpen = false }

    func fill() {
        menu.removeAllItems(); menu.title = box.L("Sıcaklık ve fan"); rows = []; fans = nil
        let bar = climate.settings.bar
        var parts: [() -> Void] = [addTemperatures]
        if !climate.snapshot.fans.isEmpty { parts.insert(addFans, at: bar.fansFirst ? 0 : 1) }
        parts.insert(addLinks, at: bar.linksFirst ? 0 : parts.count)
        if standalone { parts.append(addProgram) }
        for (index, part) in parts.enumerated() { if index > 0 { menu.addItem(.separator()) }; part() }
    }
    private func add(_ key: String, _ action: Selector) { menu.addItem(withTitle: box.L(key), action: action, keyEquivalent: "").target = self }
    private func addView(_ view: some View) -> NSMenuItem {
        // A long name can make the menu wider than its parts.
        let item = NSMenuItem(title: "", action: nil, keyEquivalent: ""), host = NSHostingView(rootView: view.frame(maxWidth: .infinity, alignment: .leading))
        host.frame.size = NSSize(width: Self.width, height: host.fittingSize.height); host.autoresizingMask = .width
        item.view = host; menu.addItem(item); return item
    }
    private func addFans() {
        // Another way to run the fans can need another height. A moment later, because the view is just reporting it.
        fans = addView(FanMenuView(box: box, climate: climate).fixedSize(horizontal: false, vertical: true).onGeometryChange(for: CGFloat.self, of: \.size.height) { [weak self] _ in
            RunLoop.main.perform(inModes: [.common]) { MainActor.assumeIsolated { self?.fit() } }
        })
        if climate.installation != .ready { add("Fan denetimini etkinleştir…", #selector(openPage)); menu.items.last?.indentationLevel = 1 }
    }
    private func addTemperatures() {
        _ = addView(MenuHeader(symbol: "thermometer.medium", title: box.L("Sıcaklıklar")))
        for row in climate.menuRows { let item = item(row); menu.addItem(item); rows.append((row.id, item)) }
    }
    private func addLinks() { add("Sıcaklık sayfasını aç…", #selector(openPage)); add("Sıcaklık ayarları…", #selector(openOptions)) }
    private func addProgram() { add("BStoeq ayarları…", #selector(openProgram)); add("BStoeq’ten çık", #selector(quit)) }

    private func item(_ row: ClimateTool.MenuRow) -> NSMenuItem {
        let item = NSMenuItem(title: "", action: #selector(openPage), keyEquivalent: "")
        item.target = self; item.indentationLevel = 1
        if row.name.isEmpty { item.view = MenuDivider(frame: NSRect(x: 0, y: 0, width: Self.width, height: 10)); item.isEnabled = false } else { write(row, on: item) }
        return item
    }
    private func write(_ row: ClimateTool.MenuRow, on item: NSMenuItem) {
        let title = row.name + ": " + row.value
        guard item.title != title else { return }
        let font = NSFont.menuFont(ofSize: 0), text = NSMutableAttributedString(string: row.name + ": ", attributes: [.font: font])
        var strong: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: font.pointSize, weight: .bold)]
        if climate.settings.bar.colors, let heat = row.heat { strong[.foregroundColor] = heat == .hot ? NSColor.systemRed : .systemOrange }
        text.append(NSAttributedString(string: row.value, attributes: strong))
        item.title = title; item.attributedTitle = text
    }

    /// Live values while the menu is open.
    func refresh() {
        guard open else { return }
        // The fans are only known after the first measurement.
        if fans == nil, !climate.snapshot.fans.isEmpty { fill(); return }
        let next = climate.menuRows
        if next.map(\.id) == rows.map(\.id) { for (row, old) in zip(next, rows) where !row.name.isEmpty { write(row, on: old.item) } }
        else if let start = rows.first.map({ menu.index(of: $0.item) }), start >= 0 {
            rows.forEach { menu.removeItem($0.item) }
            rows = next.enumerated().map { index, row in let item = item(row); menu.insertItem(item, at: start + index); return (row.id, item) }
        }
    }
    private func fit() {
        guard open, let item = fans, let view = item.view, view.fittingSize.height != view.frame.height else { return }
        view.setFrameSize(NSSize(width: view.frame.width, height: view.fittingSize.height)); menu.itemChanged(item)
    }

    @objc private func openPage() { climate.tab = .overview; box.openLink?("climate") }
    @objc private func openOptions() { climate.tab = .options; box.openLink?("climate") }
    @objc private func openProgram() { openSettings?() }
    @objc private func quit() { NSApp.terminate(nil) }
}

extension ClimateTool {
    /// One temperature in the menu; without a name it is the line between two kinds.
    struct MenuRow: Equatable { var id: String, name = "", value = "", heat: Heat? = nil }

    var menuRows: [MenuRow] {
        func row(_ id: String, _ name: String, _ value: Double?) -> MenuRow {
            // Dots until the first measurement, then nothing old.
            let value = current ? value.flatMap { $0 > 0 ? $0 : nil } : nil
            return MenuRow(id: id, name: name, value: current ? value.map { settings.degrees($0) } ?? "—" : "…", heat: value.flatMap { Heat($0, settings) })
        }
        let values = snapshot.climate
        var parts = [[row("highest", name(.highestCPU), values.highestCPU), row("average", name(.averageCPU), values.averageCPU), row("graphics", box.L("Grafik, ortalama"), values.averageGPU)]]
        for group in SensorGroup.allCases where !settings.hidden.contains(group) {
            // One that sleeps right now has nothing to say, but it keeps its place while the menu is open.
            parts.append(visible(group).map { row($0.id, name($0), snapshot.sensors[$0.id]) } + (group == .storage ? drives.map { row($0.id, $0.name, $0.celsius) } : []))
        }
        return Array(parts.filter { !$0.isEmpty }.enumerated().map { index, part in index == 0 ? part : [MenuRow(id: "line-\(index)")] + part }.joined())
    }
}

/// Only what stands out gets a colour. It goes by the number that is shown, so that none of them has two, in either unit.
enum Heat {
    case warm, hot
    init?(_ celsius: Double, _ settings: ClimateSettings) {
        let shown = settings.number(celsius)
        if shown >= settings.number(100) { self = .hot } else if shown >= settings.number(90) { self = .warm } else { return nil }
    }
}

/// A short faint line between two kinds of temperatures.
private final class MenuDivider: NSView {
    override func draw(_ dirtyRect: NSRect) { NSColor.separatorColor.setFill(); NSRect(x: ClimateMenu.indent, y: bounds.midY.rounded(), width: 20, height: 1).fill() }
}

private struct MenuHeader: View {
    let symbol: String, title: String
    var body: some View {
        HStack(spacing: 5) { Image(systemName: symbol).font(.system(size: 13)).frame(width: 17); Text(title).font(.system(size: 13, weight: .bold)) }
            .padding(.leading, ClimateMenu.indent - 22).padding(.vertical, 4).frame(width: ClimateMenu.width, alignment: .leading).accessibilityAddTraits(.isHeader)
    }
}

/// The fans in the menu: who runs them, how fast they turn and, by hand, how fast they should.
struct FanMenuView: View {
    @ObservedObject var box: Toolbox
    @ObservedObject var climate: ClimateTool
    private var fans: [Fan] { climate.snapshot.fans }
    private var byHand: Bool { climate.installation == .ready && climate.settings.fans.mode == .manual }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            MenuHeader(symbol: "fan", title: box.L("Fanlar"))
            VStack(alignment: .leading, spacing: 10) {
                if climate.installation == .ready {
                    HStack(spacing: 8) { FanModePicker(box: box, climate: climate); if byHand, fans.count > 1 { FanLinkButton(box: box, climate: climate) } }
                }
                ForEach(fans) { fan in
                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(climate.name(fan: fan.id)).font(.system(size: 13)).lineLimit(1)
                            Text(climate.current ? fan.speed > 0 ? "\(Int(fan.speed.rounded())) RPM" : box.L("duruyor") : "…").font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                        }.frame(width: 104, alignment: .leading)
                        FanLevel(percent: climate.current ? fan.percent(speed: fan.speed) : 0, wanted: byHand ? climate.wish(fan.id) : nil, name: climate.name(fan: fan.id))
                    }
                }
                if let note = climate.fanNote, note.important {
                    HStack(alignment: .top, spacing: 6) { Image(systemName: note.symbol).foregroundStyle(note.color); Text(note.text).fixedSize(horizontal: false, vertical: true) }.font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }.padding(.leading, ClimateMenu.indent).padding(.trailing, 14).padding(.bottom, 6)
        }.frame(width: ClimateMenu.width, alignment: .leading)
    }
}

struct FanModePicker: View {
    @ObservedObject var box: Toolbox
    @ObservedObject var climate: ClimateTool
    var body: some View {
        Picker("", selection: $climate.settings.fans.mode) { ForEach(climate.settings.fans.modes, id: \.self) { Text(box.L($0.shortKey)).tag($0) } }
            .pickerStyle(.segmented).labelsHidden().accessibilityLabel(box.L("Fanları kim yönetsin?")).accessibilityIdentifier("fan-mode")
    }
}
/// One slider for all fans, or one for each.
struct FanLinkButton: View {
    @ObservedObject var box: Toolbox
    @ObservedObject var climate: ClimateTool
    var body: some View {
        Toggle(isOn: $climate.settings.fans.linked) { Image(systemName: "link") }.toggleStyle(.button).controlSize(.small).help(box.L("Fanları birlikte ayarla")).accessibilityLabel(box.L("Fanları birlikte ayarla"))
    }
}

/// How fast a fan turns, and a knob on the same scale for how fast it should. A view of AppKit, so that it gets the mouse inside a menu, too.
struct FanLevel: NSViewRepresentable {
    let percent: Double
    var wanted: Binding<Double>?
    let name: String
    static func color(_ percent: Double) -> NSColor { percent >= 90 ? .systemRed : percent >= 75 ? .systemYellow : .systemGreen }
    /// The middle of the knob stays inside the bar at both ends.
    static func percent(at x: CGFloat, width: CGFloat, knob: CGFloat) -> Double { min(100, max(0, Double((x - knob / 2) / max(1, width - knob)) * 100)).rounded() }

    func makeNSView(context: Context) -> Bar { Bar() }
    func updateNSView(_ bar: Bar, context: Context) {
        bar.percent = percent; bar.wanted = wanted?.wrappedValue; bar.name = name
        bar.change = wanted.map { wanted in { wanted.wrappedValue = $0 } }; bar.needsDisplay = true
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Bar, context: Context) -> CGSize? { CGSize(width: proposal.width ?? 153, height: 18) }

    final class Bar: NSView {
        var percent = 0.0, wanted: Double?, name = "", change: ((Double) -> Void)?
        private let knob: CGFloat = 10
        override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 18) }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func mouseDown(with event: NSEvent) { follow(event) }
        override func mouseDragged(with event: NSEvent) { follow(event) }
        private func follow(_ event: NSEvent) { change?(FanLevel.percent(at: convert(event.locationInWindow, from: nil).x, width: bounds.width, knob: knob)) }

        override func draw(_ dirtyRect: NSRect) {
            let bar = bounds.insetBy(dx: 0, dy: 1), knob = wanted == nil ? 0 : self.knob
            func path(_ rect: NSRect) -> NSBezierPath { NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3) }
            NSColor.labelColor.withAlphaComponent(0.08).setFill(); path(bar).fill()
            // A resting or slow fan is still there.
            FanLevel.color(percent).setFill(); path(NSRect(x: 0, y: bar.minY, width: max(4, (bar.width - knob) * percent / 100 + knob / 2), height: bar.height)).fill()
            NSColor.labelColor.withAlphaComponent(0.15).setStroke(); path(bar.insetBy(dx: 0.5, dy: 0.5)).stroke()
            guard let wanted else { return }
            let handle = path(NSRect(x: (bounds.width - knob) * wanted / 100, y: 0, width: knob, height: bounds.height).insetBy(dx: 0.5, dy: 0.5))
            NSColor.white.setFill(); handle.fill(); NSColor.black.withAlphaComponent(0.35).setStroke(); handle.stroke()
        }

        override func isAccessibilityElement() -> Bool { true }
        override func accessibilityRole() -> NSAccessibility.Role? { change == nil ? .levelIndicator : .slider }
        override func accessibilityLabel() -> String? { name }
        override func accessibilityValue() -> Any? { Int(wanted ?? percent) }
        override func accessibilityMinValue() -> Any? { 0 }
        override func accessibilityMaxValue() -> Any? { 100 }
        override func accessibilityPerformIncrement() -> Bool { step(5) }
        override func accessibilityPerformDecrement() -> Bool { step(-5) }
        private func step(_ by: Double) -> Bool { guard let change, let wanted else { return false }; change(min(100, max(0, wanted + by))); return true }
    }
}
