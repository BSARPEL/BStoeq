import SwiftUI
import UniformTypeIdentifiers
import BStoeqCore

/// The alert sounds of this Mac: macOS's own and those the user has added.
enum ToolSounds {
    static var folders: [URL] { FileManager.default.urls(for: .libraryDirectory, in: .allDomainsMask).map { $0.appendingPathComponent("Sounds") } }
    static func names(in folders: [URL] = folders) -> [String] {
        let files = folders.flatMap { (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [] }
        return Set(files.filter { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .audio) == true }.map { $0.deletingPathExtension().lastPathComponent }).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
    /// The sound to ring: a chosen one whose file is gone, or that came from another Mac, would leave an alarm silent, so macOS's own Glass stands in.
    static func sound(named name: String, load: (String) -> NSSound? = { NSSound(named: $0) }) -> NSSound? { load(name) ?? load("Glass") }
}

struct SoundPicker: View {
    let title: String
    @Binding var name: String
    var body: some View {
        Picker(title, selection: Binding(get: { name }, set: { name = $0; NSSound(named: $0)?.play() })) {
            let names = ToolSounds.names()
            // A chosen sound stays in the list even when its file is gone.
            ForEach(names.contains(name) ? names : [name] + names, id: \.self) { Text($0).tag($0) }
        }.fixedSize()
    }
}

struct AlarmPage: View {
    @ObservedObject var box: Toolbox
    @State private var draft = Alarm()
    private var calendar: Calendar { var calendar = Calendar.current; calendar.locale = box.localizer.locale; return calendar }
    /// In the order of the user's week.
    private var days: [Int] { (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 } }
    private func clock(_ date: Date, _ zone: TimeZone = .current) -> String {
        date.formatted(Date.FormatStyle(locale: box.localizer.locale, timeZone: zone).hour(.twoDigits(amPM: .abbreviated)).minute(.twoDigits))
    }
    var body: some View {
        ToolCard(title: box.L("Yeni alarm")) {
            HStack(spacing: 14) {
                DatePicker(box.L("Çalma saati"), selection: Binding(
                    get: { calendar.date(bySettingHour: draft.hour, minute: draft.minute, second: 0, of: Date()) ?? Date() },
                    set: { draft.hour = calendar.component(.hour, from: $0); draft.minute = calendar.component(.minute, from: $0) }), displayedComponents: .hourAndMinute).fixedSize()
                TextField(box.L("Ad (isteğe bağlı)"), text: $draft.name).textFieldStyle(.roundedBorder)
                SoundPicker(title: box.L("Ses"), name: $draft.sound)
            }
            HStack(spacing: 6) {
                ForEach(days, id: \.self) { day in
                    let on = draft.weekdays.contains(day)
                    Button { if on { draft.weekdays.remove(day) } else { draft.weekdays.insert(day) } } label: {
                        Text(calendar.shortWeekdaySymbols[day - 1]).font(.system(size: 11, weight: .medium)).frame(width: 44, height: 26)
                            .foregroundStyle(on ? .white : .primary).background(on ? Palette.accent : Palette.line, in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(calendar.weekdaySymbols[day - 1]).accessibilityAddTraits(on ? .isSelected : [])
                }
                Spacer()
                Button(box.L("Alarm ekle")) {
                    guard !NSEvent.endsDoubleClick else { return }
                    draft.name = draft.name.trimmingCharacters(in: .whitespaces); box.settings.alarms.append(draft); draft = Alarm()
                }.buttonStyle(.borderedProminent)
            }
            Text(box.L("Gün seçmezsen alarm bir kez çalar.")).font(.system(size: 10)).foregroundStyle(.secondary)
        }
        if !box.settings.alarms.isEmpty {
            ToolCard(title: box.L("Alarmların")) {
                ForEach($box.settings.alarms) { $alarm in
                    HStack(spacing: 14) {
                        Text(clock(Date(timeIntervalSinceReferenceDate: Double(alarm.hour * 60 + alarm.minute) * 60), .gmt)).font(.system(size: 20, weight: .medium)).monospacedDigit()
                        VStack(alignment: .leading, spacing: 3) {
                            Text(alarm.name.isEmpty ? box.L("Alarm") : alarm.name).font(.system(size: 12, weight: .medium))
                            Text(alarm.weekdays.isEmpty ? box.L("Bir kez") : alarm.weekdays.count == 7 ? box.L("Her gün") : days.filter(alarm.weekdays.contains).map { calendar.shortWeekdaySymbols[$0 - 1] }.joined(separator: ", "))
                                .font(.system(size: 10)).foregroundStyle(.secondary)
                            if let snoozed = alarm.snoozedUntil { Text(box.L("Ertelendi: %@", clock(snoozed))).font(.system(size: 10)).foregroundStyle(Palette.accent) }
                        }
                        Spacer()
                        Toggle(box.L("Alarm"), isOn: $alarm.enabled).labelsHidden().toggleStyle(.switch).controlSize(.small)
                        Button { box.settings.alarms.removeAll { $0.id == alarm.id } } label: { Image(systemName: "trash").contentShape(Rectangle()) }
                            .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel(box.L("Sil"))
                    }
                }
            }
        }
        ToolHint(box.L("Alarmlar BStoeq açıkken çalar. Mac uykudayken zamanı gelen alarm, Mac uyanınca çalar."))
    }
}

struct TimerPage: View {
    @ObservedObject var box: Toolbox
    private var timer: Countdown { box.settings.timer }
    private func part(_ unit: Int, _ range: Int) -> Binding<Int> {
        Binding(get: { Int(timer.duration) / unit % range }, set: { value in
            let total = Int(timer.duration), old = total / unit % range
            box.settings.timer = Countdown(duration: Double(total + (min(range - 1, max(0, value)) - old) * unit))
        })
    }
    var body: some View {
        ToolCard {
            TimelineView(.periodic(from: .now, by: 0.5)) { context in
                VStack(spacing: 12) {
                    Text(ClockText.duration(timer.remaining(at: context.date), roundUp: true)).font(.system(size: 54, weight: .light)).monospacedDigit().accessibilityIdentifier("timer-remaining")
                    if timer.active { ProgressView(value: timer.progress(at: context.date)).frame(width: 320) }
                }.frame(maxWidth: .infinity)
            }
            if !timer.active {
                HStack(spacing: 14) {
                    ForEach([(3600, 24, "sa"), (60, 60, "dk"), (1, 60, "sn")], id: \.0) { unit, range, name in
                        HStack(spacing: 4) {
                            TextField(box.L(name), value: part(unit, range), format: .number.grouping(.never)).textFieldStyle(.roundedBorder).frame(width: 46).multilineTextAlignment(.trailing).accessibilityLabel(box.L(name))
                            Stepper(box.L(name), value: part(unit, range), in: 0...(range - 1)).labelsHidden(); Text(box.L(name)).foregroundStyle(.secondary)
                        }
                    }
                }.frame(maxWidth: .infinity)
                HStack { ForEach([1, 3, 5, 10, 15, 30, 60], id: \.self) { minutes in Button(box.L("%d dk", minutes)) { box.settings.timer = Countdown(duration: Double(minutes) * 60) } } }
                    .controlSize(.small).frame(maxWidth: .infinity)
            }
            HStack(spacing: 10) {
                Spacer()
                if timer.running { Button(box.L("Duraklat")) { box.settings.timer.pause() } }
                else { Button(box.L(timer.active ? "Sürdür" : "Başlat")) { box.settings.timer.start() }.buttonStyle(.borderedProminent).disabled(timer.remaining() < 1).accessibilityIdentifier("timer-start") }
                if timer.active { Button(box.L("Sıfırla")) { box.settings.timer.reset() } }
                Spacer()
            }
            HStack { Spacer(); SoundPicker(title: box.L("Ses"), name: $box.settings.timerSound); Spacer() }
        }
        ReadoutHint(box: box, readout: .countdown)
    }
}

/// Offers to keep something in the menu bar.
struct ReadoutHint: View {
    @ObservedObject var box: Toolbox
    let readout: MenuReadout
    var body: some View {
        ToolCard {
            ToolSwitch(title: box.L("Menü çubuğunda göster"), detail: box.L("BStoeq simgesinin yanında küçük bir gösterge açar."), isOn: Binding(
                get: { box.settings.readouts.contains(readout) },
                set: { on in box.settings.readouts = MenuReadout.allCases.filter { $0 == readout ? on : box.settings.readouts.contains($0) } }))
        }
    }
}

struct StopwatchPage: View {
    @ObservedObject var box: Toolbox
    private var watch: Stopwatch { box.settings.stopwatch }
    private var separator: String { box.localizer.language == .english ? "." : "," }
    var body: some View {
        ToolCard {
            TimelineView(.animation(minimumInterval: 0.1, paused: !watch.running || box.windowHidden)) { context in
                Text(ClockText.duration(watch.elapsed(at: watch.running ? max(context.date, Date()) : context.date), tenths: true, separator: separator))
                    .font(.system(size: 54, weight: .light)).monospacedDigit().frame(maxWidth: .infinity)
            }
            HStack(spacing: 10) {
                Spacer()
                Button(box.L(watch.running ? "Duraklat" : watch.elapsed() > 0 ? "Sürdür" : "Başlat")) { if watch.running { box.settings.stopwatch.pause() } else { box.settings.stopwatch.start() } }.buttonStyle(.borderedProminent)
                if watch.running { Button(box.L("Tur")) { box.settings.stopwatch.lap() } }
                else if watch.elapsed() > 0 { Button(box.L("Sıfırla")) { box.settings.stopwatch.reset() } }
                Spacer()
            }
        }
        if !watch.laps.isEmpty {
            ToolCard(title: box.L("Turlar")) {
                ForEach(Array(watch.laps.enumerated()).reversed(), id: \.offset) { index, total in
                    HStack {
                        Text(box.L("%d. tur", index + 1)); Spacer()
                        Text("+" + ClockText.duration(total - (index > 0 ? watch.laps[index - 1] : 0), tenths: true, separator: separator)).foregroundStyle(.secondary)
                        Text(ClockText.duration(total, tenths: true, separator: separator)).frame(width: 90, alignment: .trailing)
                    }.monospacedDigit()
                }
            }
        }
        ToolHint(box.L("Kronometre, bu pencereyi kapatsan veya Mac’i yeniden başlatsan da saymayı sürdürür."))
    }
}

struct DatePage: View {
    @ObservedObject var box: Toolbox
    @State private var name = ""
    @State private var date = Calendar.current.date(byAdding: .day, value: 7, to: Date()) ?? Date()
    var body: some View {
        ToolCard(title: box.L("Yeni geri sayım")) {
            HStack(spacing: 14) {
                TextField(box.L("Örneğin tatil"), text: $name).textFieldStyle(.roundedBorder)
                DatePicker(box.L("Tarih"), selection: $date, displayedComponents: .date).fixedSize()
                Button(box.L("Ekle")) { box.settings.dates.append(DateCountdown(name: name.trimmingCharacters(in: .whitespaces), date: date)); name = "" }
                    .buttonStyle(.borderedProminent).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        if !box.settings.dates.isEmpty {
            // The day changes at midnight, whether the window is open or not.
            TimelineView(.everyMinute) { context in ToolCard {
                ForEach(box.settings.dates.sorted { $0.date < $1.date }) { item in
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.name).font(.system(size: 13, weight: .medium))
                            Text(item.date.formatted(Date.FormatStyle(date: .complete, time: .omitted, locale: Locale(identifier: box.localizer.language.rawValue), timeZone: .gmt))).font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(Self.text(item.days(from: max(context.date, Date())), box.localizer)).font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.accent)
                        Button { box.settings.dates.removeAll { $0.id == item.id } } label: { Image(systemName: "trash").contentShape(Rectangle()) }.buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel(box.L("Sil"))
                    }
                }
            } }
        }
    }
    static func text(_ days: Int, _ localizer: Localizer) -> String {
        switch days {
        case 0: localizer.text("Bugün")
        case 1: localizer.text("Yarın")
        case 2...: localizer.text("%d gün kaldı", days)
        case -1: localizer.text("Dün")
        default: localizer.text("%d gün geçti", -days)
        }
    }
}

struct BreakPage: View {
    @ObservedObject var box: Toolbox
    @ObservedObject var time: TimeTools
    var body: some View {
        ToolCard {
            if let plan = time.breaks {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    VStack(spacing: 8) {
                        Text(box.L(plan.phase == .work ? "Sonraki molaya" : "Molanın bitmesine")).foregroundStyle(.secondary)
                        Text(ClockText.duration(plan.remaining(at: context.date), roundUp: true)).font(.system(size: 46, weight: .light)).monospacedDigit()
                    }.frame(maxWidth: .infinity)
                }
                HStack { Spacer(); Button(box.L("Durdur")) { time.stopBreaks() }; Spacer() }
            } else {
                Stepper(box.L("Çalışma: %d dk", box.settings.workMinutes), value: $box.settings.workMinutes, in: 5...240, step: 5)
                Stepper(box.L("Mola: %d dk", box.settings.restMinutes), value: $box.settings.restMinutes, in: 1...60)
                Button(box.L("Başlat")) { time.startBreaks() }.buttonStyle(.borderedProminent)
            }
        }
        ToolHint(box.L("Mola zamanı gelince ekranın köşesinde bir pencere açılır. İstersen ertele, istersen atla."))
    }
}

struct SleepTimerPage: View {
    @ObservedObject var box: Toolbox
    @ObservedObject var time: TimeTools
    var body: some View {
        ToolCard {
            if let timer = time.sleepTimer {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    VStack(spacing: 8) {
                        Text(box.L(time.sleepAction.titleKey)).foregroundStyle(.secondary)
                        Text(ClockText.duration(timer.remaining(at: context.date), roundUp: true)).font(.system(size: 46, weight: .light)).monospacedDigit()
                    }.frame(maxWidth: .infinity)
                }
                HStack { Spacer(); Button(box.L("Vazgeç")) { time.cancelSleepTimer() }; Spacer() }
            } else {
                Picker(box.L("Süre dolunca"), selection: $time.sleepAction) { ForEach(SleepTimerAction.allCases, id: \.self) { Text(box.L($0.titleKey)).tag($0) } }.pickerStyle(.segmented)
                Stepper(box.L("%d dk sonra", box.settings.sleepMinutes), value: $box.settings.sleepMinutes, in: 1...720, step: box.settings.sleepMinutes < 10 ? 1 : 5)
                HStack { ForEach([15, 30, 45, 60, 90, 120], id: \.self) { value in Button(box.L("%d dk", value)) { box.settings.sleepMinutes = value } } }.controlSize(.small)
                Button(box.L("Başlat")) { time.startSleepTimer(minutes: box.settings.sleepMinutes) }.buttonStyle(.borderedProminent)
            }
        }
        ToolHint(box.L("Son dakikada bir uyarı çıkar; oradan erteleyebilir veya vazgeçebilirsin. Kapatırken kaydedilmemiş belgesi olan uygulamalar yine sorar."))
    }
}

struct WorldTimePage: View {
    @ObservedObject var box: Toolbox
    @State private var search = ""
    /// Hours away from now, for "what time is it there when…".
    @State private var offset = 0.0
    private var locale: Locale { Locale(identifier: box.localizer.language.rawValue) }
    private func city(_ zone: String) -> String { WorldClock.city(zone, locale: locale) }
    private func time(_ zone: String, _ date: Date) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened).locale(Locale.current); style.timeZone = TimeZone(identifier: zone) ?? .current
        return date.formatted(style)
    }
    private func day(_ zone: String, _ date: Date) -> String {
        var style = Date.FormatStyle().weekday(.wide).day().month(.abbreviated).locale(locale); style.timeZone = TimeZone(identifier: zone) ?? .current
        return date.formatted(style)
    }
    var body: some View {
        ToolCard {
            TimelineView(.periodic(from: .now, by: 5)) { context in
                let date = context.date.addingTimeInterval(offset * 3600)
                VStack(spacing: 13) {
                    row(TimeZone.current.identifier, date, home: true)
                    ForEach(box.settings.clocks) { clock in Divider(); row(clock.zone, date, home: false) }
                }
            }
            HStack(spacing: 12) {
                Text(box.L("Zaman çevirici")).foregroundStyle(.secondary)
                Slider(value: $offset, in: -24...24, step: 0.5).accessibilityLabel(box.L("Zaman çevirici"))
                Text(offset == 0 ? box.L("Şimdi") : box.L("%@ saat", WorldClock.differenceText(offset))).monospacedDigit().frame(width: 80, alignment: .trailing)
                if offset != 0 { Button(box.L("Şimdi")) { offset = 0 }.controlSize(.small) }
            }
        }
        ToolCard(title: box.L("Şehir ekle")) {
            let found = WorldClock.search(search, locale: locale), new = found.filter { zone in !box.settings.clocks.contains { city($0.zone) == city(zone) } }
            TextField(box.L("Şehir veya bölge ara"), text: $search).textFieldStyle(.roundedBorder)
            ForEach(new.prefix(8), id: \.self) { zone in
                HStack {
                    Text(city(zone)).font(.system(size: 12, weight: .medium))
                    Text(TimeZone(identifier: zone)?.localizedName(for: .generic, locale: locale) ?? zone).font(.system(size: 10)).foregroundStyle(.secondary)
                    Spacer(); Button(box.L("Ekle")) { box.settings.clocks.append(WorldClock(zone: zone)); search = "" }.controlSize(.small)
                }
            }
            if new.isEmpty, !search.trimmingCharacters(in: .whitespaces).isEmpty {
                Text(box.L(found.isEmpty ? "Şehir bulunamadı. Aynı saat dilimindeki büyük bir şehri dene." : "Zaten listede.")).font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        if !box.settings.clocks.isEmpty { ReadoutHint(box: box, readout: .clock) }
    }
    private func row(_ zone: String, _ date: Date, home: Bool) -> some View {
        HStack(spacing: 14) {
            Image(systemName: WorldClock.isDaytime(zone, at: date) ? "sun.max.fill" : "moon.fill").foregroundStyle(WorldClock.isDaytime(zone, at: date) ? .orange : Palette.accent).frame(width: 22)
                .accessibilityLabel(box.L(WorldClock.isDaytime(zone, at: date) ? "Gündüz" : "Gece"))
            VStack(alignment: .leading, spacing: 3) {
                Text(home ? box.L("Buradaki saat") : city(zone)).font(.system(size: 13, weight: .medium))
                Text(day(zone, date)).font(.system(size: 10)).foregroundStyle(.secondary)
            }
            Spacer()
            if !home, let hours = WorldClock.difference(zone, at: date) { Text(box.L("%@ saat", WorldClock.differenceText(hours))).font(.system(size: 11)).foregroundStyle(.secondary) }
            Text(time(zone, date)).font(.system(size: 20, weight: .medium)).monospacedDigit().frame(minWidth: 84, alignment: .trailing)
            if !home { Button { box.settings.clocks.removeAll { $0.zone == zone } } label: { Image(systemName: "xmark").contentShape(Rectangle()) }.buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel(box.L("Sil")) }
        }
    }
}
