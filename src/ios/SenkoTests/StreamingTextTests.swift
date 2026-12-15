import XCTest
@testable import Senko

final class StreamingTextTests: XCTestCase {
    func testDeferredUpdatesKeepTheNewestPerBlockInArrivalOrder() {
        let m = UUID(), a = UUID(), b = UUID()
        var updates = DeferredTextUpdates()
        XCTAssertTrue(updates.isEmpty)
        updates.hold(.init(messageId: m, blockId: a, text: "1", parsedMarkdown: nil, cacheAttributedString: true))
        updates.hold(.init(messageId: m, blockId: b, text: "x", parsedMarkdown: nil, cacheAttributedString: false))
        updates.hold(.init(messageId: m, blockId: a, text: "12", parsedMarkdown: nil, cacheAttributedString: false))
        let taken = updates.takeAll()
        XCTAssertEqual(taken.map(\.text), ["12", "x"])
        XCTAssertEqual(taken.map(\.cacheAttributedString), [true, false])
        XCTAssertTrue(updates.isEmpty)
    }

    func testThinkingLevelChoice() {
        XCTAssertEqual(ThinkingLevelChoice.picked(.ultra, ceiling: .max), .max)
        XCTAssertEqual(ThinkingLevelChoice.picked(.ultra, ceiling: nil), .xhigh)
        XCTAssertEqual(ThinkingLevelChoice.picked(.off, ceiling: .low), .off)
        XCTAssertEqual(ThinkingLevelChoice.effective(.off, ceiling: .max, offered: [.high]), .off)
        XCTAssertEqual(ThinkingLevelChoice.effective(.ultra, ceiling: nil, offered: []), .xhigh)
        XCTAssertEqual(ThinkingLevelChoice.effective(.xhigh, ceiling: .max, offered: [.high, .max]), .high)
        XCTAssertEqual(ThinkingLevelChoice.effective(.low, ceiling: .max, offered: [.high, .max]), .high)
        XCTAssertEqual(ThinkingLevelChoice.effective(.ultra, ceiling: .high, offered: []), .high)
    }

    func testAutoPlayLinkFileLookup() {
        let shared = URL(fileURLWithPath: "/g/shared"), session = URL(fileURLWithPath: "/s/1")
        let present: Set<String> = ["/s/1/attachments/a b.mp3", "/g/shared/x.mp3"]
        let exists = { (url: URL) in present.contains(url.path) }
        func url(_ link: String) -> URL { AutoPlayLink.firstURL(in: "![x](\(link)?auto_play=true)")! }
        XCTAssertEqual(AutoPlayLink.file(for: url("senko://attachments/a%20b.mp3"), globalFolders: ["shared": shared], sessionFolder: session, exists: exists)?.path, "/s/1/attachments/a b.mp3")
        XCTAssertEqual(AutoPlayLink.file(for: url("senko://shared/x.mp3"), globalFolders: ["shared": shared], sessionFolder: session, exists: exists)?.path, "/g/shared/x.mp3")
        XCTAssertNil(AutoPlayLink.file(for: url("senko://attachments/a%20b.mp3"), globalFolders: [:], sessionFolder: nil, exists: exists))
        XCTAssertNil(AutoPlayLink.file(for: url("https://e.com/x.mp3"), globalFolders: [:], sessionFolder: session, exists: exists))
    }
}
