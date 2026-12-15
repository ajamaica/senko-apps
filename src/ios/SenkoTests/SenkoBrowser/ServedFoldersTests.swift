import Foundation
import WebKit
import XCTest
@testable import Senko

/// Second review of the app-scheme fix: Folders pages can read. Made-up chats and files only.
@MainActor
final class ServedFoldersTests: SenkoChatPageFixture {
    func testToolOutputsAndBrowserCapturesAreNotServed() throws {
        for folder in ["offloads", "browser"] {
            let dir = SenkoPaths.session(chats[0], folder)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data("made-up".utf8).write(to: dir.appendingPathComponent("cookies.txt"))
            if case .success = SenkoURLSchemeHandler.load(URL(string: "senko://\(folder)/cookies.txt")!, sessionID: chats[0]) {
                XCTFail("\(folder) served to a page")
            }
        }
    }
}
