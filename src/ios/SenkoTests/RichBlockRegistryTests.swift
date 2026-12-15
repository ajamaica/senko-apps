import XCTest
import SwiftUI
@testable import Senko

/// Registry dispatch through the real chat markdown renderer.
@MainActor
final class RichBlockRegistryTests: XCTestCase {
    /// Test-only block: any body starting with "ok" is valid.
    private final class ProbeAttachment: HostedCardAttachment {
        override func makeContent(container: CardContainerView) -> AnyView { AnyView(Text("probe")) }
    }
    private enum ProbeRenderer: RichBlockRenderer {
        static let language = "probe"
        static let maxBytes = 64
        static func makeAttachment(body: String, context: RichBlockContext) -> HostedCardAttachment? {
            body.hasPrefix("ok") ? ProbeAttachment(language: language, cardHeight: 100) : nil
        }
    }

    private var saved: [RichBlockRenderer.Type] = []
    override func setUp() async throws { saved = RichBlockRegistry.renderers; RichBlockRegistry.renderers.append(ProbeRenderer.self) }
    override func tearDown() async throws { RichBlockRegistry.renderers = saved }

    private func attachments(_ markdown: String) -> [NSTextAttachment] {
        let rendered = renderMarkdownBlocks([BlockNode](markdown: markdown))
        var found: [NSTextAttachment] = []
        rendered.enumerateAttribute(.attachment, in: NSRange(location: 0, length: rendered.length)) { v, _, _ in
            if let a = v as? NSTextAttachment { found.append(a) }
        }
        return found
    }

    func testMapIsRegistered() {
        XCTAssertTrue(RichBlockRegistry.renderer(for: "map") == MapBlockRenderer.self)
    }

    func testUnknownLanguageHasNoRenderer() {
        XCTAssertNil(RichBlockRegistry.renderer(for: "swift"))
        XCTAssertNil(RichBlockRegistry.renderer(for: nil))
    }

    func testValidProbeRendersHostedCard() {
        let found = attachments("```probe\nok\n```\n")
        XCTAssertEqual(found.count, 1)
        XCTAssertTrue(found.first is ProbeAttachment)
    }

    func testLanguageMatchIsCaseInsensitive() {
        for lang in ["Probe", "PROBE", "probe extra-info"] {
            XCTAssertTrue(attachments("```\(lang)\nok\n```\n").first is ProbeAttachment, lang)
        }
    }

    func testInvalidBodyFallsBackToCodeBlock() {
        XCTAssertTrue(attachments("```probe\nnope\n```\n").first is CodeBlockAttachment)
    }

    func testOversizeBodyFallsBackToCodeBlock() {
        let body = "ok" + String(repeating: "x", count: 100)
        XCTAssertTrue(attachments("```probe\n\(body)\n```\n").first is CodeBlockAttachment)
    }

    func testCodeBlockIndexStableAfterRichBlock() {
        let found = attachments("```probe\nok\n```\n\n```swift\nlet a = 1\n```\n")
        let code = try? XCTUnwrap(found.last as? CodeBlockAttachment)
        XCTAssertEqual(code?.blockIndex, 1)
    }

    func testHostedCardHasFixedHeight() {
        let a = ProbeAttachment(language: "probe", cardHeight: 100)
        let r = a.attachmentBounds(for: nil, proposedLineFragment: CGRect(x: 0, y: 0, width: 320, height: 20),
                                   glyphPosition: .zero, characterIndex: 0)
        XCTAssertEqual(r.size, CGSize(width: 320, height: 100))
    }
}
