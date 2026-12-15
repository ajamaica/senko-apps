import WebKit
import XCTest
@testable import Senko

/// The clean-room B4 pieces: cookie backup (format, R5 migration, expiry),
/// history pruning and day headers, the start page's frequent sites, the site
/// tile and download progress text.
@MainActor
final class BrowserB4Tests: XCTestCase {
    private let fm = FileManager.default
    private var appSupport: URL { fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0] }
    private var backupDir: URL { appSupport.appendingPathComponent("BrowserCookieBackup", isDirectory: true) }
    private var parked: URL?
    private var cookieStore: WKHTTPCookieStore { WKWebsiteDataStore.default().httpCookieStore }

    override func setUp() async throws {
        let park = fm.temporaryDirectory.appendingPathComponent("b4-park-\(UUID().uuidString)")
        if fm.fileExists(atPath: backupDir.path) {
            try fm.createDirectory(at: park, withIntermediateDirectories: true)
            try fm.moveItem(at: backupDir, to: park.appendingPathComponent("dir"))
            parked = park
        }
        await removeTestCookies()
    }

    override func tearDown() async throws {
        await removeTestCookies()
        try? fm.removeItem(at: backupDir)
        if let parked {
            try fm.moveItem(at: parked.appendingPathComponent("dir"), to: backupDir)
            try? fm.removeItem(at: parked)
        }
    }

    private func removeTestCookies() async {
        for c in await cookieStore.allCookies() where c.domain.hasSuffix("b4test") || c.domain.hasSuffix("-b4.co.uk") {
            await cookieStore.deleteCookie(c)
        }
    }

    private func text(_ name: String) -> String? {
        // The files are sealed: read through the store.
        CookieBackupStore.shared.backupText(fileNamed: name)
    }

    private func visits() -> [String: Double] {
        (text(".lastVisit.json").flatMap { try? JSONDecoder().decode([String: Double].self, from: Data($0.utf8)) }) ?? [:]
    }

    // MARK: - Cookie backup

    func testNetscapeRoundTripToleratesCRLFAndKeepsExpiry() {
        let entries = [
            CookieBackupStore.Entry(domain: ".a.b4test", path: "/", name: "s", value: "v w", secure: true, httpOnly: true,
                                    expires: 1_900_000_000),
            CookieBackupStore.Entry(domain: "x.a.b4test", path: "/p", name: "t", value: "", secure: false, httpOnly: false,
                                    expires: 0),
        ]
        let text = CookieBackupStore.render(entries)
        XCTAssertTrue(text.hasPrefix(CookieBackupStore.header))
        XCTAssertTrue(text.hasSuffix("\n"))
        XCTAssertEqual(CookieBackupStore.parse(text), entries)
        XCTAssertEqual(CookieBackupStore.parse(text.replacingOccurrences(of: "\n", with: "\r\n")), entries)
        XCTAssertTrue(CookieBackupStore.parse("a.b4test\tFALSE\t/\tFALSE\t-5\tn\tv\n").isEmpty, "negative expiry is malformed")
    }

    func testEntryExpiryFromCookie() throws {
        // Foundation caps cookie expiry at about 400 days, so stay well inside it.
        let whole = (Date().timeIntervalSince1970 + 30 * 86_400).rounded(.down)
        let fractional = try XCTUnwrap(HTTPCookie(properties: [.name: "n", .value: "v", .domain: "e.b4test", .path: "/",
                                                               .expires: Date(timeIntervalSince1970: whole + 0.9)]))
        XCTAssertEqual(CookieBackupStore.Entry(fractional).expires, Int64(whole), "whole seconds, rounded down")
        let session = try XCTUnwrap(HTTPCookie(properties: [.name: "n", .value: "v", .domain: "e.b4test", .path: "/"]))
        XCTAssertEqual(CookieBackupStore.Entry(session).expires, 0)
        XCTAssertNil(CookieBackupStore.Entry(session).cookie?.expiresDate)
        let back = try XCTUnwrap(CookieBackupStore.Entry(fractional).cookie)
        XCTAssertEqual(back.expiresDate?.timeIntervalSince1970, whole)
    }

    /// R5: sites under a shared second level are grouped by their own
    /// registrable domain.
    func testSiteGroupingUsesRegistrableDomain() {
        XCTAssertEqual(CookieBackupStore.site(of: ".shop.example.co.uk"), "example.co.uk")
        XCTAssertEqual(CookieBackupStore.site(of: "news.other.co.uk"), "other.co.uk")
        XCTAssertEqual(CookieBackupStore.site(of: "api.one.b4test"), "one.b4test")
    }

    /// R5 migration: a file written under the old rule (`co.uk.txt`) is split
    /// into per-site files, which inherit its visit time; the old file and
    /// visit key go.
    func testOldSharedSuffixFileIsSplit() async throws {
        try fm.createDirectory(at: backupDir, withIntermediateDirectories: true)
        let visited = Date().timeIntervalSince1970 - 3_600
        try "{\"co.uk\":\(visited)}".write(to: backupDir.appendingPathComponent(".lastVisit.json"),
                                          atomically: true, encoding: .utf8)
        try ("shop.alpha-b4.co.uk\tFALSE\t/\tFALSE\t0\ta\t1\n" + "news.beta-b4.co.uk\tFALSE\t/\tFALSE\t0\tb\t2\n")
            .write(to: backupDir.appendingPathComponent("co.uk.txt"), atomically: true, encoding: .utf8)
        CookieBackupStore.shared.resetSyncThrottle()
        await CookieBackupStore.shared.syncIfNeeded()
        XCTAssertNil(text("co.uk.txt"), "the old shared file is gone")
        XCTAssertNotNil(text("alpha-b4.co.uk.txt"))
        XCTAssertNotNil(text("beta-b4.co.uk.txt"))
        let v = visits()
        XCTAssertNil(v["co.uk"])
        XCTAssertGreaterThanOrEqual(v["alpha-b4.co.uk"] ?? 0, visited)
        let names = Set(await cookieStore.allCookies().filter { $0.domain.hasSuffix("-b4.co.uk") }.map(\.name))
        XCTAssertEqual(names, ["a", "b"], "both cookies restored")
    }

    /// Self-review fix: clearing website data while a sync is in flight
    /// does not get undone by that sync.
    func testForgetAllDuringSyncWins() async throws {
        let cookie = try XCTUnwrap(HTTPCookie(properties: [.name: "keep", .value: "1", .domain: "race.b4test", .path: "/",
                                                           .expires: Date().addingTimeInterval(86_400)]))
        await cookieStore.setCookie(cookie)
        CookieBackupStore.shared.resetSyncThrottle()
        let sync = Task { await CookieBackupStore.shared.syncIfNeeded() }
        await Task.yield()   // the sync starts and waits on the cookie store
        CookieBackupStore.shared.forgetAll()
        await cookieStore.deleteCookie(cookie)
        await sync.value
        XCTAssertNil(text("race.b4test.txt"), "the in-flight sync wrote nothing back")
        let restored = await cookieStore.allCookies().contains { $0.name == "keep" && $0.domain == "race.b4test" }
        XCTAssertFalse(restored)
    }

    // MARK: - History

    func testHistoryPruneKeepsSevenDaysAndCap() {
        let now = Date()
        let fresh = (0..<10).map { BrowserHistoryEntry(url: "https://h\($0).b4test/", title: "", timestamp: now.addingTimeInterval(-Double($0))) }
        let old = BrowserHistoryEntry(url: "https://old.b4test/", title: "", timestamp: now.addingTimeInterval(-8 * 86_400))
        XCTAssertEqual(BrowserHistoryStore.pruned(fresh + [old], now: now).count, 10, "8-day-old entry pruned")
        let many = (0..<(BrowserHistoryStore.maxEntries + 20)).map {
            BrowserHistoryEntry(url: "https://m\($0).b4test/", title: "", timestamp: now.addingTimeInterval(-Double($0)))
        }
        let kept = BrowserHistoryStore.pruned(many, now: now)
        XCTAssertEqual(kept.count, BrowserHistoryStore.maxEntries)
        XCTAssertEqual(kept.first?.url, "https://m0.b4test/", "the newest stay")
    }

    func testHistoryDayHeaders() {
        XCTAssertEqual(BrowserHistoryView.header(for: Calendar.current.startOfDay(for: Date())), AppLocalized("Today"))
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date())!
        XCTAssertEqual(BrowserHistoryView.header(for: yesterday), AppLocalized("Yesterday"))
        let older = Calendar.current.date(byAdding: .day, value: -4, to: Date())!
        XCTAssertFalse(BrowserHistoryView.header(for: older).isEmpty)
    }

    // MARK: - Start page and tiles

    func testFrequentSites() {
        let now = Date()
        func e(_ url: String, _ ago: Double) -> BrowserHistoryEntry {
            BrowserHistoryEntry(url: url, title: "", timestamp: now.addingTimeInterval(-ago))
        }
        let sites = BrowserStartPage.frequentSites([
            e("https://www.b.b4test/x", 1), e("http://www.b.b4test/y", 50), e("https://b.b4test/z", 2),
            e("https://a.b4test/", 3), e("https://c.b4test/", 4), e("about:blank", 5),
            e("senko://workspace/trip/index.html", 6), e("senko://workspace/a/index.html", 7),
            e("senko://workspace/b/index.html", 8),
        ])
        XCTAssertEqual(sites.map(\.host), ["b.b4test", "a.b4test", "c.b4test"],
                       "by count, ties by name, www. stripped, local senko:// pages left out")
        XCTAssertEqual(sites.first?.url, "https://www.b.b4test", "scheme and host of the newest entry")
        let many = (0..<20).map { e("https://s\($0).b4test/", Double($0)) }
        XCTAssertEqual(BrowserStartPage.frequentSites(many).count, 8)
    }

    func testSiteTileIsStable() {
        XCTAssertEqual(BrowserSiteTile.hueIndex(for: "example.com"), BrowserSiteTile.hueIndex(for: "EXAMPLE.com"))
        XCTAssertTrue((0..<BrowserSiteTile.hues.count).contains(BrowserSiteTile.hueIndex(for: "a")))
        XCTAssertEqual(BrowserSiteTile.monogram(for: "www.wikipedia.org"), "W")
        XCTAssertEqual(BrowserSiteTile.monogram(for: "-"), "•")
    }

    func testProgressObserverText() async throws {
        let p = Progress(totalUnitCount: 2_000_000)
        p.completedUnitCount = 500_000
        let o = BrowserDownloadProgressObserver(p)
        XCTAssertEqual(o.text, "25% · 500 KB / 2 MB")
        let unknown = BrowserDownloadProgressObserver(Progress(totalUnitCount: -1))
        XCTAssertEqual(unknown.text, "Zero KB")
    }
}
