import XCTest
@testable import Senko

/// The chat screen's presentation state and small helpers (chat-core PR 8).
@MainActor
final class ChatScreenModelTests: XCTestCase {
    func testAttachmentSourceHandsOverAfterTheSheet() {
        var sheets = ChatPresentation()
        sheets.attachmentMenu = true
        XCTAssertTrue(sheets.blocksComposerFocus)
        sheets.choose(.photos)
        XCTAssertFalse(sheets.attachmentMenu)
        XCTAssertFalse(sheets.photoPicker)
        sheets.openPendingSource()
        XCTAssertTrue(sheets.photoPicker)
        XCTAssertNil(sheets.pendingSource)
        sheets.openPendingSource()
        XCTAssertFalse(sheets.camera || sheets.documentPicker)
        var files = ChatPresentation()
        files.choose(.files)
        files.openPendingSource()
        XCTAssertTrue(files.documentPicker)
        var camera = ChatPresentation()
        camera.choose(.camera)
        camera.openPendingSource()
        XCTAssertTrue(camera.camera)
    }

    func testWhatBlocksComposerFocus() {
        for keyPath: WritableKeyPath<ChatPresentation, Bool> in [\.attachmentMenu, \.fileBrowser, \.browser, \.terminal, \.camera,
                                                                 \.photoPicker, \.documentPicker, \.modelPicker] {
            var sheets = ChatPresentation()
            sheets[keyPath: keyPath] = true
            XCTAssertTrue(sheets.blocksComposerFocus)
        }
        for keyPath: WritableKeyPath<ChatPresentation, Bool> in [\.tokenUsage, \.moveDraft, \.sessionSkills, \.downloadsPanel,
                                                                 \.clearChatConfirm, \.subscriptionPlans] {
            var sheets = ChatPresentation()
            sheets[keyPath: keyPath] = true
            XCTAssertFalse(sheets.blocksComposerFocus)
        }
    }

    func testPreviewKindsLandInTheirSlot() {
        let url = URL(fileURLWithPath: "/tmp/f")
        let slots: [(ChatFilePreview, KeyPath<ChatPreviews, URL?>)] = [
            (.image, \.image), (.video, \.video), (.audio, \.audio), (.markdown, \.markdown), (.text, \.text),
            (.html, \.html), (.document, \.document), (.share, \.share),
        ]
        for (kind, slot) in slots {
            var previews = ChatPreviews()
            previews.show(kind, url)
            XCTAssertEqual(previews[keyPath: slot], url, "\(kind)")
        }
    }

    func testSearchHighlightRanges() {
        let text = "Pack, pack AND PACK"
        let ranges = SearchHighlight.ranges(of: "pack", in: text)
        XCTAssertEqual(ranges.map { String(text[$0]) }, ["Pack", "pack", "PACK"])
        XCTAssertTrue(SearchHighlight.ranges(of: "zzz", in: text).isEmpty)
    }

    /// [pinned, not fixed] The highlighter finds matches in the lowercased
    /// title and applies those indices to the original. When lowercasing
    /// changes a character's length ("İ" → "i̇") the indices drift, here past
    /// the end of the title, so drawing the highlight would trap. Reachable
    /// from "Move to…" search over such a title (unchanged by PR 8).
    func testSearchHighlightIndicesDriftAfterLengthChangingLowercase() {
        let title = "İstanbul is"
        let ranges = SearchHighlight.ranges(of: "is", in: title)
        XCTAssertEqual(ranges.count, 1)
        XCTAssertGreaterThan(ranges[0].upperBound, title.endIndex)
    }

    func testSessionAge() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_700_000_000) // a Tuesday, 22:13 UTC
        func age(_ seconds: TimeInterval) -> String { SessionAge.label(for: now.addingTimeInterval(-seconds), now: now, calendar: calendar) }
        XCTAssertEqual(age(30), AppLocalized("Just now"))
        XCTAssertEqual(age(5 * 60 + 9), "5 min ago")
        XCTAssertEqual(age(3 * 3600 + 1), "3 hr ago")
        XCTAssertEqual(age(26 * 3600), AppLocalized("Yesterday"))
        let fourDays = age(4 * 86400)
        XCTAssertFalse(fourDays.contains("/"))
        XCTAssertTrue(age(30 * 86400).contains("/"))
    }

    func testTokenCounts() {
        XCTAssertEqual(TokenCount.short(999), "999")
        XCTAssertEqual(TokenCount.short(12_345), "12.3K")
        XCTAssertEqual(TokenCount.short(2_500_000), "2.5M")
        XCTAssertNil(TokenCount.cacheHitRate(read: 0, totalInput: 10))
        XCTAssertNil(TokenCount.cacheHitRate(read: 5, totalInput: 0))
        XCTAssertEqual(TokenCount.cacheHitRate(read: 1, totalInput: 3), "33.3%")
        XCTAssertEqual(TokenCount.speed(0), "—")
        XCTAssertEqual(TokenCount.speed(12.34), "12.3 tok/s")
    }

    func testProviderExportDetection() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("chat8-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func write(_ name: String, _ object: Any) throws -> URL {
            let url = dir.appendingPathComponent(name)
            try JSONSerialization.data(withJSONObject: object).write(to: url)
            return url
        }
        let type = ProviderType.allCases.first!.rawValue
        let good = try write("p.json", ["providerType": type, "credentialType": "apiKey", "models": []])
        XCTAssertNotNil(AIChatView.providerExportJSON(at: good))
        XCTAssertNil(AIChatView.providerExportJSON(at: try write("p.txt", ["providerType": type, "credentialType": "apiKey", "models": []])))
        XCTAssertNil(AIChatView.providerExportJSON(at: try write("bad.json", ["providerType": "nope", "credentialType": "apiKey", "models": []])))
        XCTAssertNil(AIChatView.providerExportJSON(at: try write("nomodels.json", ["providerType": type, "credentialType": "apiKey"])))
        XCTAssertNil(AIChatView.providerExportJSON(at: try write("cred.json", ["providerType": type, "credentialType": 1, "models": []])))
    }

    func testVoiceCorrectionContextUsesReplyProse() {
        let messages = [
            ChatMessage(role: .user, content: "Book Kyoto ryokan"),
            ChatMessage(role: .assistant, content: "stale fragment", blocks: [
                AssistantBlock(kind: .thinking, content: "hidden"),
                AssistantBlock(kind: .text, content: "Ryokan Hiiragiya is lovely."),
            ]),
            ChatMessage(role: .systemInfo, content: "UI copy that must not leak"),
        ]
        let context: Senko.ConversationContext = voiceCorrectionContext(from: messages)
        let expected: Senko.ConversationContext = Senko.CorrectionContextBuilder.build(messages: [
            Senko.CorrectionSourceMessage(role: .user, text: "Book Kyoto ryokan"),
            Senko.CorrectionSourceMessage(role: .assistant, text: "Ryokan Hiiragiya is lovely."),
        ])
        XCTAssertTrue(context == expected)
    }
}
