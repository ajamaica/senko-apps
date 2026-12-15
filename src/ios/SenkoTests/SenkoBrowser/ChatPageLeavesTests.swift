import Foundation
import WebKit
import XCTest
@testable import Senko

/// A chat page never takes its own top level to a website: the navigation is
/// stopped before any request and the user is asked to open the address in
/// the browser instead. The title never shows a path on this device.
@MainActor
final class ChatPageLeavesTests: SenkoChatPageFixture {
    /// What the page's attempt became: a prompt request, a note's host, and where the page is.
    private func request(after html: String, named name: String) async throws -> (URL?, String?, URL?) {
        let file = site(0).appendingPathComponent(name)
        try Data(html.utf8).write(to: file)
        let holder = WebViewHolder(url: file, localFile: true)
        let cleanup = try await host(holder.webView)
        defer { cleanup() }
        holder.startIfNeeded()
        for _ in 0..<100 where holder.browserRequest == nil && holder.blockedHost == nil { try await Task.sleep(for: .milliseconds(50)) }
        return (holder.browserRequest, holder.blockedHost, holder.webView.url)
    }

    // Without a real tap these are only stopped, with a note: never a prompt.
    func testAScriptNavigationIsStoppedWithANote() async throws {
        let (asked, note, shown) = try await request(after: "<script>location.href = 'https://stub.example/login'</script>", named: "go.html")
        XCTAssertNil(asked, "no prompt the page can raise by itself")
        XCTAssertEqual(note, "stub.example")
        XCTAssertEqual(shown?.scheme, "senko", "the page stays the chat's own")
    }

    func testAMetaRefreshIsStoppedWithANote() async throws {
        let html = #"<meta http-equiv="refresh" content="0;url=https://stub.example/meta">"#
        let (asked, note, shown) = try await request(after: html, named: "meta.html")
        XCTAssertNil(asked)
        XCTAssertEqual(note, "stub.example")
        XCTAssertEqual(shown?.scheme, "senko")
    }

    func testAFormSubmitIsStoppedWithANote() async throws {
        let html = #"<form id="f" action="https://stub.example/post" method="get"><input name="a" value="b"></form><script>document.getElementById('f').submit()</script>"#
        let (asked, note, _) = try await request(after: html, named: "form.html")
        XCTAssertNil(asked)
        XCTAssertEqual(note, "stub.example")
    }

    /// A tapped link asks; after a Cancel the same page cannot ask again for 10 s.
    func testATappedLinkAsksAndACancelKeepsThePageQuiet() {
        let holder = WebViewHolder(url: site(0).appendingPathComponent("page.html"), localFile: true)
        let away = URL(string: "https://stub.example/x")!
        holder.leave(away, tapped: true, now: 100)
        XCTAssertEqual(holder.browserRequest, away)
        holder.browserRequest = nil
        holder.leave(away, tapped: false, now: 100)
        XCTAssertNil(holder.browserRequest, "not tapped: a note only")
        XCTAssertEqual(holder.blockedHost, "stub.example")
        holder.promptCancelled(now: 100)
        holder.leave(away, tapped: true, now: 109.9)
        XCTAssertNil(holder.browserRequest, "quiet for 10 s after Cancel")
        holder.leave(away, tapped: true, now: 110)
        XCTAssertEqual(holder.browserRequest, away, "then a tapped link asks again")
    }

    func testTheNoteText() {
        XCTAssertEqual(PreviewBarNotes.blockedNote("stub.example"), AppLocalized("A page tried to open \("stub.example")"))
    }

    func testTheTitleShowsThePagesPlaceInTheChatNotADevicePath() {
        let file = site(0).appendingPathComponent("page.html")
        XCTAssertEqual(SenkoHTMLPreviewView.chatRelativeName(file), "workspace/site/page.html")
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("loose.html")
        XCTAssertEqual(SenkoHTMLPreviewView.chatRelativeName(outside), "loose.html")
    }
}
