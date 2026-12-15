import CryptoKit
import Foundation
import UIKit
import XCTest

@MainActor enum OwnedLegacyToolTextObservations {
    static func observe(_ row: [String: Any]) -> [String: Any] {
        func text(_ key: String) -> String { row[key] as! String }
        func number(_ key: String) -> Int { row[key] as! Int }
        func chunks(_ values: [(id: Int, text: String)]) -> [[String: Any]] {
            values.map { ["id": $0.id, "text": $0.text] }
        }
        switch text("op") {
        case "constants":
            return [
                "chunkLines": LegacyToolText.lazyRenderChunkLines,
                "initialChunks": LegacyToolText.lazyRenderInitialChunks,
                "batchChunks": LegacyToolText.lazyRenderBatchChunks,
                "initialByteCap": LegacyToolText.lazyRenderInitialByteCap,
                "maxLineLength": LegacyToolText._maxRenderedLineLength,
                "detectorPresent": LegacyToolText._shellURLDetector != nil,
                "detectorTypes": LegacyToolText._shellURLDetector?.checkingTypes as Any? ?? NSNull(),
            ]
        case "sanitize": return ["value": LegacyToolText.sanitizeForDisplay(text("text"))]
        case "trim": return ["value": LegacyToolText.trimmedErrorMessage(text("text"))]
        case "bytes": return ["value": LegacyToolText.formatBytes(number("bytes"))]
        case "duration": return ["value": LegacyToolText.formatDuration(row["seconds"] as! Double)]
        case "chunks":
            return ["chunks": chunks(LegacyToolText.chunkedLines(text("text"), chunkSize: number("size")))]
        case "live":
            return [
                "chunks": chunks(
                    LegacyToolText.liveChunkedLines(
                        text("text"), chunkSize: number("size"), maxLines: number("maxLines")))
            ]
        case "diff":
            return [
                "chunks": chunks(
                    LegacyToolText.chunkedDiffLines(
                        text("text"), prefix: text("prefix"), chunkSize: number("size")))
            ]
        case "reveal":
            let values = (row["chunks"] as! [[String: Any]]).map {
                (id: $0["id"] as! Int, text: $0["text"] as! String)
            }
            return ["count": LegacyToolText.initialRevealCount(values)]
        case "detector":
            let value = text("text")
            let matches =
                LegacyToolText._shellURLDetector?.matches(
                    in: value, range: NSRange(value.startIndex..<value.endIndex, in: value)) ?? []
            return [
                "matches": matches.map {
                    [
                        "range": [$0.range.location, $0.range.length], "types": $0.resultType.rawValue,
                        "url": $0.url?.absoluteString as Any? ?? NSNull(),
                    ] as [String: Any]
                }
            ]
        default:
            let value = LegacyToolText.attributedShellLine(text("text"))
            let native = NSAttributedString(value)
            var runs: [[String: Any]] = []
            native.enumerateAttributes(in: NSRange(location: 0, length: native.length)) { fields, range, _ in
                var attributes: [String: Any] = [:]
                for (key, field) in fields {
                    if let url = field as? URL {
                        attributes[key.rawValue] = ["kind": "url", "value": url.absoluteString]
                    } else if let color = field as? UIColor {
                        var colors: [String: Any] = [:]
                        for (name, style) in [("light", UIUserInterfaceStyle.light), ("dark", .dark)] {
                            let resolved = color.resolvedColor(
                                with: UITraitCollection(userInterfaceStyle: style))
                            var r: CGFloat = 0
                            var g: CGFloat = 0
                            var b: CGFloat = 0
                            var a: CGFloat = 0
                            let supported = resolved.getRed(&r, green: &g, blue: &b, alpha: &a)
                            let cg = resolved.cgColor
                            colors[name] = [
                                "supported": supported, "rgba": [Double(r), Double(g), Double(b), Double(a)],
                                "cgComponents": cg.components?.map(Double.init) as Any? ?? NSNull(),
                                "cgAlpha": Double(cg.alpha),
                                "cgSpace": cg.colorSpace?.name.map { $0 as String } as Any? ?? NSNull(),
                                "cgModel": cg.colorSpace?.model.rawValue as Any? ?? NSNull(),
                            ]
                        }
                        attributes[key.rawValue] = ["kind": "color", "values": colors]
                    } else if let font = field as? UIFont {
                        attributes[key.rawValue] = [
                            "kind": "font", "name": font.fontName, "size": Double(font.pointSize),
                            "traits": font.fontDescriptor.symbolicTraits.rawValue,
                        ]
                    } else if let string = field as? String {
                        attributes[key.rawValue] = ["kind": "string", "value": string]
                    } else if let number = field as? NSNumber {
                        attributes[key.rawValue] = ["kind": "number", "value": number]
                    } else {
                        attributes[key.rawValue] = ["unsupportedType": String(reflecting: type(of: field))]
                    }
                }
                runs.append(["range": [range.location, range.length], "attributes": attributes])
            }
            return [
                "plain": String(value.characters), "nativePlain": native.string, "utf16Length": native.length,
                "runs": runs,
            ]
        }
    }
}

/// Replays the exact original public helper observations; production is not called.
@MainActor final class LegacyToolTextContractTests: XCTestCase {
    func testFrozenLegacyToolTextContracts() throws {
        let url = try XCTUnwrap(
            Bundle(for: Self.self).url(forResource: "LegacyToolTextContracts", withExtension: "json"))
        let bytes = try Data(contentsOf: url)
        XCTAssertEqual(
            SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(),
            "7ff2ffa3df999db64e397bc22dfbfdbe3c0811cfbea2b6235ffea1a0fee30e0c")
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
        XCTAssertEqual(rows.count, 3387)
        print("OWNED_LEGACY_TOOL_TEXT_REPLAY locale=\(language) cases=\(rows.count) preferred=\(preferred)")
        for row in rows {
            let name = try XCTUnwrap(row["name"] as? String)
            let frozen = try XCTUnwrap(expected[language]?[name])
            let actual = OwnedLegacyToolTextObservations.observe(row)
            XCTAssertEqual(
                try JSONSerialization.data(withJSONObject: actual, options: [.sortedKeys]),
                try JSONSerialization.data(withJSONObject: frozen, options: [.sortedKeys]), name)
        }
    }
}
