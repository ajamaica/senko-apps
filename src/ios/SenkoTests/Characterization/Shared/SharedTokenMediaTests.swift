import XCTest
import UIKit
import CryptoKit
@testable import Senko

@MainActor final class SharedTokenMediaTests: XCTestCase {
    func testImageAndContentPartTokenEstimates() throws {
        var records: [[String: Any]] = []
        var images: [Data] = [Data(), Data("not an image".utf8)]
        for (width, height, scale) in [(1, 1, 1), (32, 32, 1), (33, 33, 1), (256, 256, 1),
                                     (320, 320, 1), (512, 512, 1), (2048, 64, 1), (2049, 65, 1),
                                     (4000, 32, 1), (32, 4000, 1), (1024, 1024, 2)] {
            let format = UIGraphicsImageRendererFormat(); format.scale = CGFloat(scale)
            let renderer = UIGraphicsImageRenderer(size: CGSize(width: CGFloat(width), height: CGFloat(height)), format: format)
            let image = renderer.image { context in
                UIColor.blue.setFill(); context.fill(CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
            }
            images.append(try XCTUnwrap(image.pngData()))
        }
        for (index, data) in images.enumerated() {
            let count = Senko.BPETokenizer.shared.countImageTokens(data)
            let part = Senko.BPETokenizer.shared.countPartTokens(.imageData(data: data, mimeType: "image/png"))
            let result = Senko.BPETokenizer.shared.countPartTokens(.toolResult(id: "fixture", name: "read_image", content: "image result", isError: false, imageData: data, imageMimeType: "image/png"))
            records.append(["case": "image-\(index)", "image": count, "part": part, "result": result,
                            "sha256": SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()])
        }
        let parts: [(String, AgentContentPart)] = [
            ("empty", .text("")), ("text", .text("hello world")),
            ("tool-empty", .toolUse(id: "unused-id", name: "test", input: [:])),
            ("tool-string", .toolUse(id: "unused-id", name: "shell_execute", input: ["command": "echo hello"])),
            ("tool-array", .toolUse(id: "unused-id", name: "test", input: ["values": [1, 2, 3]])),
            ("tool-bool", .toolUse(id: "unused-id", name: "test", input: ["enabled": true])),
            ("tool-null", .toolUse(id: "unused-id", name: "test", input: ["value": NSNull()])),
            ("tool-url", .toolUse(id: "unused-id", name: "test", input: ["url": "https://example.test/a/b"])),
            ("tool-unicode", .toolUse(id: "unused-id", name: "test", input: ["text": "日本語😀"])),
            ("tool-escapes", .toolUse(id: "unused-id", name: "test", input: ["text": "a\nb\tc"])),
            ("result", .toolResult(id: "unused-id", name: "test", content: "result", isError: false)),
            ("error", .toolResult(id: "unused-id", name: "test", content: "result", isError: true)),
        ]
        for (name, part) in parts { records.append(["case": name, "count": Senko.BPETokenizer.shared.countPartTokens(part)]) }
        let bytes = try JSONSerialization.data(withJSONObject: records, options: [.sortedKeys])
        XCTAssertEqual(SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(), "bd3d9b2bfb7f3fd39b0c29615caa8f1f741c2c9a16c344a093593bf6377d3f35")
        let encoded = bytes.base64EncodedString()
        for (n, start) in stride(from: 0, to: encoded.count, by: 2048).enumerated() {
            let a = encoded.index(encoded.startIndex, offsetBy: start)
            let b = encoded.index(a, offsetBy: min(2048, encoded.count - start))
            print("TOKEN_MEDIA_CHUNK \(n) \(encoded[a..<b]) END_CHUNK")
        }
        print("TOKEN_MEDIA_SHA256 " + SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
        XCTAssertEqual(records.count, 25)
    }
}
