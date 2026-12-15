import WebKit
import XCTest
@testable import Senko

/// Cookie backup files (Netscape cookies.txt per registrable domain plus the
/// visit map), the restore of wiped cookies, retention and the domain cap,
/// the legacy JSON migration, and the `get_cookies` / `set_cookies` actions
/// including the env-file contract (browser-automation spec §4.17–§4.18, §7;
/// scenarios 13, 16).
///
/// The backup directory and the legacy file are moved aside for each test and
/// put back afterwards. Test cookies use `*.chartest` domains and are removed.
@MainActor
final class BrowserCookieCharacterizationTests: XCTestCase {
    private let fm = FileManager.default
    private var appSupport: URL { fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0] }
    private var backupDir: URL { appSupport.appendingPathComponent("BrowserCookieBackup", isDirectory: true) }
    private var legacyFile: URL { appSupport.appendingPathComponent("BrowserCookieBackup.json") }
    private var parked: URL!
    private var cookieStore: WKHTTPCookieStore { WKWebsiteDataStore.default().httpCookieStore }
    private var pages: [BrowserFixturePage] = []
    private var sessions: [String] = []

    override func setUp() async throws {
        parked = CharTemp.directory("cookie-park")
        if fm.fileExists(atPath: backupDir.path) { try fm.moveItem(at: backupDir, to: parked.appendingPathComponent("dir")) }
        if fm.fileExists(atPath: legacyFile.path) { try fm.moveItem(at: legacyFile, to: parked.appendingPathComponent("legacy.json")) }
        await removeTestCookies()
    }

    override func tearDown() async throws {
        for p in pages { p.close() }
        for s in sessions { await ChatStore.shared.deleteSessionLocalOnly(s) }
        await removeTestCookies()
        try? fm.removeItem(at: backupDir)
        try? fm.removeItem(at: legacyFile)
        if fm.fileExists(atPath: parked.appendingPathComponent("dir").path) {
            try fm.moveItem(at: parked.appendingPathComponent("dir"), to: backupDir)
        }
        if fm.fileExists(atPath: parked.appendingPathComponent("legacy.json").path) {
            try fm.moveItem(at: parked.appendingPathComponent("legacy.json"), to: legacyFile)
        }
    }

    private func removeTestCookies() async {
        for c in await cookieStore.allCookies() where c.domain.hasSuffix("chartest") || c.domain.hasSuffix("co.uk") {
            await cookieStore.deleteCookie(c)
        }
    }

    private func liveTestCookies() async -> [HTTPCookie] {
        await cookieStore.allCookies().filter { $0.domain.hasSuffix("chartest") }
    }

    private func cookie(_ name: String, _ value: String, domain: String, path: String = "/",
                        secure: Bool = false, httpOnly: Bool = false, expires: Date? = nil) -> HTTPCookie {
        var p: [HTTPCookiePropertyKey: Any] = [.name: name, .value: value, .domain: domain, .path: path]
        if secure { p[.secure] = "TRUE" }
        if httpOnly { p[HTTPCookiePropertyKey("HttpOnly")] = "TRUE" }
        if let expires { p[.expires] = expires }
        return HTTPCookie(properties: p)!
    }

    /// A whole-second expiry 30 days out (WebKit caps expiries at ~400 days).
    private let exp = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 / 1).rounded(.down) + 30 * 86_400)
    private var expText: String { String(Int(exp.timeIntervalSince1970)) }

    private func sync() async {
        CookieBackupStore.shared.resetSyncThrottle()
        await CookieBackupStore.shared.syncIfNeeded()
    }

    private func text(_ name: String) -> String? {
        // The files are sealed: read through the store.
        CookieBackupStore.shared.backupText(fileNamed: name)
    }

    private func visits() -> [String: Double] {
        (text(".lastVisit.json").flatMap { try? JSONDecoder().decode([String: Double].self, from: Data($0.utf8)) }) ?? [:]
    }

    // MARK: - Netscape file (scenario 16)

    func testBackupFileBytes() async throws {
        await cookieStore.setCookie(cookie("sid", "v1", domain: ".one.chartest", secure: true, httpOnly: true, expires: exp))
        await cookieStore.setCookie(cookie("a", "x y", domain: "api.one.chartest", path: "/p", expires: exp))
        await sync()
        XCTAssertEqual(text("one.chartest.txt"), """
        # Netscape HTTP Cookie File
        # Written by Senko CookieBackupStore — do not edit while the app runs

        #HttpOnly_.one.chartest\tTRUE\t/\tTRUE\t\(expText)\tsid\tv1
        api.one.chartest\tFALSE\t/p\tFALSE\t\(expText)\ta\tx y

        """)
        XCTAssertNotNil(visits()["one.chartest"])
        // File protection is not observable on the simulator (no data protection).
        let excluded = try backupDir.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
        XCTAssertEqual(excluded, true)
    }

    func testWipedCookieIsRestored() async throws {
        let c = cookie("login", "secret", domain: ".two.chartest", secure: true, httpOnly: true, expires: exp)
        await cookieStore.setCookie(c)
        await sync()
        await cookieStore.deleteCookie(c)
        await sync()
        let back = await liveTestCookies().first { $0.name == "login" }
        XCTAssertEqual(back?.value, "secret")
        XCTAssertEqual(back?.domain, ".two.chartest")
        XCTAssertEqual(back?.isHTTPOnly, true)
        XCTAssertEqual(back?.isSecure, true)
        XCTAssertEqual(back?.expiresDate, exp)
    }

    func testHandWrittenFileParsing() async throws {
        try fm.createDirectory(at: backupDir, withIntermediateDirectories: true)
        let now = Date().timeIntervalSince1970
        try "{\"three.chartest\":\(now)}".write(to: backupDir.appendingPathComponent(".lastVisit.json"), atomically: true, encoding: .utf8)
        try """
        # comment
        #HttpOnly_three.chartest\tTRUE\t/\tFALSE\t0\thttp\t1
        three.chartest\tFALSE\t/\tFALSE\t0\tplain\t2
        three.chartest\tFALSE\t/\tFALSE\t0\tsix\tfields\textra
        short\tline
        three.chartest\tFALSE\t/\tFALSE\t1\texpired\t3
        """.write(to: backupDir.appendingPathComponent("three.chartest.txt"), atomically: true, encoding: .utf8)
        await sync()
        let live = await liveTestCookies().sorted { $0.name < $1.name }
        XCTAssertEqual(live.map { "\($0.name)|\($0.domain)|\($0.isHTTPOnly)|\($0.isSessionOnly)" },
                       ["http|.three.chartest|true|true", "plain|three.chartest|false|true"],
                       "TRUE + bare domain gains a dot; 0 expiry = session; malformed and expired lines dropped")
    }

    func testUnchangedFileNotRewritten() async throws {
        await cookieStore.setCookie(cookie("k", "v", domain: "four.chartest", expires: exp))
        await sync()
        let url = backupDir.appendingPathComponent("four.chartest.txt")
        let pinned = Date(timeIntervalSince1970: 1_600_000_000)
        try fm.setAttributes([.modificationDate: pinned], ofItemAtPath: url.path)
        await sync()
        XCTAssertEqual(try fm.attributesOfItem(atPath: url.path)[.modificationDate] as? Date, pinned)
    }

    func testOldDomainDroppedAndNotRestored() async throws {
        try fm.createDirectory(at: backupDir, withIntermediateDirectories: true)
        let old = Date().timeIntervalSince1970 - 31 * 86_400
        try "{\"old.chartest\":\(old)}".write(to: backupDir.appendingPathComponent(".lastVisit.json"), atomically: true, encoding: .utf8)
        try "old.chartest\tFALSE\t/\tFALSE\t0\tgone\t1\n".write(to: backupDir.appendingPathComponent("old.chartest.txt"), atomically: true, encoding: .utf8)
        await sync()
        XCTAssertNil(text("old.chartest.txt"))
        XCTAssertNil(visits()["old.chartest"])
        let live = await liveTestCookies()
        XCTAssertTrue(live.isEmpty)
    }

    func testDomainCapDropsOldestWithoutLiveCookies() async throws {
        try fm.createDirectory(at: backupDir, withIntermediateDirectories: true)
        let now = Date().timeIntervalSince1970
        var map: [String: Double] = [:]
        for i in 0..<1001 { map["d\(i).chartest"] = now - Double(1001 - i) }   // d0 oldest
        try JSONEncoder().encode(map).write(to: backupDir.appendingPathComponent(".lastVisit.json"))
        let liveOther = Set(await cookieStore.allCookies().map { $0.domain })
        await sync()
        let v = visits()
        XCTAssertEqual(v.count, 1000)
        XCTAssertNil(v["d0.chartest"])
        XCTAssertNotNil(v["d1000.chartest"])
        _ = liveOther
    }

    func testLegacyJSONMigratedAndDeleted() async throws {
        try """
        [{"name":"old","value":"1","domain":"legacy.chartest","path":"/","secure":false,"httpOnly":true}]
        """.write(to: legacyFile, atomically: true, encoding: .utf8)
        try fm.createDirectory(at: backupDir, withIntermediateDirectories: true)
        try "{\"legacy.chartest\":\(Date().timeIntervalSince1970)}".write(to: backupDir.appendingPathComponent(".lastVisit.json"), atomically: true, encoding: .utf8)
        await sync()
        XCTAssertFalse(fm.fileExists(atPath: legacyFile.path))
        XCTAssertEqual(text("legacy.chartest.txt")?.components(separatedBy: "\n").last(where: { !$0.isEmpty }),
                       "#HttpOnly_legacy.chartest\tFALSE\t/\tFALSE\t0\told\t1")
        let restored = await liveTestCookies().first { $0.name == "old" }
        XCTAssertNotNil(restored)
    }

    func testReconcileAfterUserDelete() async throws {
        let a = cookie("a", "1", domain: "x.five.chartest", expires: exp)
        let b = cookie("b", "2", domain: "y.five.chartest", expires: exp)
        await cookieStore.setCookie(a)
        await cookieStore.setCookie(b)
        await sync()
        await cookieStore.deleteCookie(a)
        await CookieBackupStore.shared.reconcileDomainAfterUserEdit(".x.five.chartest")
        XCTAssertEqual(text("five.chartest.txt")?.contains("\ta\t1"), false)
        XCTAssertEqual(text("five.chartest.txt")?.contains("\tb\t2"), true)
        await cookieStore.deleteCookie(b)
        await CookieBackupStore.shared.reconcileDomainAfterUserEdit("y.five.chartest")
        XCTAssertNil(text("five.chartest.txt"))
        XCTAssertNil(visits()["five.chartest"])
    }

    func testNoteVisitAndForgetAll() async {
        CookieBackupStore.shared.noteVisit(url: URL(string: "https://a.b.six.chartest/x"))
        XCTAssertNotNil(visits()["six.chartest"])
        CookieBackupStore.shared.forgetAll()
        XCTAssertFalse(fm.fileExists(atPath: backupDir.appendingPathComponent(".lastVisit.json").path))
    }

    /// R5 (fix): the registrable domain of `a.example.co.uk` is
    /// `example.co.uk`, not `co.uk`.
    func testRegistrableDomainUsesPublicSuffix() {
        CookieBackupStore.shared.noteVisit(url: URL(string: "https://a.example.co.uk/"))
        XCTAssertNotNil(visits()["example.co.uk"])
    }

    // MARK: - get_cookies / set_cookies (scenario 13)

    private func page(host: String = "https://www.seven.chartest/page") async throws -> BrowserFixturePage {
        let p = try await BrowserFixturePage("<body>c</body>")
        p.manager.webView.loadHTMLString("<body>c</body>", baseURL: URL(string: host))
        for _ in 0..<100 where p.manager.webView.url?.absoluteString != host {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        pages.append(p)
        return p
    }

    func testSetCookiesAliasMatrix() async throws {
        let p = try await page()
        let r = try await p.run(#"""
        {"action":"set_cookies","cookies":[
          {"name":"h","value":"1","httpOnly":true,"expirationDate":\#(expText).75},
          {"Name":"s","VALUE":2,"secure":"yes","path":"/a"},
          {"name":"d","value":"3","domain":".seven.chartest","http_only":1,"expires":0,"sameSite":"Strict"},
          {"name":"nv"},
          {"value":"x"}
        ]}
        """#)
        XCTAssertTrue(r.success, r.text)
        XCTAssertEqual(r.text, "Set 3 cookie(s) for .seven.chartest, www.seven.chartest: h, s, d\nSkipped 2 invalid entry(ies): (missing name/value), (missing name/value)",
                       "names in input order; a missing value is not named")
        let live = await liveTestCookies().sorted { $0.name < $1.name }
        XCTAssertEqual(live.map { "\($0.name)=\($0.value)|\($0.domain)|\($0.path)|sec=\($0.isSecure)|ho=\($0.isHTTPOnly)|session=\($0.isSessionOnly)" }, [
            "d=3|.seven.chartest|/|sec=false|ho=true|session=true",
            "h=1|www.seven.chartest|/|sec=false|ho=true|session=false",
            "s=2|www.seven.chartest|/a|sec=true|ho=false|session=true",
        ])
        XCTAssertEqual(live.first { $0.name == "h" }?.expiresDate?.timeIntervalSince1970 ?? 0, exp.timeIntervalSince1970 + 0.75, accuracy: 1)
    }

    func testSetCookiesErrors() async throws {
        let p = try await page()
        var r = try await p.run(#"{"action":"set_cookies"}"#)
        XCTAssertFalse(r.success)
        XCTAssertTrue(r.text.hasPrefix("Error: "), r.text)
        r = try await p.run(#"{"action":"set_cookies","cookies":[]}"#)
        XCTAssertFalse(r.success)
        r = try await p.run(#"{"action":"set_cookies","cookies":[{"name":"x"}]}"#)
        XCTAssertEqual(r.text, "Error: set_cookies: no cookies were set (every entry was invalid: (missing name/value))")
    }

    func testGetCookiesWithoutSessionFailsAndEmptyTexts() async throws {
        let p = try await page()
        var r = try await p.run(#"{"action":"get_cookies"}"#)
        XCTAssertEqual(r.text, "No cookies found for www.seven.chartest.")
        XCTAssertTrue(r.success)
        XCTAssertEqual(r.pageURL, "https://www.seven.chartest/page")
        await cookieStore.setCookie(cookie("tok", "v", domain: ".seven.chartest"))
        r = try await p.run(#"{"action":"get_cookies","keywords":"nomatch"}"#)
        XCTAssertEqual(r.text, "No cookies found for www.seven.chartest matching keywords=\"nomatch\" (fuzzy=true).")
        r = try await p.run(#"{"action":"get_cookies"}"#)
        XCTAssertEqual(r.text, "Error: Cookie export requires a caller session")
    }

    func testGetCookiesEnvFileGolden() async throws {
        let session = await ChatStore.shared.createSession(modelId: "char")
        sessions.append(session.id)
        let p = try await page()
        p.manager.sessionIdProvider = { session.id }
        await cookieStore.setCookie(cookie("a-b", "it's", domain: ".seven.chartest"))
        await cookieStore.setCookie(cookie("other", "z", domain: "elsewhere.chartest"))
        let before = Int(Date().timeIntervalSince1970)
        let r = try await p.run(#"{"action":"get_cookies","keywords":["A-B"],"fuzzy":false}"#)
        let after = Int(Date().timeIntervalSince1970)
        XCTAssertTrue(r.success, r.text)
        let pathLine = try XCTUnwrap(r.text.components(separatedBy: "\n").first { $0.hasPrefix("  /var/senko/offloads/") })
        let guest = pathLine.trimmingCharacters(in: .whitespaces)
        let stamp = Int(guest.dropFirst("/var/senko/offloads/env_cookies_seven_chartest_".count).dropLast(3)) ?? -1
        XCTAssertTrue((before...after).contains(stamp), guest)
        XCTAssertEqual(r.text, """
        Retrieved 1 cookie(s) for current site www.seven.chartest with filter keywords="A-B" (fuzzy=false).

        Stored env file:
          \(guest)

        To use them in shell commands:
          . \(guest) && command

        Available cookie variables:
        - cookie: a-b
          env: COOKIE_A_B
          value_length: 4

        You may define your own alias variables when needed for compatibility, for example:
          . \(guest) && MY_VAR="$COOKIE_A_B" && command

        The raw cookie values are stored only in the env file and are not included in this tool response.
        """)
        XCTAssertFalse(r.text.contains("it's"))
        let host = CharDB.senkoBase.appendingPathComponent(session.id)
            .appendingPathComponent(String(guest.dropFirst("/var/senko/".count)))
        XCTAssertEqual(try String(contentsOf: host, encoding: .utf8),
                       "#!/bin/sh\nexport COOKIE_A_B='it'\\''s'\nexport BROWSER_COOKIE_HEADER='a-b=it'\\''s'\n")
    }

    /// R5 (fix): two sites under `.co.uk` get separate backup files, not one
    /// shared `co.uk.txt`.
    func testBackupGroupsByPublicSuffixAwareDomain() async throws {
        await cookieStore.setCookie(cookie("a", "1", domain: "shop.example.co.uk", expires: exp))
        await cookieStore.setCookie(cookie("b", "2", domain: "news.other.co.uk", expires: exp))
        await sync()
        XCTAssertNil(text("co.uk.txt"), "R5 fixed: no shared co.uk.txt")
        XCTAssertNotNil(text("example.co.uk.txt"))
        XCTAssertNotNil(text("other.co.uk.txt"))
    }
}
