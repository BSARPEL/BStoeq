import Foundation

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
    /// For many searches in the same long text: what `matchesSearch` overlooks is gone, so a plain comparison finds as much.
    var searchable: String { replacingOccurrences(of: "ı", with: "i", options: .literal).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
}
