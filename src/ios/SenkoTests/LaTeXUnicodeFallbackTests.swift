import XCTest
@testable import Senko

/// Pins the fallback's text output for commands and scripts that tests did not cover before.
final class LaTeXUnicodeFallbackTests: XCTestCase {
    private func text(_ latex: String) -> String {
        String((LaTeXUnicodeFallback.convert(latex) ?? []).map(\.character))
    }

    private func drawn(_ latex: String) -> String {
        let glyphs = LaTeXUnicodeFallback.convert(latex) ?? []
        return LaTeXUnicodeFallback.attributedString(glyphs, fontSize: 16, color: .black).string
    }

    func testLogicArrowsAndDegree() {
        XCTAssertEqual(text("A \\implies B"), "A ⇒ B")
        XCTAssertEqual(text("A \\iff B"), "A ⇔ B")
        XCTAssertEqual(text("90\\deg"), "90°")
        XCTAssertEqual(text("90\\degree"), "90°")
    }

    func testQuadSpacingIsTwoSpaces() {
        XCTAssertEqual(text("a\\quad(b)"), "a  (b)")
        XCTAssertEqual(text("1\\qquad2"), "1  2")
        XCTAssertEqual(text("x \\quad y"), "x  y")
    }

    func testBoldInsideFractionKeepsTheSlash() {
        XCTAssertEqual(text("\\frac{\\bold{a}}{b}"), "a/b")
        XCTAssertEqual(text("\\bold{x}+1"), "x+1")
    }

    func testUnicodeMinusBecomesRealScriptCharacter() {
        XCTAssertEqual(drawn("x^{−1}"), "x⁻¹")
        XCTAssertEqual(drawn("x_{−1}"), "x₋₁")
        XCTAssertEqual(drawn("x^{-1}"), "x⁻¹")
    }

    func testMathLettersPreferTheMathFont() {
        func fontName(_ character: Character) -> String? {
            let glyph = LaTeXUnicodeFallback.Glyph(character: character, depth: 0, isSuperscript: true)
            let string = LaTeXUnicodeFallback.attributedString([glyph], fontSize: 16, color: .black)
            return (string.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)?.fontName
        }
        let system = UIFont.systemFont(ofSize: 16).fontName
        let math = UIFont(name: "STIXTwoMath-Regular", size: 16)?.fontName ?? system
        XCTAssertEqual(fontName("x"), system)
        XCTAssertEqual(fontName("文"), system)
        XCTAssertEqual(fontName("ϑ"), math)   // a letter, but a Unicode math symbol
        XCTAssertEqual(fontName("2"), math)
    }
}
