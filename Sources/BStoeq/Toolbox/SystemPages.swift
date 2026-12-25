import AppKit
import SwiftUI
import BStoeqCore

struct SwitchPage: View {
    @ObservedObject var box: Toolbox
    let tool: ToolKind
    @State private var shortcuts: [String] = []
    var body: some View {
        ToolCard {
            ToolSwitch(title: box.L(tool.titleKey), detail: tool == .stayAwake ? box.awakeUntil.map { box.L("%@ saatine kadar", $0.formatted(date: .omitted, time: .shortened)) } : nil,
                       isOn: Binding(get: { box.on.contains(tool) }, set: { if $0 != box.on.contains(tool) { box.toggle(tool) } })).disabled(box.working.contains(tool))
        }
        switch tool {
        case .stayAwake:
            ToolCard {
                Picker(box.L("Süre"), selection: $box.settings.doNotSleepMinutes) {
                    Text(box.L("Ben kapatana kadar")).tag(0)
                    ForEach([15, 30, 60, 120, 240, 480], id: \.self) { Text($0 < 60 ? box.L("%d dk", $0) : box.L("%d saat", $0 / 60)).tag($0) }
                }.fixedSize()
            }
            ToolHint(box.L("Süre değişikliği bir sonraki açışta geçerli olur. Kapağı kapatırsan veya Mac’i kendin uyutursan Mac yine uyur."))
        case .presentation:
            ToolCard {
                ToolSwitch(title: box.L("Harici ekran bağlanınca başlat"), detail: box.L("Ekran ya da projektör takınca açılır, çıkarınca kapanır."), isOn: $box.settings.presentationAutomatic)
                ToolSwitch(title: box.L("Masaüstünü gizle"), isOn: $box.settings.presentationHidesDesktop)
                ToolSwitch(title: box.L("Bildirimleri sustur"), detail: box.settings.focusOnShortcut.isEmpty || box.settings.focusOffShortcut.isEmpty ? box.L("Önce Rahatsız etme aracında kestirmeleri seç.") : nil, isOn: $box.settings.presentationSilences)
            }
        case .doNotDisturb:
            ToolCard(title: box.L("Kestirmeler")) {
                picker(box.L("Açan kestirme"), $box.settings.focusOnShortcut)
                picker(box.L("Kapatan kestirme"), $box.settings.focusOffShortcut)
                HStack {
                    Button(box.L("Kestirmeler’i aç")) { if let url = URL(string: "shortcuts://create-shortcut") { NSWorkspace.shared.open(url) } }
                    Button(box.L("Listeyi yenile")) { Task { shortcuts = await box.switches.shortcutNames() } }
                }.controlSize(.small)
            }.task { shortcuts = await box.switches.shortcutNames() }
            ToolHint(box.L("macOS, Odak’ı değiştirme yetkisini başka uygulamalara vermez; yalnızca Kestirmeler yapabilir. Kestirmeler’de “Odak Ayarla” eylemiyle biri açan, biri kapatan iki kestirme oluştur ve burada seç."))
        case .airplane:
            ToolCard { ToolSwitch(title: box.L("Bluetooth’u da kapat"), detail: box.L("Bluetooth klavye, fare ve kulaklığın bağlantısı kesilir."), isOn: $box.settings.airplaneBluetooth).disabled(box.on.contains(.airplane)) }
            ToolHint(box.L("Kapatınca yalnızca önceden açık olanlar geri açılır."))
        case .dimOthers:
            ToolCard { HStack { Text(box.L("Karartma")); Slider(value: $box.settings.focusDim, in: 0.1...0.9).accessibilityLabel(box.L("Karartma")); Text(box.settings.focusDim.formatted(.percent.precision(.fractionLength(0)).locale(Locale(identifier: box.localizer.language.rawValue)))).monospacedDigit().frame(width: 44) } }
        default: EmptyView()
        }
    }
    private func picker(_ title: String, _ value: Binding<String>) -> some View {
        Picker(title, selection: value) {
            Text(box.L("Seçilmedi")).tag("")
            ForEach(shortcuts.contains(value.wrappedValue) || value.wrappedValue.isEmpty ? shortcuts : shortcuts + [value.wrappedValue], id: \.self) { Text($0).tag($0) }
        }
    }
}

struct WindowPage: View {
    @ObservedObject var box: Toolbox
    var body: some View {
        ToolCard(title: box.L("Son kullandığın pencereyi yerleştir")) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 128), spacing: 10)], spacing: 10) {
                ForEach(WindowRegion.allCases, id: \.self) { region in
                    Button { box.windows.place(region) } label: {
                        VStack(spacing: 7) {
                            RegionIcon(region: region).frame(width: 46, height: 30)
                            Text(box.L(region.titleKey)).font(.system(size: 10, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                            Text("⌃ ⌥ " + KeyName.letter(region.key)).font(.system(size: 9)).foregroundStyle(.tertiary)
                        }.frame(maxWidth: .infinity).padding(.vertical, 10).background(Palette.accent.opacity(0.04), in: RoundedRectangle(cornerRadius: 9)).contentShape(RoundedRectangle(cornerRadius: 9))
                    }.buttonStyle(.plain).accessibilityLabel(box.L(region.titleKey))
                }
            }
        }
        ToolCard {
            ToolSwitch(title: box.L("Klavye kısayolları"), detail: box.L("Kartlarda yazan ⌃ ⌥ kısayolları her uygulamada çalışır."), isOn: $box.settings.windowShortcuts)
            ToolSwitch(title: box.L("Kenara sürükleyince yerleştir"), detail: box.L("Pencereyi ekranın kenarına veya köşesine bırak. macOS’un kendi döşemesi de açıksa ikisi çakışabilir."), isOn: $box.settings.windowSnapping)
        }
        ToolHint(box.L("Pencereleri taşımak için Erişilebilirlik izni gerekir."))
    }
}
struct RegionIcon: View {
    let region: WindowRegion
    var body: some View {
        GeometryReader { space in
            let unit = region.unit ?? CGRect(x: 0.2, y: 0.18, width: 0.6, height: 0.64)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.5))
                RoundedRectangle(cornerRadius: 2.5).fill(Palette.accent.opacity(0.75)).frame(width: unit.width * space.size.width - 4, height: unit.height * space.size.height - 4)
                    .offset(x: unit.minX * space.size.width + 2, y: unit.minY * space.size.height + 2)
            }
        }.accessibilityHidden(true)
    }
}

struct EnergyPage: View {
    @ObservedObject var box: Toolbox
    @State private var state: Bool?
    @State private var known = false
    @State private var busy = false
    var body: some View {
        ToolCard {
            ToolSwitch(title: box.L("Pilde düşük güç modu"), detail: box.L(!known ? "Denetleniyor…" : state == nil ? "Bu Mac düşük güç modunu bildirmiyor." : "Mac pile geçince açılır, prize takınca kapanır. BStoeq kapalıyken de geçerlidir."),
                       isOn: Binding(get: { state ?? false }, set: set)).disabled(state == nil || busy)
            if let battery = BatteryStatus.now() {
                TimelineView(.periodic(from: .now, by: 5)) { _ in
                    let battery = BatteryStatus.now() ?? battery
                    Text(box.L("Pil: %%%d", battery.percent) + " · " + box.L(battery.onBattery ? "Pille çalışıyor" : battery.charging ? "Şarj oluyor" : "Prize takılı")).foregroundStyle(.secondary)
                }
            }
        }.task { await refresh() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await refresh() } }
        ToolHint(box.L("Düşük güç modu işlemci hızını ve ekran parlaklığını azaltır. macOS bu ayar için yönetici parolanı sorar; BStoeq parolayı görmez."))
    }
    private func refresh() async {
        if let report = try? await SystemTool.run("/usr/bin/pmset", ["-g", "custom"]) { state = PowerModeReport.lowPowerOnBattery(report.text) }
        known = true
    }
    private func set(_ wanted: Bool) {
        busy = true
        Task { await box.attempt { try await SystemTool.runAsAdministrator("/usr/bin/pmset -b lowpowermode " + (wanted ? "1" : "0")) }; await refresh(); busy = false }
    }
}

struct MonitorPage: View {
    @ObservedObject var box: Toolbox
    @ObservedObject var monitor: MonitorTool
    let tool: ToolKind
    @State private var purging = false
    private var reading: MonitorTool.Reading { monitor.reading }
    private func bytes(_ value: Int64) -> String { DiskView.bytes(value, language: box.localizer.language) }
    private func memory(_ value: Int64) -> String { value.formatted(.byteCount(style: .memory, spellsOutZero: false).locale(Locale(identifier: box.localizer.language.rawValue))) }
    private func speed(_ value: Double?) -> String { value.map { bytes(Int64($0)) + "/" + box.L("sn") } ?? "…" }
    private func percent(_ value: Double) -> String { value.formatted(.percent.precision(.fractionLength(0)).locale(Locale(identifier: box.localizer.language.rawValue))) }
    var body: some View {
        Group {
            switch tool {
            case .networkActivity: network
            case .freeMemory: memoryCard; memoryActions; ReadoutHint(box: box, readout: .memory)
            default:
                meter("cpu", box.L("İşlemci"), reading.cpu.map(percent) ?? box.L("Ölçülüyor…"), reading.cpu ?? 0)
                memoryCard
                meter("internaldrive", box.L("Disk"), reading.diskTotal > 0 ? box.L("%@ boş", bytes(reading.diskFree)) : box.L("Ölçülüyor…"), reading.diskTotal > 0 ? 1 - Double(reading.diskFree) / Double(reading.diskTotal) : 0)
                ToolCard { line("network", box.L("Ağ"), "↓ \(reading.countsDown ? speed(reading.down) : "—")   ↑ \(speed(reading.up))") }
                temperature
                if let battery = reading.battery {
                    meter(battery.charging ? "battery.100percent.bolt" : "battery.75percent", box.L("Pil"), percent(Double(battery.percent) / 100) + (battery.minutesLeft.map { " · " + ($0 >= 60 ? box.L("%d sa %d dk", $0 / 60, $0 % 60) : box.L("%d dk", $0)) } ?? ""), Double(battery.percent) / 100)
                }
                ReadoutHint(box: box, readout: .cpu)
            }
        }.onAppear { monitor.appear() }.onDisappear { monitor.disappear() }
    }
    private func line(_ symbol: String, _ title: String, _ value: String) -> some View {
        HStack(spacing: 12) { Image(systemName: symbol).foregroundStyle(Palette.accent).frame(width: 24); Text(title).fontWeight(.medium); Spacer(); Text(value).monospacedDigit().foregroundStyle(.secondary) }
    }
    private func meter(_ symbol: String, _ title: String, _ value: String, _ share: Double) -> some View {
        ToolCard { line(symbol, title, value); ProgressView(value: min(1, max(0, share))) }
    }
    @ViewBuilder private var temperature: some View {
        ToolCard {
            line("thermometer.medium", box.L("İşlemci sıcaklığı"), reading.temperature.map { box.L("ortalama %@ · en yüksek %@", degrees($0.average), degrees($0.hottest)) } ?? box.L(reading.sensed ? "Bu Mac bildirmiyor" : "Ölçülüyor…"))
            if !reading.fans.isEmpty { line("fan", box.L("Fanlar"), reading.fans.map { $0 == 0 ? box.L("duruyor") : "\($0) rpm" }.joined(separator: " · ")) }
        }
    }
    private func degrees(_ value: Double) -> String { box.climate.settings.degrees(value) }
    @ViewBuilder private var memoryCard: some View {
        if let memory = reading.memory {
            ToolCard {
                line("memorychip", box.L("Bellek"), "\(self.memory(memory.used)) / \(self.memory(memory.total))")
                ProgressView(value: Double(memory.used) / Double(max(1, memory.total)))
                Text(box.L("Uygulamalar %@ · sistem %@ · sıkıştırılmış %@ · önbellek %@", self.memory(memory.app), self.memory(memory.wired), self.memory(memory.compressed), self.memory(memory.cached)))
                    .font(.system(size: 10)).foregroundStyle(.secondary)
            }
        }
    }
    @ViewBuilder private var memoryActions: some View {
        ToolCard {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(box.L("Önbelleği boşalt")).fontWeight(.medium)
                    Text(box.L("macOS’un purge komutunu çalıştırır ve yönetici parolanı sorar.")).font(.system(size: 10)).foregroundStyle(.secondary)
                }
                Spacer()
                if purging { ProgressView().controlSize(.small) }
                Button(box.L("Boşalt")) {
                    purging = true
                    Task { await box.attempt { try await SystemTool.runAsAdministrator("/usr/sbin/purge"); box.say("Önbellek boşaltıldı.") }; purging = false }
                }.disabled(purging)
            }
        }
        if !monitor.apps.isEmpty {
            ToolCard(title: box.L("En çok bellek kullanan uygulamalar")) {
                ForEach(monitor.apps.prefix(8)) { item in
                    HStack(spacing: 11) {
                        if let icon = item.app.icon { Image(nsImage: icon).resizable().frame(width: 22, height: 22) }
                        Text(item.name); Spacer(); Text(memory(item.bytes)).monospacedDigit().foregroundStyle(.secondary)
                        Button(box.L("Kapat")) { item.app.terminate() }.controlSize(.small).disabled(item.app.bundleIdentifier == "com.apple.finder").help(box.L("Uygulamadan çıkmasını ister; kaydedilmemiş belge varsa uygulama sorar."))
                            .accessibilityLabel(box.L("Kapat") + ", " + item.name)
                    }
                }
            }
        }
        ToolHint(box.L("macOS boş belleği hızlanmak için kullanır; önbellek gerektiğinde kendiliğinden boşalır. Asıl kazanç, kullanmadığın büyük uygulamaları kapatmaktır."))
    }
    @ViewBuilder private var network: some View {
        ToolCard {
            HStack(spacing: 30) {
                VStack(alignment: .leading, spacing: 5) { Text(box.L("İndirme")).foregroundStyle(.secondary); Text(reading.countsDown ? speed(reading.down) : "—").font(.system(size: 24, weight: .medium)).monospacedDigit() }
                VStack(alignment: .leading, spacing: 5) { Text(box.L("Yükleme")).foregroundStyle(.secondary); Text(speed(reading.up)).font(.system(size: 24, weight: .medium)).monospacedDigit() }
                Spacer()
                VStack(alignment: .trailing, spacing: 5) { Text(box.L("Bugün")).foregroundStyle(.secondary); Text("↓ \(reading.countsDown ? bytes(Int64(clamping: monitor.today.received)) : "—")   ↑ \(bytes(Int64(clamping: monitor.today.sent)))").monospacedDigit() }
            }
        }
        if !reading.countsDown { ToolHint(box.L("macOS bu Mac’e gelen veriyi ağ sayacında göstermiyor; bunu virüsten koruma gibi bir ağ süzgeci yapıyor olabilir. Bu yüzden indirme hızı ve toplamı ölçülemiyor.")) }
        ToolCard { ToolSwitch(title: box.L("Günlük toplamı sürekli ölç"), detail: box.L("Kapalıyken yalnızca bu sayfa veya menü çubuğu göstergesi açıkken ölçülür."), isOn: $box.settings.networkTracking) }
        ReadoutHint(box: box, readout: .network)
        if !box.settings.network.recent.isEmpty {
            ToolCard(title: box.L("Son günler")) {
                ForEach(monitor.recent, id: \.day) { item in
                    HStack { Text(DayText.format(item.day, box.localizer.language)); Spacer(); Text("↓ \(item.received.map { bytes(Int64(clamping: $0)) } ?? "—")   ↑ \(bytes(Int64(clamping: item.sent)))").foregroundStyle(.secondary) }.monospacedDigit()
                }
            }
        }
    }
}

struct ResolutionPage: View {
    @ObservedObject var box: Toolbox
    @ObservedObject var display: DisplayTool
    var body: some View {
        if let end = display.revertsAt {
            ToolCard {
                HStack {
                    TimelineView(.periodic(from: .now, by: 1)) { context in Text(box.L("Bu çözünürlük kalsın mı? %d saniye içinde eskisine döner.", max(0, Int(end.timeIntervalSince(context.date).rounded(.up))))) }
                    Spacer(); Button(box.L("Geri dön")) { display.revert() }; Button(box.L("Kalsın")) { display.keep() }.buttonStyle(.borderedProminent)
                }
            }
        }
        ForEach(display.displays) { screen in
            ToolCard(title: screen.name) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], spacing: 8) {
                    ForEach(Array(screen.modes.enumerated()), id: \.offset) { _, entry in
                        let current = entry.choice == screen.current
                        Button { display.choose(entry.mode, on: screen.id) } label: {
                            VStack(spacing: 3) {
                                Text(verbatim: "\(entry.choice.width) × \(entry.choice.height)").font(.system(size: 12, weight: .medium)).monospacedDigit()
                                Text([entry.choice.sharp ? "HiDPI" : nil, entry.choice.refresh > 0 ? "\(Int(entry.choice.refresh.rounded())) Hz" : nil].compactMap { $0 }.joined(separator: " · ")).font(.system(size: 9)).foregroundStyle(.secondary)
                            }.frame(maxWidth: .infinity).padding(.vertical, 8).background(Palette.accent.opacity(current ? 0.15 : 0.04), in: RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(current ? Palette.accent : .clear)).contentShape(RoundedRectangle(cornerRadius: 8))
                        }.buttonStyle(.plain).disabled(current || display.revertsAt != nil).accessibilityAddTraits(current ? .isSelected : [])
                    }
                }
            }
        }
        Color.clear.frame(height: 0).onAppear { display.refresh() }
    }
}

struct EjectPage: View {
    @ObservedObject var box: Toolbox
    @State private var volumes: [MountedVolume] = []
    @State private var busy: Set<String> = []
    private var chosen: [MountedVolume] { volumes.filter { $0.kind == .external || box.settings.ejectNetwork } }
    var body: some View {
        ToolCard {
            if volumes.isEmpty { Text(box.L("Çıkarılacak disk yok.")).foregroundStyle(.secondary) }
            ForEach(volumes) { volume in
                HStack(spacing: 11) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: volume.url.path)).resizable().frame(width: 26, height: 26)
                    VStack(alignment: .leading, spacing: 3) { Text(volume.name).fontWeight(.medium); Text(volume.kind == .network ? box.L("Ağ diski") : DiskView.bytes(volume.size, language: box.localizer.language)).font(.system(size: 10)).foregroundStyle(.secondary) }
                    Spacer()
                    if busy.contains(volume.id) { ProgressView().controlSize(.small) } else { Button(box.L("Çıkar")) { eject([volume]) }.controlSize(.small).accessibilityLabel(box.L("Çıkar") + ", " + volume.name) }
                }
            }
            HStack {
                Toggle(box.L("Ağ disklerini de çıkar"), isOn: $box.settings.ejectNetwork).toggleStyle(.checkbox); Spacer()
                Button(box.L("Hepsini çıkar")) { eject(chosen) }.buttonStyle(.borderedProminent).disabled(chosen.isEmpty || !busy.isEmpty)
            }
        }
        .onAppear { volumes = MountedVolume.all() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in volumes = MountedVolume.all() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in volumes = MountedVolume.all() }
    }
    private func eject(_ list: [MountedVolume]) {
        box.notice = nil; busy.formUnion(list.map(\.id))
        Task {
            let left = await MountedVolume.eject(list)
            volumes = MountedVolume.all(); busy.subtract(list.map(\.id))
            if !left.isEmpty { box.report("Çıkarılamadı, bir uygulama kullanıyor olabilir: %@", detail: left.map(\.name).joined(separator: ", ")) }
        }
    }
}
