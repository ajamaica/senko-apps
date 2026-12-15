import XCTest
@testable import Senko

/// A chat's terminal gets the chat's id, as the agent's commands in that chat do.
final class ChatTerminalEnvironmentTests: XCTestCase {
    func testAChatsTerminalCarriesTheChatID() {
        let env = SandboxKernel.terminalEnvironment(["HOME": "/root"], sessionID: "made-up-chat")
        XCTAssertEqual(env["SENKO_CHAT_SESSION_ID"], "made-up-chat")
        XCTAssertEqual(env["TERM"], "xterm-256color")
        XCTAssertEqual(env["HOME"], "/root")
    }

    func testATerminalOutsideAChatHasNone() {
        let env = SandboxKernel.terminalEnvironment(["SENKO_CHAT_SESSION_ID": "stale"], sessionID: nil)
        XCTAssertNil(env["SENKO_CHAT_SESSION_ID"])
    }
}
