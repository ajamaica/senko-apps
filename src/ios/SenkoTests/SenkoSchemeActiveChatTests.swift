import XCTest
@testable import Senko

/// senko:// serves the file of the chat a web view belongs to when another chat has the same relative path
/// (it used to follow the globally active chat).
final class SenkoSchemeActiveChatTests: XCTestCase {
    func testTheWebViewsChatWinsOverAnotherChatWithTheSamePath() throws {
        let fm = FileManager.default
        let token = "scheme-active-" + UUID().uuidString
        let chats = ["a", "b"].map { token + "-" + $0 }
        let saved = AIChatViewModel.activeSessionId
        defer {
            AIChatViewModel.activeSessionId = saved
            for chat in chats {
                try? fm.removeItem(at: SenkoPaths.sessionsRoot.appendingPathComponent(chat, isDirectory: true))
            }
        }
        for chat in chats {
            let folder = SenkoPaths.session(chat, "workspace").appendingPathComponent(token, isDirectory: true)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(chat.utf8).write(to: folder.appendingPathComponent("index.html"))
        }
        let url = try XCTUnwrap(URL(string: "senko://workspace/\(token)/index.html"))
        for chat in chats {
            AIChatViewModel.activeSessionId = chats.first { $0 != chat }
            guard case .success(let payload) = SenkoURLSchemeHandler.load(url, sessionID: chat) else {
                return XCTFail("the file exists in chat \(chat)")
            }
            XCTAssertEqual(String(decoding: payload.0, as: UTF8.self), chat)
            XCTAssertEqual(payload.1, "text/html")
            XCTAssertEqual(payload.2, "utf-8")
        }
    }
}
