import Foundation
import WebKit
import XCTest
@testable import Senko

/// Second review: a saved web app never runs a downloaded file.
@MainActor
final class SavedAppDownloadTests: SenkoChatPageFixture {
    func testADownloadedFileIsDataInASavedApp() throws {
        let file = site(0).appendingPathComponent("saved.html")
        try Data("<p>x</p>".utf8).write(to: file)
        XCTAssertEqual(SavedWebAppSchemeHandler.servedType(of: file), "text/html")
        SenkoWebResource.markDownloaded(file)
        XCTAssertTrue(SenkoWebResource.isDownloaded(file))
        XCTAssertEqual(SavedWebAppSchemeHandler.servedType(of: file), "text/plain")
    }
}
