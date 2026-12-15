import XCTest
import UIKit
@testable import Senko

@MainActor
final class ChoicesBlockTests: XCTestCase {
    private func fixture(_ name: String) throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("shared/blocks/choices/fixtures/\(name)")
        return try String(contentsOf: url, encoding: .utf8)
    }

    override func setUp() {
        super.setUp()
        ChoicesLockStore.reset()
    }

    private func attachments(_ markdown: String) -> [NSTextAttachment] {
        let rendered = renderMarkdownBlocks([BlockNode](markdown: markdown))
        var found: [NSTextAttachment] = []
        rendered.enumerateAttribute(.attachment, in: NSRange(location: 0, length: rendered.length)) { v, _, _ in
            if let a = v as? NSTextAttachment { found.append(a) }
        }
        return found
    }

    func testParsesValidBlock() throws {
        let block = try XCTUnwrap(ChoicesBlock.parse(fixture("valid.json")))
        XCTAssertEqual(block.prompt, "Which flight should I book?")
        XCTAssertEqual(block.options.map(\.label), ["8:05 AM · $120", "1:30 PM · $95"])
        XCTAssertEqual(block.options.map(\.send), ["Book the 8:05 flight", "1:30 PM · $95"])
        XCTAssertFalse(block.multi)
    }

    func testParsesMultiBlock() throws {
        let block = try XCTUnwrap(ChoicesBlock.parse(fixture("multi.json")))
        XCTAssertTrue(block.multi)
        XCTAssertEqual(block.options.map(\.send), ["Umbrella", "Add sunscreen", "Jacket"])
    }

    func testCapsAndTruncates() throws {
        let block = try XCTUnwrap(ChoicesBlock.parse(fixture("too_many_options.json")))
        XCTAssertEqual(block.options.map(\.label),
                       ["Option one with a label that is far too ", "Two", "Three", "Four", "Five", "Six"])
        XCTAssertEqual(block.options[1].send, String(repeating: "x", count: 500))
        XCTAssertEqual(block.options[2].send, "Three")
        XCTAssertEqual(block.options[3].send, "Four")
        XCTAssertEqual(block.prompt, String(repeating: "P", count: 200))
        XCTAssertFalse(block.multi)
    }

    func testRejectsPartialMalformedAndOversize() throws {
        XCTAssertNil(ChoicesBlock.parse(try fixture("partial.txt")))
        XCTAssertNil(ChoicesBlock.parse(try fixture("malformed.json")))
        let oversize = try fixture("oversize.json")
        XCTAssertGreaterThan(oversize.utf8.count, ChoicesBlock.maxBytes)
        XCTAssertNil(ChoicesBlock.parse(oversize))
        XCTAssertNil(ChoicesBlock.parse("[1, 2]"))
    }

    func testTextJoinsSendValuesInOptionOrder() throws {
        let block = try XCTUnwrap(ChoicesBlock.parse(fixture("multi.json")))
        XCTAssertEqual(block.text(for: [2, 0]), "Umbrella; Jacket")
        XCTAssertEqual(block.text(for: [1, 9]), "Add sunscreen")
    }

    func testCardHeights() throws {
        XCTAssertEqual(ChoicesLayout.cardHeight(for: try XCTUnwrap(ChoicesBlock.parse(fixture("valid.json")))), 168)
        XCTAssertEqual(ChoicesLayout.cardHeight(for: try XCTUnwrap(ChoicesBlock.parse(fixture("multi.json")))), 272)
    }

    func testSingleSelectLocksOnSuccess() async throws {
        let block = try XCTUnwrap(ChoicesBlock.parse(fixture("valid.json")))
        var sent: [String] = []
        let model = ChoicesModel(block: block, storeKey: "k") { sent.append($0); return true }
        await model.tap(1)
        XCTAssertEqual(sent, ["1:30 PM · $95"])
        XCTAssertTrue(model.locked)
        XCTAssertEqual(model.selected, [1])
        XCTAssertFalse(model.sending)
        await model.tap(0)
        XCTAssertEqual(sent.count, 1, "a locked card ignores taps")
        XCTAssertEqual(ChoicesLockStore.selection(for: "k"), [1])
    }

    func testRejectedSendLeavesCardUnlocked() async throws {
        let block = try XCTUnwrap(ChoicesBlock.parse(fixture("valid.json")))
        var accept = false
        let model = ChoicesModel(block: block, storeKey: "k") { _ in accept }
        await model.tap(0)
        XCTAssertFalse(model.locked)
        XCTAssertEqual(model.selected, [])
        XCTAssertNil(ChoicesLockStore.selection(for: "k"))
        accept = true
        await model.tap(0)
        XCTAssertTrue(model.locked)
    }

    func testMultiSelectTogglesAndSendsJoined() async throws {
        let block = try XCTUnwrap(ChoicesBlock.parse(fixture("multi.json")))
        var sent: [String] = []
        let model = ChoicesModel(block: block, storeKey: "m") { sent.append($0); return true }
        await model.tap(0); await model.tap(2); await model.tap(0)
        XCTAssertEqual(model.selected, [2])
        XCTAssertTrue(sent.isEmpty, "toggling sends nothing")
        await model.tap(1)
        await model.sendSelected()
        XCTAssertEqual(sent, ["Add sunscreen; Jacket"])
        XCTAssertTrue(model.locked)
    }

    func testMultiSelectSendWithNothingSelectedDoesNothing() async throws {
        let block = try XCTUnwrap(ChoicesBlock.parse(fixture("multi.json")))
        var sent: [String] = []
        let model = ChoicesModel(block: block, storeKey: "m") { sent.append($0); return true }
        await model.sendSelected()
        XCTAssertTrue(sent.isEmpty)
        XCTAssertFalse(model.locked)
    }

    func testLockRestoredForSameCardInstanceOnly() async throws {
        let block = try XCTUnwrap(ChoicesBlock.parse(fixture("valid.json")))
        let id = UUID()
        let key = ChoicesLockStore.key(messageId: id, body: "b")
        let first = ChoicesModel(block: block, storeKey: key) { _ in true }
        await first.tap(0)
        let again = ChoicesModel(block: block, storeKey: key) { _ in true }
        XCTAssertTrue(again.locked)
        XCTAssertEqual(again.selected, [0])
        let other = ChoicesModel(block: block, storeKey: ChoicesLockStore.key(messageId: UUID(), body: "b")) { _ in true }
        XCTAssertFalse(other.locked)
    }

    func testLockStoreEvictsOldest() {
        for i in 0...ChoicesLockStore.maxEntries { ChoicesLockStore.lock("k\(i)", selection: [0]) }
        XCTAssertNil(ChoicesLockStore.selection(for: "k0"))
        XCTAssertEqual(ChoicesLockStore.selection(for: "k\(ChoicesLockStore.maxEntries)"), [0])
    }

    func testChoicesFenceRendersCard() throws {
        let body = try fixture("valid.json").trimmingCharacters(in: .whitespacesAndNewlines)
        let card = try XCTUnwrap(attachments("```choices\n\(body)\n```\n").first as? ChoicesAttachment)
        XCTAssertEqual(card.cardHeight, 168)
        XCTAssertTrue(attachments("```Choices\n\(body)\n```\n").first is ChoicesAttachment)
        let partial = try fixture("partial.txt")
        XCTAssertTrue(attachments("```choices\n\(partial)\n```\n").first is CodeBlockAttachment)
    }
}
