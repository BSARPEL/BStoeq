import XCTest
@testable import BStoeqCore

final class SearchTests: XCTestCase {
    func testSearchFindsNamesWhateverTheLocaleThinksOfI() {
        let turkish = Locale(identifier: "tr_TR"), english = Locale(identifier: "en_US")
        for (name, query) in [("IINA", "iina"), ("Illustrator", "illustrator"), ("IntelliJ IDEA", "intellij"),
                              ("iTerm", "ITERM"), ("com.Insomnia.app", "insomnia"), ("İstanbul", "istanbul"), ("Çizim", "cizim"),
                              ("IŞIK", "ışık"), ("Işık Kontrolü", "ışık"), ("Sıcaklık ve fan", "sicaklik"), ("Sıcaklık ve fan", "SICAKLIK"), ("Ekran kaydı", "EKRAN KAYDI"), ("Zamanlayıcı", "zamanlayici")] {
            XCTAssertTrue(name.matchesSearch(query, locale: turkish), name)
            XCTAssertTrue(name.matchesSearch(query, locale: english), name)
            XCTAssertTrue(name.searchable.contains(query.searchable), name)
        }
        XCTAssertFalse("Safari".matchesSearch("iina", locale: turkish)); XCTAssertFalse("Safari".searchable.contains("iina".searchable))
    }
}
