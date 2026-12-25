import Foundation

public struct LaunchSet: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    /// Absolute paths and web addresses.
    public var items: [String]
    public init(name: String, items: [String] = []) { self.name = name; self.items = items }

    /// A path or an address with a scheme that opens a page or writes a mail; nothing that could run a command.
    public static func url(_ item: String) -> URL? {
        if item.hasPrefix("/") { return URL(fileURLWithPath: item) }
        guard let url = URL(string: item), ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return url
    }
    /// What a person types: "example.com" means the page, "name@example.com" a mail.
    public static func item(typed text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("/") || text.hasPrefix("~") { let path = (text as NSString).expandingTildeInPath; return path.hasPrefix("/") ? path : nil }
        if let url = url(text) {
            let whole = url.scheme?.lowercased() == "mailto" ? text.contains("@") : url.host?.contains { $0.isLetter || $0.isNumber } == true
            return whole ? text : nil
        }
        let parts = text.prefix { !"/?#".contains($0) }.split(separator: ":", omittingEmptySubsequences: false), host = parts[0], labels = host.split(separator: ".")
        // Before the path a colon can only lead to a port; anything else after it means a scheme nobody wants here.
        guard parts.count == 1 || parts.count == 2 && UInt16(parts[1]) != nil, !text.contains(where: \.isWhitespace) else { return nil }
        // A router or a server under development seldom has a certificate.
        if host.lowercased() == "localhost" || labels.count == 4 && labels.allSatisfy({ UInt8($0) != nil }) { return "http://" + text }
        guard labels.count > 1, labels.last?.contains(where: \.isLetter) == true else { return nil }
        let mail = host.split(separator: "@", omittingEmptySubsequences: false)
        if mail.count > 1 { return mail.count == 2 && host == text && !mail[0].isEmpty && mail[1].contains(".") ? "mailto:" + text : nil }
        return url("https://" + text) == nil ? nil : "https://" + text
    }
}

/// What the extra menu bar item shows.
public enum MenuReadout: String, Codable, CaseIterable, Sendable {
    case countdown, cpu, memory, temperature, network, clock
    public var titleKey: String {
        switch self {
        case .countdown: "Süren zamanlayıcı"
        case .cpu: "İşlemci"
        case .memory: "Bellek"
        case .temperature: "Sıcaklık"
        case .network: "Ağ hızı"
        case .clock: "Dünya saati"
        }
    }
}

public enum SleepTimerAction: String, Codable, CaseIterable, Sendable {
    case sleep, lock, shutDown
    public var titleKey: String {
        switch self {
        case .sleep: "Uyku"
        case .lock: "Ekranı kilitle"
        case .shutDown: "Kapat (Mac)"
        }
    }
}

/// Everything the toolbox remembers. A field that cannot be read falls back alone.
public struct ToolboxSettings: Codable, Equatable, Sendable {
    public var favorites: [ToolKind] = [.captureArea, .stayAwake, .clipboard, .timer]
    public var readouts: [MenuReadout] = []
    public var alarms: [Alarm] = []
    public var stopwatch = Stopwatch()
    public var timer = Countdown(duration: 300)
    public var timerSound = "Glass"
    public var dates: [DateCountdown] = []
    public var clocks: [WorldClock] = []
    public var workMinutes = 50
    public var restMinutes = 10
    /// The breaks that are running; nil when there are none.
    public var breaks: BreakPlan?
    public var sleepMinutes = 30
    public var sleepAction = SleepTimerAction.sleep
    public var launchSets: [LaunchSet] = []
    public var clipboardEnabled = false
    public var clipboardDays = 30
    public var clipboardExcluded: [String] = []
    public var clipboardShortcut = false
    /// Its switch is only to be seen while the history is on, so the key is free again without it.
    public var clipboardShortcutActive: Bool { clipboardEnabled && clipboardShortcut }
    public var doNotSleepMinutes = 0
    public var focusDim = 0.5
    public var focusOnShortcut = ""
    public var focusOffShortcut = ""
    public var presentationAutomatic = false
    public var presentationHidesDesktop = true
    public var presentationSilences = true
    /// What the running presentation switched on itself and therefore switches off again, also after a crash.
    public var presentationSet: Set<ToolKind> = []
    /// Whether the shortcut has silenced notifications. macOS does not tell.
    public var silenced = false
    /// Whether BStoeq hid the desktop. It is shown while BStoeq does not run.
    public var desktopHidden = false
    public var airplaneBluetooth = true
    /// Whether Wi-Fi and Bluetooth were on when airplane mode began; nil while it is off.
    public var airplaneSaved: [String: Bool]?
    public var windowShortcuts = false
    public var windowSnapping = false
    public var ejectNetwork = false
    /// Empty means the Desktop.
    public var captureFolder = ""
    public var captureFormat = CaptureFormat.png
    public var captureDelay = 0
    public var captureToClipboard = false
    public var captureShadow = true
    public var recordMicrophone = false
    public var recordSystemAudio = true
    public var recordClicks = false
    public static let pageWidths = [390, 768, 1024, 1280, 1440, 1920]
    public var pageWidth = 1280
    public var gifWidth = 640
    public var gifFrames = 15
    public var gifLoops = true
    public var network = NetworkDiary()
    public var networkTracking = false
    public var rates: ExchangeRates?
    /// For the temperatures: the menu of their item and their page.
    public var climateMenuShortcut: Shortcut?, climatePageShortcut: Shortcut?
    public init() {}

    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) { if let found = try? c.decodeIfPresent(T.self, forKey: key) { value = found } }
        read(.favorites, &favorites); read(.readouts, &readouts); read(.alarms, &alarms); read(.stopwatch, &stopwatch); read(.timer, &timer)
        read(.timerSound, &timerSound); read(.dates, &dates); read(.clocks, &clocks); read(.workMinutes, &workMinutes); read(.restMinutes, &restMinutes)
        breaks = try? c.decodeIfPresent(BreakPlan.self, forKey: .breaks); read(.sleepMinutes, &sleepMinutes); read(.sleepAction, &sleepAction)
        read(.launchSets, &launchSets); read(.clipboardEnabled, &clipboardEnabled); read(.clipboardDays, &clipboardDays)
        read(.clipboardExcluded, &clipboardExcluded); read(.clipboardShortcut, &clipboardShortcut); read(.doNotSleepMinutes, &doNotSleepMinutes)
        read(.focusDim, &focusDim); read(.focusOnShortcut, &focusOnShortcut); read(.focusOffShortcut, &focusOffShortcut)
        read(.presentationAutomatic, &presentationAutomatic); read(.presentationHidesDesktop, &presentationHidesDesktop); read(.presentationSilences, &presentationSilences)
        read(.presentationSet, &presentationSet); read(.silenced, &silenced); read(.desktopHidden, &desktopHidden)
        read(.airplaneBluetooth, &airplaneBluetooth); airplaneSaved = try? c.decodeIfPresent([String: Bool].self, forKey: .airplaneSaved)
        read(.windowShortcuts, &windowShortcuts); read(.windowSnapping, &windowSnapping); read(.ejectNetwork, &ejectNetwork)
        read(.captureFolder, &captureFolder); read(.captureFormat, &captureFormat); read(.captureDelay, &captureDelay)
        read(.captureToClipboard, &captureToClipboard); read(.captureShadow, &captureShadow); read(.recordMicrophone, &recordMicrophone)
        read(.recordSystemAudio, &recordSystemAudio); read(.recordClicks, &recordClicks); read(.pageWidth, &pageWidth); read(.gifWidth, &gifWidth); read(.gifFrames, &gifFrames); read(.gifLoops, &gifLoops)
        read(.network, &network); read(.networkTracking, &networkTracking); rates = try? c.decodeIfPresent(ExchangeRates.self, forKey: .rates)
        climateMenuShortcut = try? c.decodeIfPresent(Shortcut.self, forKey: .climateMenuShortcut); climatePageShortcut = try? c.decodeIfPresent(Shortcut.self, forKey: .climatePageShortcut)
        normalize()
    }

    public mutating func normalize() {
        var seen = Set<ToolKind>(); favorites = favorites.filter { seen.insert($0).inserted }
        readouts = MenuReadout.allCases.filter(readouts.contains)
        workMinutes = min(240, max(1, workMinutes)); restMinutes = min(120, max(1, restMinutes)); sleepMinutes = min(720, max(1, sleepMinutes))
        clipboardDays = min(30, max(1, clipboardDays)); doNotSleepMinutes = min(1440, max(0, doNotSleepMinutes))
        focusDim = focusDim.isFinite ? min(0.9, max(0.1, focusDim)) : 0.5
        captureDelay = min(60, max(0, captureDelay))
        if !captureFolder.isEmpty && !captureFolder.hasPrefix("/") { captureFolder = "" }
        if !Self.pageWidths.contains(pageWidth) { pageWidth = 1280 }
        gifWidth = min(1920, max(64, gifWidth)); gifFrames = min(50, max(1, gifFrames))
        func usable(_ shortcut: Shortcut?) -> Shortcut? { shortcut.flatMap { $0.isValid && !$0.matches(.recovery) ? $0 : nil } }
        climateMenuShortcut = usable(climateMenuShortcut); climatePageShortcut = usable(climatePageShortcut)
        if let menu = climateMenuShortcut, climatePageShortcut?.matches(menu) == true { climatePageShortcut = nil }
    }
}
