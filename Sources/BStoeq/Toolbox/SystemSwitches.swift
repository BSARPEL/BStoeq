import AppKit
import Carbon
import CoreAudio
import CoreWLAN
import IOKit.pwr_mgt

enum ToolError: Error, Equatable {
    /// Localization key, with what fills its "%@".
    case message(String, detail: String? = nil)
    case cancelled

    static func unwritable(_ folder: URL) -> ToolError { .message("Bu klasöre yazılamıyor: %@", detail: folder.lastPathComponent) }
    /// Asked before long work, which would be lost. Any other refusal can still turn into a question by macOS once something is written.
    static func check(_ folder: URL) throws {
        if access(folder.path, W_OK) != 0, [EACCES, EROFS].contains(errno) { throw unwritable(folder) }
    }
}

/// Everything the toolbox switches in macOS. Tests put a stand-in here so that they never touch the user's Mac.
@MainActor protocol SystemSwitching: AnyObject {
    func preventSleep(_ on: Bool) throws
    var desktopHidden: Bool { get }
    func setDesktopHidden(_ hidden: Bool) throws
    var hiddenFilesShown: Bool { get }
    /// Finder reads the setting only when it starts.
    func setHiddenFilesShown(_ shown: Bool) async throws
    var microphoneMuted: Bool { get }
    func setMicrophoneMuted(_ muted: Bool) throws
    var wifiOn: Bool? { get }
    func setWiFi(_ on: Bool) throws
    /// The very first question waits until the user has answered macOS.
    var bluetoothOn: Bool? { get async }
    func setBluetooth(_ on: Bool) async
    func lockScreen() throws
    func sleepNow() throws
    /// Asks macOS now for the permission that shutting down needs, not when the timer runs out.
    func canShutDown() async -> Bool
    func shutDown() throws
    func runShortcut(_ name: String) async throws
    func shortcutNames() async -> [String]
    /// Starts it without waiting, for the moment BStoeq quits.
    func launchShortcut(_ name: String)
    /// Gives a microphone its sound back that an earlier run could not, because it crashed or the device was unplugged.
    func recover()
    /// Something is live although the microphone was switched off: the names of others that cannot be muted, or nil for the default one. Then the switch is off again.
    var onMicrophoneLive: ((_ others: String?) -> Void)? { get set }
}

/// One input of this Mac.
struct Microphone {
    enum Control { case mute, volume }
    /// The number changes with every plug, the lasting name does not.
    var id: AudioObjectID, uid: String, name: String
    /// What an app gets that does not choose one itself.
    var isDefault = false
    /// An app is listening right now.
    var inUse = false
    /// Made of others, which are listed as well.
    var combined = false
}
/// Finds the microphones and moves their controls. Tests put a stand-in here, so no test ever mutes a real one.
@MainActor protocol MicrophoneAccess: AnyObject {
    var all: [Microphone] { get }
    /// From 0 to 1; nil when it has no such control or nobody may move it.
    func value(_ control: Microphone.Control, of microphone: Microphone) -> Float?
    func set(_ control: Microphone.Control, of microphone: Microphone, to value: Float) -> Bool
    /// Listens while it is set: a microphone comes or goes, another one is chosen, an app begins to use one, or anybody moves a control.
    var onChange: (() -> Void)? { get set }
}

@MainActor final class Microphones: MicrophoneAccess {
    private struct Source: Hashable { let object: AudioObjectID, selector: AudioObjectPropertySelector, input: Bool }
    private static let system = AudioObjectID(kAudioObjectSystemObject)
    private static func address(_ selector: AudioObjectPropertySelector, input: Bool = true) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: input ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }
    private static func get<T: BitwiseCopyable>(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ initial: T) -> T? {
        var address = address, value = initial, size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }
    private static func set<T: BitwiseCopyable>(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ value: T) -> Bool {
        var address = address, value = value
        return AudioObjectSetPropertyData(object, &address, 0, nil, UInt32(MemoryLayout<T>.size), &value) == noErr
    }
    private static func text(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = address(selector, input: false), size = UInt32(MemoryLayout<CFString?>.size), text: Unmanaged<CFString>?
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &text) == noErr else { return nil }
        return text?.takeRetainedValue() as String?
    }
    private static func list(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress) -> [AudioObjectID] {
        var address = address, size = UInt32(0)
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var list = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &list) == noErr else { return [] }
        return list
    }

    var all: [Microphone] {
        let chosen = Self.get(Self.system, Self.address(kAudioHardwarePropertyDefaultInputDevice, input: false), AudioObjectID(0))
        return Self.list(Self.system, Self.address(kAudioHardwarePropertyDevices, input: false)).compactMap { id in
            guard !Self.list(id, Self.address(kAudioDevicePropertyStreams)).isEmpty, let uid = Self.text(id, kAudioDevicePropertyDeviceUID) else { return nil }
            let kind = Self.get(id, Self.address(kAudioDevicePropertyTransportType, input: false), UInt32(0))
            return Microphone(id: id, uid: uid, name: Self.text(id, kAudioObjectPropertyName) ?? uid, isDefault: id == chosen,
                              inUse: Self.get(id, Self.address(kAudioDevicePropertyDeviceIsRunningSomewhere, input: false), UInt32(0)) == 1,
                              combined: kind == kAudioDeviceTransportTypeAggregate || kind == kAudioDeviceTransportTypeAutoAggregate)
        }
    }
    private static func address(_ control: Microphone.Control) -> AudioObjectPropertyAddress { address(control == .mute ? kAudioDevicePropertyMute : kAudioDevicePropertyVolumeScalar) }
    func value(_ control: Microphone.Control, of microphone: Microphone) -> Float? {
        var address = Self.address(control), answer = DarwinBoolean(false)
        guard AudioObjectHasProperty(microphone.id, &address), AudioObjectIsPropertySettable(microphone.id, &address, &answer) == noErr, answer.boolValue else { return nil }
        return control == .mute ? Self.get(microphone.id, address, UInt32(0)).map(Float.init) : Self.get(microphone.id, address, Float32(0))
    }
    func set(_ control: Microphone.Control, of microphone: Microphone, to value: Float) -> Bool {
        control == .mute ? Self.set(microphone.id, Self.address(control), UInt32(value)) : Self.set(microphone.id, Self.address(control), value)
    }

    var onChange: (() -> Void)? { didSet { follow() } }
    private var followed = Set<Source>()
    /// CoreAudio only takes back a listener with the address it was given. A closure gets a new one with every call and would stay for good.
    private static let heard: AudioObjectPropertyListenerProc = { _, _, _, ear in
        if let ear { let ear = Unmanaged<Ear>.fromOpaque(ear).takeUnretainedValue(); DispatchQueue.main.async { MainActor.assumeIsolated { ear.owner?.follow(); ear.owner?.onChange?() } } }
        return noErr
    }
    private final class Ear: @unchecked Sendable { @MainActor weak var owner: Microphones? }
    /// Never let go, because a call can still be on its way when the last listener is gone.
    private lazy var ear: UnsafeMutableRawPointer = { let ear = Ear(); ear.owner = self; return Unmanaged.passRetained(ear).toOpaque() }()
    /// A microphone that was just plugged in has controls to listen to as well.
    private func follow() {
        var wanted = Set<Source>()
        if onChange != nil {
            for selector in [kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyDevices] { wanted.insert(Source(object: Self.system, selector: selector, input: false)) }
            for device in all {
                for selector in [kAudioDevicePropertyMute, kAudioDevicePropertyVolumeScalar] { wanted.insert(Source(object: device.id, selector: selector, input: true)) }
                wanted.insert(Source(object: device.id, selector: kAudioDevicePropertyDeviceIsRunningSomewhere, input: false))
            }
        }
        for source in wanted.symmetricDifference(followed) {
            var address = Self.address(source.selector, input: source.input)
            if wanted.contains(source) { AudioObjectAddPropertyListener(source.object, &address, Self.heard, ear) } else { AudioObjectRemovePropertyListener(source.object, &address, Self.heard, ear) }
        }
        followed = wanted
    }
}

/// Runs a macOS tool off the main thread and collects what it prints.
enum SystemTool {
    struct Output: Sendable { let status: Int32, text: String, error: String }
    static func run(_ path: String, _ arguments: [String], input: Data? = nil, environment: [String: String]? = nil) async throws -> Output {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process(), output = Pipe(), errors = Pipe()
                process.executableURL = URL(fileURLWithPath: path); process.arguments = arguments
                if let environment { process.environment = environment }
                process.standardOutput = output; process.standardError = errors; process.standardInput = FileHandle.nullDevice
                let feed = input.map { _ in Pipe() }
                if let feed { process.standardInput = feed }
                do { try process.run() } catch { continuation.resume(throwing: error); return }
                // A few hundred bytes at most, so the pipe takes them at once.
                if let input, let feed { try? feed.fileHandleForWriting.write(contentsOf: input); try? feed.fileHandleForWriting.close() }
                // Both pipes are emptied at once: a tool that fills one of them would wait forever.
                let group = DispatchGroup(); nonisolated(unsafe) var second = Data()
                DispatchQueue.global(qos: .userInitiated).async(group: group) { second = errors.fileHandleForReading.readDataToEndOfFile() }
                let first = output.fileHandleForReading.readDataToEndOfFile()
                group.wait(); process.waitUntilExit()
                continuation.resume(returning: Output(status: process.terminationStatus, text: String(decoding: first, as: UTF8.self), error: String(decoding: second, as: UTF8.self)))
            }
        }
    }

    /// Nothing that somebody gave BStoeq on its way, such as a library path, may reach a command of the administrator.
    static var plainEnvironment: [String: String] { ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": NSHomeDirectory(), "USER": NSUserName(), "LANG": "en_US.UTF-8"] }
    /// Runs one fixed command as administrator; macOS asks for the password itself. Never pass anything the user typed.
    static func runAsAdministrator(_ command: String) async throws {
        let escaped = command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let result = try await run("/usr/bin/osascript", ["-e", "do shell script \"\(escaped)\" with administrator privileges"], environment: plainEnvironment)
        if result.status != 0 { throw result.error.contains("-128") ? ToolError.cancelled : ToolError.message("Komut tamamlanamadı: %@", detail: result.error.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }
}

@MainActor final class SystemSwitches: SystemSwitching {
    private var assertion: IOPMAssertionID?
    var onMicrophoneLive: ((_ others: String?) -> Void)?
    private(set) var microphoneMuted = false
    /// What was muted since the switch went on, by the device's lasting name: when it was, and how many times in a row.
    private var muted: [String: (date: Date, times: Int)] = [:]
    /// Those that cannot be muted, as the user has been told, and whether an app was using them then.
    private var told: [String: Bool] = [:]
    private var recheck: Task<Void, Never>?
    /// How each device gets its sound back: a volume, or -1 for the mute switch. Kept on disk until it has happened.
    private var undo: [String: Float] {
        get { (defaults.dictionary(forKey: Self.undoKey) as? [String: NSNumber])?.mapValues(\.floatValue) ?? [:] }
        set { newValue.isEmpty ? defaults.removeObject(forKey: Self.undoKey) : defaults.set(newValue.mapValues { NSNumber(value: $0) }, forKey: Self.undoKey) }
    }
    private static let undoKey = "toolboxMutedMicrophones"
    private let defaults: UserDefaults
    private let microphones: MicrophoneAccess
    init(defaults: UserDefaults = .standard, microphones: MicrophoneAccess? = nil) { self.defaults = defaults; self.microphones = microphones ?? Microphones() }

    func preventSleep(_ on: Bool) throws {
        if !on {
            if let assertion { IOPMAssertionRelease(assertion) }
            assertion = nil; return
        }
        guard assertion == nil else { return }
        var id = IOPMAssertionID(0)
        guard IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "BStoeq" as CFString, &id) == kIOReturnSuccess
        else { throw ToolError.message("Uyku engellenemedi.") }
        assertion = id
    }

    // MARK: Desktop and Finder

    private static let windowManager = "com.apple.WindowManager" as CFString, finder = "com.apple.finder" as CFString
    private static func flag(_ key: String, in domain: CFString) -> Bool {
        CFPreferencesAppSynchronize(domain)
        return CFPreferencesGetAppBooleanValue(key as CFString, domain, nil)
    }
    var desktopHidden: Bool { Self.flag("StandardHideDesktopIcons", in: Self.windowManager) }
    func setDesktopHidden(_ hidden: Bool) throws {
        CFPreferencesSetAppValue("StandardHideDesktopIcons" as CFString, hidden as CFBoolean, Self.windowManager)
        guard CFPreferencesAppSynchronize(Self.windowManager), desktopHidden == hidden else { throw ToolError.message("Masaüstü ayarı değiştirilemedi.") }
    }

    var hiddenFilesShown: Bool { Self.flag("AppleShowAllFiles", in: Self.finder) }
    func setHiddenFilesShown(_ shown: Bool) async throws {
        CFPreferencesSetAppValue("AppleShowAllFiles" as CFString, shown as CFBoolean, Self.finder)
        guard CFPreferencesAppSynchronize(Self.finder), hiddenFilesShown == shown else { throw ToolError.message("Finder ayarı değiştirilemedi.") }
        guard let running = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first else { return }
        // A polite request: a Finder that is copying may refuse, and then shows the change after its next start.
        guard running.terminate() else { throw ToolError.message("Finder yeniden başlatılamadı. Değişiklik sonraki açılışta görünür.") }
        for _ in 0..<50 where !running.isTerminated { try? await Task.sleep(nanoseconds: 100_000_000) }
        guard running.isTerminated else { throw ToolError.message("Finder yeniden başlatılamadı. Değişiklik sonraki açılışta görünür.") }
        if NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").isEmpty,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder") {
            let configuration = NSWorkspace.OpenConfiguration(); configuration.activates = false
            _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        }
    }

    // MARK: Microphone

    func setMicrophoneMuted(_ on: Bool) throws {
        if !on { microphoneMuted = false; muted.removeAll(); told = told.mapValues { _ in false }; restoreMicrophones(); return }
        let all = microphones.all
        guard let device = all.first(where: \.isDefault) else { throw ToolError.message("Mikrofon bulunamadı.") }
        try mute(device)
        microphoneMuted = true; listen(); muteOthers(all)
    }
    func recover() { if !microphoneMuted { restoreMicrophones() } }

    /// Plugging in a headset must not open a way around the switch, and one that was unplugged while muted gets its sound back later.
    private func listen() {
        microphones.onChange = { [weak self] in
            guard let self else { return }
            if microphoneMuted { checkMicrophones() } else { restoreMicrophones() }
        }
    }
    private func checkMicrophones() {
        guard microphoneMuted else { return }
        let all = microphones.all
        // Never claim silence for a microphone that is live.
        do { if let device = all.first(where: \.isDefault) { try mute(device) } } catch { try? setMicrophoneMuted(false); onMicrophoneLive?(nil); return }
        muteOthers(all)
    }
    /// An app can listen to another microphone than the default one. What cannot be muted, such as an iPhone, is told once, and again when an app really uses it.
    private func muteOthers(_ all: [Microphone]) {
        var names: [String] = []
        for device in all where !device.isDefault && !device.combined {
            do { try mute(device) } catch where told[device.uid] == nil || device.inUse && told[device.uid] == false { told[device.uid] = device.inUse; names.append(device.name) } catch {}
        }
        if !names.isEmpty { onMicrophoneLive?(names.joined(separator: ", ")) }
    }
    private func mute(_ device: Microphone) throws {
        var times = 1
        if let last = muted[device.uid] {
            let age = Date().timeIntervalSince(last.date)
            // It can take a moment until a device says that it is muted.
            if age < 0.3 || microphones.value(.mute, of: device) == 1 || microphones.value(.volume, of: device).map({ $0 < 0.01 }) == true { return }
            // Somebody switched it on again. With a program that insists on it this would never end.
            times = age < 5 ? last.times + 1 : 1
            if times > 3 { throw ToolError.message("Bu mikrofon sessize alınamıyor.") }
        }
        // Already muted by someone else: leave it that way afterwards. Nothing was changed here, so there is no moment to wait for.
        if microphones.value(.mute, of: device) == 1 { muted[device.uid] = (.distantPast, times); return }
        if microphones.value(.mute, of: device) != nil, microphones.set(.mute, of: device, to: 1) { undo[device.uid] = -1 }
        else if let before = microphones.value(.volume, of: device) {
            // Written down first: a crash in between must not lose the volume. One that is still on file is the true one.
            let known = undo[device.uid]; undo[device.uid] = known ?? before
            guard microphones.set(.volume, of: device, to: 0) else { undo[device.uid] = known; throw ToolError.message("Bu mikrofon sessize alınamıyor.") }
        } else { throw ToolError.message("Bu mikrofon sessize alınamıyor.") }
        muted[device.uid] = (Date(), times)
        // A device can promise it and stay live.
        recheck?.cancel(); recheck = Task { [weak self] in if (try? await Task.sleep(nanoseconds: 500_000_000)) != nil { self?.checkMicrophones() } }
    }
    private func restoreMicrophones() {
        var waiting = undo
        if !waiting.isEmpty {
            for device in microphones.all {
                guard let before = waiting[device.uid] else { continue }
                if before < 0 ? microphones.set(.mute, of: device, to: 0) : microphones.set(.volume, of: device, to: before) { waiting[device.uid] = nil }
            }
            undo = waiting
        }
        if waiting.isEmpty { microphones.onChange = nil } else { listen() }
    }

    // MARK: Wireless

    var wifiOn: Bool? { CWWiFiClient.shared().interface()?.powerOn() }
    func setWiFi(_ on: Bool) throws {
        do { try CWWiFiClient.shared().interface()?.setPower(on) } catch { throw ToolError.message("Wi-Fi değiştirilemedi: %@", detail: error.localizedDescription) }
    }
    /// macOS ends a program that asks about Bluetooth without saying why in its Info.plist.
    nonisolated(unsafe) private static let bluetooth: UnsafeMutableRawPointer? = Bundle.main.object(forInfoDictionaryKey: "NSBluetoothAlwaysUsageDescription") == nil ? nil
        : dlopen("/System/Library/Frameworks/IOBluetooth.framework/IOBluetooth", RTLD_NOW)
    /// Off the main thread: the first call returns only after the user has answered macOS, and everything else has to go on until then.
    private static func askBluetooth<T: Sendable>(_ symbol: String, _ call: @escaping @Sendable (UnsafeMutableRawPointer) -> T) async -> T? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { continuation.resume(returning: bluetooth.flatMap { dlsym($0, symbol) }.map(call)) }
        }
    }
    var bluetoothOn: Bool? {
        get async { await Self.askBluetooth("IOBluetoothPreferenceGetControllerPowerState") { unsafeBitCast($0, to: (@convention(c) () -> Int32).self)() != 0 } }
    }
    func setBluetooth(_ on: Bool) async {
        guard await Self.askBluetooth("IOBluetoothPreferenceSetControllerPowerState", { unsafeBitCast($0, to: (@convention(c) (Int32) -> Void).self)(on ? 1 : 0) }) != nil else { return }
        // It takes a moment, and until then the old state would be read.
        for _ in 0..<30 { if await bluetoothOn == on { return }; try? await Task.sleep(nanoseconds: 100_000_000) }
    }

    // MARK: Lock, sleep, shut down

    func lockScreen() throws {
        guard let library = dlopen("/System/Library/PrivateFrameworks/login.framework/login", RTLD_NOW), let symbol = dlsym(library, "SACLockScreenImmediate"),
              unsafeBitCast(symbol, to: (@convention(c) () -> Int32).self)() == 0 else { throw ToolError.message("Ekran kilitlenemedi.") }
    }
    func sleepNow() throws {
        let port = IOPMFindPowerManagement(mach_port_t(MACH_PORT_NULL))
        guard port != 0 else { throw ToolError.message("Mac uyutulamadı.") }
        defer { IOServiceClose(port) }
        guard IOPMSleepSystem(port) == kIOReturnSuccess else { throw ToolError.message("Mac uyutulamadı.") }
    }
    nonisolated private static let loginWindow = "com.apple.loginwindow"
    func canShutDown() async -> Bool {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let target = NSAppleEventDescriptor(bundleIdentifier: Self.loginWindow)
                let status = target.aeDesc.map { AEDeterminePermissionToAutomateTarget($0, AEEventClass(kCoreEventClass), AEEventID(kAEShutDown), true) }
                continuation.resume(returning: status == noErr)
            }
        }
    }
    func shutDown() throws {
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEShutDown),
                                           targetDescriptor: NSAppleEventDescriptor(bundleIdentifier: Self.loginWindow), returnID: AEReturnID(kAutoGenerateReturnID),
                                           transactionID: AETransactionID(kAnyTransactionID))
        do { _ = try event.sendEvent(options: .noReply, timeout: 10) } catch { throw ToolError.message("Mac kapatılamadı: %@", detail: error.localizedDescription) }
    }

    // MARK: Shortcuts

    /// A name that begins with "-" would be taken for an option.
    static func shortcutArguments(_ name: String) -> [String] { ["run", "--", name] }
    func runShortcut(_ name: String) async throws {
        let result = try await SystemTool.run("/usr/bin/shortcuts", Self.shortcutArguments(name))
        if result.status != 0 { throw ToolError.message("Kestirme çalıştırılamadı: %@", detail: name) }
    }
    func launchShortcut(_ name: String) {
        let process = Process(); process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts"); process.arguments = Self.shortcutArguments(name)
        try? process.run()
    }
    func shortcutNames() async -> [String] {
        guard let result = try? await SystemTool.run("/usr/bin/shortcuts", ["list"]), result.status == 0 else { return [] }
        return result.text.split(whereSeparator: \.isNewline).map(String.init).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}
