import CryptoKit
import Foundation
import XCTest

enum OwnedLegacyChatObservations {
    static func observe(_ row: [String: Any]) -> [String: Any] {
        func text(_ key: String) -> String { row[key] as! String }
        func number(_ key: String) -> Int { row[key] as! Int }
        func files() -> [(label: String, content: String)] {
            (row["files"] as! [[String: String]]).map { (label: $0["label"]!, content: $0["content"]!) }
        }
        switch text("op") {
        case "read":
            return [
                "value": LegacyChatTools.read(
                    text("text"), bytes: number("bytes"), path: text("path"), offset: number("offset"),
                    maxLines: row["maxLines"] as? Int, maxLength: number("maxLength"),
                    direction: text("direction"))
            ]
        case "edit":
            switch LegacyChatTools.edit(text("needle"), in: text("text")) {
            case .missing(let message): return ["kind": "missing", "message": message]
            case .ranges(let ranges, let fuzzy):
                return [
                    "kind": "ranges", "ranges": ranges.map { [$0.lowerBound, $0.upperBound] }, "fuzzy": fuzzy,
                ]
            }
        case "offsets":
            let value = text("text")
            let start = value.index(value.startIndex, offsetBy: min(number("start"), value.count))
            let end = value.index(
                start, offsetBy: min(number("length"), value.distance(from: start, to: value.endIndex)))
            let result = LegacyChatTools.offsets(start..<end, in: value)
            return ["range": [result.lowerBound, result.upperBound]]
        case "listing": return ["value": LegacyChatTools.memoryListing(files())]
        case "search": return ["value": LegacyChatTools.memorySearch(files(), keywordText: text("keyword"))]
        case "sanitize": return ["value": LegacyChatTools.sanitize(text("text"))]
        default: return ["value": LegacyChatTools.truncate(text("text"), limit: number("limit"))]
        }
    }
}

/// Replays the exact original public helper observations; production is not called.
final class LegacyChatContractTests: XCTestCase {
    func testFrozenLegacyChatContracts() throws {
        let url = try XCTUnwrap(
            Bundle(for: Self.self).url(forResource: "LegacyChatContracts", withExtension: "json"))
        let bytes = try Data(contentsOf: url)
        XCTAssertEqual(
            SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(),
            "39431cd1df860e581ce31d1ceb17f61e59f59b73d5e934b91f13ffc07f702a5f")
        let corpus = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        let rows = try XCTUnwrap(corpus["cases"] as? [[String: Any]])
        let expected = try XCTUnwrap(corpus["expected"] as? [String: [String: Any]])
        let preferred = Locale.preferredLanguages.first ?? ""
        let language: String
        if preferred == "en" || preferred.hasPrefix("en-") {
            language = "en"
        } else if preferred == "zh-Hans" || preferred.hasPrefix("zh-Hans-") {
            language = "zh"
        } else {
            XCTFail("Unsupported corpus locale: \(preferred)")
            return
        }
        XCTAssertEqual(rows.count, 5582)
        print("OWNED_LEGACY_CHAT_REPLAY locale=\(language) cases=\(rows.count) preferred=\(preferred)")
        for row in rows {
            let name = try XCTUnwrap(row["name"] as? String)
            let frozen = try XCTUnwrap(expected[language]?[name])
            let actual = OwnedLegacyChatObservations.observe(row)
            XCTAssertEqual(
                try JSONSerialization.data(withJSONObject: actual, options: [.sortedKeys]),
                try JSONSerialization.data(withJSONObject: frozen, options: [.sortedKeys]), name)
        }
    }
}
