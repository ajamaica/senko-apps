import Security
import WebKit
import XCTest
@testable import Senko

/// The browser's cookie backups are sealed with a key kept in the Keychain
/// (this device only, after first unlock, never synced). Plain files left by
/// older builds are read once and written back sealed; a file that does not
/// open is dropped; the folder is excluded from device backup on every launch.
///
/// The backup folder is moved aside for each test and put back afterwards.
/// Test cookies use `*.sealtest` domains and are removed.
@MainActor
final class CookieBackupSealingTests: XCTestCase {
    private let fm = FileManager.default
    private var appSupport: URL { fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0] }
    private var backupDir: URL { appSupport.appendingPathComponent("BrowserCookieBackup", isDirectory: true) }
    private var parked: URL?
    private var cookieStore: WKHTTPCookieStore { WKWebsiteDataStore.default().httpCookieStore }
    private let expiry = Date(timeIntervalSince1970: (Date().timeIntervalSince1970).rounded(.down) + 30 * 86_400)

    override func setUp() async throws {
        let park = fm.temporaryDirectory.appendingPathComponent("seal-park-\(UUID().uuidString)")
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
        for c in await cookieStore.allCookies() where c.domain.hasSuffix("sealtest") {
            await cookieStore.deleteCookie(c)
        }
    }

    private func sync() async {
        CookieBackupStore.shared.resetSyncThrottle()
        await CookieBackupStore.shared.syncIfNeeded()
    }

    private func raw(_ name: String) -> Data? {
        try? Data(contentsOf: backupDir.appendingPathComponent(name))
    }

    private func cookie(_ name: String, _ value: String, domain: String) -> HTTPCookie {
        HTTPCookie(properties: [.name: name, .value: value, .domain: domain, .path: "/", .expires: expiry,
                                HTTPCookiePropertyKey("HttpOnly"): "TRUE"])!
    }

    func testBackupFilesHoldNoCookieText() async throws {
        await cookieStore.setCookie(cookie("sid", "made-up-secret-value", domain: ".one.sealtest"))
        await sync()
        let bytes = try XCTUnwrap(raw("one.sealtest.txt"))
        XCTAssertNil(bytes.range(of: Data("made-up-secret-value".utf8)), "the value is not readable in the file")
        XCTAssertNil(bytes.range(of: Data("Netscape".utf8)), "no plain cookies.txt text")
        let visits = try XCTUnwrap(raw(".lastVisit.json"))
        XCTAssertNil(visits.range(of: Data("one.sealtest".utf8)), "the visited sites are not readable either")
        XCTAssertEqual(CookieBackupStore.shared.backupText(fileNamed: "one.sealtest.txt")?.contains("\tsid\tmade-up-secret-value"), true,
                       "the store reads its own file back")
    }

    func testPlainFileFromAnOlderBuildIsSealedAndItsCookieKept() async throws {
        try fm.createDirectory(at: backupDir, withIntermediateDirectories: true)
        try "{\"two.sealtest\":\(Date().timeIntervalSince1970)}"
            .write(to: backupDir.appendingPathComponent(".lastVisit.json"), atomically: true, encoding: .utf8)
        try (CookieBackupStore.header + "#HttpOnly_.two.sealtest\tTRUE\t/\tTRUE\t\(Int(expiry.timeIntervalSince1970))\tlogin\tplain-old-value\n")
            .write(to: backupDir.appendingPathComponent("two.sealtest.txt"), atomically: true, encoding: .utf8)
        await sync()
        let restored = await cookieStore.allCookies().first { $0.name == "login" && $0.domain == ".two.sealtest" }
        XCTAssertEqual(restored?.value, "plain-old-value", "the sign-in survives the move to sealed files")
        let bytes = try XCTUnwrap(raw("two.sealtest.txt"))
        XCTAssertNil(bytes.range(of: Data("plain-old-value".utf8)), "the plain file is gone, written back sealed")
        XCTAssertNil(try XCTUnwrap(raw(".lastVisit.json")).range(of: Data("two.sealtest".utf8)))
    }

    func testFileThatDoesNotOpenIsDropped() async throws {
        await cookieStore.setCookie(cookie("k", "v", domain: "three.sealtest"))
        await sync()
        var bytes = try XCTUnwrap(raw("three.sealtest.txt"))
        bytes[bytes.count - 1] ^= 0xFF
        try bytes.write(to: backupDir.appendingPathComponent("three.sealtest.txt"))
        try (bytes.prefix(40) + Data(repeating: 7, count: 30)).write(to: backupDir.appendingPathComponent("gone.sealtest.txt"))
        await sync()
        XCTAssertFalse(fm.fileExists(atPath: backupDir.appendingPathComponent("gone.sealtest.txt").path), "dropped, not parsed")
        XCTAssertEqual(CookieBackupStore.shared.backupText(fileNamed: "three.sealtest.txt")?.contains("\tk\tv"), true,
                       "the live cookie is written again in place of the damaged file")
    }

    func testFolderIsExcludedFromBackupOnEveryLaunch() async throws {
        try fm.createDirectory(at: backupDir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = false
        var dir = backupDir
        try dir.setResourceValues(values)
        CookieBackupStore.shared.forgetExclusionCheck()
        await sync()
        var fresh = backupDir
        fresh.removeAllCachedResourceValues()
        XCTAssertEqual(try fresh.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
    }

    func testKeyIsThisDeviceOnlyAfterFirstUnlockAndNotSynced() async throws {
        await cookieStore.setCookie(cookie("k", "v", domain: "four.sealtest"))
        await sync()
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: CookieBackupStore.keyService,
            kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ]
        var found: CFTypeRef?
        XCTAssertEqual(SecItemCopyMatching(query as CFDictionary, &found), errSecSuccess)
        let items = try XCTUnwrap(found as? [[String: Any]])
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?[kSecAttrAccessible as String] as? String, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
        XCTAssertNotEqual((items.first?[kSecAttrSynchronizable as String] as? NSNumber)?.boolValue, true)
    }

    func testPlainFilesAreSealedAtLaunchWithoutABrowserSync() throws {
        try fm.createDirectory(at: backupDir, withIntermediateDirectories: true)
        try "{\"five.sealtest\":1}".write(to: backupDir.appendingPathComponent(".lastVisit.json"), atomically: true, encoding: .utf8)
        let plain = CookieBackupStore.header + "five.sealtest\tFALSE\t/\tFALSE\t0\tk\tplain-at-launch\n"
        try plain.write(to: backupDir.appendingPathComponent("five.sealtest.txt"), atomically: true, encoding: .utf8)
        CookieBackupStore.shared.sealPlainFiles()
        XCTAssertNil(try XCTUnwrap(raw("five.sealtest.txt")).range(of: Data("plain-at-launch".utf8)))
        XCTAssertNil(try XCTUnwrap(raw(".lastVisit.json")).range(of: Data("five.sealtest".utf8)))
        XCTAssertEqual(CookieBackupStore.shared.backupText(fileNamed: "five.sealtest.txt"), plain, "same content, sealed")
    }
}
