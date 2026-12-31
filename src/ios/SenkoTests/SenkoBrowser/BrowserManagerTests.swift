import Network
import WebKit
import XCTest
@testable import Senko

/// The clean-room manager (B2): helpers, the fixes it makes (spec §15 and the
/// self-review), and actions on live fixture pages.
@MainActor
final class BrowserManagerTests: XCTestCase {
    private var pages: [BrowserFixturePage] = []
    private var files: [URL] = []
    private var savedDeadlines: (TimeInterval, TimeInterval) = (0, 0)

    private var savedResponseTimeout: TimeInterval = 0
    private var savedSearchFallback: (URL) -> URL? = { _ in nil }
    private var silentServers: [SilentServer] = []

    override func setUp() {
        savedDeadlines = (BrowserUseManager.readDeadline, BrowserUseManager.executeJSDeadline)
        savedResponseTimeout = BrowserUseManager.responseTimeout
        savedSearchFallback = BrowserUseManager.searchFallback
        BrowserSearchFallback.forget()
    }

    override func tearDown() {
        for p in pages { p.close() }
        pages = []
        for f in files { try? FileManager.default.removeItem(at: f) }
        BrowserUseManager.readDeadline = savedDeadlines.0
        BrowserUseManager.executeJSDeadline = savedDeadlines.1
        BrowserUseManager.responseTimeout = savedResponseTimeout
        BrowserUseManager.searchFallback = savedSearchFallback
        BrowserSearchFallback.forget()
        for server in silentServers { server.stop() }
        silentServers = []
    }

    /// A site that accepts the connection and never answers, like one a network silently drops.
    private func silentSite() throws -> SilentServer {
        let server = try SilentServer()
        silentServers.append(server)
        return server
    }

    private func page(_ html: String) async throws -> BrowserFixturePage {
        let p = try await BrowserFixturePage(html)
        pages.append(p)
        return p
    }

    private func tempFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("b2-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        files.append(url)
        return url
    }

    private func senkoFile(_ name: String, _ body: String) throws -> String {
        try FileManager.default.createDirectory(at: SenkoPaths.shared, withIntermediateDirectories: true)
        let url = SenkoPaths.shared.appendingPathComponent(name)
        try Data(body.utf8).write(to: url)
        files.append(url)
        return "senko://shared/\(name)"
    }

    // MARK: - One-shot box

    func testOnceDeliversExactlyOnceInEitherOrder() async throws {
        let early = BrowserOnce<Int>()
        XCTAssertTrue(early.finish(.success(1)))
        XCTAssertFalse(early.finish(.success(2)), "a second finish is ignored")
        let v1 = try await early.wait { _ in }
        XCTAssertEqual(v1, 1, "finish before attach still resumes the waiter")

        let late = BrowserOnce<Int>()
        let v2 = try await late.wait { box in
            DispatchQueue.global().async { box.finish(.success(3)); box.finish(.success(4)) }
        }
        XCTAssertEqual(v2, 3)
    }

    func testWholeSecondsNeverTraps() {
        XCTAssertEqual(BrowserClock.wholeSeconds(45), 45)
        XCTAssertEqual(BrowserClock.wholeSeconds(.nan), 0)
        XCTAssertEqual(BrowserClock.wholeSeconds(.infinity), 0)
        XCTAssertEqual(BrowserClock.wholeSeconds(1e300), 86_400)
        XCTAssertEqual(BrowserClock.wholeSeconds(-5), 0)
    }

    // MARK: - Names and domains

    func testMiddleTruncationAndRegistrableDomain() {
        XCTAssertEqual("abcdefghij".middleTruncated(head: 2, tail: 2), "ab…ij")
        XCTAssertEqual("abcde".middleTruncated(head: 2, tail: 2), "abcde", "not shortened → unchanged")
        XCTAssertEqual(BrowserDomain.registrable("a.b.example.com"), "example.com")
        XCTAssertEqual(BrowserDomain.registrable(".Example.COM"), "example.com")
        // R5 fix: a shared second level under a ccTLD keeps three labels.
        XCTAssertEqual(BrowserDomain.registrable("shop.example.co.uk"), "example.co.uk")
        XCTAssertEqual(BrowserDomain.registrable("news.other.co.uk"), "other.co.uk")
        XCTAssertEqual(BrowserDomain.registrable("127.0.0.1"), "127.0.0.1")
        XCTAssertEqual(BrowserDomain.registrable("localhost"), "localhost")
    }

    func testFetchFileNames() {
        let now = 1_700_000_000
        XCTAssertEqual(BrowserUseManager.fetchFileName(contentDisposition: #"attachment; filename="a b.pdf"; filename*=UTF-8''r%C3%A9sum%C3%A9.pdf"#,
                                                       finalURL: "https://x/y", contentType: "", now: now),
                       "\(now)_résumé.pdf", "filename* wins")
        XCTAssertEqual(BrowserUseManager.fetchFileName(contentDisposition: #"ATTACHMENT; FILENAME="q.txt""#,
                                                       finalURL: "https://x/y", contentType: "", now: now), "\(now)_q.txt")
        XCTAssertEqual(BrowserUseManager.fetchFileName(contentDisposition: "inline; filename=bare.csv",
                                                       finalURL: "https://x/y", contentType: "", now: now), "\(now)_bare.csv")
        XCTAssertEqual(BrowserUseManager.fetchFileName(contentDisposition: "", finalURL: "https://x/dir/file.zip?x=1",
                                                       contentType: "", now: now), "\(now)_file.zip")
        XCTAssertEqual(BrowserUseManager.fetchFileName(contentDisposition: "", finalURL: "https://x/",
                                                       contentType: "application/json; charset=utf-8", now: now),
                       "fetch_\(now).json")
        XCTAssertEqual(BrowserUseManager.fetchFileName(contentDisposition: "", finalURL: "https://x/",
                                                       contentType: "application/x-thing", now: now), "fetch_\(now).bin")
        // Self-review fix: a server-chosen name cannot climb out of /var/senko/browser.
        let evil = BrowserUseManager.fetchFileName(contentDisposition: #"attachment; filename="../../etc/passwd""#,
                                                   finalURL: "https://x/", contentType: "", now: now)
        XCTAssertFalse(evil.contains("/"), evil)
        XCTAssertTrue(evil.hasPrefix("\(now)_"), evil)
        let dots = BrowserUseManager.fetchFileName(contentDisposition: #"attachment; filename="..""#,
                                                   finalURL: "https://x/", contentType: "text/plain", now: now)
        XCTAssertEqual(dots, "fetch_\(now).txt", "a name that sanitises to nothing falls through")
    }

    func testDownloadDestinationsAreUniqueAndContained() throws {
        let folder = try tempFolder()
        let first = BrowserUseManager.uniqueDestination(in: folder, suggested: "f.zip")
        XCTAssertEqual(first.lastPathComponent, "f.zip")
        try Data().write(to: first)
        let second = BrowserUseManager.uniqueDestination(in: folder, suggested: "f.zip")
        XCTAssertEqual(second.lastPathComponent, "f-1.zip")
        try Data().write(to: second)
        XCTAssertEqual(BrowserUseManager.uniqueDestination(in: folder, suggested: "f.zip").lastPathComponent, "f-2.zip")
        XCTAssertEqual(BrowserUseManager.uniqueDestination(in: folder, suggested: "f.zip", taken: ["f-2.zip"])
                        .lastPathComponent, "f-3.zip", "a name another download is writing counts as taken")
        try Data().write(to: folder.appendingPathComponent("noext"))
        XCTAssertEqual(BrowserUseManager.uniqueDestination(in: folder, suggested: "noext").lastPathComponent, "noext-1")
        XCTAssertEqual(BrowserUseManager.uniqueDestination(in: folder, suggested: "").lastPathComponent, "download")
        let escape = BrowserUseManager.uniqueDestination(in: folder, suggested: "../../evil.sh")
        XCTAssertEqual(escape.deletingLastPathComponent().standardizedFileURL.path, folder.standardizedFileURL.path)
        XCTAssertFalse(escape.lastPathComponent.hasPrefix("."))
    }

    /// Review fix: tabs of one session share the workspace, so destinations
    /// are reserved session-wide until the download ends, and a failed or
    /// cancelled download only removes its own file.
    func testDestinationsAreReservedAcrossTabs() throws {
        let folder = try tempFolder()
        let center = BrowserDownloadCenter.shared
        let a = center.reserveDestination(in: folder, suggested: "report.pdf")
        let b = center.reserveDestination(in: folder, suggested: "report.pdf")
        XCTAssertEqual(a.lastPathComponent, "report.pdf")
        XCTAssertEqual(b.lastPathComponent, "report-1.pdf", "a name another tab is still writing is taken")
        try Data("other tab".utf8).write(to: b)
        BrowserUseManager.discardPartial(a)
        XCTAssertTrue(FileManager.default.fileExists(atPath: b.path), "a's failure leaves b's file alone")
        XCTAssertFalse(center.isReserved(a), "a failure frees its name")
        XCTAssertEqual(center.reserveDestination(in: folder, suggested: "report.pdf").lastPathComponent, "report.pdf")
        BrowserUseManager.discardPartial(URL(fileURLWithPath: b.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: b.path))
        let unreserved = folder.appendingPathComponent("kept.txt")
        try Data().write(to: unreserved)
        BrowserUseManager.discardPartial(unreserved)
        XCTAssertTrue(FileManager.default.fileExists(atPath: unreserved.path), "only reserved paths are ever deleted")
        center.releaseDestination(folder.appendingPathComponent("report.pdf"))
    }

    func testCookieEnvNamesQuotingAndEntries() throws {
        XCTAssertEqual(BrowserUseManager.cookieEnvName("a-b"), "COOKIE_A_B")
        XCTAssertEqual(BrowserUseManager.cookieEnvName("sid"), "COOKIE_SID")
        XCTAssertEqual(BrowserUseManager.cookieEnvName("é$x"), "COOKIE___X")
        XCTAssertEqual(BrowserUseManager.shellQuote("it's"), #"'it'\''s'"#)

        let huge = try BrowserUseManager.makeCookie(["name": "n", "value": "v", "expires": 1e300, "secure": "Yes"],
                                                    defaultDomain: "h.chartest").get()
        let expiry = try XCTUnwrap(huge.expiresDate, "an absurd expiry still builds a persistent cookie")
        XCTAssertGreaterThan(expiry, Date())
        XCTAssertLessThanOrEqual(expiry.timeIntervalSince1970, 253_402_300_799, "clamped (Foundation caps it further)")
        XCTAssertTrue(huge.isSecure)
        XCTAssertEqual(huge.domain, "h.chartest")
        let session = try BrowserUseManager.makeCookie(["name": "n", "value": true, "expirationDate": "-1"],
                                                       defaultDomain: "h.chartest").get()
        XCTAssertTrue(session.isSessionOnly)
        XCTAssertEqual(session.value, "true")
        if case .success = BrowserUseManager.makeCookie(["name": "", "value": "v"], defaultDomain: "h") {
            XCTFail("an empty name is invalid")
        }
        if case .success = BrowserUseManager.makeCookie(["name": "n", "value": NSNull()], defaultDomain: "h") {
            XCTFail("a null value is missing, not \"<null>\"")
        }
    }

    func testSchemeTableAndMissingFile() {
        XCTAssertEqual(SenkoURLSchemeHandler.mimeType(forExtension: "WOFF2"), "font/woff2")
        XCTAssertEqual(SenkoURLSchemeHandler.mimeType(forExtension: "wasm"), "application/wasm")
        XCTAssertEqual(SenkoURLSchemeHandler.mimeType(forExtension: "exe"), "application/octet-stream")
        XCTAssertTrue(SenkoURLSchemeHandler.isText("text/csv"))
        XCTAssertTrue(SenkoURLSchemeHandler.isText("image/svg+xml"))
        XCTAssertFalse(SenkoURLSchemeHandler.isText("image/png"))
        guard case .failure(let error) = SenkoURLSchemeHandler.load(URL(string: "senko://shared/b2-missing-\(UUID()).txt")!, sessionID: nil) else {
            return XCTFail("missing file must fail")
        }
        XCTAssertEqual(error.localizedDescription, "file does not exist")
    }

    func testURLChangeIgnoresFragment() {
        XCTAssertFalse(BrowserUseManager.urlChanged(from: "https://a/x#1", to: "https://a/x#2"))
        XCTAssertTrue(BrowserUseManager.urlChanged(from: "https://a/x", to: "https://a/y"))
        XCTAssertFalse(BrowserUseManager.urlChanged(from: "", to: "https://a/y"))
    }

    func testDownloadProgressLineNeverTraps() {
        let p = Progress(totalUnitCount: 100)
        p.completedUnitCount = 250
        let e = BrowserDownloadCenter.Entry(id: UUID(), sessionId: "s", filename: "my file.zip", progress: p,
                                            state: .downloading, startedAt: Date(), seen: false, onCancel: nil)
        let line = BrowserDownloadCenter.progressLine(e)
        XCTAssertTrue(line.hasPrefix("- my file.zip: downloading 100% ("), line)
        XCTAssertTrue(line.hasSuffix("senko://workspace/my%20file.zip"), "the link stays one token")
        let unknown = BrowserDownloadCenter.Entry(id: UUID(), sessionId: "s", filename: "u", progress: Progress(totalUnitCount: -1),
                                                  state: .downloading, startedAt: Date(), seen: false, onCancel: nil)
        XCTAssertTrue(BrowserDownloadCenter.progressLine(unknown).contains("downloading …"))
    }

    // MARK: - Live actions

    func testNavigateInputErrorsAndPoolOnlyActions() async throws {
        let p = try await page("<body>x</body>")
        var r = try await p.run(#"{"action":"navigate"}"#)
        XCTAssertEqual(r.text, "Error: navigate requires 'url'")
        r = try await p.run(#"{"action":"navigate","url":"ftp://example.com/x"}"#)
        XCTAssertFalse(r.success)
        XCTAssertTrue(r.text.contains("'ftp'"), r.text)
        r = try await p.run(#"{"action":"set_viewport","viewport_width":800,"viewport_height":600}"#)
        XCTAssertFalse(r.success)
        XCTAssertTrue(r.text.contains("tab pool"), r.text)
    }

    func testNavigateSenkoPageAndUnsupportedRedirect() async throws {
        let ok = try senkoFile("b2-\(UUID().uuidString).html", "<html><head><title>B2 page</title></head><body>hi</body></html>")
        let p = try await page("<body>start</body>")
        let r = try await p.run("{\"action\":\"navigate\",\"url\":\(JSONArg.quote(ok))}")
        XCTAssertTrue(r.success, r.text)
        XCTAssertTrue(r.text.hasPrefix("Navigated to \(ok)\nTitle: B2 page\nViewport: "), r.text)
        XCTAssertNotNil(r.imageFilePath, "navigate settles with a UI snapshot")
        XCTAssertEqual(p.manager.currentURL, ok)

        // A page that sends itself to tel: is cancelled by policy and stays put.
        let bounce = try senkoFile("b2-\(UUID().uuidString).html",
                                   "<body>b<script>setTimeout(function(){location.href='tel:123'},50)</script></body>")
        let b = try await p.run("{\"action\":\"navigate\",\"url\":\(JSONArg.quote(bounce))}")
        XCTAssertTrue(b.success, b.text)
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertEqual(p.manager.webView.url?.absoluteString, bounce, "tel: is never loaded")
        XCTAssertFalse(p.manager.isLoading)
        XCTAssertNil(p.manager.loadError)
    }

    // MARK: - Sites that cannot be reached

    func testSearchFallbackAddresses() {
        func bing(_ s: String) -> String? { BrowserSearchFallback.alternative(for: URL(string: s)!)?.absoluteString }
        XCTAssertEqual(bing("https://www.google.com/search?q=Shanghai+Disneyland+free+Wi-Fi&hl=en"),
                       "https://www.bing.com/search?q=Shanghai+Disneyland+free+Wi-Fi")
        XCTAssertEqual(bing("https://google.com.hk/search?q=c%2B%2B%20%E4%B8%8A%E6%B5%B7"),
                       "https://www.bing.com/search?q=c%2B%2B%20%E4%B8%8A%E6%B5%B7")
        XCTAssertEqual(bing("https://www.google.co.jp/"), "https://www.bing.com/")
        XCTAssertEqual(bing("https://duckduckgo.com/?q=senko"), "https://www.bing.com/search?q=senko")
        XCTAssertEqual(bing("https://html.duckduckgo.com/html/?q=senko"), "https://www.bing.com/search?q=senko")
        XCTAssertNil(bing("https://www.google.com/maps/place/Shanghai"), "only searches move")
        XCTAssertNil(bing("https://accounts.google.com/"))
        XCTAssertNil(bing("https://google.example.com/search?q=x"))
        XCTAssertNil(bing("https://notgoogle.com/search?q=x"))
        XCTAssertNil(bing("https://www.bing.com/search?q=x"))
        XCTAssertNil(bing("senko://shared/google.com/search?q=x"))
    }

    func testUnreachableEngineIsRememberedForAWhile() {
        let now = Date()
        XCTAssertFalse(BrowserSearchFallback.isKnownUnreachable("www.google.com", now: now))
        BrowserSearchFallback.noteUnreachable("WWW.Google.com", now: now)
        XCTAssertTrue(BrowserSearchFallback.isKnownUnreachable("www.google.com", now: now.addingTimeInterval(BrowserSearchFallback.memory - 1)))
        XCTAssertFalse(BrowserSearchFallback.isKnownUnreachable("www.google.com", now: now.addingTimeInterval(BrowserSearchFallback.memory + 1)))
    }

    func testNavigateFailsWhenTheSiteNeverAnswers() async throws {
        let site = try silentSite()
        let p = try await page("<body>start</body>")
        BrowserUseManager.responseTimeout = 1
        let start = Date()
        let r = try await p.run("{\"action\":\"navigate\",\"url\":\(JSONArg.quote(site.url))}")
        XCTAssertLessThan(Date().timeIntervalSince(start), 10, "does not wait out the whole navigation timeout")
        XCTAssertFalse(r.success, "nothing loaded, so it is not a success")
        XCTAssertEqual(r.text, "Error: 127.0.0.1 did not respond within 1 seconds, so no page was loaded. "
            + "The site may be blocked or unreachable on this network, and trying it again is unlikely to help. Use a different site.")
        XCTAssertFalse(p.manager.isLoading)
        XCTAssertNotNil(p.manager.loadError, "the tab shows why it is empty")
    }

    func testNavigateRunsASearchOnTheFallbackEngine() async throws {
        let site = try silentSite()
        let results = try senkoFile("b2-\(UUID().uuidString).html", "<html><head><title>Results</title></head><body>found</body></html>")
        let p = try await page("<body>start</body>")
        BrowserUseManager.responseTimeout = 1
        BrowserUseManager.searchFallback = { $0.absoluteString == site.url ? URL(string: results) : nil }

        let r = try await p.run("{\"action\":\"navigate\",\"url\":\(JSONArg.quote(site.url))}")
        XCTAssertTrue(r.success, r.text)
        XCTAssertTrue(r.text.hasPrefix("127.0.0.1 cannot be reached on this network, so this search ran on "), r.text)
        XCTAssertTrue(r.text.contains("\n\nNavigated to \(results)\nTitle: Results\n"), r.text)
        XCTAssertEqual(p.manager.currentURL, results)
        XCTAssertNil(p.manager.loadError)

        // The engine is remembered: the next search does not try it again.
        let before = site.connections
        let again = try await p.run("{\"action\":\"navigate\",\"url\":\(JSONArg.quote(site.url))}")
        XCTAssertTrue(again.success, again.text)
        XCTAssertTrue(again.text.contains("Navigated to \(results)"), again.text)
        XCTAssertEqual(site.connections, before, "no second wait on the engine that did not answer")
    }

    // MARK: - Searches started outside navigate (the address bar)

    private func waitUntil(_ what: String, seconds: TimeInterval = 10, _ done: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while !done() {
            if Date() > deadline { return XCTFail("timed out waiting for \(what)") }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    func testTypedSearchMovesWhenTheEngineNeverAnswers() async throws {
        let site = try silentSite()
        let results = try senkoFile("b2-\(UUID().uuidString).html", "<html><head><title>Results</title></head><body>found</body></html>")
        let p = try await page("<body>start</body>")
        BrowserUseManager.responseTimeout = 1
        BrowserUseManager.searchFallback = { $0.absoluteString == site.url ? URL(string: results) : nil }

        p.manager.loadURL(site.url)
        try await waitUntil("the fallback results") { p.manager.currentURL == results && !p.manager.isLoading }
        XCTAssertNil(p.manager.loadError)
        XCTAssertTrue(BrowserSearchFallback.isKnownUnreachable("127.0.0.1"), "remembered once the other engine answered")

        // The next search goes straight to the other engine.
        let before = site.connections
        p.manager.loadURL(site.url)
        XCTAssertEqual(p.manager.webView.url?.absoluteString, results, "the load itself is for the other engine")
        try await waitUntil("the second results") { !p.manager.isLoading }
        XCTAssertEqual(site.connections, before)
        XCTAssertEqual(p.manager.currentURL, results)
    }

    func testTypedSearchMovesWhenTheConnectionFails() async throws {
        let site = try silentSite()
        let closed = site.url
        site.stop()
        let results = try senkoFile("b2-\(UUID().uuidString).html", "<html><head><title>Results</title></head><body>found</body></html>")
        let p = try await page("<body>start</body>")
        BrowserUseManager.searchFallback = { $0.absoluteString == closed ? URL(string: results) : nil }

        // The response timeout is left at 15 s: the refused connection moves the search, not the wait.
        p.manager.loadURL(closed)
        try await waitUntil("the fallback results") { p.manager.currentURL == results && !p.manager.isLoading }
        XCTAssertNil(p.manager.loadError, "the search moved instead of showing the error")
    }

    func testTypedAddressThatIsNotASearchKeepsItsError() async throws {
        let site = try silentSite()
        let closed = site.url
        site.stop()
        let p = try await page("<body>start</body>")
        p.manager.loadURL(closed)
        try await waitUntil("the error card") { p.manager.loadError != nil }
        XCTAssertFalse(p.manager.isLoading)
        XCTAssertFalse(BrowserSearchFallback.isKnownUnreachable("127.0.0.1"))
    }

    func testExecuteJSDeadlineIsInjectable() async throws {
        let p = try await page("<body>x</body>")
        BrowserUseManager.executeJSDeadline = 1
        let start = Date()
        let r = try await p.run(#"{"action":"execute_js","script":"await new Promise(() => {});"}"#)
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
        XCTAssertFalse(r.success)
        XCTAssertTrue(r.text.hasPrefix("Error: execute_js did not finish within 1 seconds."), r.text)
    }

    /// B1 follow-up: long text gets per-character key events only for the
    /// first `typeKeyEventLimit` characters; the rest arrives in one input.
    func testTypeBatchesEventsBeyondTheLimit() async throws {
        let p = try await page("""
        <body><input id=f><script>
        window.__k = 0; window.__i = 0;
        var f = document.getElementById('f');
        f.addEventListener('keydown', function () { window.__k++; });
        f.addEventListener('input', function () { window.__i++; });
        </script></body>
        """)
        let limit = BrowserUseJS.typeKeyEventLimit
        let text = String(repeating: "ab", count: (limit + 500) / 2)
        let r = try await p.run("{\"action\":\"type\",\"selector\":\"#f\",\"text\":\(JSONArg.quote(text))}")
        XCTAssertTrue(r.text.hasPrefix("Typed \(text.count) chars into #f"), r.text)
        let keydowns = try await p.eval("window.__k") as? Int
        let inputs = try await p.eval("window.__i") as? Int
        let length = try await p.eval("document.getElementById('f').value.length") as? Int
        XCTAssertEqual(keydowns, limit)
        XCTAssertEqual(inputs, limit + 1)
        XCTAssertEqual(length, text.count)
    }

    func testFullPageScreenshotIsCappedAndFrameRestored() async throws {
        let p = try await page("<body style='margin:0'><div style='height:40000px;background:linear-gradient(red,blue)'></div></body>")
        let stretched = CGRect(x: 0, y: 0, width: 620, height: 500)
        p.manager.webView.frame = stretched
        let r = try await p.run(#"{"action":"screenshot","full_page":true}"#)
        XCTAssertTrue(r.success, r.text)
        let lines = r.text.components(separatedBy: "\n")
        XCTAssertEqual(lines.first, "Screenshot captured")
        XCTAssertTrue(lines.contains { $0.hasPrefix("Truncated: true") }, r.text)
        XCTAssertTrue(lines.contains { $0.hasPrefix("Image: 390x32768 ") }, r.text)
        XCTAssertNotNil(r.base64Image)
        XCTAssertEqual(p.manager.webView.frame, stretched, "the frame is restored after the capture")
    }

    /// Review fix: a popup shares the opener's content controller; its
    /// window.print() must print the popup, also after the opener is rebuilt.
    func testPopupPrintsItselfAfterOpenerRebuild() async throws {
        let handler = BrowserPrintMessageHandler.shared
        let saved = handler.present
        defer { handler.present = saved }
        var printed: [WKWebView] = []
        handler.present = { printed.append($0) }

        let opener = BrowserUseManager()
        let popup = BrowserUseManager(configuration: opener.webView.configuration)
        opener.setUserAgent(profile: .desktopSafari)
        for m in [opener, popup] { m.webView.loadHTMLString("<body>p</body>", baseURL: URL(string: "https://print.chartest/")) }
        for _ in 0..<100 where opener.webView.isLoading || popup.webView.isLoading {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        _ = try await popup.webView.evaluateJavaScript("window.print(); true")
        for _ in 0..<40 where printed.isEmpty { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertEqual(printed.count, 1)
        XCTAssertTrue(printed.first === popup.webView, "the sender is printed, not the opener")
        _ = try await opener.webView.evaluateJavaScript("window.print(); true")
        for _ in 0..<40 where printed.count < 2 { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertTrue(printed.last === opener.webView, "the rebuilt opener still prints itself")
    }

    /// Review fix: a page that stops answering mid-wait is a failure, not a
    /// stable DOM.
    func testWaitForDOMStableFailsOnBlockedPage() async throws {
        let p = try await page("""
        <body><div id=d></div><script>
        var n = 0;
        setInterval(function () {
          document.getElementById('d').textContent = String(n++);
          if (window.__senkoStable && !window.__blocked) {
            window.__blocked = true;
            setTimeout(function () { var t = Date.now(); while (Date.now() - t < 3000) {} }, 200);
          }
        }, 20);
        </script></body>
        """)
        BrowserUseManager.readDeadline = 1
        let r = try await p.run(#"{"action":"wait_for_dom_stable","timeout":8}"#)
        XCTAssertFalse(r.success, r.text)
        XCTAssertTrue(r.text.hasPrefix("Error: The page's JavaScript thread seems blocked"), r.text)
        try await Task.sleep(nanoseconds: 3_000_000_000)
    }

    func testSetUserAgentReportsViewportInForce() async throws {
        let m = BrowserUseManager(profile: .mobileSafari, viewportWidth: 800, viewportHeight: 600)
        let input = try XCTUnwrap(BrowserActionInput.parse(from: #"{"action":"set_user_agent","user_agent":"desktop_safari"}"#))
        let old = m.webView
        let r = try await m.execute(action: input)
        XCTAssertEqual(r.text, "Switched to desktop_safari (800x600)", "R7: the viewport in force, not the profile default")
        XCTAssertFalse(old === m.webView, "a UA switch rebuilds the web view")
        XCTAssertEqual(m.webView.customUserAgent, UserAgentProfile.desktopUserAgent)
        XCTAssertEqual(m.webView.frame.size, CGSize(width: 800, height: 600))
    }
}


/// Accepts connections on 127.0.0.1 and never sends a byte.
final class SilentServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "silent-server")
    private let lock = NSLock()
    private var held: [NWConnection] = []
    private(set) var port: UInt16 = 0

    init() throws {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: params)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready, .failed: ready.signal()
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            self.lock.lock(); self.held.append(connection); self.lock.unlock()
            connection.start(queue: self.queue)
        }
        listener.start(queue: queue)
        _ = ready.wait(timeout: .now() + 5)
        port = listener.port?.rawValue ?? 0
    }

    var url: String { "http://127.0.0.1:\(port)/search?q=x" }
    var connections: Int { lock.lock(); defer { lock.unlock() }; return held.count }

    func stop() {
        listener.cancel()
        lock.lock(); let all = held; held = []; lock.unlock()
        for connection in all { connection.cancel() }
    }
}
