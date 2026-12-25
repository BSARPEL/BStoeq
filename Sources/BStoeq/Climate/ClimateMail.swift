import FanCore
import Foundation
import Security
import SystemConfiguration

/// Sends alerts through the user's own mail account with macOS's curl.
enum ClimateMail {
    nonisolated(unsafe) private static let item: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "BStoeq Mail", kSecAttrAccount: "smtp"]
    /// macOS may ask the user first, and waits for the answer: never on the main thread, where the fans' requests come from.
    /// nil: there is one, but macOS or the user did not hand it over.
    private static func password() async -> String? {
        await withCheckedContinuation { answer in
            // One after the other, so that several alerts ask only once.
            queue.async {
                if let known { answer.resume(returning: known); return }
                var query = item, result: CFTypeRef?
                query[kSecReturnData] = true
                switch SecItemCopyMatching(query as CFDictionary, &result) {
                case errSecSuccess: known = (result as? Data).map { String(decoding: $0, as: UTF8.self) }; answer.resume(returning: known)
                case errSecItemNotFound: answer.resume(returning: "")
                default: answer.resume(returning: nil)
                }
            }
        }
    }
    private static let queue = DispatchQueue(label: "local.barlet.mail", qos: .userInitiated)
    /// Only used on `queue`.
    nonisolated(unsafe) private static var known: String?
    /// After an update of a package without a certificate macOS asks whether BStoeq may read it; better now than when the Mac is hot.
    static func prepare() { Task { _ = await password() } }
    /// Without reading it, so that macOS has nothing to ask.
    static var hasPassword: Bool { SecItemCopyMatching(item as CFDictionary, nil) == errSecSuccess }
    static func savePassword(_ password: String) -> Bool {
        queue.async { known = nil }
        SecItemDelete(item as CFDictionary)
        guard !password.isEmpty else { return true }
        var item = item; item[kSecValueData] = Data(password.utf8); item[kSecAttrLabel] = "BStoeq SMTP"
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
    /// Whoever has two Macs has to know which one it is.
    static var thisMac: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return [SCDynamicStoreCopyComputerName(nil, nil) as String?, SystemText.read("hw.model"), "macOS \(version.majorVersion).\(version.minorVersion)" + (version.patchVersion > 0 ? ".\(version.patchVersion)" : "")].compactMap { $0 }.joined(separator: "\n")
    }
    static func send(_ settings: MailSettings, subject: String, body: String) async throws {
        guard let password = await password() else { throw ToolError.message("E-posta parolası okunamadı. Uyarılar bölümünde yeniden kaydet.") }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("bstoeq-mail-" + UUID().uuidString)
        guard let configuration = settings.configuration(password: password, message: file) else { throw ToolError.message("E-posta ayarları eksik ya da hatalı.") }
        defer { try? FileManager.default.removeItem(at: file) }
        guard FileManager.default.createFile(atPath: file.path, contents: settings.message(subject: subject, body: body + "\n\n" + thisMac, at: Date()), attributes: [.posixPermissions: 0o600]) else { throw ToolError.message("Dosya yazılamadı.") }
        // -q first: the user's own curl settings must not change where this goes.
        let result = try await SystemTool.run("/usr/bin/curl", ["-q", "--config", "-"], input: Data(configuration.utf8))
        guard result.status == 0 else {
            let reason = result.error.trimmingCharacters(in: .whitespacesAndNewlines)
            // No name, no connection or no answer: the network, not the account.
            throw ToolError.message([6, 7, 28, 35, 52, 55, 56].contains(result.status) ? unreachable : "E-posta gönderilemedi: %@", detail: reason)
        }
    }
    static let unreachable = "E-posta sunucusuna ulaşılamadı: %@"
}
