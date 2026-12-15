import Foundation
import WebKit
import XCTest
@testable import Senko

/// Second review of the app-scheme fix: A download in flight is data. Made-up chats and files only.
@MainActor
final class DownloadInFlightTests: SenkoChatPageFixture {
    func testADownloadInFlightIsNeverServedAsAPage() throws {
        let destination = BrowserDownloadCenter.shared.reserveDestination(in: site(0), suggested: "report.html")
        defer { BrowserDownloadCenter.shared.releaseDestination(destination) }
        try Data("<script>alert(1)</script>".utf8).write(to: destination)
        let url = URL(string: "senko://workspace/site/" + destination.lastPathComponent)!
        if case .success(let payload) = SenkoURLSchemeHandler.load(url, sessionID: chats[0]) {
            XCTAssertEqual(payload.1, "text/plain", "still being written by a web page")
        }
    }
}
