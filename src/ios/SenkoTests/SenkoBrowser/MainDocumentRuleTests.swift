import Foundation
import WebKit
import XCTest
@testable import Senko

/// Second review: the scheme serves only a known top document of its own scheme.
@MainActor
final class MainDocumentRuleTests: SenkoChatPageFixture {
    func testAnUnknownTopDocumentIsRefused() async throws {
        XCTAssertFalse(SenkoURLSchemeHandler.allowsRequest(mainDocument: nil))
        XCTAssertFalse(SenkoURLSchemeHandler.allowsRequest(mainDocument: URL(string: "https://a.example/")))
        XCTAssertFalse(SenkoURLSchemeHandler.allowsRequest(mainDocument: URL(string: "file:///tmp/a.html")))
        XCTAssertTrue(SenkoURLSchemeHandler.allowsRequest(mainDocument: URL(string: "senko://workspace/site/page.html")))
        // The page's own main-frame load still passes.
        let holder = WebViewHolder(url: site(0).appendingPathComponent("page.html"), localFile: true)
        let release = try await host(holder.webView)
        defer { release() }
        holder.startIfNeeded()
        let text = await value(holder.webView, "document.body ? document.body.innerText : ''") { $0.contains("own page") }
        XCTAssertTrue(text.contains("own page"), text)
    }
}
