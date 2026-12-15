import Foundation
import WebKit
import XCTest
@testable import Senko

/// What a web view can read through the app's `senko://` scheme: only the
/// files of the chat it belongs to (and the shared folder), never anything
/// above them, another chat's, or through a link. Made-up files in made-up
/// chats only.
@MainActor
final class SenkoSchemeConfinementTests: SenkoChatPageFixture {
    private var refusedAddresses: [String] {
        let b = chats[1]
        return [
            "senko://workspace/..%2F..%2F\(b)%2Fworkspace%2Fsecret.txt",
            "senko://workspace/site/..%2F..%2F..%2F\(b)%2Fworkspace%2Fsecret.txt",
            "senko://workspace/%2E%2E/%2E%2E/\(b)/workspace/secret.txt",
            "senko://workspace/%252e%252e%252f%252e%252e%252f\(b)%252fworkspace%252fsecret.txt",
            "senko://workspace/secret.txt", // chat b's file by its relative name
            "senko://workspace/site/link.txt", // a link into chat b
            "senko://workspace/site", // a folder
        ]
    }

    func testTraversalOtherChatsAndLinksAreRefused() {
        for address in refusedAddresses {
            let url = URL(string: address)!
            if case .success(let payload) = SenkoURLSchemeHandler.load(url, sessionID: chats[0]) {
                XCTFail("\(address) served: \(String(decoding: payload.0, as: UTF8.self))")
            }
        }
    }

    func testTheChatsOwnFilesAreServed() {
        guard case .success(let payload) = SenkoURLSchemeHandler.load(URL(string: "senko://workspace/site/data.json")!, sessionID: chats[0]) else {
            return XCTFail("own file")
        }
        XCTAssertEqual(String(decoding: payload.0, as: UTF8.self), #"{"ok":true}"#)
        XCTAssertEqual(payload.1, "application/json")
    }

    /// A handler reads for the chat it was made for, whatever chat is active.
    func testAHandlerIsBoundToItsChat() {
        let url = URL(string: "senko://workspace/secret.txt")!
        guard case .success(let payload) = SenkoURLSchemeHandler.load(url, sessionID: chats[1]) else { return XCTFail("chat b's own file") }
        XCTAssertEqual(String(decoding: payload.0, as: UTF8.self), "made-up secret of chat b")
        if case .success = SenkoURLSchemeHandler.load(url, sessionID: chats[0]) { XCTFail("chat a's handler reads chat b") }
        if case .success = SenkoURLSchemeHandler.load(url, sessionID: nil) { XCTFail("no chat, no chat files") }
        for folder in ["memory", "skills", "mounts"] {
            if case .success = SenkoURLSchemeHandler.load(URL(string: "senko://\(folder)/x")!, sessionID: chats[0]) { XCTFail(folder) }
        }
        XCTAssertEqual(SenkoWebResource.owningChat(of: site(0).appendingPathComponent("page.html")), chats[0])
        XCTAssertNil(SenkoWebResource.owningChat(of: FileManager.default.temporaryDirectory.appendingPathComponent("x.html")))
    }
}
