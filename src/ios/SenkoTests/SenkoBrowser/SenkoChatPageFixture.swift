import Foundation
import WebKit
import XCTest
@testable import Senko

/// Two made-up chats with a few files, and helpers to host a web view. No tests of its own.
@MainActor
class SenkoChatPageFixture: XCTestCase {
    var chats: [String] = []
    var savedActive: String?

    override func setUp() async throws {
        try await super.setUp()
        savedActive = AIChatViewModel.activeSessionId
        let token = UUID().uuidString.lowercased()
        chats = ["confine-a-" + token, "confine-b-" + token]
        for chat in chats {
            let site = SenkoPaths.session(chat, "workspace").appendingPathComponent("site", isDirectory: true)
            try FileManager.default.createDirectory(at: site, withIntermediateDirectories: true)
        }
        let a = site(0), b = SenkoPaths.session(chats[1], "workspace")
        try Data("own page".utf8).write(to: a.appendingPathComponent("page.html"))
        try Data(#"{"ok":true}"#.utf8).write(to: a.appendingPathComponent("data.json"))
        try Data("made-up secret of chat b".utf8).write(to: b.appendingPathComponent("secret.txt"))
        try FileManager.default.createSymbolicLink(at: a.appendingPathComponent("link.txt"),
                                                   withDestinationURL: b.appendingPathComponent("secret.txt"))
        AIChatViewModel.activeSessionId = chats[0]
    }

    override func tearDown() async throws {
        AIChatViewModel.activeSessionId = savedActive
        for chat in chats { try? FileManager.default.removeItem(at: SenkoPaths.sessionsRoot.appendingPathComponent(chat, isDirectory: true)) }
    }

    func site(_ index: Int) -> URL { SenkoPaths.session(chats[index], "workspace").appendingPathComponent("site", isDirectory: true) }

    final func host(_ webView: WKWebView) async throws -> () -> Void {
        var scene: UIWindowScene?
        for _ in 0..<100 {
            scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            if scene != nil { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        let window = UIWindow(windowScene: try XCTUnwrap(scene))
        let controller = UIViewController()
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.view.addSubview(webView)
        webView.frame = controller.view.bounds
        return { webView.removeFromSuperview(); window.isHidden = true }
    }

    final func value(_ webView: WKWebView, _ script: String, until done: @escaping (String) -> Bool) async -> String {
        var last = ""
        for _ in 0..<80 {
            last = ((try? await webView.evaluateJavaScript(script)) as? String) ?? ""
            if done(last) { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return last
    }
}
