import Foundation

/// The same as in BStoeqCore; neither module depends on the other.
public extension String {
    /// Whether a search for `query` finds this text. The user's locale alone is not
    /// enough: in Turkish "I" and "i" are different letters, so "iina" would not find
    /// "IINA". The second comparison therefore knows no locale; the first keeps what
    /// only the locale knows, such as "ışık" for "IŞIK".
    func matchesSearch(_ query: String, locale: Locale = .current) -> Bool {
        range(of: query, options: .caseInsensitive, locale: locale) != nil
            || range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }
}
