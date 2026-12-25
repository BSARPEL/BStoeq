import AppKit
import BStoeqCore

/// The toolbox in the menu bar: its submenu and what BStoeq's own icon shows beside itself.
@MainActor final class ToolMenu: NSObject {
    private let box: Toolbox
    private var timer: Timer?
    /// The text beside the icon changed, or a recording began or ended.
    var onChange: (() -> Void)?
    private(set) var title = ""

    init(box: Toolbox) { self.box = box }

    func submenu() -> NSMenu {
        box.refreshSwitches()
        let menu = NSMenu(title: box.L("Araç kutusu"))
        // The alerts leave the keyboard to the app in use, so this is the only way to them without a mouse.
        if !box.time.alerts.isEmpty { menu.addItem(withTitle: box.L("Açık uyarıları kapat"), action: #selector(dismissAlerts), keyEquivalent: "").target = self; menu.addItem(.separator()) }
        menu.addItem(withTitle: box.L("Tüm araçları aç…"), action: #selector(openAll), keyEquivalent: "").target = self
        menu.addItem(.separator())
        for tool in box.settings.favorites { menu.addItem(item(tool)) }
        if !box.settings.favorites.isEmpty { menu.addItem(.separator()) }
        for category in ToolCategory.allCases {
            let part = NSMenu(title: box.L(category.titleKey))
            for tool in category.tools(using: box.localizer) { part.addItem(item(tool)) }
            menu.addItem(withTitle: box.L(category.titleKey), action: nil, keyEquivalent: "").submenu = part
        }
        return menu
    }
    private func item(_ tool: ToolKind) -> NSMenuItem {
        let item = NSMenuItem(title: box.L(tool.titleKey) + (tool.behavior == .page ? "…" : ""), action: #selector(activate(_:)), keyEquivalent: "")
        item.target = self; item.representedObject = tool.rawValue
        item.image = NSImage(systemSymbolName: tool.symbol, accessibilityDescription: nil)
        item.state = box.on.contains(tool) ? .on : .off
        return item
    }
    @objc private func activate(_ sender: NSMenuItem) {
        guard let tool = (sender.representedObject as? String).flatMap(ToolKind.init(rawValue:)) else { return }
        // The menu has to be gone before a picture is taken. A timer, not the main queue: a question asked from there would
        // hold up everything that waits for the queue, the fans' next request included.
        let timer = Timer(timeInterval: tool.category == .capture ? 0.25 : 0, repeats: false) { [box] _ in MainActor.assumeIsolated { box.activate(tool) } }
        RunLoop.main.add(timer, forMode: .common)
    }
    @objc private func openAll() { box.page = nil; box.openPage?() }
    @objc private func dismissAlerts() { box.time.dismissAll() }

    var recording: Bool { box.capture.recording != nil }

    /// Follows the settings, the measurements and a running recording.
    func update() {
        let title = box.capture.startedAt.map { ClockText.duration(Date().timeIntervalSince($0)) } ?? Self.text(box.settings.readouts, box: box) ?? ""
        if recording, timer == nil {
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.update() } }
            RunLoop.main.add(timer, forMode: .common); self.timer = timer
        } else if !recording { timer?.invalidate(); timer = nil }
        guard title != self.title || recording != wasRecording else { return }
        self.title = title; wasRecording = recording; onChange?()
    }
    private var wasRecording = false
    func stop() { timer?.invalidate(); timer = nil }

    static func text(_ readouts: [MenuReadout], box: Toolbox, now: Date = Date()) -> String? {
        let reading = box.monitor.reading, locale = Locale(identifier: box.localizer.language.rawValue)
        func percent(_ value: Double) -> String { value.formatted(.percent.precision(.fractionLength(0)).locale(locale)) }
        func speed(_ value: Double) -> String { DiskView.bytes(Int64(value), language: box.localizer.language) }
        let parts: [String] = readouts.compactMap { readout in
            switch readout {
            case .countdown: box.settings.timer.active ? "⏱ " + ClockText.duration(box.settings.timer.remaining(at: now), roundUp: true) : nil
            case .cpu: reading.cpu.map { "CPU " + percent($0) }
            case .memory: reading.memory.map { "RAM " + percent(Double($0.used) / Double(max(1, $0.total))) }
            case .temperature: reading.temperature.map { "\(box.climate.settings.number($0.hottest))°" }
            case .network: reading.up.map { "↓\(reading.countsDown ? speed(reading.down ?? 0) : "—") ↑\(speed($0))" }
            case .clock: box.settings.clocks.first.map { clock in
                var style = Date.FormatStyle(date: .omitted, time: .shortened); style.timeZone = TimeZone(identifier: clock.zone) ?? .current
                return WorldClock.city(clock.zone, locale: locale) + " " + now.formatted(style)
            }
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: "  ")
    }
}
