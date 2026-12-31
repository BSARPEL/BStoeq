import AppKit
import SwiftUI
import BStoeqCore

/// Something the user has to notice: a timer that ran out, an alarm, a break.
struct ToolAlert: Identifiable {
    struct Choice: Identifiable { let id = UUID(); let titleKey: String; let action: () -> Void }
    var id = UUID()
    let symbol: String
    let titleKey: String
    /// The user's own words (an alarm's name), never translated.
    var name = ""
    /// More to say, such as the name of a saved file.
    var message: UserMessage?
    /// Goes away by itself.
    var brief = false
    /// Shown as a running countdown.
    var until: Date?
    var sound: String?
    /// A newer alert about the same thing takes the place of the older one, whatever they say.
    var topic = ""
    var choices: [Choice] = []
}

/// Alarm, timer, stopwatch, countdowns, breaks and the sleep timer. Times are stored as moments, so closing the
/// window, quitting or sleeping loses nothing. Only the sleep timer ends with the app: after a restart nobody expects it.
@MainActor final class TimeTools: ObservableObject {
    var breaks: BreakPlan? { box.settings.breaks }
    @Published private(set) var sleepTimer: Countdown?
    var sleepAction: SleepTimerAction { get { box.settings.sleepAction } set { box.settings.sleepAction = newValue } }
    @Published private(set) var alerts: [ToolAlert] = []
    /// Fired by every tick while something is running; only the menu bar item listens.
    var onTick: (() -> Void)?
    var onAlerts: (() -> Void)?

    private unowned let box: Toolbox
    private var ticker: Timer?
    private var lastCheck: Date
    private var warned = false
    /// Without it macOS slows down the timers of an app that shows no window, and alarms ring late.
    private var activity: NSObjectProtocol?
    private let clock: () -> Date

    init(box: Toolbox, clock: @escaping () -> Date = Date.init) { self.box = box; self.clock = clock; lastCheck = clock() }

    private var needsTicks: Bool {
        box.settings.timer.running || breaks != nil || sleepTimer != nil || box.awakeUntil != nil ||
            box.settings.alarms.contains(where: \.enabled) || !box.settings.readouts.isEmpty
    }
    /// A break that ended while BStoeq was not running is no news.
    func start() {
        if var plan = breaks, plan.advance(at: clock()) == .work { box.settings.breaks = plan }
        schedule()
    }
    func schedule() {
        // An alert goes with its cause: the timer runs again, or the alarm was deleted or switched off. An alarm without weekdays
        // is off while its alert is open; switched on again, it must not lose its next time to a snooze from that alert.
        dismiss { alert in
            alert.symbol == ToolKind.timer.symbol && box.settings.timer.active ||
                alert.symbol == ToolKind.alarm.symbol && !box.settings.alarms.contains { $0.id == alert.id && $0.enabled != $0.weekdays.isEmpty }
        }
        if needsTicks, ticker == nil {
            lastCheck = clock()
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
            timer.tolerance = 0.1
            RunLoop.main.add(timer, forMode: .common); ticker = timer
            activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Timers and alarms")
        } else if !needsTicks { endTicks() }
    }
    private func endTicks() {
        ticker?.invalidate(); ticker = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }
    func stop() { endTicks(); dismissAll() }

    func tick() {
        let now = clock()
        if box.settings.timer.finished(at: now) {
            box.settings.timer.reset()
            raise(ToolAlert(symbol: ToolKind.timer.symbol, titleKey: "Süre doldu", sound: box.settings.timerSound, choices: [
                .init(titleKey: "5 dk daha") { [weak self] in self?.box.settings.timer.extend(by: 300, at: self?.clock() ?? Date()); self?.schedule() }]))
        }
        for (index, alarm) in box.settings.alarms.enumerated() {
            guard let due = alarm.nextFire(after: lastCheck), due <= now else { continue }
            box.settings.alarms[index].rang(); ring(alarm)
        }
        if var plan = breaks, let phase = plan.advance(at: now) { box.settings.breaks = plan; announce(phase) }
        if let end = box.awakeUntil, end <= now { box.toggle(.stayAwake) }
        if let timer = sleepTimer {
            if timer.finished(at: now) {
                // It ran out while the Mac slept: nobody expects the Mac to switch off on being opened.
                let late = now.timeIntervalSince(timer.endsAt ?? now) > 30
                cancelSleepTimer(); if !late { perform(sleepAction) }
            }
            else if !warned, timer.remaining(at: now) <= 60 {
                warned = true
                raise(ToolAlert(symbol: ToolKind.sleepTimer.symbol, titleKey: sleepAction == .shutDown ? "Mac birazdan kapanacak" : sleepAction == .lock ? "Ekran birazdan kilitlenecek" : "Mac birazdan uyuyacak",
                                until: timer.endsAt, choices: [.init(titleKey: "Vazgeç") { [weak self] in self?.cancelSleepTimer() },
                                                               .init(titleKey: "15 dk ertele") { [weak self] in self?.postponeSleep() }]))
            }
        }
        lastCheck = now
        schedule(); onTick?()
    }

    private func ring(_ alarm: Alarm) {
        // One card for each alarm, even when nobody was there for days.
        dismiss(alarm.id)
        raise(ToolAlert(id: alarm.id, symbol: ToolKind.alarm.symbol, titleKey: "Alarm", name: alarm.name, sound: alarm.sound, choices: [
            .init(titleKey: "5 dk ertele") { [weak self] in
                guard let self, let index = self.box.settings.alarms.firstIndex(where: { $0.id == alarm.id }) else { return }
                self.box.settings.alarms[index].snooze(until: self.clock().addingTimeInterval(300)); self.schedule()
            }]))
    }

    // MARK: Breaks

    func startBreaks() {
        box.settings.breaks = BreakPlan(workMinutes: box.settings.workMinutes, restMinutes: box.settings.restMinutes, now: clock()); schedule()
    }
    func stopBreaks() { box.settings.breaks = nil; dismiss(.breaks); schedule() }
    private func announce(_ phase: BreakPlan.Phase) {
        dismiss(.breaks)
        if phase == .rest {
            raise(ToolAlert(symbol: ToolKind.breaks.symbol, titleKey: "Mola zamanı", until: breaks?.phaseEnds, sound: "Glass", choices: [
                .init(titleKey: "5 dk ertele") { [weak self] in self?.box.settings.breaks?.postpone(minutes: 5, at: self?.clock() ?? Date()) },
                .init(titleKey: "Molayı atla") { [weak self] in self?.box.settings.breaks?.begin(.work, at: self?.clock() ?? Date()) }]))
        } else { raise(ToolAlert(symbol: ToolKind.breaks.symbol, titleKey: "Mola bitti, işe dönebilirsin", sound: "Glass")) }
    }

    // MARK: Sleep timer

    /// The user was warned a minute before, so BStoeq does not hold up its own shutdown with a question. Another app can still stop it; a while later quitting asks again.
    var askedToShutDown: Date?
    var shutsDown: Bool { askedToShutDown.map { clock().timeIntervalSince($0) < 120 } ?? false }
    func startSleepTimer(minutes: Int) {
        var timer = Countdown(duration: Double(max(1, minutes)) * 60)
        timer.start(at: clock()); sleepTimer = timer; warned = false; schedule()
        guard sleepAction == .shutDown else { return }
        Task { [weak self] in
            guard let self, await !self.box.switches.canShutDown(), self.sleepTimer != nil, self.sleepAction == .shutDown else { return }
            self.cancelSleepTimer()
            self.box.report("Mac’i kapatmak için izin gerekiyor: Sistem Ayarları → Gizlilik ve Güvenlik → Otomasyon.")
        }
    }
    func cancelSleepTimer() {
        sleepTimer = nil; warned = false; dismiss(.sleepTimer); schedule()
    }
    private func postponeSleep() { sleepTimer?.extend(by: 900, at: clock()); warned = false }
    private func perform(_ action: SleepTimerAction) {
        box.attempt {
            switch action {
            case .sleep: try box.switches.sleepNow()
            case .lock: try box.switches.lockScreen()
            case .shutDown: try box.switches.shutDown(); askedToShutDown = clock()
            }
        }
    }

    // MARK: Alerts

    func raise(_ alert: ToolAlert) {
        // Only the newest short message matters.
        if alert.brief { alerts.removeAll(where: \.brief) }
        // The same problem once more is still one card.
        alerts.removeAll { $0.sound == nil && $0.until == nil && ($0.titleKey, $0.name) == (alert.titleKey, alert.name) && $0.message == alert.message }
        if !alert.topic.isEmpty { alerts.removeAll { $0.topic == alert.topic } }
        alerts.append(alert); onAlerts?()
        guard alert.brief else { return }
        let id = alert.id
        Task { [weak self] in try? await Task.sleep(nanoseconds: 7_000_000_000); self?.dismiss(id) }
    }
    func dismiss(_ id: UUID) { dismiss { $0.id == id } }
    func dismissAll() { dismiss { _ in true } }
    private func dismiss(_ tool: ToolKind) { dismiss { $0.symbol == tool.symbol } }
    private func dismiss(where matches: (ToolAlert) -> Bool) { if alerts.contains(where: matches) { alerts.removeAll(where: matches); onAlerts?() } }
}

/// The alerts in one small window above everything, on every desktop; it takes neither the keyboard nor the app in use.
@MainActor final class AlertPanelController {
    private let box: Toolbox
    private var panel: NSPanel?
    private var sound: NSSound?
    private var soundEnds: Timer?
    private var known = Set<UUID>()
    /// The alert the sound belongs to.
    private var ringing: UUID?
    /// The appearance chosen under General; nil follows macOS.
    var scheme: () -> ColorScheme? = { nil }

    init(box: Toolbox) { self.box = box }

    func sync() {
        let alerts = box.time.alerts
        guard !alerts.isEmpty else { close(); return }
        if let ringing, !alerts.contains(where: { $0.id == ringing }) { silence() }
        if let new = alerts.last(where: { !known.contains($0.id) && $0.sound != nil }) { play(new.sound, once: new.brief); ringing = new.id }
        known = Set(alerts.map(\.id))
        let view = NSHostingView(rootView: AlertPanelView(box: box, time: box.time).preferredColorScheme(scheme()))
        let size = view.fittingSize
        let panel = panel ?? NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar; panel.isReleasedWhenClosed = false; panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.backgroundColor = .clear; panel.isOpaque = false; panel.hasShadow = true
        panel.contentView = view
        let area = (NSScreen.containing(NSEvent.mouseLocation) ?? NSScreen.main)?.visibleFrame ?? .zero
        panel.setFrame(NSRect(x: area.maxX - size.width - 16, y: area.maxY - size.height - 16, width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless(); self.panel = panel
    }
    func close() { silence(); known.removeAll(); panel?.orderOut(nil); panel = nil }
    /// Rings for a minute at most.
    private func play(_ name: String?, once: Bool) {
        silence()
        // A copy: the named sound is shared, and a preview would go on looping.
        guard let name, let sound = ToolSounds.sound(named: name)?.copy() as? NSSound else { return }
        sound.loops = !once; sound.play(); self.sound = sound
        soundEnds = Timer.scheduledTimer(withTimeInterval: 60, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.silence() } }
    }
    private func silence() { soundEnds?.invalidate(); soundEnds = nil; sound?.stop(); sound = nil; ringing = nil }
}

struct AlertPanelView: View {
    let box: Toolbox
    @ObservedObject var time: TimeTools
    var body: some View {
        VStack(spacing: 8) {
            ForEach(time.alerts) { alert in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: alert.symbol).font(.system(size: 20)).foregroundStyle(Palette.accent).frame(width: 28)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(box.L(alert.titleKey)).font(.system(size: 13, weight: .semibold))
                        if !alert.name.isEmpty { Text(alert.name).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(3) }
                        if let message = alert.message { Text(message.text(using: box.localizer)).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                        if let until = alert.until {
                            TimelineView(.periodic(from: .now, by: 1)) { context in
                                Text(ClockText.duration(until.timeIntervalSince(context.date), roundUp: true)).font(.system(size: 18, weight: .medium)).monospacedDigit()
                            }
                        }
                        HStack(spacing: 8) {
                            ForEach(alert.choices) { choice in Button(box.L(choice.titleKey)) { if !NSEvent.endsDoubleClick { choice.action(); time.dismiss(alert.id) } } }
                            Button(box.L("Tamam")) { if !NSEvent.endsDoubleClick { time.dismiss(alert.id) } }.keyboardShortcut(.defaultAction)
                        }.controlSize(.small).padding(.top, 4)
                    }
                    Spacer(minLength: 0)
                }.padding(14).frame(width: 340, alignment: .leading)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(Palette.line))
            }
        }.padding(2)
    }
}
