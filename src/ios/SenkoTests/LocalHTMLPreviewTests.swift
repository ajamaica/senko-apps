import XCTest
import WebKit
@testable import Senko

final class LocalHTMLPreviewTests: XCTestCase {
    @MainActor
    func testLocalPreviewLoadsSiblingScriptAndRunsInteraction() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("game + #.html")
        try "<html><meta name='viewport' content='width=device-width'><body><button id='play'>Start</button><script src='game.js'></script></body></html>".write(to: file, atomically: true, encoding: .utf8)
        try "document.querySelector('#play').onclick=()=>document.body.dataset.playing='yes';window.ready='yes';".write(to: directory.appendingPathComponent("game.js"), atomically: true, encoding: .utf8)
        let holder = WebViewHolder(url: file, localFile: true)
        let scene = try await connectedWindowScene()
        let window = UIWindow(windowScene: scene)
        let controller = UIViewController()
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.view.addSubview(holder.webView)
        holder.webView.frame = controller.view.bounds
        defer { holder.webView.removeFromSuperview(); window.isHidden = true }
        holder.startIfNeeded()
        var ready = false
        for _ in 0..<100 {
            if (try? await holder.webView.evaluateJavaScript("window.ready")) as? String == "yes" { ready = true; break }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(ready, "Local HTML should load and execute its sibling script")
        let result = try await holder.webView.evaluateJavaScript("document.querySelector('#play').click();document.body.dataset.playing")
        XCTAssertEqual(result as? String, "yes")
    }

    /// The test host's window scene connects shortly after launch; on a freshly created
    /// simulator (CI) the test can start before it does.
    @MainActor
    private func connectedWindowScene() async throws -> UIWindowScene {
        for _ in 0..<100 {
            if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first { return scene }
            try await Task.sleep(for: .milliseconds(100))
        }
        return try XCTUnwrap(nil as UIWindowScene?, "No window scene connected within 10 s")
    }
}
