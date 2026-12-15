import Foundation
import WebKit
import XCTest
@testable import Senko

/// Second review: Publish follows a chat page by its real file.
@MainActor
final class PublishTargetTests: SenkoChatPageFixture {
    func testPublishFollowsTheRealFileOfAChatPage() async throws {
        let file = site(0).appendingPathComponent("page.html")
        let holder = WebViewHolder(url: file, localFile: true)
        let release = try await host(holder.webView)
        defer { release() }
        holder.startIfNeeded()
        _ = await value(holder.webView, "document.body ? document.body.innerText : ''") { $0.contains("own page") }
        for _ in 0..<20 where holder.currentURL.isEmpty { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(holder.currentURL.hasPrefix("senko://"), "the page is shown from its senko:// address")
        XCTAssertNil(SenkoHTMLPreviewView.publishTarget(holder.currentURL), "the address alone would clear Publish")
        let target = try XCTUnwrap(SenkoHTMLPreviewView.publishTarget(holder.currentPage), "Publish stays available")
        XCTAssertEqual(target.deletingLastPathComponent().standardizedFileURL, site(0).standardizedFileURL, "the real folder")
    }
}
