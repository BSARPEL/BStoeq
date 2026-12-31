import XCTest
@testable import BStoeqCore

final class ToolboxFilesRegressionTests: XCTestCase {
    private let turkish = Locale(identifier: "tr"), english = Locale(identifier: "en")
    private func answer(_ text: String) -> (String, Double)? {
        UnitConverter.parse(text, locale: turkish).flatMap { query in UnitConverter.results(query).first.map { ($0.unit.symbol, $0.value) } }
    }

    func testTurkishDegreesFahrenheitIsFahrenheit() throws {
        XCTAssertEqual(UnitConverter.parse("68 derece fahrenheit", locale: turkish)?.from.symbol, "°F")
        for (text, symbol, value) in [("68 derece fahrenheit kaç celsius", "°C", 20.0), ("20 derece santigrat fahrenheit", "°F", 68), ("68 derece fahrenheit c", "°C", 20)] {
            let (unit, result) = try XCTUnwrap(answer(text), text)
            XCTAssertEqual(unit, symbol, text); XCTAssertEqual(result, value, accuracy: 1e-9, text)
        }
        // A bare "derece" still means Celsius, and an angle when the other side is one.
        XCTAssertEqual(UnitConverter.parse("20 derece", locale: turkish)?.from.symbol, "°C")
        XCTAssertEqual(try XCTUnwrap(answer("180 derece radyan")).1, .pi, accuracy: 1e-9)
    }

    func testTitleCaseKeepsTheFinalSigma() {
        XCTAssertEqual(TextTransform.title.apply("ΟΔΟΣ ΚΑΙ ΦΩΣ ΟΣ", locale: english), "Οδος Και Φως Ος")
        XCTAssertEqual(TextTransform.title.apply("ΟΔΟΣ", locale: turkish), "Οδος")
        XCTAssertEqual(TextTransform.title.apply("istanbul'da DON'T stop 'quoted' İZMİR", locale: turkish), "İstanbul'da Don't Stop 'Quoted' İzmir")
        XCTAssertEqual(TextTransform.title.apply("ISPARTA iğdır", locale: turkish), "Isparta İğdır")
    }

    func testLineFiltersKeepTheClosingLineBreak() {
        XCTAssertEqual(TextTransform.removeEmptyLines.apply("a\n\nb\n", locale: english), "a\nb\n")
        XCTAssertEqual(TextTransform.removeDuplicateLines.apply("a\n\nb\n", locale: english), "a\n\nb\n")
        XCTAssertEqual(TextTransform.removeDuplicateLines.apply("a\na\n", locale: english), "a\n")
        XCTAssertEqual(TextTransform.removeEmptyLines.apply("a\n\n", locale: english), "a\n")
        // Nothing is left of a text of empty lines, not even a line break.
        XCTAssertEqual(TextTransform.removeEmptyLines.apply("\n \n", locale: english), "")
        XCTAssertEqual(TextTransform.removeEmptyLines.apply("a\n\n  \nb", locale: english), "a\nb")
    }

    func testSquareUnitsAsListingsWriteThem() throws {
        for (text, symbol, value) in [("1 sq ft m2", "m²", 0.09290304), ("1 square meter sq ft", "ft²", 10.763910417), ("1 sq m ft2", "ft²", 10.763910417),
                                      ("1 sqm m2", "m²", 1), ("1 sq km m2", "m²", 1e6), ("1 square mile km2", "km²", 2.589988110336), ("2 sq mi km2", "km²", 5.179976220672),
                                      ("1 mil kare km2", "km²", 2.589988110336), ("1 km2 sq mi", "mi²", 0.386102158542)] {
            let (unit, result) = try XCTUnwrap(answer(text), text)
            XCTAssertEqual(unit, symbol, text); XCTAssertEqual(result, value, accuracy: value * 1e-9, text)
        }
    }
}
