import Foundation
import WebKit
import XCTest
@testable import Senko

/// Local previews never use the browser's website data.
@MainActor
final class PreviewDataStoreTests: SenkoChatPageFixture {
    func testPreviewsOfChatFilesDoNotUseTheBrowsersStore() throws {
        let file = site(0).appendingPathComponent("page.html")
        let holder = WebViewHolder(url: file, localFile: true)
        let store = holder.webView.configuration.websiteDataStore
        XCTAssertFalse(store === WKWebsiteDataStore.default(), "a chat page has a store of its own")
        let again = WebViewHolder(url: file, localFile: true).webView.configuration.websiteDataStore
        XCTAssertEqual(store.identifier, again.identifier, "the same chat keeps its store, so localStorage survives a reopen")
        XCTAssertNotNil(store.identifier)
    }

    func testEachChatHasItsOwnStoreAndWebPagesKeepTheBrowsers() {
        XCTAssertEqual(PreviewDataStore.identifier(forChat: chats[0]), PreviewDataStore.identifier(forChat: chats[0]))
        XCTAssertNotEqual(PreviewDataStore.identifier(forChat: chats[0]), PreviewDataStore.identifier(forChat: chats[1]))
        let outside = WebViewHolder(url: FileManager.default.temporaryDirectory.appendingPathComponent("x.html"), localFile: true)
        XCTAssertFalse(outside.webView.configuration.websiteDataStore.isPersistent, "outside any chat: only while shown")
        let web = WebViewHolder(url: URL(string: "https://page.example/")!, localFile: false)
        XCTAssertTrue(web.webView.configuration.websiteDataStore === WKWebsiteDataStore.default(), "a web page keeps the browser's data")
    }

    /// Deleting a chat queues the removal of its preview store (the cookies and
    /// storage its pages saved), and leaves other chats' stores alone. As with
    /// `testErasingEverythingRemovesThePreviewStores`, this checks the delete's
    /// part: in long test runs WebKit kept listing a removed store for more than
    /// 40 s.
    func testDeletingAChatRemovesItsPreviewStore() async throws {
        let gone = PreviewDataStore.identifier(forChat: chats[0])
        var queued: [UUID] = []
        PreviewDataStore.removalQueued = { queued.append($0) }
        defer { PreviewDataStore.removalQueued = nil }
        SessionDeleteInfo.removeFiles(of: chats[0])
        XCTAssertEqual(queued, [gone], "only the deleted chat's store is removed")
    }

    /// "Erase everything" removes every erased chat's preview store too: a
    /// removal is queued for each one, the same removal a single delete uses. In
    /// long test runs WebKit kept listing stores this test had just made for 40 s
    /// and more, through eight removals it reported as done, so this test checks
    /// the erase's part, not WebKit's listing.
    func testErasingEverythingRemovesThePreviewStores() async throws {
        let ids = chats.map { PreviewDataStore.identifier(forChat: $0) }
        var queued: [UUID] = []
        PreviewDataStore.removalQueued = { queued.append($0) }
        defer { PreviewDataStore.removalQueued = nil }
        SenkoEraseLocalConversationsView.forgetLocalData(ofErased: chats)
        XCTAssertEqual(queued, ids, "a removal is queued for every erased chat's store")
    }
}
