import WebKit
import XCTest
@testable import Senko

/// A page a record opened cannot raise the print sheet, the camera, the
/// microphone or a location prompt. Loaded from a string on a made-up origin.
@MainActor
final class PrivatePageGuardTests: XCTestCase {
    private let page = URL(string: "https://stub.example/")!

    private func evaluate(_ holder: WebViewHolder, _ script: String) async throws -> Any? {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 200, height: 200))
        holder.webView.frame = window.bounds
        window.addSubview(holder.webView)
        window.isHidden = false
        defer { window.isHidden = true; holder.webView.removeFromSuperview() }
        holder.webView.loadHTMLString("<html><body>made-up</body></html>", baseURL: page)
        for _ in 0..<100 where holder.webView.isLoading || holder.webView.url == nil { try await Task.sleep(for: .milliseconds(50)) }
        try await Task.sleep(for: .milliseconds(200))
        return try await holder.webView.evaluateJavaScript(script)
    }

    func testAPrivatePageHasNoPrintBridgeAndRefusesMedia() {
        let bridge = BrowserUseManager.printBridgeScript().source
        let recorded = WebViewHolder(url: page, localFile: false, privateData: true)
        XCTAssertFalse(recorded.webView.configuration.userContentController.userScripts.contains { $0.source == bridge })
        XCTAssertTrue(recorded.webView.uiDelegate is PrivatePageGuard)
        XCTAssertEqual(PrivatePageGuard.mediaDecision, .deny)
        let tapped = WebViewHolder(url: page, localFile: false)
        XCTAssertTrue(tapped.webView.configuration.userContentController.userScripts.contains { $0.source == bridge },
                      "a tapped page keeps its print bridge")
    }

    func testAPrivatePageSeesNoLocationAndItsPrintDoesNothing() async throws {
        let recorded = WebViewHolder(url: page, localFile: false, privateData: true)
        let seen = try await evaluate(recorded, "typeof navigator.geolocation + ',' + String(window.print).includes('postMessage')")
        XCTAssertEqual(seen as? String, "undefined,false")
        let tapped = WebViewHolder(url: page, localFile: false)
        let control = try await evaluate(tapped, "typeof navigator.geolocation")
        XCTAssertEqual(control as? String, "object", "control: a tapped page has the API")
    }

    /// A fresh frame's window, reached through its element, sees no location API either.
    func testAFreshFrameOfAPrivatePageSeesNoLocation() async throws {
        let recorded = WebViewHolder(url: page, localFile: false, privateData: true)
        let script = """
            (function () { var f = document.createElement('iframe'); document.body.appendChild(f);
              return typeof f.contentWindow.navigator.geolocation + ',' + typeof f.contentDocument.defaultView.navigator.geolocation; })()
            """
        let seen = try await evaluate(recorded, script)
        XCTAssertEqual(seen as? String, "undefined,undefined")
        let tapped = WebViewHolder(url: page, localFile: false)
        let control = try await evaluate(tapped, script)
        XCTAssertEqual(control as? String, "object,object", "control: a tapped page's frame has the API")
    }

    func testPrivatePagesCannotGoFullScreenAndChatPagesSeeNoLocation() {
        XCTAssertFalse(WebViewHolder(url: page, localFile: false, privateData: true).webView.configuration.preferences.isElementFullscreenEnabled)
        XCTAssertTrue(WebViewHolder(url: page, localFile: false).webView.configuration.preferences.isElementFullscreenEnabled)
        let location = PrivatePageGuard.locationScript.source
        let chat = WebViewHolder(url: FileManager.default.temporaryDirectory.appendingPathComponent("made-up.html"), localFile: true)
        XCTAssertTrue(chat.webView.configuration.userContentController.userScripts.contains { $0.source == location })
        XCTAssertFalse(WebViewHolder(url: page, localFile: false).webView.configuration.userContentController.userScripts
            .contains { $0.source == location }, "a tapped web page keeps the API")
    }
}
