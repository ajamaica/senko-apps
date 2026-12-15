import CryptoKit
import Foundation
import XCTest

@testable import Senko

enum OwnedSegmentationObservations {
    static func observe(_ row: [String: Any]) -> [String: Any] {
        let text = row["text"] as! String
        let segmenter = TextSegmenter.shared
        return [
            "majorityChinese": segmenter.isMajorityChinese(text),
            "segments": segmenter.segment(text),
            "searchSegments": segmenter.segmentForSearch(text),
            "tags": segmenter.posTag(text).map { ["token": $0.token, "tag": $0.tag] },
        ]
    }
}

/// Replays exact public observations frozen before the replacement tests were authored.
final class FrozenSegmentationContracts: NSObject {
    private final class Corpus: @unchecked Sendable {
        let rows: [[String: Any]]
        let index: [String: [String: Any]]
        let expected: [String: [String: Any]]
        let methods: [String: [String]]

        init() throws {
            guard
                let url = Bundle(for: FrozenSegmentationContracts.self).url(
                    forResource: "SegmentationContracts", withExtension: "json")
            else {
                throw NSError(domain: "SegmentationFixture", code: 1)
            }
            let bytes = try Data(contentsOf: url)
            let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            guard digest == "275102410edd14cfb98d24be50f7dc0bd6215c5ed6aca866271480436c49b9ff" else {
                throw NSError(domain: "SegmentationFixture", code: 2)
            }
            let value = try JSONSerialization.jsonObject(with: bytes) as! [String: Any]
            rows = value["cases"] as! [[String: Any]]
            index = Dictionary(uniqueKeysWithValues: rows.map { ($0["name"] as! String, $0) })
            expected = value["expected"] as! [String: [String: Any]]
            methods = value["methods"] as! [String: [String]]
        }
    }
    private static let corpus = Result { try Corpus() }

    static func verify(_ method: String?, file: StaticString = #filePath, line: UInt = #line) {
        do {
            let data = try corpus.get()
            let preferred = Locale.preferredLanguages.first ?? ""
            let language: String
            if preferred == "en" || preferred.hasPrefix("en-") {
                language = "en"
            } else if preferred == "zh-Hans" || preferred.hasPrefix("zh-Hans-") {
                language = "zh"
            } else {
                XCTFail("Unsupported fixture locale: \(preferred)", file: file, line: line)
                return
            }
            let names: [String]
            if let method {
                guard let assigned = data.methods[method], !assigned.isEmpty else {
                    XCTFail("Missing method assignment: \(method)", file: file, line: line)
                    return
                }
                names = assigned
            } else {
                names = data.rows.map { $0["name"] as! String }
                XCTAssertEqual(names.count, 834, file: file, line: line)
                print(
                    "OWNED_SEGMENTATION_REPLAY locale=\(language) cases=\(names.count) preferred=\(preferred)"
                )
            }
            for name in names {
                guard let input = data.index[name], let expected = data.expected[language]?[name] else {
                    XCTFail("Missing frozen row: \(name)", file: file, line: line)
                    continue
                }
                let observed = OwnedSegmentationObservations.observe(input)
                let actualBytes = try JSONSerialization.data(withJSONObject: observed, options: [.sortedKeys])
                let expectedBytes = try JSONSerialization.data(
                    withJSONObject: expected, options: [.sortedKeys])
                XCTAssertEqual(
                    actualBytes, expectedBytes,
                    "Frozen segmentation observation: \(name), locale \(language)", file: file, line: line)
            }
        } catch {
            XCTFail("Segmentation fixture replay failed: \(error)", file: file, line: line)
        }
    }

    static func performanceInput() throws -> String {
        let data = try corpus.get()
        guard
            let text = data.rows.first(where: { $0["group"] as? String == "ten-thousand" })?["text"]
                as? String, text.count == 10_000
        else {
            throw NSError(domain: "SegmentationFixture", code: 3)
        }
        return text
    }
}
