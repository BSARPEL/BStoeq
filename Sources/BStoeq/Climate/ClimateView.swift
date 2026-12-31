import AppKit
import BStoeqCore
import FanCore
import SwiftUI

extension FanMode {
    /// Short enough for three beside each other.
    var shortKey: String {
        switch self {
        case .system: "Sistem"
        case .manual: "Elle"
        case .maximum: "Tam hız"
        case .rulesFull: "Oto. tam hız"
        case .rulesGradual: "Otomatik"
        }
    }
    var detailKey: String {
        switch self {
        case .system: "BStoeq yalnızca ölçer, fanlara dokunmaz."
        case .manual: "Fanlar seçtiğin hızda döner."
        case .maximum: "Bütün fanlar en yüksek hızda döner."
        case .rulesFull: "Bir kural tuttuğunda fanlar tam hızda döner; tutmadığında macOS yönetir."
        case .rulesGradual: "Tutan kuralların en yüksek hızı uygulanır; hiçbiri tutmadığında macOS yönetir."
        }
    }
}
private extension SensorGroup {
    var titleKey: String {
        switch self {
        case .performance: "Performans çekirdekleri"
        case .efficiency: "Verimlilik çekirdekleri"
        case .gpu: "Grafik işlemcisi"
        case .memory: "Bellek"
        case .storage: "Disk"
        case .battery: "Pil"
        case .airflow: "Hava akışı"
        case .enclosure: "Kasa"
        case .wireless: "Kablosuz"
        case .power: "Güç"
        case .other: "Diğer algılayıcılar"
        }
    }
    var symbol: String {
        switch self {
        case .performance, .efficiency: "cpu"
        case .gpu: "square.stack.3d.up"
        case .memory: "memorychip"
        case .storage: "internaldrive"
        case .battery: "battery.75percent"
        case .airflow: "wind"
        case .enclosure: "laptopcomputer"
        case .wireless: "wifi"
        case .power: "bolt"
        case .other: "thermometer.medium"
        }
    }
}

struct ClimateView: View {
    @ObservedObject var box: Toolbox
    @ObservedObject var climate: ClimateTool

    /// Nobody sees the page of a closed window, so it is not drawn again with every measurement.
    var body: some View { if climate.windowHidden { Color.clear } else { page } }
    private var page: some View {
        VStack(alignment: .leading, spacing: 23) {
            VStack(alignment: .leading, spacing: 8) {
                Text(box.L("Serin kafa, sessiz fan.")).font(.system(size: 26, weight: .semibold)).tracking(-0.8)
                Text(box.L("Sıcaklıkları izle, fanları kendin ya da kurallarla yönet.")).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Picker("", selection: $climate.tab) { ForEach(ClimateTool.Tab.allCases, id: \.self) { Text(box.L($0.rawValue)).tag($0) } }.pickerStyle(.segmented).labelsHidden().accessibilityIdentifier("climate-tab")
            switch climate.tab {
            case .overview: tiles; FanCard(box: box, climate: climate); SensorList(box: box, climate: climate)
            case .alerts: ClimateAlertsPage(box: box, climate: climate)
            case .health: ClimateHealthPage(box: box, climate: climate)
            case .options: ClimateOptionsPage(box: box, climate: climate)
            }
        }
        .onAppear { climate.appear() }.onDisappear { climate.disappear() }
    }
    private var tiles: some View {
        let values = climate.snapshot.climate
        return HStack(spacing: 10) {
            tile("cpu", box.L("İşlemci, ortalama"), values.averageCPU)
            tile("flame", box.L("En sıcak işlemci çekirdeği"), values.highestCPU)
            tile("square.stack.3d.up", box.L("Grafik, ortalama"), values.averageGPU)
        }
    }
    private func tile(_ symbol: String, _ title: String, _ value: Double?) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) { Image(systemName: symbol).foregroundStyle(Palette.accent); Text(title).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8) }.font(.system(size: 11))
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(value.map { climate.settings.degrees($0) } ?? (climate.measured ? "—" : "…")).font(.system(size: 25, weight: .medium)).monospacedDigit()
                if let value, let heat = Heat(value, climate.settings) { heat.label(box) }
            }
        }.padding(15).frame(maxWidth: .infinity, alignment: .leading).background(Palette.card, in: RoundedRectangle(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).stroke(Palette.line))
    }
}

/// On the page there is always a word or a symbol beside the colour.
private extension Heat {
    var color: Color { self == .hot ? .red : .orange }
    @MainActor func label(_ box: Toolbox) -> some View {
        Label(box.L(self == .hot ? "Çok sıcak" : "Sıcak"), systemImage: self == .hot ? "exclamationmark.triangle.fill" : "exclamationmark.circle.fill").font(.system(size: 10, weight: .medium)).foregroundStyle(color)
    }
}

private struct ValueBar: View {
    let share: Double
    var peak: Double?
    var color = Palette.accent
    var body: some View {
        GeometryReader { space in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.07))
                if share > 0 { Capsule().fill(color).frame(width: max(5, space.size.width * min(1, share))) }
                if let peak { Rectangle().fill(Color.primary.opacity(0.5)).frame(width: 2, height: 9).offset(x: (space.size.width - 2) * min(1, max(0, peak))) }
            }.frame(maxHeight: .infinity)
        }.frame(height: 6).accessibilityHidden(true)
    }
}

// MARK: Fans

private struct FanSliders: View {
    @ObservedObject var box: Toolbox
    @ObservedObject var climate: ClimateTool
    private var linked: Bool { climate.settings.fans.linked || climate.snapshot.fans.count < 2 }
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            ForEach(linked ? Array(climate.snapshot.fans.prefix(1)) : climate.snapshot.fans) { fan in
                HStack(spacing: 12) {
                    if !linked { Text(climate.name(fan: fan.id)).frame(width: 104, alignment: .leading) }
                    Slider(value: climate.wish(fan.id), in: 0...100).accessibilityLabel(climate.name(fan: fan.id))
                    Text(climate.percent(climate.settings.fans.percent(fan.id))).monospacedDigit().foregroundStyle(.secondary).frame(width: 44, alignment: .trailing)
                }
            }
            if climate.snapshot.fans.count > 1 { Toggle(box.L("Fanları birlikte ayarla"), isOn: $climate.settings.fans.linked).toggleStyle(.checkbox) }
        }.font(.system(size: 12))
    }
}

/// What there is to say about the fans while macOS is not meant to have them.
struct FanNote {
    let symbol: String, color: Color, text: String
    /// Worth a line in the menu, too.
    var important = true
}
extension ClimateTool {
    var fanNote: FanNote? {
        func note(_ symbol: String, _ color: Color, _ key: String, _ argument: String? = nil, important: Bool = true) -> FanNote {
            FanNote(symbol: symbol, color: color, text: box.localizer.text(key, arguments: argument.map { [$0] } ?? []), important: important)
        }
        guard settings.fans.mode != .system, installation == .ready else { return nil }
        if silent { return note("exclamationmark.triangle", .orange, "Yardımcı program yanıt vermiyor. Seçenekler bölümünden yeniden kurabilirsin.") }
        if overheated { return note("flame", .red, "Mac çok sıcak: soğuyana kadar fanlar ayarına bakılmadan tam hızda döner.") }
        return switch fanState {
        case .taking: note("hourglass", .secondary, "macOS fanları bırakıyor. Bu yarım dakikayı bulabilir.")
        case .holding: note("checkmark.circle", .green, "Fanları BStoeq yönetiyor. BStoeq kapanır ya da takılırsa fanlar kendiliğinden macOS’a döner.", important: false)
        case .busy: Self.rival.map { note("exclamationmark.triangle", .orange, "Fanları şu an %@ yönetiyor. Orada fanları sisteme bırak ya da uygulamadan çık; BStoeq birazdan yeniden dener.", $0) }
            // No fan is taken, only the flag is left: nobody holds them, and the helper clears it after a minute, if the Mac lets it.
            ?? (current && !snapshot.fans.contains(where: \.forced) ? note("exclamationmark.triangle", .orange, flagStuck ? "macOS fanları şu an ısıya göre ayarlamıyor; geride kalmış bir ayar buna engel ve BStoeq bu ayarı değiştiremedi." : "macOS fanları şu an ısıya göre ayarlamıyor; geride kalmış bir ayar buna engel. BStoeq bunu bir dakika içinde düzeltir.")
            : note("exclamationmark.triangle", .orange, "Fanlar başka bir programın bıraktığı ayarda duruyor."))
        case .refused: note("exclamationmark.triangle", .orange, "macOS fanları şimdi bırakmadı. BStoeq birazdan yeniden dener.")
        case .releasing: note("hourglass", .secondary, "Fanlar macOS’a geri veriliyor.")
        // That macOS has them is only true once none of them is taken any more. The card itself names another program.
        case .idle where current && snapshot.fans.contains(where: \.forced):
            !takenByOthers ? note("hourglass", .secondary, "Fanlar macOS’a geri veriliyor.") : Self.rival == nil ? note("exclamationmark.triangle", .orange, "Fanlar henüz macOS’a dönmedi.") : nil
        case .idle: activeRules.isEmpty && (settings.fans.mode == .rulesGradual || settings.fans.mode == .rulesFull) ? note("moon.zzz", .secondary, "Şu an tutan kural yok; fanları macOS yönetiyor.", important: false) : nil
        }
    }
}

private struct FanCard: View {
    @ObservedObject var box: Toolbox
    @ObservedObject var climate: ClimateTool
    @State private var batteryRules = false
    private var fans: [Fan] { climate.snapshot.fans }
    private var mode: FanMode { climate.settings.fans.mode }

    var body: some View {
        if climate.measured, fans.isEmpty { ToolHint(box.L("Bu Mac’te fan yok ya da macOS onu bildirmiyor. Sıcaklıklar yine de ölçülür.")) }
        if !fans.isEmpty {
            ToolCard(title: box.L("Fanlar")) {
                ForEach(fans) { fan in
                    // The same scale and colours as in the menu: empty means its lowest speed.
                    let percent = fan.percent(speed: fan.speed)
                    HStack(spacing: 14) {
                        Text(climate.name(fan: fan.id)).fontWeight(.medium).frame(width: 104, alignment: .leading)
                        ValueBar(share: percent / 100, color: Color(nsColor: FanLevel.color(percent)))
                        Text(fan.speed > 0 ? "\(Int(fan.speed)) rpm" : box.L("duruyor")).monospacedDigit().foregroundStyle(.secondary).frame(width: 74, alignment: .trailing)
                    }.help(box.L("%1$d – %2$d rpm", Int(fan.lowest), Int(fan.highest)))
                }
                if climate.fanState == .idle, climate.current, fans.allSatisfy({ $0.speed == 0 && !$0.forced }) { Text(box.L("Mac serin olduğu için macOS fanları durdurmuş. Bu normaldir.")).font(.system(size: 10)).foregroundStyle(.secondary) }
                if climate.takenByOthers, let rival = ClimateTool.rival { Text(box.L("Fanları şu an %@ yönetiyor.", rival)).font(.system(size: 10)).foregroundStyle(.secondary) }
                Divider()
                if climate.installation == .ready { control } else { setup }
            }
            rules
        }
    }

    @ViewBuilder private var setup: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "lock.shield").font(.system(size: 20)).foregroundStyle(Palette.accent)
            VStack(alignment: .leading, spacing: 5) {
                Text(box.L(climate.installation == .missing ? "Fanları yönetmek için yardımcı program gerekli" : climate.installation == .outdated ? "Yardımcı program yenilenmeli" : "Yardımcı program kapalı")).fontWeight(.medium)
                Text(box.L(climate.installation == .disabled ? "Sistem Ayarları → Genel → Oturum Açma Öğeleri ve Genişletmeler bölümünde “Uygulamanın Arka Plan Aktivitesi” listesinden aç."
                           : climate.installation == .outdated ? "Kurulu yardımcı program BStoeq’in başka bir sürümüne ait. Yenilemek için macOS yönetici parolanı sorar."
                           : "macOS fan hızını yalnızca yönetici yetkisiyle çalışan bir programa açar. Kurulumda yönetici parolanı bir kez sorar. Program yalnızca fan hızını değiştirebilir."))
                    .font(.system(size: 10)).foregroundStyle(.secondary).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if climate.installing { ProgressView().controlSize(.small) }
            else if climate.installation == .disabled { Button(box.L("Sistem Ayarlarını aç")) { SystemPane.loginItems.open() } }
            else { Button(box.L(climate.installation == .missing ? "Kur…" : "Yenile…")) { climate.installHelper() }.accessibilityIdentifier("fan-install") }
        }
    }

    @ViewBuilder private var control: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(box.L("Fanları kim yönetsin?")).fontWeight(.medium)
                Text(box.L(mode.detailKey)).font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            FanModePicker(box: box, climate: climate).fixedSize()
        }
        if mode == .manual { FanSliders(box: box, climate: climate) }
        if mode != .system { status }
    }
    @ViewBuilder private var status: some View {
        if let note = climate.fanNote {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: note.symbol).foregroundStyle(note.color)
                Text(note.text).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.accessibilityIdentifier("fan-status")
            if climate.fanState == .busy, !climate.silent, ClimateTool.rival == nil { Button(box.L("Fanları devral")) { climate.forceTakeOver() }.controlSize(.small) }
        }
    }

    private var list: Binding<[FanRule]> { batteryRules ? $climate.settings.fans.batteryRules : $climate.settings.fans.adapterRules }
    private var hasBattery: Bool { climate.sensors.contains { $0.group == .battery } }
    /// Why the rules do nothing right now.
    private var resting: String? {
        if mode != .rulesFull, mode != .rulesGradual { return box.L("Bu kurallar yalnızca “%@” seçiliyken uygulanır.", box.L(climate.settings.fans.gradualInsteadOfFull ? FanMode.rulesGradual.shortKey : FanMode.rulesFull.shortKey)) }
        return climate.installation == .ready ? nil : box.L("Kurallar yardımcı program kurulunca uygulanır.")
    }
    @discardableResult private func move(_ rule: UUID, to place: UUID?) -> Bool {
        guard let from = list.wrappedValue.firstIndex(where: { $0.id == rule }), let to = list.wrappedValue.firstIndex(where: { $0.id == place }), from != to else { return false }
        list.wrappedValue.move(fromOffsets: [from], toOffset: to > from ? to + 1 : to); return true
    }
    /// Only for the eye: the highest speed counts, wherever its rule stands.
    private func handle(_ rule: FanRule) -> some View {
        let all = list.wrappedValue, index = all.firstIndex { $0.id == rule.id } ?? 0
        return Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary).frame(width: 14, height: 20).contentShape(Rectangle()).draggable(rule.id.uuidString)
            .help(box.L("Sırasını değiştirmek için sürükle")).accessibilityLabel(box.L("Sıra"))
            .contextMenu {
                Button(box.L("Yukarı taşı")) { move(rule.id, to: all[index - 1].id) }.disabled(index == 0)
                Button(box.L("Aşağı taşı")) { move(rule.id, to: all[index + 1].id) }.disabled(index >= all.count - 1)
            }
    }
    @ViewBuilder private var rules: some View {
        ToolCard(title: box.L("Kurallar")) {
            if let resting { Text(resting).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            if hasBattery {
                HStack {
                    Picker("", selection: $batteryRules) { Text(box.L("Güç bağlıyken")).tag(false); Text(box.L("Pildeyken")).tag(true) }.pickerStyle(.segmented).labelsHidden().fixedSize()
                    Spacer()
                    Button(box.L(batteryRules ? "Güç kurallarını buraya kopyala" : "Pil kurallarını buraya kopyala")) {
                        let source = batteryRules ? climate.settings.fans.adapterRules : climate.settings.fans.batteryRules
                        list.wrappedValue = source.map { FanRule(fan: $0.fan, percent: $0.percent, trigger: $0.trigger, threshold: $0.threshold) }
                    }.controlSize(.small)
                }
            }
            if list.wrappedValue.isEmpty { Text(box.L("Henüz kural yok; fanları macOS yönetir.")).foregroundStyle(.secondary) }
            ForEach(list) { $rule in
                HStack(spacing: 9) {
                    handle(rule)
                    Image(systemName: climate.activeRules.contains(rule.id) ? "checkmark.circle.fill" : "circle").foregroundStyle(climate.activeRules.contains(rule.id) ? Color.green : .secondary)
                        .help(box.L(climate.activeRules.contains(rule.id) ? "Şu an tutuyor" : "Şu an tutmuyor")).accessibilityLabel(box.L(climate.activeRules.contains(rule.id) ? "Şu an tutuyor" : "Şu an tutmuyor"))
                    TriggerPicker(box: box, climate: climate, trigger: $rule.trigger, always: true).frame(maxWidth: 230)
                    if rule.trigger != .always { DegreeStepper(climate: climate, value: $rule.threshold, range: FanRule.limits, label: box.L("Eşik")) }
                    Spacer(minLength: 0)
                    if fans.count > 1 {
                        Picker("", selection: $rule.fan) { Text(box.L("Tüm fanlar")).tag(Int?.none); ForEach(fans) { Text(climate.name(fan: $0.id)).tag(Int?.some($0.id)) } }.labelsHidden().fixedSize()
                    }
                    if climate.settings.fans.gradualInsteadOfFull {
                        Picker("", selection: Binding(get: { Int((rule.percent / 5).rounded()) * 5 }, set: { rule.percent = Double($0) })) { ForEach(Array(stride(from: 0, through: 100, by: 5)), id: \.self) { Text(climate.percent(Double($0))).tag($0) } }
                            .labelsHidden().fixedSize().accessibilityLabel(box.L("Fan hızı"))
                    } else { Text(climate.percent(100)).foregroundStyle(.secondary) }
                    Button { list.wrappedValue.removeAll { $0.id == rule.id } } label: { Image(systemName: "trash").contentShape(Rectangle()) }.buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel(box.L("Sil"))
                }.dropDestination(for: String.self) { items, _ in if let id = items.first.flatMap(UUID.init) { move(id, to: rule.id) } }
            }
            HStack {
                Button { list.wrappedValue.append(FanRule()) } label: { Label(box.L("Kural ekle"), systemImage: "plus") }.controlSize(.small).disabled(list.wrappedValue.count >= 50).accessibilityIdentifier("fan-rule-add")
                Spacer()
                if hasBattery { Text(box.L(climate.onBattery ? "Mac şu an pilde." : "Mac şu an güce bağlı.")).font(.system(size: 10)).foregroundStyle(.secondary) }
            }
            Text(box.L("Bir fan için birden çok kural tutarsa en yüksek hız geçerlidir. Sıfır, fanın en düşük hızıdır. Soğurken fan 15 saniye sonra bir alttaki kuralın hızına iner; son kural, sıcaklık 15 saniye boyunca eşiğin 3 °C altında kalınca biter.")).font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct TriggerPicker: View {
    @ObservedObject var box: Toolbox
    @ObservedObject var climate: ClimateTool
    @Binding var trigger: FanTrigger
    var always = false
    var body: some View {
        Picker("", selection: $trigger) {
            if always { Text(box.L("Her zaman")).tag(FanTrigger.always) }
            Text(box.L("En sıcak işlemci çekirdeği")).tag(FanTrigger.highestCPU); Text(box.L("İşlemci, ortalama")).tag(FanTrigger.averageCPU); Text(box.L("En sıcak algılayıcı")).tag(FanTrigger.anySensor)
            Divider()
            ForEach(SensorGroup.allCases.filter { $0 != .other }, id: \.self) { group in ForEach(climate.visible(group)) { Text(climate.name($0)).tag(FanTrigger.sensor($0.id)) } }
            ForEach(climate.drives) { Text($0.name).tag(FanTrigger.sensor($0.id)) }
            // One that is not in the list right now must not silently turn into another.
            if case .sensor(let id) = trigger, !climate.drives.contains(where: { $0.id == id }), !SensorGroup.allCases.contains(where: { $0 != .other && climate.visible($0).contains { $0.id == id } }) { Text(climate.name(id)).tag(trigger) }
        }.labelsHidden().accessibilityLabel(box.L("Algılayıcı"))
    }
}
private struct DegreeStepper: View {
    @ObservedObject var climate: ClimateTool
    @Binding var value: Double
    let range: ClosedRange<Double>
    let label: String
    var body: some View {
        Stepper(value: $value, in: range, step: 1) { Text("≥ " + climate.settings.degrees(value)).monospacedDigit().frame(width: 66, alignment: .trailing) }.fixedSize().accessibilityLabel(label)
    }
}

// MARK: Sensors

private struct SensorList: View {
    @ObservedObject var box: Toolbox
    @ObservedObject var climate: ClimateTool
    var body: some View {
        ToolCard(title: box.L("Sıcaklıklar")) {
            HStack {
                Menu(box.L("Gösterilen gruplar")) {
                    ForEach(SensorGroup.allCases.filter { !climate.visible($0).isEmpty }, id: \.self) { group in
                        Toggle(box.L(group.titleKey), isOn: Binding(get: { !climate.settings.hidden.contains(group) }, set: { if $0 { climate.settings.hidden.remove(group) } else { climate.settings.hidden.insert(group) } }))
                    }
                }.fixedSize()
                Spacer()
                Button(box.L("En yüksekleri sıfırla")) { climate.resetPeaks() }
            }.controlSize(.small)
            if !climate.measured { Text(box.L("Ölçülüyor…")).foregroundStyle(.secondary) }
            else if climate.sensors.isEmpty { Text(box.L("Bu Mac bildirmiyor")).foregroundStyle(.secondary) }
            ForEach(SensorGroup.allCases.filter { !climate.settings.hidden.contains($0) }, id: \.self) { group in
                let sensors = climate.visible(group), drives = group == .storage ? climate.drives : []
                if !sensors.isEmpty || !drives.isEmpty {
                    VStack(alignment: .leading, spacing: 9) {
                        HStack(spacing: 8) { Image(systemName: group.symbol).foregroundStyle(Palette.accent).frame(width: 18); Text(box.L(group.titleKey)).fontWeight(.medium) }
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 26), GridItem(.flexible())], alignment: .leading, spacing: 7) {
                            ForEach(sensors) { row($0.id, climate.name($0)) }
                            ForEach(drives) { row($0.id, $0.name) }
                        }.padding(.leading, 26)
                    }
                }
            }
            Text(box.L("Çubuğun sonu 105 °C’dir; dikey çizgi ölçülen en yüksek değeri gösterir. Apple algılayıcıların adlarını yayımlamadığından gruplar açık kaynak projelerin ortak bilgisine dayanır. Bir çekirdeğin birden çok ölçüm noktası varsa ortalamaları gösterilir.")).font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
    private func row(_ id: String, _ name: String) -> some View {
        let value = climate.snapshot.sensors[id].flatMap { $0 > 0 ? $0 : nil }, heat = value.flatMap { Heat($0, climate.settings) }, broken = climate.snapshot.broken.contains(id)
        let peak = climate.peaks[id].flatMap { $0 > 0 ? $0 : nil }
        let help = [value == nil && !broken ? box.L("Bu bölüm şu an uykuda.") : nil, peak.map { box.L("En yüksek: %@", climate.settings.degrees($0)) }].compactMap { $0 }.joined(separator: "\n")
        return HStack(spacing: 9) {
            Text(name).lineLimit(1).truncationMode(.middle).frame(width: 136, alignment: .leading).help(name)
            ValueBar(share: (value ?? 0) / 105, peak: peak.map { $0 / 105 }, color: heat?.color ?? Palette.accent)
            if let heat { Image(systemName: heat == .hot ? "exclamationmark.triangle.fill" : "exclamationmark.circle.fill").foregroundStyle(heat.color).font(.system(size: 9)) }
            Text(broken ? "?" : value.map { climate.settings.degrees($0) } ?? "—").monospacedDigit().foregroundStyle(.secondary).frame(width: 50, alignment: .trailing)
        }.font(.system(size: 11)).help(help).accessibilityElement(children: .combine)
    }
}

// MARK: Alerts and log

private struct ClimateAlertsPage: View {
    @ObservedObject var box: Toolbox
    @ObservedObject var climate: ClimateTool
    @State private var password = ""
    @State private var saved = false
    var body: some View {
        ToolCard(title: box.L("Uyarılar")) {
            limit("Bir algılayıcı bu sıcaklığa ulaşınca", $climate.settings.alerts.anySensor, $climate.settings.alerts.anyLimit)
            limit("Bir işlemci çekirdeği bu sıcaklığa ulaşınca", $climate.settings.alerts.processor, $climate.settings.alerts.processorLimit)
            ToolSwitch(title: box.L("Fan kuralı başlayıp bitince"), isOn: $climate.settings.alerts.rules)
            ToolSwitch(title: box.L("Mac düzgün kapanmamışsa"), detail: box.L("BStoeq açılırken macOS’un kayıtlarına bakar."), isOn: $climate.settings.alerts.shutdown)
            if climate.sensors.contains(where: { $0.group == .battery }) { ToolSwitch(title: box.L("Pilin servise ihtiyacı olunca"), isOn: $climate.settings.alerts.battery) }
            Divider()
            ToolSwitch(title: box.L("Ekranda göster"), detail: box.L("Sağ üstte, kapatana kadar duran bir kart olarak."), isOn: $climate.settings.alerts.onScreen)
            if climate.settings.alerts.onScreen { HStack(spacing: 14) {
                Text(box.L("Ses çal")).fontWeight(.medium); Spacer()
                if climate.settings.alerts.sound { SoundPicker(title: "", name: $climate.settings.alerts.soundName).labelsHidden().accessibilityLabel(box.L("Ses")) }
                Toggle(box.L("Ses çal"), isOn: $climate.settings.alerts.sound).labelsHidden().toggleStyle(.switch).controlSize(.small)
            } }
            Text(box.L("Mac sıcak kaldıkça uyarı 10 dakikada bir yinelenir. Bir çekirdek için ölçüm noktalarının ortalaması sayılır; tek tek noktalar 10 °C kadar daha sıcak olabilir. Yoğun işte tek bir çekirdeğin 100 °C’yi geçmesi olağandır.")).font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        ToolCard(title: box.L("E-posta ile uyarı")) {
            ToolSwitch(title: box.L("Uyarıları e-posta ile de gönder"), detail: box.L("Kendi e-posta hesabını kullanır; bağlantı her zaman şifrelidir. Parola Anahtar Zinciri’nde saklanır."), isOn: $climate.settings.mail.on)
            if climate.settings.mail.on {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 9) {
                    // First, because the server of a known provider follows from it.
                    field("Kullanıcı adı", "name@example.com", Binding(get: { climate.settings.mail.user }, set: { climate.settings.mail.signIn(as: $0) }))
                    GridRow {
                        Text(box.L("Parola"))
                        HStack { SecureField(box.L(saved ? "Kayıtlı; değiştirmek için yaz" : "Uygulama parolası"), text: $password).textFieldStyle(.roundedBorder)
                            Button(box.L("Kaydet")) { if ClimateMail.savePassword(password) { password = ""; saved = true; box.say("Parola kaydedildi.") } else { box.report("Parola Anahtar Zinciri’ne kaydedilemedi.") } }.disabled(password.isEmpty) }
                    }
                    field("SMTP sunucusu", "smtp.example.com", $climate.settings.mail.server)
                    GridRow { Text(box.L("Bağlantı noktası")); TextField("465", value: $climate.settings.mail.port, format: .number.grouping(.never)).textFieldStyle(.roundedBorder).frame(width: 80) }
                    field("Gönderen", "name@example.com", $climate.settings.mail.sender); field("Alıcı", "name@example.com", $climate.settings.mail.recipient)
                }
                HStack { Text(box.L("Gmail ve iCloud gibi hizmetler uygulamaya özel parola ister.")).font(.system(size: 10)).foregroundStyle(.secondary); Spacer(); Button(box.L("Deneme gönder")) { climate.sendTestMail() }.disabled(!climate.settings.mail.complete) }
            }
        }
        ToolCard(title: box.L("Kayıt dosyası")) {
            ToolSwitch(title: box.L("Ölçümleri dosyaya yaz"), detail: box.L("Numbers ve Excel’in açtığı CSV biçiminde; sıcaklıklar °C, fanlar rpm."), isOn: $climate.settings.log.on)
            if climate.settings.log.on {
                HStack(spacing: 18) {
                    Toggle(box.L("Sıcaklıklar"), isOn: $climate.settings.log.sensors); Toggle(box.L("Fanlar"), isOn: $climate.settings.log.fans); Toggle(box.L("Uyarılar"), isOn: $climate.settings.log.alerts)
                    if climate.sensors.contains(where: { $0.group == .battery }) { Toggle(box.L("Pil durumu"), isOn: $climate.settings.log.health) }
                    Toggle(box.L("ISO 8601 tarih"), isOn: $climate.settings.log.isoDates).help(box.L("Tarihi saat dilimiyle yazar: 2026-05-31T18:30:00+03:00"))
                }.toggleStyle(.checkbox)
                HStack {
                    Stepper(value: $climate.settings.log.interval, in: 1...60, step: 1) { Text(box.L("Her %d saniyede bir", Int(climate.settings.log.interval))).monospacedDigit() }.fixedSize()
                    Spacer()
                    Picker(box.L("Yeni dosya"), selection: $climate.settings.log.rotation) {
                        Text(box.L("hiçbir zaman")).tag(ClimateLogSettings.Rotation.never); Text(box.L("BStoeq her açıldığında")).tag(ClimateLogSettings.Rotation.start); Text(box.L("her gün")).tag(ClimateLogSettings.Rotation.daily)
                    }.fixedSize()
                }
                HStack {
                    Image(systemName: "folder").foregroundStyle(Palette.accent); Text(climate.logFolder.path).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary); Spacer()
                    Button(box.L("Klasör seç…")) { choose() }; Button(box.L("Finder’da göster")) { try? FileManager.default.createDirectory(at: climate.logFolder, withIntermediateDirectories: true); NSWorkspace.shared.open(climate.logFolder) }
                }.controlSize(.small)
                if climate.logFailed { Label(box.L("Kayıt dosyasına yazılamıyor. Başka bir klasör seç."), systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            }
        }.onAppear { saved = climate.settings.mail.on && ClimateMail.hasPassword }
    }
    private func limit(_ key: String, _ isOn: Binding<Bool>, _ value: Binding<Double>) -> some View {
        HStack(spacing: 14) {
            Text(box.L(key)).fontWeight(.medium); Spacer()
            DegreeStepper(climate: climate, value: value, range: ClimateAlertSettings.limits, label: box.L("Eşik")).disabled(!isOn.wrappedValue)
            Toggle(box.L(key), isOn: isOn).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
    }
    private func field(_ key: String, _ example: String, _ text: Binding<String>) -> some View { GridRow { Text(box.L(key)); TextField(example, text: text).textFieldStyle(.roundedBorder) } }
    private func choose() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url { climate.settings.log.folder = url.path }
    }
}

// MARK: Diagnostics

private struct ClimateHealthPage: View {
    @ObservedObject var box: Toolbox
    @ObservedObject var climate: ClimateTool
    var body: some View {
        ToolCard(title: box.L("Donanım durumu")) {
            fans
            let broken = climate.snapshot.broken.sorted()
            line(broken.isEmpty, "thermometer.medium", "Algılayıcılar", !climate.measured ? box.L("Ölçülüyor…") : broken.isEmpty ? box.L("%d algılayıcı yanıt veriyor", climate.sensors.filter { climate.peaks[$0.id] != nil }.count) : box.L("Olanaksız değer bildiren: %@", broken.map(climate.name).joined(separator: ", ")))
            if let report = climate.report {
                if let battery = report.battery {
                    line(!battery.needsService, "battery.75percent", "Pil", [battery.capacity.map { box.L("en yüksek kapasite %@", climate.percent(Double($0))) }, box.L("%d çevrim", battery.cycles), box.L(battery.needsService ? "servis öneriliyor" : "durumu normal")].compactMap { $0 }.joined(separator: " · "))
                }
                line(report.shutdown.orderly != false, "power", "Son kapanış", box.L(report.shutdown.orderly == nil ? "macOS’un kayıtlarında bilgi yok" : report.shutdown.orderly == true ? "düzgün kapanmış" : "kapanış kaydı yok; elektrik kesilmiş, güç düğmesine uzun basılmış ya da sistem çökmüş olabilir"))
                HStack(spacing: 12) {
                    Color.clear.frame(width: 24, height: 1)
                    VStack(alignment: .leading, spacing: 3) {
                        if let started = report.shutdown.started { Text(box.L("Mac %@ tarihinde açıldı.", started.formatted(Date.FormatStyle(date: .long, time: .shortened, locale: Locale(identifier: box.localizer.language.rawValue))))) }
                        if !report.shutdown.note.isEmpty { Text(box.L("macOS’un teknik notu: %@", report.shutdown.note)).textSelection(.enabled) }
                    }.font(.system(size: 10)).foregroundStyle(.secondary)
                }
            } else { HStack { ProgressView().controlSize(.small); Text(box.L("Ölçülüyor…")).foregroundStyle(.secondary) } }
            ForEach(climate.drives) { drive in line(drive.worn < 90, "internaldrive", drive.name, "\(climate.settings.degrees(drive.celsius)) · " + box.L("kullanılan ömür %@", climate.percent(Double(drive.worn))), localized: false) }
        }.task { await climate.examine() }
        ToolHint(box.L("Bu sayfa donanımın kendi bildirdiklerini gösterir. Sorun görürsen Apple Tanılama’yı çalıştır ya da servise danış."))
    }
    @ViewBuilder private var fans: some View {
        let fans = climate.snapshot.fans
        if !fans.isEmpty {
            let stuck = climate.fanState == .holding ? fans.filter { ($0.target ?? 0) >= $0.lowest && $0.speed < $0.lowest / 2 } : []
            line(stuck.isEmpty, "fan", "Fanlar", stuck.isEmpty ? fans.map { $0.speed > 0 ? "\(Int($0.speed)) rpm" : box.L("duruyor") }.joined(separator: " · ") : box.L("istenen hıza çıkmayan: %@", stuck.map { climate.name(fan: $0.id) }.joined(separator: ", ")))
        }
    }
    private func line(_ good: Bool, _ symbol: String, _ title: String, _ value: String, localized: Bool = true) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol).foregroundStyle(Palette.accent).frame(width: 24); Text(localized ? box.L(title) : title).fontWeight(.medium); Spacer(minLength: 20)
            Text(value).foregroundStyle(.secondary).multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
            Image(systemName: good ? "checkmark.circle" : "exclamationmark.triangle.fill").foregroundStyle(good ? .green : .orange).accessibilityLabel(box.L(good ? "Sorun yok" : "Dikkat"))
        }
    }
}

// MARK: Options

private struct ClimateOptionsPage: View {
    @ObservedObject var box: Toolbox
    @ObservedObject var climate: ClimateTool
    var body: some View {
        ToolCard(title: box.L("Ölçüm")) {
            row("Birim") { Picker("", selection: $climate.settings.fahrenheit) { Text("°C").tag(false); Text("°F").tag(true) }.pickerStyle(.segmented).labelsHidden().fixedSize() }
            row("Yenileme sıklığı") { Stepper(value: $climate.settings.interval, in: 1...60, step: 1) { Text(box.L("Her %d saniyede bir", Int(climate.settings.interval))).monospacedDigit() }.fixedSize() }
            if climate.installation == .ready, climate.settings.fans.mode != .system, climate.settings.interval > 2 { Text(box.L("Fanları BStoeq yönetirken 2 saniyede bir ölçülür.")).font(.system(size: 10)).foregroundStyle(.secondary) }
            ToolSwitch(title: box.L("Disklerin kendi sıcaklığını oku"), detail: box.L("Dahili ve Thunderbolt NVMe disklere SMART ile sorar. USB diskler bunu macOS’ta bildirmez."), isOn: $climate.settings.drives)
        }
        ToolCard(title: box.L("Menü çubuğu")) {
            ToolSwitch(title: box.L("Sıcaklık ve fan hızını menü çubuğunda göster"), detail: box.L("BStoeq’in yanında ayrı bir simge olarak durur; tıklayınca fanlar ve bütün sıcaklıklar açılır."), isOn: $climate.settings.bar.on)
            if climate.settings.bar.on {
                Divider()
                ForEach(0..<ClimateBarSettings.most, id: \.self) { index in row(index == 0 ? "Birinci sıcaklık" : "İkinci sıcaklık") { menuPicker(index) } }
                if !climate.snapshot.fans.isEmpty {
                    row("Fan hızı") {
                        Picker("", selection: $climate.settings.bar.fan) {
                            Text(box.L("Gösterme")).tag(MenuFan.hidden); Text(box.L("En hızlı fan")).tag(MenuFan.fastest); Text(box.L("Fanların ortalaması")).tag(MenuFan.average)
                            if climate.snapshot.fans.count > 1 { ForEach(climate.snapshot.fans) { Text(climate.name(fan: $0.id)).tag(MenuFan.fan($0.id)) } }
                        }.labelsHidden().fixedSize()
                    }
                }
                row("Dizilim") { choice($climate.settings.bar.stacked, "Tek satır", "İki satır") }
                if !climate.settings.bar.stacked { ToolSwitch(title: box.L("Küçük yazı"), isOn: $climate.settings.bar.small) }
                ToolSwitch(title: box.L("Birimleri gizle"), detail: box.L("“87°C 5372 RPM” yerine “87 5372” yazar."), isOn: $climate.settings.bar.short)
                ToolSwitch(title: box.L("Termometre simgesi"), isOn: $climate.settings.bar.icon)
                ToolSwitch(title: box.L("Sıcak değerleri renklendir"), detail: box.L("90 °C’den sonra turuncu, 100 °C’den sonra kırmızı."), isOn: $climate.settings.bar.colors)
                ToolSwitch(title: box.L("● işareti kırmızı olsun"), detail: box.L("●, fanları macOS yerine BStoeq’in yönettiğini gösterir."), isOn: $climate.settings.bar.redMark)
                ToolSwitch(title: box.L("Simge sığmazsa haber ver"), detail: box.L("Menü çubuğunda yer kalmadığında uyarır. Erişilebilirlik izni gerekir."), isOn: $climate.settings.bar.tellsWhenHidden)
            }
        }
        ToolCard(title: box.L("Açılan menü")) {
            row("Fanlar") { choice($climate.settings.bar.fansFirst, "Sıcaklıkların altında", "Sıcaklıkların üstünde") }
            row("Sayfa ve ayar bağlantıları") { choice($climate.settings.bar.linksFirst, "Sıcaklıkların altında", "Sıcaklıkların üstünde") }
            row("Menüyü açan kısayol") { ToolShortcutField(box: box, key: \.climateMenuShortcut) }
            row("Bu sayfayı açan kısayol") { ToolShortcutField(box: box, key: \.climatePageShortcut) }
        }
        if !climate.snapshot.fans.isEmpty {
            ToolCard(title: box.L("Fan denetimi")) {
                ToolSwitch(title: box.L("“Tam hız” yerine “Elle” seçeneğini sun"), detail: box.L("Hızı kendin belirlersin; kapalıyken tek dokunuşla tam hız seçilir."),
                           isOn: Binding(get: { climate.settings.fans.manualInsteadOfMaximum }, set: { climate.settings.fans.offer(manual: $0) }))
                ToolSwitch(title: box.L("Kurallar fanları kademeli hızlandırsın"), detail: box.L("Her kuralın kendi hızı olur; kapalıyken tutan ilk kural fanları tam hıza çıkarır."),
                           isOn: Binding(get: { climate.settings.fans.gradualInsteadOfFull }, set: { climate.settings.fans.offer(gradual: $0) }))
                row("Yeni hıza geçiş süresi") { Stepper(value: $climate.settings.fans.gradual, in: 1...120, step: 1) { Text(box.localizer.seconds(Int(climate.settings.fans.gradual))).monospacedDigit() }.fixedSize() }
                Text(box.L("“Elle” seçiliyken hız hemen değişir.")).font(.system(size: 10)).foregroundStyle(.secondary)
                Divider()
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(box.L("Yardımcı program")).fontWeight(.medium)
                        Text(box.L(climate.installation == .ready ? (climate.silent ? "Kurulu, ama yanıt vermiyor" : "Kurulu") : climate.installation == .missing ? "Kurulu değil" : climate.installation == .outdated ? "Yardımcı program yenilenmeli" : "Yardımcı program kapalı")).font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if climate.installing { ProgressView().controlSize(.small) }
                    Button(box.L(climate.installation == .missing ? "Kur…" : "Yeniden kur…")) { climate.installHelper() }.disabled(climate.installing)
                    if climate.installation != .missing { Button(box.L("Kaldır…")) { climate.removeHelper() }.disabled(climate.installing) }
                }
                Text(box.L("Mac uykuya geçerken fanlar her zaman macOS’a döner ve uyanınca geri alınır. Fanları BStoeq yönetirken işlemci ya da grafik ortalaması 95 °C’ye ulaşırsa yardımcı program fanları kendiliğinden tam hıza çıkarır. BStoeq’i silmeden önce yardımcı programı buradan kaldır.")).font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        HStack { Spacer(); Button(box.L("Bu sayfanın ayarlarını sıfırla")) { if box.confirm("Ayarlar sıfırlansın mı?", "Fan kuralları, uyarılar, menü çubuğu ve diğer sıcaklık ayarları ilk hâline döner.", "Sıfırla") { climate.settings = ClimateSettings(); box.settings.climateMenuShortcut = nil; box.settings.climatePageShortcut = nil } } }
    }
    private func row<Content: View>(_ key: String, @ViewBuilder _ content: () -> Content) -> some View { HStack { Text(box.L(key)).fontWeight(.medium); Spacer(); content() } }
    private func choice(_ value: Binding<Bool>, _ no: String, _ yes: String) -> some View {
        Picker("", selection: value) { Text(box.L(yes)).tag(true); Text(box.L(no)).tag(false) }.pickerStyle(.segmented).labelsHidden().fixedSize()
    }
    private func menuPicker(_ index: Int) -> some View {
        let list = climate.settings.bar.temperatures
        return HStack(spacing: 8) {
            if list.indices.contains(index) {
                TriggerPicker(box: box, climate: climate, trigger: Binding(get: { climate.settings.bar.temperatures.indices.contains(index) ? climate.settings.bar.temperatures[index] : .averageCPU },
                                                                           set: { if climate.settings.bar.temperatures.indices.contains(index) { climate.settings.bar.temperatures[index] = $0 } })).fixedSize()
                Button { climate.settings.bar.temperatures.remove(at: index) } label: { Image(systemName: "xmark.circle.fill").contentShape(Rectangle()) }.buttonStyle(.plain).foregroundStyle(.tertiary).accessibilityLabel(box.L("Gösterme"))
            } else { Button(box.L("Ekle")) { climate.settings.bar.temperatures.append(list.contains(.averageCPU) ? .anySensor : .averageCPU) }.controlSize(.small).disabled(index > list.count) }
        }
    }
}

enum SystemPane: String {
    case loginItems = "com.apple.LoginItems-Settings.extension"
    @MainActor func open() { if let url = URL(string: "x-apple.systempreferences:" + rawValue) { NSWorkspace.shared.open(url) } }
}
