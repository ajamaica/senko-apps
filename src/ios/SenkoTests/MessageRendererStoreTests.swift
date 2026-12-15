import XCTest

@testable import Senko

@MainActor
final class MessageRendererStoreTests: XCTestCase {
    func testAMessageKeepsItsRendererWhileItIsAmongTheRecentOnes() {
        var store = MessageRendererStore()
        store.limit = 3
        let streaming = UUID()
        let first = store.renderer(for: streaming, else: MarkdownNSRenderer())
        // Two other messages scroll by; the streaming one is remounted and is the most recent again.
        _ = store.renderer(for: UUID(), else: MarkdownNSRenderer())
        _ = store.renderer(for: UUID(), else: MarkdownNSRenderer())
        XCTAssertTrue(store.renderer(for: streaming, else: MarkdownNSRenderer()) === first)
        _ = store.renderer(for: UUID(), else: MarkdownNSRenderer())
        _ = store.renderer(for: UUID(), else: MarkdownNSRenderer())
        XCTAssertTrue(store.renderer(for: streaming, else: MarkdownNSRenderer()) === first, "use, not age, decides")
        XCTAssertEqual(store.count, 3)
    }

    func testTheMessageShownLongestAgoLetsGoOfItsRenderer() {
        var store = MessageRendererStore()
        store.limit = 2
        let old = UUID()
        weak var released: MarkdownNSRenderer?
        autoreleasepool {
            let renderer = MarkdownNSRenderer()
            released = renderer
            _ = store.renderer(for: old, else: renderer)
        }
        _ = store.renderer(for: UUID(), else: MarkdownNSRenderer())
        XCTAssertNotNil(released)
        _ = store.renderer(for: UUID(), else: MarkdownNSRenderer())
        XCTAssertNil(released, "its cached attachments and images go with it")
        XCTAssertEqual(store.count, 2)
    }
}
