import Foundation
import WebKit
import XCTest
@testable import Senko

/// Web content in the browser never reaches the app's scheme.
@MainActor
final class BrowserSchemeBoundaryTests: SenkoChatPageFixture {
    /// A page with a web origin cannot send the top frame to the app's
    /// scheme, nor load anything from it.
    func testAWebPageCannotReachTheAppsScheme() async throws {
        let manager = BrowserUseManager()
        manager.sessionIdProvider = { [chats] in chats[0] }
        let release = try await host(manager.webView)
        defer { release() }
        let page = """
        <html><body><img id="probe" src="senko://workspace/site/data.json"
          onload="window.probe='loaded'" onerror="window.probe='refused'">
        <script>setTimeout(() => { location.href = 'senko://workspace/site/page.html'; }, 300);</script></body></html>
        """
        manager.webView.loadHTMLString(page, baseURL: URL(string: "https://page.example/")!)
        let probe = await value(manager.webView, "window.probe || ''") { !$0.isEmpty }
        XCTAssertNotEqual(probe, "loaded", "no senko:// resource for a web page")
        try await Task.sleep(for: .milliseconds(1500))
        XCTAssertNotEqual(manager.webView.url?.scheme, "senko", "a web page cannot navigate to senko://")
    }

    /// The app may still open a chat page in the browser (the navigate tool).
    func testTheAppCanOpenAChatPage() async throws {
        let manager = BrowserUseManager()
        manager.sessionIdProvider = { [chats] in chats[0] }
        let release = try await host(manager.webView)
        defer { release() }
        manager.loadURL("senko://workspace/site/page.html")
        let text = await value(manager.webView, "document.body ? document.body.innerText : ''") { $0.contains("own page") }
        XCTAssertTrue(text.contains("own page"), text)
    }

    func testTheSenkoNavigationRule() {
        let page = URL(string: "senko://workspace/site/page.html")!
        XCTAssertTrue(BrowserUseManager.allowsSenkoNavigation(to: page, appTarget: page, isMainFrame: true, sourceProtocol: "https"))
        XCTAssertFalse(BrowserUseManager.allowsSenkoNavigation(to: page, appTarget: page, isMainFrame: false, sourceProtocol: "https"),
                       "an iframe is never the app's own load")
        XCTAssertFalse(BrowserUseManager.allowsSenkoNavigation(to: page, appTarget: nil, isMainFrame: true, sourceProtocol: "https"))
        XCTAssertFalse(BrowserUseManager.allowsSenkoNavigation(to: page, appTarget: URL(string: "https://a.example")!, isMainFrame: true,
                                                               sourceProtocol: "https"), "a redirect from the app's web load")
        XCTAssertTrue(BrowserUseManager.allowsSenkoNavigation(to: page, appTarget: nil, isMainFrame: true, sourceProtocol: "senko"),
                      "a chat page's own links")
        XCTAssertFalse(BrowserUseManager.allowedSchemes.contains("senko"))
    }

    /// A file a web page downloaded is data: never served as a page or a script.
    func testADownloadedFileIsNeverServedAsAPage() throws {
        let file = site(0).appendingPathComponent("downloaded.html")
        try Data("<script>fetch('x')</script>".utf8).write(to: file)
        SenkoWebResource.markDownloaded(file)
        guard case .success(let payload) = SenkoURLSchemeHandler.load(URL(string: "senko://workspace/site/downloaded.html")!, sessionID: chats[0])
        else { return XCTFail("still readable as data") }
        XCTAssertEqual(payload.1, "text/plain")
        guard case .success(let own) = SenkoURLSchemeHandler.load(URL(string: "senko://workspace/site/page.html")!, sessionID: chats[0])
        else { return XCTFail("own page") }
        XCTAssertEqual(own.1, "text/html", "the agent's own pages stay pages")
    }
}
