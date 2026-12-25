import Foundation

/// The same as in BStoeqCore; neither module depends on the other.
public extension String {
    /// Whether a search for `query` finds this text. The user's locale alone is not
    /// enough: in Turkish "I" and "i" are different letters, so "iina" would not find
    /// "IINA". The second comparison therefore knows no locale. For it "ı" counts as "i",
    /// which leaves "sicaklik" and "SICAKLIK" for "Sıcaklık", whatever language macOS runs in.
    func matchesSearch(_ query: String, locale: Locale = .current) -> Bool {
        func dotted(_ text: String) -> String { text.replacingOccurrences(of: "ı", with: "i") }
        return range(of: query, options: .caseInsensitive, locale: locale) != nil
            || dotted(self).range(of: dotted(query), options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }
}
