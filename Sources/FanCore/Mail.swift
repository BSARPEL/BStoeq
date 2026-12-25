import Foundation

/// The user's own mail account for alerts. The password is not part of it; it lives in the keychain.
public struct MailSettings: Codable, Equatable, Sendable {
    public var on = false
    public var server = "", port = 465, user = "", sender = "", recipient = ""
    public init() {}
    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        c.read(.on, into: &on); c.read(.server, into: &server); c.read(.port, into: &port); c.read(.user, into: &user); c.read(.sender, into: &sender); c.read(.recipient, into: &recipient)
    }

    /// The outgoing servers of some large providers, so that nobody has to look them up.
    private static let providers: [(domains: Set<String>, server: String, port: Int)] = [
        (["gmail.com", "googlemail.com"], "smtp.gmail.com", 465), (["icloud.com", "me.com", "mac.com"], "smtp.mail.me.com", 587),
        (["yahoo.com", "yahoo.de"], "smtp.mail.yahoo.com", 465), (["aol.com"], "smtp.aol.com", 465), (["yandex.com", "yandex.com.tr"], "smtp.yandex.com", 465),
        (["gmx.de", "gmx.net", "gmx.at", "gmx.ch"], "mail.gmx.net", 465), (["web.de"], "smtp.web.de", 587), (["t-online.de"], "securesmtp.t-online.de", 465), (["fastmail.com"], "smtp.fastmail.com", 465)
    ]
    private static func provider(_ address: String) -> (server: String, port: Int)? {
        guard isAddress(address), let domain = address.split(separator: "@").last?.lowercased() else { return nil }
        return providers.first { $0.domains.contains(domain) }.map { ($0.server, $0.port) }
    }
    /// The sender follows the user name, and so does the server of a known provider. What somebody has written there stays.
    public mutating func signIn(as name: String) {
        let old = user; user = name
        if sender.isEmpty || sender == old { sender = Self.isAddress(name) ? name : "" }
        if server.isEmpty || server == Self.provider(old)?.server, let known = Self.provider(name) { (server, port) = known }
    }

    private static func isAddress(_ text: String) -> Bool { text.range(of: #"\A[^\s<>"\\,;:@]+@[^\s<>"\\,;:@]+\z"#, options: .regularExpression) != nil }
    public var complete: Bool {
        server.range(of: #"\A[A-Za-z0-9.\-]+\z"#, options: .regularExpression) != nil && (1...65535).contains(port) && Self.isAddress(sender) && Self.isAddress(recipient)
    }

    /// The configuration curl reads from its standard input, so that the password never shows up in the list of processes.
    /// The connection is always encrypted: from the start on port 465, before the sign-in on any other.
    public func configuration(password: String, message: URL) -> String? {
        guard complete, !(user + password).contains(where: \.isNewline) else { return nil }
        func quoted(_ text: String) -> String { "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"" }
        var lines = ["url = " + quoted("\(port == 465 ? "smtps" : "smtp")://\(server):\(port)"), "ssl-reqd", "silent", "show-error", "connect-timeout = 20", "max-time = 60",
                     "mail-from = " + quoted("<\(sender)>"), "mail-rcpt = " + quoted("<\(recipient)>"), "upload-file = " + quoted(message.path)]
        // curl splits at the first colon, so the name itself must not contain one.
        if !user.isEmpty { guard !user.contains(":") else { return nil }; lines.append("user = " + quoted(user + ":" + password)) }
        return lines.joined(separator: "\n") + "\n"
    }
    public func message(subject: String, body: String, at now: Date, id: UUID = UUID()) -> Data {
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        // Encoded words may not be longer than 75 characters, and no letter may be cut in half.
        var words: [String] = [], part = ""
        for letter in subject { if (part + String(letter)).utf8.count > 42 { words.append(part); part = "" }; part.append(letter) }
        if !part.isEmpty { words.append(part) }
        let title = words.map { "=?UTF-8?B?" + Data($0.utf8).base64EncodedString() + "?=" }.joined(separator: "\r\n ")
        let text = Data(body.utf8).base64EncodedString(options: [.lineLength76Characters, .endLineWithCarriageReturn, .endLineWithLineFeed])
        return Data("""
        From: <\(sender)>
        To: <\(recipient)>
        Subject: \(title)
        Date: \(formatter.string(from: now))
        Message-ID: <\(id.uuidString)@bstoeq.invalid>
        MIME-Version: 1.0
        Content-Type: text/plain; charset=utf-8
        Content-Transfer-Encoding: base64

        \(text)

        """.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "\r\n").utf8)
    }
}
