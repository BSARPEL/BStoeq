import AppKit
import CryptoKit
import FanCore
import MachO
import Security
import ServiceManagement

enum FanInstallation: Equatable {
    case missing
    /// Belongs to another copy or an earlier version of BStoeq and does not talk to this one.
    case outdated
    /// Switched off by the user in System Settings.
    case disabled
    case ready
}

/// The way to the fans. Tests put a stand-in here, so that no test installs anything or touches a fan.
@MainActor protocol FanDriving: AnyObject {
    var installation: FanInstallation { get }
    /// nil: the helper does not answer.
    func hold(_ speeds: [Double], force: Bool) async -> (state: FanController.State, overheated: Bool)?
    /// Starts the helper if need be and keeps it running until `release`, without asking for any fan. nil: it does not answer.
    func look() async -> FanController.State?
    func release()
    func install() async throws
    func remove() async throws
}

@MainActor final class FanClient: FanDriving {
    private var connection: NSXPCConnection?
    private var wrongVersion = false
    /// While the file on disk is still the one this app was started from.
    init() { DispatchQueue.global(qos: .utility).async { _ = FanInstaller.requirement } }

    var installation: FanInstallation {
        guard FileManager.default.fileExists(atPath: FanHelper.toolPath), let data = FileManager.default.contents(atPath: FanHelper.plistPath) else { return .missing }
        guard !wrongVersion, let requirement = try? FanInstaller.requirement.get(), (try? FanHelper.plist(client: requirement)) == data else { return .outdated }
        return SMAppService.statusForLegacyPlist(at: URL(fileURLWithPath: FanHelper.plistPath)) == .requiresApproval ? .disabled : .ready
    }

    private func proxy(_ failed: @escaping @Sendable () -> Void) -> FanHelperProtocol? {
        if connection == nil {
            let fresh = NSXPCConnection(machServiceName: FanHelper.label, options: .privileged)
            fresh.remoteObjectInterface = FanHelper.interface
            fresh.invalidationHandler = { [weak self, weak fresh] in Task { @MainActor in if let self, self.connection === fresh { self.connection = nil } } }
            fresh.resume(); connection = fresh
            (fresh.remoteObjectProxyWithErrorHandler { _ in } as? FanHelperProtocol)?.status { [weak self] version, _, _ in
                Task { @MainActor in self?.wrongVersion = version != FanHelper.version }
            }
        }
        return connection?.remoteObjectProxyWithErrorHandler { _ in failed() } as? FanHelperProtocol
    }
    func hold(_ speeds: [Double], force: Bool) async -> (state: FanController.State, overheated: Bool)? {
        let answer: (state: FanController.State, overheated: Bool)? = await withCheckedContinuation { continuation in
            // Either the answer or the failure arrives, but a helper that hangs sends neither.
            let once = Once { continuation.resume(returning: $0) }
            guard let proxy = proxy({ once.call(nil) }) else { once.call(nil); return }
            proxy.hold(speeds, force: force) { state, hot in once.call(FanController.State(rawValue: state).map { ($0, hot) }) }
            DispatchQueue.global().asyncAfter(deadline: .now() + 5) { once.call(nil) }
        }
        if answer == nil { disconnect() }
        return answer
    }
    func look() async -> FanController.State? {
        let answer: (state: FanController.State, overheated: Bool)? = await withCheckedContinuation { continuation in
            let once = Once { continuation.resume(returning: $0) }
            guard let proxy = proxy({ once.call(nil) }) else { once.call(nil); return }
            // An older helper answers as well; its version makes the installation outdated, as at the first contact.
            proxy.status { [weak self] version, state, hot in
                Task { @MainActor in if version != FanHelper.version { self?.wrongVersion = true } }
                once.call(FanController.State(rawValue: state).map { ($0, hot) })
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 5) { once.call(nil) }
        }
        if answer == nil { disconnect() }
        return answer?.state
    }
    private final class Once: @unchecked Sendable {
        typealias Answer = (state: FanController.State, overheated: Bool)?
        private let lock = NSLock(); private var action: ((Answer) -> Void)?
        init(_ action: @escaping (Answer) -> Void) { self.action = action }
        func call(_ answer: Answer) { lock.lock(); let action = self.action; self.action = nil; lock.unlock(); action?(answer) }
    }
    private func disconnect() { connection?.invalidate(); connection = nil }
    /// The helper also gives the fans back when the connection ends, whatever the reason.
    func release() {
        guard let connection else { return }
        self.connection = nil
        (connection.remoteObjectProxyWithErrorHandler { _ in connection.invalidate() } as? FanHelperProtocol)?.release { _ in connection.invalidate() }
    }

    func install() async throws {
        disconnect()
        try await SystemTool.runAsAdministrator(FanInstaller.installScript())
        wrongVersion = false
    }
    func remove() async throws {
        disconnect()
        try await SystemTool.runAsAdministrator(FanInstaller.removeScript)
        wrongVersion = false
    }
}

/// Puts the helper into place with one administrator prompt.
///
/// The user can change everything inside the app's folder, and so can any program they run. So root takes a copy where only
/// root can write and compares it with the hash inside the running app, before anything of it is used.
enum FanInstaller {
    /// What identifies this very app: its certificate, or for a package without one the hash of its code.
    /// Asked once: after an update on disk the running app would no longer match its own file.
    static let requirement: Result<String, Error> = Result {
        var code: SecCode?, file: SecStaticCode?, requirement: SecRequirement?, rule: SecRequirement?, text: CFString?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code, SecCodeCopyStaticCode(code, [], &file) == errSecSuccess, let file,
              SecCodeCopyDesignatedRequirement(file, [], &requirement) == errSecSuccess, let requirement,
              SecRequirementCopyString(requirement, [], &text) == errSecSuccess, let own = text as String?,
              own.contains("cdhash H\"") || own.contains("anchor apple"),
              case let text = "(\(own)) and \(hardened)", SecRequirementCreateWithString(text as CFString, [], &rule) == errSecSuccess,
              // The text above comes from the file, which somebody may have replaced: the running code has to fulfil it.
              SecCodeCheckValidity(code, [], rule) == errSecSuccess else { throw ToolError.message("BStoeq’in imzası okunamadı; yardımcı program kurulamaz.") }
        return text
    }
    /// Earlier versions of BStoeq run without the hardened runtime, so any program could put its own code into them.
    /// They have no entitlements; this one came together with the hardened runtime.
    static let hardened = "entitlement[\"com.apple.security.automation.apple-events\"] exists"
    /// The SHA-256 of the helper this app was built with. `build.sh` puts it into the program itself, so that it is part of the
    /// running code and no file has to be believed.
    static let helperHash: String? = {
        guard let header = _dyld_get_image_header(0) else { return nil }
        var size: UInt = 0
        let start = header.withMemoryRebound(to: mach_header_64.self, capacity: 1) { getsectiondata($0, "__TEXT", "__fanhelper", &size) }
        guard let start, size >= 64 else { return nil }
        let text = String(decoding: UnsafeBufferPointer(start: start, count: 64), as: UTF8.self)
        return text.allSatisfy { $0.isHexDigit && $0.isASCII } ? text : nil
    }()
    static func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    @MainActor static func installScript() throws -> String {
        let requirement = try requirement.get(), source = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/" + FanHelper.executable)
        var file: SecStaticCode?, rule: SecRequirement?
        let flags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures | kSecCSCheckNestedCode)
        guard SecStaticCodeCreateWithPath(Bundle.main.bundleURL as CFURL, [], &file) == errSecSuccess, let file,
              SecRequirementCreateWithString(requirement as CFString, [], &rule) == errSecSuccess,
              SecStaticCodeCheckValidity(file, flags, rule) == errSecSuccess, let hash = helperHash,
              let helper = FileManager.default.contents(atPath: source.path), SHA256.hash(data: helper).map({ String(format: "%02x", $0) }).joined() == hash
        else { throw ToolError.message("BStoeq’in dosyaları değişmiş ya da eksik. Uygulamayı yeniden kur.") }
        return script(source: source.path, hash: hash, job: try FanHelper.plist(client: requirement))
    }
    static func script(source: String, hash: String, job: Data) -> String {
        """
        set -e
        PATH=/usr/bin:/bin:/usr/sbin:/sbin; export PATH; umask 077
        d=$(mktemp -d /private/var/root/bstoeq.XXXXXX); trap 'rm -rf "$d"' EXIT
        cp \(quoted(source)) "$d/helper"
        [ "$(/sbin/sha256sum < "$d/helper" | cut -c 1-64)" = \(hash) ]
        printf %s \(job.base64EncodedString()) | base64 -D > "$d/job"
        \(stop)
        [ -d /Library/PrivilegedHelperTools ] || install -d -o root -g wheel -m 755 /Library/PrivilegedHelperTools
        install -o root -g wheel -m 755 "$d/helper" \(FanHelper.toolPath)
        install -o root -g wheel -m 644 "$d/job" \(FanHelper.plistPath)
        launchctl enable system/\(FanHelper.label)
        launchctl bootstrap system \(FanHelper.plistPath)
        """
    }
    /// The running helper gives the fans back before it ends; that may take some seconds.
    private static let stop = """
        launchctl bootout system/\(FanHelper.label) 2>/dev/null || true
        n=0; while launchctl print system/\(FanHelper.label) >/dev/null 2>&1 && [ $n -lt 90 ]; do sleep 0.2; n=$((n+1)); done
        """
    static let removeScript = """
        PATH=/usr/bin:/bin:/usr/sbin:/sbin; export PATH
        \(stop)
        rm -f \(FanHelper.plistPath) \(FanHelper.toolPath) \(FanHelper.markPath)
        """
}
