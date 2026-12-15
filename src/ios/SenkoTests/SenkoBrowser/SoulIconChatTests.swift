import Foundation
import WebKit
import XCTest
@testable import Senko

/// Second review: the soul icon reads the calling chat's files, not the foreground chat's.
@MainActor
final class SoulIconChatTests: SenkoChatPageFixture {
    func testTheIconReadsTheCallingChatsFile() async throws {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8))
        let png = renderer.pngData { context in UIColor.red.setFill(); context.fill(CGRect(x: 0, y: 0, width: 8, height: 8)) }
        try png.write(to: SenkoPaths.session(chats[1], "workspace").appendingPathComponent("icon.png"))
        AIChatViewModel.activeSessionId = chats[0] // another chat in the foreground
        let uri = try await SoulIconSource.resolveToDataURI("senko://workspace/icon.png", sessionID: chats[1])
        XCTAssertTrue(uri.hasPrefix("data:image/"))
        do {
            _ = try await SoulIconSource.resolveToDataURI("senko://workspace/icon.png", sessionID: chats[0])
            XCTFail("the foreground chat's folder is not the caller's")
        } catch {}
    }
}
