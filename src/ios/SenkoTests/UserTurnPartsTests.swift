import XCTest
@testable import Senko

/// The user-turn attachment rules (view-model PR 4c).
final class UserTurnPartsTests: XCTestCase {
    private func decide(_ policy: UserTurnParts.Policy, _ original: Int, _ final: Int, _ ext: String,
                        inlined: Int = 0, bytes: Int = 0) -> UserTurnParts.Decision {
        UserTurnParts.decide(policy, original: original, final: final, ext: ext, inlined: inlined, inlinedBytes: bytes,
                             countLimit: 20, byteLimit: 100)
    }

    func testSendPolicy() {
        XCTAssertEqual(decide(.send, 10, 10, "png"), .inline(mime: "image/png"))
        XCTAssertEqual(decide(.send, 10, 10, "heic"), .inline(mime: "image/jpeg"))
        XCTAssertEqual(decide(.send, 10, 8, "gif"), .inline(mime: "image/jpeg"))
        XCTAssertEqual(decide(.send, 10, 10, "webp", bytes: 90), .inline(mime: "image/webp"))
        XCTAssertEqual(decide(.send, 10, 11, "webp", bytes: 90), .placeholder)
        XCTAssertEqual(decide(.send, 1, 1, "png", inlined: 20), .placeholder)
    }

    func testQueuedPolicyKeepsItsQuirks() {
        XCTAssertEqual(decide(.queued, 10, 10, "png"), .inline(mime: "image/png"))
        XCTAssertEqual(decide(.queued, 10, 8, "png"), .inline(mime: "image/jpeg"))
        XCTAssertEqual(decide(.queued, 10, 8, "gif"), .inline(mime: "image/gif"))
        XCTAssertEqual(decide(.queued, 10, 8, "webp"), .inline(mime: "image/webp"))
        XCTAssertEqual(decide(.queued, 999, 999, "jpg", bytes: 999), .inline(mime: "image/jpeg"))
        XCTAssertEqual(decide(.queued, 1, 1, "png", inlined: 20), .placeholder)
    }

    func testBlocks() {
        XCTAssertNil(UserTurnParts.filesBlock([], stamped: "t"))
        XCTAssertNil(UserTurnParts.omittedImagesReminder(inlined: 3, images: 3, limit: 20))
        guard case .text(let text)? = UserTurnParts.omittedImagesReminder(inlined: 1, images: 3, limit: 20) else { return XCTFail() }
        XCTAssertTrue(text.contains("Only 1 of 3 images") && text.contains("remaining 2"))
    }

    func testKinds() {
        XCTAssertEqual(AttachmentKinds.ofPickedFile(ext: "mkv", declared: nil, sniff: { "png" }), .video)
        XCTAssertEqual(AttachmentKinds.ofPickedFile(ext: "", declared: .png, sniff: { nil }), .image)
        XCTAssertEqual(AttachmentKinds.ofPickedFile(ext: "bin", declared: nil, sniff: { "jpg" }), .image)
        XCTAssertEqual(AttachmentKinds.ofPickedFile(ext: "bin", declared: nil, sniff: { nil }), .document)
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0, 0])
        XCTAssertEqual(AttachmentKinds.ofData(png, named: "photo").name, "photo.png")
        XCTAssertEqual(AttachmentKinds.ofData(png, named: "photo.dat").name, "photo.png")
        XCTAssertEqual(AttachmentKinds.ofData(png, named: "pic.bmp").kind, .image, "sniffed")
        XCTAssertEqual(AttachmentKinds.ofData(Data("x".utf8), named: "a.heic").name, "a.heic")
        XCTAssertEqual(AttachmentKinds.ofData(Data("text".utf8), named: "notes").kind, .document)
        XCTAssertEqual(AttachmentKinds.photoExtension(given: "JPEG", data: Data()), "jpeg")
        XCTAssertEqual(AttachmentKinds.photoExtension(given: "raw", data: Data()), "bin")
        let taken: Set = ["a.txt", "a_1.txt", "b"]
        XCTAssertEqual(AttachmentKinds.uniqueName("a.txt", taken: taken.contains), "a_2.txt")
        XCTAssertEqual(AttachmentKinds.uniqueName("b", taken: taken.contains), "b_1")
        XCTAssertEqual(AttachmentKinds.uniqueName("c", taken: taken.contains), "c")
    }

    @MainActor
    func testEditCut() {
        let isBubble = AIChatViewModel.isUserBubbleEntry
        let reminder = AgentMessage(role: .user, parts: [.text("<system-reminder>x</system-reminder>")])
        let history = [reminder, AgentMessage(role: .user, parts: [.text("one")]), AgentMessage(role: .assistant, parts: [.text("a")]),
                       AgentMessage(role: .user, parts: [.text("two")]), AgentMessage(role: .assistant, parts: [.text("b")])]
        XCTAssertNil(HistoryCut.beforeEdited(remainingBubbles: 0, in: history, isBubble: isBubble))
        XCTAssertEqual(HistoryCut.beforeEdited(remainingBubbles: 1, in: history, isBubble: isBubble), 2)
        XCTAssertEqual(HistoryCut.beforeEdited(remainingBubbles: 5, in: history, isBubble: isBubble), 4)
    }
}
