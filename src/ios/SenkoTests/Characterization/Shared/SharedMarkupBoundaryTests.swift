import XCTest
import CryptoKit
@testable import Senko

final class SharedMarkupBoundaryTests: XCTestCase {
    private func emit(_ values: Any, marker: String) throws {
        let bytes = try JSONSerialization.data(withJSONObject: values, options: [.sortedKeys])
        let hashes = ["MARKUP_MATRIX": "979e1f2ab4d668dfc28c1761fd4f1c72f78f6bdc90ee096cd3f5f7a386643161", "SENTENCE_MATRIX": "eb255f33142dca30a5870ce7fb3cd4159200587129e0d53ba74f438af7dbe2f9"]
        XCTAssertEqual(SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(), hashes[marker])
        let encoded = bytes.base64EncodedString()
        for (n, start) in stride(from: 0, to: encoded.count, by: 2048).enumerated() {
            let a = encoded.index(encoded.startIndex, offsetBy: start)
            let b = encoded.index(a, offsetBy: min(2048, encoded.count - start))
            print("\(marker)_CHUNK \(n) \(encoded[a..<b]) END_CHUNK")
        }
        print(marker + "_SHA256 " + SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
    }

    func testMarkdownSearchTextRules() throws {
        var inputs = ["![a](x)", "![](x)", "[](https://a.test \"title\")", "[a](x \"title\")",
                      "[a](x 'title')", "[a](x (title))", "[a](x(y))", "[**a**](x)",
                      "\\[a](x)", "![a[b]](x)", "<https://a.test>", "<ftp://a.test>",
                      "a|b", "a|b|", "|a|b", "a || b", "---|---", ":--- | ---:",
                      "```one```after```two```", "```unclosed\ntail", "~~~lang\nbody\n~~~",
                      "a\tb\t\tc", "a\u{00A0}b", "___", "- = * _", "~", "~~", "`", "``"]
        let leaders = ["", "# ", "###### ", "####### ", "> ", ">> ", "- ", "* ", "+ ", "1. ", "12) ", "12: ", "> ## ", "## > ", " > - "]
        let bodies = ["plain", "**bold**", "_italic_", "a_b_c", "~~gone~~", "`code`", "[label](x)", "|a|", "***"]
        for leader in leaders {
            for body in bodies {
                inputs.append(leader + body)
                inputs.append("before\n" + leader + body + "\nafter")
            }
        }
        let records = inputs.map { ["input": $0, "output": Senko.MarkdownStripper.plainText($0)] }
        try emit(records, marker: "MARKUP_MATRIX")
        XCTAssertEqual(records.count, inputs.count)
    }

    func testSentenceTerminatorsAndCharacterBoundaries() throws {
        let scalars = (0...127).compactMap(UnicodeScalar.init) + ["。", "！", "？", "；", "…", "：", "｡", "．", "😀", "中"].compactMap { $0.unicodeScalars.first }
        let records: [[String: Any]] = scalars.map { scalar in
            let character = Character(String(scalar))
            let input = "  a" + String(scalar) + " b" + String(scalar) + String(scalar) + " tail  "
            return ["scalar": scalar.value, "terminates": Senko.SentenceSplitter.isTerminator(character),
                    "input": input, "sentences": Senko.SentenceSplitter.split(input)]
        }
        let object: [String: Any] = ["cases": records, "terminators": Senko.SentenceSplitter.terminators.map { String($0) }.sorted()]
        try emit(object, marker: "SENTENCE_MATRIX")
        XCTAssertEqual(records.count, 138)
    }
}
