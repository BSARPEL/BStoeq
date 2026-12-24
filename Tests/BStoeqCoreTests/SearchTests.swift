import XCTest
@testable import BStoeqCore

final class SearchTests: XCTestCase {
    func testSearchFindsNamesWhateverTheLocaleThinksOfI() {
        let turkish = Locale(identifier: "tr_TR"), english = Locale(identifier: "en_US")
        for (name, query) in [("IINA", "iina"), ("Illustrator", "illustrator"), ("IntelliJ IDEA", "intellij"),
                              ("iTerm", "ITERM"), ("com.Insomnia.app", "insomnia"), ("İstanbul", "istanbul"), ("Çizim", "cizim")] {
            XCTAssertTrue(name.matchesSearch(query, locale: turkish), name)
            XCTAssertTrue(name.matchesSearch(query, locale: english), name)
        }
        XCTAssertTrue("IŞIK".matchesSearch("ışık", locale: turkish), "Only Turkish knows this pair")
        XCTAssertFalse("Safari".matchesSearch("iina", locale: turkish))
    }
}
