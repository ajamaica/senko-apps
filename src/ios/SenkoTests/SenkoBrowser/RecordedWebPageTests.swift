import Foundation
import WebKit
import XCTest
@testable import Senko

/// A web page a guest record opens loads apart from the browser's data, and
/// records cannot open pages in a stream. Made-up hosts only; nothing loads.
@MainActor
final class RecordedWebPageTests: XCTestCase {
    private let broker = SenkoOpenURLBroker.shared
    private var savedClock: (() -> TimeInterval)!
    private var now: TimeInterval = 1_000

    override func setUp() async throws {
        savedClock = broker.clock
        broker.resetRecordLimits()
        broker.clock = { [unowned self] in now }
        broker.consume()
    }

    override func tearDown() async throws {
        broker.clock = savedClock
        broker.resetRecordLimits()
        broker.consume()
    }

    private let page = URL(string: "https://stub.example/account")!

    func testARecordedPageHasAStoreOfItsOwnThatIsNeverKept() {
        let recorded = WebViewHolder(url: page, localFile: false, privateData: true)
        let store = recorded.webView.configuration.websiteDataStore
        XCTAssertTrue(recorded.isPrivate)
        XCTAssertFalse(store === WKWebsiteDataStore.default(), "never the browser's store")
        XCTAssertFalse(store.isPersistent, "nothing it sets is written to disk")
        XCTAssertNil(store.identifier, "not a named store a later page could reopen")
        let another = WebViewHolder(url: page, localFile: false, privateData: true).webView.configuration.websiteDataStore
        XCTAssertFalse(store === another, "a second recorded page does not see the first one's data")
    }

    func testATappedPageKeepsTheBrowsersStore() {
        let tapped = WebViewHolder(url: page, localFile: false, allowsOtherApps: true)
        XCTAssertFalse(tapped.isPrivate)
        XCTAssertTrue(tapped.webView.configuration.websiteDataStore === WKWebsiteDataStore.default())
    }

    /// The page itself, loaded on a made-up web origin without the network
    /// (`loadHTMLString` with a base address), reads none of the browser's cookies
    /// for that host, and a cookie it sets lands in its own store only.
    func testTheBrowsersCookiesDoNotReachARecordedPage() async throws {
        let browser = WKWebsiteDataStore.default().httpCookieStore
        let session = try XCTUnwrap(HTTPCookie(properties: [.name: "madeupsession", .value: "browser", .domain: "stub.example",
                                                            .path: "/", .expires: Date().addingTimeInterval(3_600)]))
        await browser.setCookie(session)
        var failure: Error?
        do {
            let tapped = WebViewHolder(url: page, localFile: false)
            let tappedSees = try await cookieSeenByPage(tapped)
            XCTAssertTrue(tappedSees.contains("madeupsession=browser"), "control: a tapped page sees the browser's cookie (\(tappedSees))")

            let recorded = WebViewHolder(url: page, localFile: false, privateData: true)
            let recordedSees = try await cookieSeenByPage(recorded, setting: "madeuptracker=page")
            XCTAssertFalse(recordedSees.contains("madeupsession"), "a recorded page reads none of the browser's cookies")
            XCTAssertTrue(recordedSees.contains("madeuptracker=page"), "the page's own cookie works")
            let own = await recorded.webView.configuration.websiteDataStore.httpCookieStore.allCookies().map(\.name)
            XCTAssertTrue(own.contains("madeuptracker"), "it is in the private store the web view uses")
            let browserNames = await browser.allCookies().filter { $0.domain.hasSuffix("stub.example") }.map(\.name)
            XCTAssertFalse(browserNames.contains("madeuptracker"), "and not in the browser's")
        } catch {
            failure = error
        }
        // Cleaned up before the test ends, even when a step above threw, so nothing
        // stays in the simulator's browser store.
        for cookie in await browser.allCookies() where cookie.domain.hasSuffix("stub.example") { await browser.deleteCookie(cookie) }
        let left = await browser.allCookies().filter { $0.domain.hasSuffix("stub.example") }
        XCTAssertTrue(left.isEmpty)
        if let failure { throw failure }
    }

    /// Hosts the holder's web view, loads a page on the made-up origin from a
    /// string (nothing is fetched), optionally sets a cookie from the page, and
    /// returns `document.cookie` as the page sees it.
    private func cookieSeenByPage(_ holder: WebViewHolder, setting: String? = nil) async throws -> String {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 200, height: 200))
        holder.webView.frame = window.bounds
        window.addSubview(holder.webView)
        window.isHidden = false
        defer { window.isHidden = true; holder.webView.removeFromSuperview() }
        holder.webView.loadHTMLString("<html><body>made-up</body></html>", baseURL: URL(string: "https://stub.example/")!)
        for _ in 0..<100 where holder.webView.isLoading || holder.webView.url == nil { try await Task.sleep(for: .milliseconds(50)) }
        try await Task.sleep(for: .milliseconds(200))
        if let setting { _ = try await holder.webView.evaluateJavaScript("document.cookie = '\(setting); path=/'; 1") }
        return (try await holder.webView.evaluateJavaScript("document.cookie") as? String) ?? ""
    }

    // MARK: The limit

    func testOneRecordedPageOpensInTenSecondsAndTheRestAreDropped() {
        broker.offerRecord(page)
        XCTAssertEqual(broker.pendingOffer, .init(url: page, isRecord: true))
        broker.consume()

        now += 3
        broker.offerRecord(URL(string: "https://stub.example/second")!)
        XCTAssertNil(broker.pendingOffer, "dropped, not queued")
        now += 1
        broker.offerRecord(URL(string: "https://stub.example/third")!)
        XCTAssertNil(broker.pendingOffer)
        XCTAssertEqual(broker.droppedPageCount(SenkoOpenURLBroker.unscoped), 2)

        broker.offerRecord(URL(string: "senko://workspace/report.md")!)
        XCTAssertEqual(broker.pendingOffer?.url.absoluteString, "senko://workspace/report.md", "file records are not limited")
        broker.consume()
        broker.offer(URL(string: "https://stub.example/tapped")!)
        XCTAssertEqual(broker.pendingOffer?.isRecord, false, "the user's own taps are not limited")
        broker.consume()

        now += 6.5
        broker.offerRecord(URL(string: "https://stub.example/later")!)
        XCTAssertEqual(broker.pendingOffer?.url.absoluteString, "https://stub.example/later", "one opens after the window")
        XCTAssertEqual(broker.droppedPageCount(SenkoOpenURLBroker.unscoped), 0)
    }

    /// A record for a chat page (HTML or SVG, which can run script and leave for
    /// the web) counts against the same window as a web record.
    func testRecordsForChatPagesShareTheLimit() {
        broker.offerRecord(URL(string: "senko://workspace/a.html")!)
        XCTAssertNotNil(broker.pendingOffer)
        broker.consume()
        now += 1
        for page in ["senko://workspace/b.html", "senko://workspace/c.HTM", "senko://workspace/d.svg", "https://stub.example/"] {
            broker.offerRecord(URL(string: page)!)
            XCTAssertNil(broker.pendingOffer, page)
        }
        broker.offerRecord(URL(string: "senko://workspace/notes.md")!)
        XCTAssertNotNil(broker.pendingOffer, "other files are not limited")
        broker.consume()
        now += 10
        broker.offerRecord(URL(string: "senko://workspace/b.html")!)
        XCTAssertNotNil(broker.pendingOffer, "one opens after the window")
    }

    func testAPageOpenAlreadyStaysWhenARecordIsDropped() {
        var shown: [URL] = []
        let chat = broker.$pendingOffer.dropFirst().compactMap { $0 }.sink { shown.append($0.url); self.broker.consume() }
        defer { chat.cancel() }
        broker.offerRecord(page)
        broker.offerRecord(URL(string: "https://stub.example/next")!)
        XCTAssertEqual(shown, [page], "nothing reaches the screens, so the open page is not replaced")
    }

    // MARK: Every screen that shows a recorded page

    func testEveryScreenKeepsTheRecordsOrigin() {
        let record = SenkoOpenURLBroker.Offer(url: page, recordScope: "chat:made-up")
        let tap = SenkoOpenURLBroker.Offer(url: page, recordScope: nil)

        // The chat: the preview it shows is private for a record, with the record's scope.
        var previews = ChatPreviews()
        previews.showWeb(page, recordScope: record.recordScope)
        let chatShown = previews.webPreview(page, browserPool: nil, onExpand: nil)
        XCTAssertTrue(chatShown.privateData)
        XCTAssertEqual(chatShown.recordScope, "chat:made-up")
        previews.showWeb(page, recordScope: tap.recordScope)
        XCTAssertFalse(previews.webPreview(page, browserPool: nil, onExpand: nil).privateData)

        // The tool sheet.
        typealias ToolSheet = ToolLiveSheet.ActiveSecondarySheet
        let toolShown = ToolSheet.forOffer(record)?.previewView(browserPool: nil)
        XCTAssertEqual(toolShown?.privateData, true)
        XCTAssertEqual(toolShown?.recordScope, "chat:made-up")
        XCTAssertEqual(ToolSheet.forOffer(tap)?.previewView(browserPool: nil)?.privateData, false)
        XCTAssertEqual(ToolSheet.linkPreview(page).previewView(browserPool: nil)?.privateData, false, "a link tapped in shell output")
        XCTAssertNil(ToolSheet.forOffer(.init(url: URL(string: "senko://workspace/a.md")!, isRecord: true)))
        XCTAssertNotEqual(ToolSheet.forOffer(record)?.id, ToolSheet.forOffer(tap)?.id)
        // The terminal's sheet is pinned in `LinuxTerminalViewModelTests.testOfferedURLs`.
    }

    /// A chat page a record opened carries the record's scope to its preview, so
    /// its bar shows the dropped-pages note too; a tapped one does not.
    func testAChatPageFromARecordShowsTheDroppedNote() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("made-up.html")
        var previews = ChatPreviews()
        previews.show(.html, file, recordScope: "chat:made-up")
        XCTAssertEqual(previews.htmlPreview(file, onExpand: nil).recordScope, "chat:made-up")
        previews.show(.html, file)
        XCTAssertNil(previews.htmlPreview(file, onExpand: nil).recordScope, "a tapped chat page")

        broker.offerRecord(URL(string: "senko://workspace/a.html")!, scope: "chat:made-up")
        broker.consume()
        broker.offerRecord(URL(string: "senko://workspace/b.html")!, scope: "chat:made-up")
        XCTAssertEqual(broker.droppedPageCount("chat:made-up"), 1, "what the chat page's bar reads")
    }

    /// Each chat and terminal has its own window: a guest in one cannot use up another's.
    func testTheLimitIsKeptPerChatAndTerminal() {
        broker.offerRecord(page, scope: "chat:a")
        XCTAssertNotNil(broker.pendingOffer); broker.consume()
        broker.offerRecord(page, scope: "chat:b")
        XCTAssertNotNil(broker.pendingOffer, "another chat is not blocked"); broker.consume()
        broker.offerRecord(page, scope: "terminal:t")
        XCTAssertNotNil(broker.pendingOffer, "nor a terminal"); broker.consume()
        broker.offerRecord(page, scope: "chat:a")
        XCTAssertNil(broker.pendingOffer, "the same chat is")
        XCTAssertEqual(broker.droppedPageCount("chat:a"), 1)
        XCTAssertEqual(broker.droppedPageCount("chat:b"), 0)
        XCTAssertEqual(broker.pendingOffer?.recordScope, nil)
    }

    /// The window runs on a monotonic clock (uptime), so a change of the device's time cannot reopen it.
    func testTheLimitReadsAMonotonicClock() {
        XCTAssertEqual(SenkoOpenURLBroker().clock(), ProcessInfo.processInfo.systemUptime, accuracy: 1)
    }

    /// The private preview says how many more pages the same chat or terminal asked for.
    func testTheDroppedPagesNote() throws {
        XCTAssertNil(PrivatePreviewStrip.droppedNote(0))
        XCTAssertEqual(PrivatePreviewStrip.droppedNote(3), AppLocalized("\(3) more pages were not opened"))
        try XCTSkipUnless(AppBundle.locale.language.languageCode?.identifier == "en", "English wording only")
        XCTAssertEqual(PrivatePreviewStrip.droppedNote(1), "1 more page was not opened")
    }
}
