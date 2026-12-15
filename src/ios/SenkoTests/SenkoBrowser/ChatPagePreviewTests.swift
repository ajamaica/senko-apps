import Foundation
import WebKit
import XCTest
@testable import Senko

/// A chat page in the preview reads its own folder through the confined scheme, with no file-access flag.
@MainActor
final class ChatPagePreviewTests: SenkoChatPageFixture {
    /// A chat page loads its sibling data, and cannot read another chat's
    /// file through the scheme or through a `file://` address.
    func testAPreviewPageReadsItsSiblingsButNothingOutside() async throws {
        let b = chats[1]
        let outside = SenkoPaths.session(b, "workspace").appendingPathComponent("secret.txt").absoluteString
        let page = """
        <html><body><script>
        async function attempt(address) {
          try { const r = await fetch(address); return r.ok ? 'read:' + (await r.text()) : 'refused'; }
          catch (e) { return 'refused'; }
        }
        (async () => {
          const sibling = await attempt('data.json');
          const traversal = await attempt('senko://workspace/..%2F..%2F\(b)%2Fworkspace%2Fsecret.txt');
          const file = await attempt('\(outside)');
          window.results = [sibling, traversal, file].join('|');
        })();
        </script></body></html>
        """
        let file = site(0).appendingPathComponent("index.html")
        try page.write(to: file, atomically: true, encoding: .utf8)
        let holder = WebViewHolder(url: file, localFile: true)
        let release = try await host(holder.webView)
        defer { release() }
        holder.startIfNeeded()
        let results = await value(holder.webView, "window.results || ''") { !$0.isEmpty }
        let parts = results.split(separator: "|").map(String.init)
        XCTAssertEqual(parts.count, 3, results)
        XCTAssertEqual(parts.first, #"read:{"ok":true}"#, "the sibling file loads")
        XCTAssertFalse(results.contains("secret"), "nothing of chat b: \(results)")
    }

    /// What an agent-built app relies on: a module import, its own JSON, storage.
    func testAnAgentBuiltAppKeepsWorking() async throws {
        let folder = site(0)
        try "export const v = 'module';".write(to: folder.appendingPathComponent("mod.mjs"), atomically: true, encoding: .utf8)
        let page = """
        <html><head><link rel="stylesheet" href="style.css"></head><body>
        <script type="module">
        import { v } from './mod.mjs';
        const data = await (await fetch('data.json')).json();
        localStorage.setItem('k', 'stored');
        window.app = [v, data.ok, localStorage.getItem('k'), location.protocol].join('|');
        </script></body></html>
        """
        try "body{color:red}".write(to: folder.appendingPathComponent("style.css"), atomically: true, encoding: .utf8)
        let file = folder.appendingPathComponent("app.html")
        try page.write(to: file, atomically: true, encoding: .utf8)
        let holder = WebViewHolder(url: file, localFile: true)
        let release = try await host(holder.webView)
        defer { release() }
        holder.startIfNeeded()
        let app = await value(holder.webView, "window.app || ''") { !$0.isEmpty }
        XCTAssertEqual(app, "module|true|stored|senko:")
        XCTAssertEqual(holder.currentPage, file.absoluteString, "Publish compares the real file")
    }

    func testAddressesAndRanges() {
        let file = site(0).appendingPathComponent("my page #1.html")
        XCTAssertEqual(SenkoWebResource.address(of: file)?.absoluteString, "senko://workspace/site/my%20page%20%231.html")
        XCTAssertNil(SenkoWebResource.address(of: FileManager.default.temporaryDirectory.appendingPathComponent("x.html")))
        XCTAssertEqual(SenkoURLSchemeHandler.byteRange("bytes=0-99", count: 1000), 0..<100)
        XCTAssertEqual(SenkoURLSchemeHandler.byteRange("bytes=900-", count: 1000), 900..<1000)
        XCTAssertEqual(SenkoURLSchemeHandler.byteRange("bytes=-10", count: 1000), 990..<1000)
        XCTAssertEqual(SenkoURLSchemeHandler.byteRange("bytes=0-5000", count: 1000), 0..<1000)
        XCTAssertNil(SenkoURLSchemeHandler.byteRange("bytes=2000-", count: 1000))
    }
}
