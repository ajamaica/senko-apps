import UIKit
import XCTest
@testable import Senko

/// Characterisation of the message list's planning helpers and height
/// estimates, recorded on the code before the chat-core PR 7 rewrite: the
/// markdown heuristic, per-item estimates, user-bubble and attributed-string
/// measurement, content keys and the "still growing" message rule.
@MainActor
final class MessageListEstimatorCharacterisationTests: XCTestCase {

    static let corpus: [(String, String)] = [
        ("empty", ""),
        ("short", "Hi"),
        ("line", "A single line of ordinary prose that is long enough to wrap at least once on a phone."),
        ("paras", "First paragraph.\n\nSecond paragraph with a little more text in it.\n\nThird."),
        ("blank-lines", "a\n\n\n\nb"),
        ("code", "Intro\n```swift\nlet a = 1\nlet b = 2\nprint(a + b)\n```\nOutro"),
        ("code-unclosed", "```\nnever closed\nstill code"),
        ("code-empty", "```\n```"),
        ("table", "| a | b |\n|---|---|\n| 1 | 2 |\n| 3 | 4 |\nafter"),
        ("table-one", "| only |"),
        ("rules", "above\n---\nmiddle\n***\nbelow\n___"),
        ("image", "![alt](https://example.com/never-loaded.png)\ncaption"),
        ("image-bad", "![alt](no-close-paren"),
        ("math", "Before\n$$\nx^2 + y^2\n$$\nAfter"),
        ("math-open", "$$\nunterminated"),
        ("cjk", String(repeating: "中文内容测试", count: 30)),
        ("indent", "   indented line\n\t tabbed"),
        ("long", String(repeating: "word ", count: 600)),
    ]

    func testMarkdownHeuristic() {
        var out: [String] = []
        for (name, s) in Self.corpus {
            let row = [320.0, 390.0, 744.0, 1180.0].map { w in
                MLGolden.f(MLAdapter.estimateTextBlockHeight(s, width: CGFloat(w), scale: 16, lineHeight: 22.4))
            }
            out.append("\(name): \(row.joined(separator: " "))")
        }
        out.append("scale20: \(MLGolden.f(MLAdapter.estimateTextBlockHeight(Self.corpus[3].1, width: 390, scale: 20, lineHeight: 28)))")
        MLGolden.check("estimatorMarkdown", out.joined(separator: "\n"), MLGoldens.estimatorMarkdown)
    }

    func testItemEstimates() {
        let names = MLNames()
        let u1 = MLFixture.user("Short question")
        let u2 = MLFixture.user(String(repeating: "A longer question that wraps. ", count: 12))
        let u3 = MLFixture.user("")
        u3.attachments = (0..<7).map { AttachmentMeta(path: "/var/senko/a\($0).png", size: 10, modified: .distantPast) }
        let u4 = MLFixture.user("Queued one", queued: true)
        let u5 = MLFixture.user("with files <user-attached-files>/a.png</user-attached-files> tail")
        let divider = ChatMessage(role: .compactDivider, content: "")
        let info = ChatMessage(role: .systemInfo, content: "note")
        let thinkingCollapsed = AssistantBlock(kind: .thinking, content: "thinking about it")
        let thinkingOpen = AssistantBlock(kind: .thinking, content: "line one\nline two is a little longer than the first\n" + String(repeating: "x", count: 400))
        thinkingOpen.isThinkingExpanded = true
        let thinkingOpenEmpty = AssistantBlock(kind: .thinking, content: "")
        thinkingOpenEmpty.isThinkingExpanded = true
        let attributed = MLFixture.text("rendered")
        attributed.cachedAttributedString = NSAttributedString(
            string: String(repeating: "Rendered markdown text. ", count: 20),
            attributes: [.font: UIFont.systemFont(ofSize: 16)])
        let blocks: [AssistantBlock] = [
            MLFixture.text(""), MLFixture.text("streaming text so far"), attributed,
            thinkingCollapsed, thinkingOpen, thinkingOpenEmpty,
            AssistantBlock(kind: .readImageTool(path: "/a.png"), content: "", toolStatus: .success),
            AssistantBlock(kind: .info, content: "one\ntwo\nthree"),
            MLFixture.shell("ls"),
            AssistantBlock(kind: .fileEditTool(path: "/x"), content: "", toolStatus: .running),
        ]
        let a = MLFixture.assistant(blocks)
        let messages = [u1, u2, u3, u4, u5, divider, info, a]
        names.register(messages)
        var items: [MessageListItem] = messages.filter { $0.role != .assistant }.map { .wholeMessage($0.id) }
        items.append(.wholeMessage(a.id))
        items.append(.assistantHeader(a.id))
        items += a.blocks.map { .assistantBlock(a.id, $0.id) }
        items.append(.assistantFooter(a.id))
        items.append(.assistantBlock(a.id, UUID()))
        items.append(.wholeMessage(UUID()))
        var out: [String] = []
        for item in items {
            let row = [390.0, 744.0].map { w in MLGolden.f(MLAdapter.estimateItemHeight(item, messages: messages, width: CGFloat(w))) }
            out.append("\(names.item(item)): \(row.joined(separator: " "))")
        }
        MLGolden.check("estimatorItems", out.joined(separator: "\n"), MLGoldens.estimatorItems)
    }

    func testUserBubbleMeasure() {
        var out: [String] = []
        let cases: [(String, ChatMessage)] = [
            ("short", MLFixture.user("Hello")),
            ("wrap", MLFixture.user(String(repeating: "wrapping words ", count: 20))),
            ("newlines", MLFixture.user("one\ntwo\nthree\n\nfive")),
            ("queued", MLFixture.user(String(repeating: "wrapping words ", count: 20), queued: true)),
            ("cjk", MLFixture.user(String(repeating: "长消息", count: 40))),
            ("tagOnly", MLFixture.user("<user-attached-files>/a.png</user-attached-files>")),
            ("tagUnclosed", MLFixture.user("lead <user-attached-files>/a.png")),
            ("empty", MLFixture.user("")),
        ]
        let withFiles = MLFixture.user("caption")
        withFiles.attachments = (0..<5).map { AttachmentMeta(path: "/var/senko/p\($0).jpg", size: 1, modified: .distantPast) }
        let emptyWithFiles = MLFixture.user("")
        emptyWithFiles.attachments = (0..<2).map { AttachmentMeta(path: "/var/senko/q\($0).jpg", size: 1, modified: .distantPast) }
        for (name, m) in cases + [("files", withFiles), ("filesOnly", emptyWithFiles)] {
            let row = [320.0, 390.0, 744.0].map { w in MLAdapter.measureUserBubbleHeight(m, width: CGFloat(w)).map(MLGolden.f) ?? "nil" }
            out.append("\(name): \(row.joined(separator: " "))")
        }
        MLGolden.check("estimatorUserBubble", out.joined(separator: "\n"), MLGoldens.estimatorUserBubble)
    }

    func testAttributedStringMeasure() {
        let font = UIFont.systemFont(ofSize: 16)
        let short = NSAttributedString(string: "Short.", attributes: [.font: font])
        let wrap = NSAttributedString(string: String(repeating: "Some wrapping prose. ", count: 30), attributes: [.font: font])
        let huge = NSAttributedString(string: String(repeating: "Very long reply text line.\n", count: 400), attributes: [.font: font])
        var out: [String] = []
        for (name, s) in [("short", short), ("wrap", wrap), ("huge", huge)] {
            let row = [200.0, 358.0, 700.0].map { w in MLGolden.f(MLAdapter.measureAttributedStringHeight(s, width: CGFloat(w))) }
            out.append("\(name) len=\(s.length): \(row.joined(separator: " "))")
        }
        MLGolden.check("estimatorAttributed", out.joined(separator: "\n"), MLGoldens.estimatorAttributed)
    }

    static func displayKey(_ key: String) -> String {
        guard let colon = key.firstIndex(of: ":") else { return key }
        return key.replacingCharacters(in: colon...colon, with: "|")
    }

    func testKeysOwnershipAndLiveMessages() {
        let names = MLNames()
        let u = MLFixture.user("hello")
        u.attachments = [AttachmentMeta(path: "/var/senko/x.png", size: 1, modified: .distantPast)]
        let early = MLFixture.assistant([MLFixture.text("early"), MLFixture.shell("make", .running)])
        let mid = MLFixture.assistant([MLFixture.text("mid"), MLFixture.shell("ls", .streaming(bytes: 4))])
        let done = MLFixture.assistant([MLFixture.text("done"), MLFixture.shell("pwd", .failed(message: "x"))])
        let lastA = MLFixture.assistant([MLFixture.text("latest reply")])
        let tailUser = MLFixture.user("follow-up")
        var out: [String] = []
        let sets: [(String, [ChatMessage])] = [
            ("assistant-last", [u, early, mid, done, lastA]),
            ("user-last", [u, early, mid, done, lastA, tailUser]),
            ("empty", []),
        ]
        for (label, msgs) in sets {
            names.register(msgs)
            for p in [false, true] {
                let ids = MLAdapter.liveIds(msgs, isProcessing: p).map { names.name($0) }.sorted()
                out.append("live \(label) processing=\(p): \(ids.joined(separator: ","))")
            }
        }
        let msgs = [u, early, lastA]
        let items: [MessageListItem] = [.wholeMessage(u.id), .assistantHeader(early.id),
                                        .assistantBlock(early.id, early.blocks[0].id), .assistantBlock(early.id, early.blocks[1].id),
                                        .assistantFooter(early.id), .assistantBlock(lastA.id, UUID()), .wholeMessage(UUID())]
        for item in items {
            // Shown as "kind|…" (the raw "w:" prefix reads as a WordprocessingML
            // name to the no-ooxml check); the same rewrite was applied to the
            // recorded golden.
            let key = Self.displayKey(names.redact(MLAdapter.contentKey(item, messages: msgs)))
            let owner = MLAdapter.owner(item).map { names.name($0) } ?? "nil"
            let belongsEarly = MLAdapter.belongs(item, to: early.id)
            out.append("\(names.item(item)) key=\(key) owner=\(owner) inEarly=\(belongsEarly)")
        }
        MLGolden.check("estimatorKeys", out.joined(separator: "\n"), MLGoldens.estimatorKeys)
    }
}
