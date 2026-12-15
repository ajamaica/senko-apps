import Foundation
import WebKit
import XCTest
@testable import Senko

/// Second review of the app-scheme fix: A reload after a failed first load goes the same way as the first load. Made-up chats and files only.
@MainActor
final class PreviewReloadTests: SenkoChatPageFixture {
    func testReloadWithoutAPageUsesTheFirstLoadsRoute() async throws {
        let file = site(0).appendingPathComponent("page.html")
        let holder = WebViewHolder(url: file, localFile: true)
        let release = try await host(holder.webView)
        defer { release() }
        XCTAssertNil(holder.webView.url)
        holder.reloadCurrentPreview()
        let text = await value(holder.webView, "document.body ? document.body.innerText : ''") { $0.contains("own page") }
        XCTAssertTrue(text.contains("own page"), text)
        XCTAssertEqual(holder.webView.url?.scheme, "senko")
    }
}
