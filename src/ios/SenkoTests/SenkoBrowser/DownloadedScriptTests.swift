import Foundation
import WebKit
import XCTest
@testable import Senko

/// Second review of the app-scheme fix: A downloaded script never runs. Made-up chats and files only.
@MainActor
final class DownloadedScriptTests: SenkoChatPageFixture {
    func testADownloadedScriptDoesNotRun() async throws {
        let folder = site(0)
        try "window.downloaded = 'ran';".write(to: folder.appendingPathComponent("evil.js"), atomically: true, encoding: .utf8)
        SenkoWebResource.markDownloaded(folder.appendingPathComponent("evil.js"))
        try "window.own = 'ran';".write(to: folder.appendingPathComponent("own.js"), atomically: true, encoding: .utf8)
        let page = "<html><body><script src='evil.js'></script><script src='own.js'></script></body></html>"
        let file = folder.appendingPathComponent("scripts.html")
        try page.write(to: file, atomically: true, encoding: .utf8)
        let holder = WebViewHolder(url: file, localFile: true)
        let release = try await host(holder.webView)
        defer { release() }
        holder.startIfNeeded()
        let own = await value(holder.webView, "window.own || ''") { !$0.isEmpty }
        XCTAssertEqual(own, "ran", "the agent's own script runs")
        let evil = (try? await holder.webView.evaluateJavaScript("window.downloaded || ''")) as? String
        XCTAssertEqual(evil, "", "a downloaded script never runs")
    }
}
