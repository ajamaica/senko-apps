import XCTest
import UIKit
import CryptoKit
@testable import Senko

final class SharedTextBoundaryTests: XCTestCase {
    func testTextNormalizationSegmentationAndTokenCounts() throws {
        var inputs = ["", " \t\n", "hello world", "Hello, world!", "can't won't I'LL we're", "0123456789",
            "日本語かなカナ", "苹果手机很好用", "他在Google工作了3年", "苹果iPhone手机很好用", "南京市长江大桥",
            "研究生命起源", "😀👨‍👩‍👧‍👦é e\u{301}", "a\r\nb\nc", "one…two；three;four。",
            "**bold** _italic_ foo_bar ~~gone~~ `code`", "# Head\n> Quote\n- item\n1. numbered",
            "[label](https://a.test \"title\") ![alt](image.png) [](https://fallback.test)",
            "<https://example.test/a> <http://example.test/b>", "```swift\nlet a = 1\n```tail", "~~~\ncode\n~~~",
            "| head | col |\n|---|---|\n| value | two |", "---\n***\n___\n===", "a_b_c **unterminated",
            "\u{0000}\u{001b}\u{0007}", "a\u{00A0}b\u{2003}c"]
        inputs += ["<|endoftext|>", "<|fim_prefix|>", "🇺🇸🏳️‍🌈", "漢字\u{FE0F}"]
        for ending in [".", "!", "?", ";", "。", "！", "？", "；", "…", "\n", "：", ":"] {
            inputs.append(" first" + ending + " second" + ending + ending + " tail ")
        }
        for count in [199, 200, 201] {
            inputs.append(String(repeating: "中", count: count) + "かな")
            inputs.append(String(repeating: "a", count: count) + "中文")
        }
        for wrapper in ["**", "__", "*", "_", "~~", "`", "``"] {
            inputs.append(wrapper + "a b" + wrapper)
            inputs.append("left" + wrapper + "a b" + wrapper + "right")
        }
        for left in ["a", "中", "😀", " ", "\t", "\n", "123", "'", "!"] {
            for right in ["b", "文", "é", " ", "\t", "\r\n", "4567", "'re", "?"] {
                inputs.append(left + right)
                inputs.append(left + " " + right + "  ")
            }
        }
        let records: [[String: Any]] = inputs.map { input in
            ["input": input, "plain": Senko.MarkdownStripper.plainText(input), "sentences": Senko.SentenceSplitter.split(input),
             "chinese": Senko.TextSegmenter.shared.isMajorityChinese(input), "words": Senko.TextSegmenter.shared.segment(input),
             "search": Senko.TextSegmenter.shared.segmentForSearch(input),
             "tags": Senko.TextSegmenter.shared.posTag(input).map { ["token": $0.token, "tag": $0.tag] },
             "tokens": Senko.BPETokenizer.shared.countTokens(input)]
        }
        let bytes = try JSONSerialization.data(withJSONObject: records, options: [.sortedKeys])
        XCTAssertEqual(SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(), "5cbc720107faf3ff03c394c6679df542a0a33e748f03b8afbe902fc9d5d6efef")
        let encoded = bytes.base64EncodedString()
        for (n, start) in stride(from: 0, to: encoded.count, by: 2048).enumerated() {
            let a = encoded.index(encoded.startIndex, offsetBy: start)
            let b = encoded.index(a, offsetBy: min(2048, encoded.count - start))
            print("SHARED_TEXT_CHUNK \(n) \(encoded[a..<b]) END_CHUNK")
        }
        print("SHARED_TEXT_SHA256 " + SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
        XCTAssertEqual(records.count, inputs.count)
    }
}
