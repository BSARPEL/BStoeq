import Foundation

public enum TextTransform: String, CaseIterable, Sendable {
    case uppercase, lowercase, title, sentence, camel, snake, kebab, random
    case trimLines, removeEmptyLines, removeDuplicateLines, sortLines, reverseLines, reverseText

    /// Localization key.
    public var titleKey: String {
        switch self {
        case .uppercase: "BÜYÜK HARF"
        case .lowercase: "küçük harf"
        case .title: "Baş Harfler Büyük"
        case .sentence: "Cümle düzeni"
        case .camel: "camelCase"
        case .snake: "snake_case"
        case .kebab: "kebab-case"
        case .random: "RaSTgeLe"
        case .trimLines: "Satır boşluklarını kırp"
        case .removeEmptyLines: "Boş satırları sil"
        case .removeDuplicateLines: "Yinelenen satırları sil"
        case .sortLines: "Satırları sırala"
        case .reverseLines: "Satırları ters çevir"
        case .reverseText: "Metni ters çevir"
        }
    }

    /// The locale decides how letters change case: "i" becomes "İ" in Turkish and "I" elsewhere.
    public func apply(_ text: String, locale: Locale, coin: () -> Bool = { Bool.random() }) -> String {
        switch self {
        case .uppercase: return text.uppercased(with: locale)
        case .lowercase: return text.lowercased(with: locale)
        case .title: return Self.capitalizeWords(text, locale: locale)
        case .sentence: return Self.capitalizeSentences(text.lowercased(with: locale), locale: locale)
        case .camel:
            return Self.eachLine(text) { line in
                Self.words(line).enumerated().map { index, word in
                    let lower = word.lowercased(with: locale)
                    return index == 0 ? lower : Self.capitalizeFirst(lower, locale: locale)
                }.joined()
            }
        case .snake: return Self.eachLine(text) { Self.words($0).map { $0.lowercased(with: locale) }.joined(separator: "_") }
        case .kebab: return Self.eachLine(text) { Self.words($0).map { $0.lowercased(with: locale) }.joined(separator: "-") }
        case .random:
            return text.map { coin() ? String($0).uppercased(with: locale) : String($0).lowercased(with: locale) }.joined()
        case .trimLines: return Self.eachLine(text) { $0.trimmingCharacters(in: .whitespaces) }
        case .removeEmptyLines: return Self.reorderLines(text) { $0.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty } }
        case .removeDuplicateLines:
            var seen = Set<String>()
            return Self.reorderLines(text) { $0.filter { seen.insert($0).inserted } }
        case .sortLines:
            return Self.reorderLines(text) { $0.sorted { $0.compare($1, options: [.caseInsensitive, .numeric], locale: locale) == .orderedAscending } }
        case .reverseLines: return Self.reorderLines(text) { $0.reversed() }
        case .reverseText: return String(text.reversed())
        }
    }

    static func lines(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
    }
    private static func eachLine(_ text: String, _ body: (String) -> String) -> String { lines(text).map(body).joined(separator: "\n") }
    /// The line break at the end closes the last line and stays there; it is no line of its own. With no line left there is nothing to close.
    private static func reorderLines(_ text: String, _ body: ([String]) -> [String]) -> String {
        var all = lines(text); let closed = all.count > 1 && all.last == ""
        if closed { all.removeLast() }
        let kept = body(all)
        return kept.joined(separator: "\n") + (closed && !kept.isEmpty ? "\n" : "")
    }

    private static func capitalizeFirst(_ word: String, locale: Locale) -> String {
        guard let first = word.first else { return word }
        return String(first).uppercased(with: locale) + word.dropFirst()
    }

    /// A letter after an apostrophe stays small: "don't" must not become "Don'T". Each word is lowered whole, because a letter
    /// can depend on its neighbours: the Greek sigma at the end of a word is "ς", elsewhere "σ".
    private static func capitalizeWords(_ text: String, locale: Locale) -> String {
        var result = "", word = ""
        func close() {
            guard let first = word.first else { return }
            let lower = word.lowercased(with: locale), firstLower = String(first).lowercased(with: locale)
            result += String(first).uppercased(with: locale) + (lower.hasPrefix(firstLower) ? lower.dropFirst(firstLower.count) : word.dropFirst().lowercased(with: locale)[...])
            word = ""
        }
        for character in text {
            if character.isLetter || character.isNumber || !word.isEmpty && "'’".contains(character) { word.append(character) } else { close(); result.append(character) }
        }
        close()
        return result
    }

    private static func capitalizeSentences(_ text: String, locale: Locale) -> String {
        var result = "", waiting = true, ended = false, fullStop = false, bracketBegins = false
        let quotesGoOn = locale.language.languageCode == .turkish
        for character in text {
            if character.isNewline { waiting = true; ended = false } else if ".!?…".contains(character) { fullStop = character == "." && !ended; ended = true } else if character.isWhitespace {
                // "3.5" and "example.com" go on; a sentence ends only when a space follows.
                if ended { waiting = true }
                ended = false
            } else if "\"'”“’‘»«›‹".contains(character) {
                // "I am here." is over, but "Really?" she asked and "Well..." he said go on, and so does “Geldim.” dedi.
                if !fullStop || quotesGoOn { ended = false }
            } else if ")]}".contains(character) {
                // (This one is over.) One that began before its bracket (at 5 p.m.) goes on.
                if !bracketBegins { ended = false }
            } else {
                ended = false
                if "([{".contains(character) { bracketBegins = waiting }
            }
            if waiting, character.isLetter || character.isNumber {
                result += String(character).uppercased(with: locale); waiting = false
            } else { result.append(character) }
        }
        return result
    }

    /// Splits at anything that is not a letter or digit and where a small letter meets a capital ("helloWorld").
    static func words(_ text: String) -> [String] {
        var words: [String] = [], current = "", previousLower = false
        for character in text {
            if character == "'" || character == "’" { continue }
            guard character.isLetter || character.isNumber else {
                if !current.isEmpty { words.append(current); current = "" }
                previousLower = false; continue
            }
            if character.isUppercase && previousLower { words.append(current); current = "" }
            current.append(character)
            previousLower = character.isLowercase || character.isNumber
        }
        if !current.isEmpty { words.append(current) }
        return words
    }

    public static func count(_ text: String) -> (characters: Int, words: Int, lines: Int) {
        (text.count, text.split { $0.isWhitespace }.count, text.isEmpty ? 0 : lines(text).count)
    }
}
