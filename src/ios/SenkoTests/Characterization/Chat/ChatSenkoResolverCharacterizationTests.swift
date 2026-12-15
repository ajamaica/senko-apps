import UIKit
import WebKit
import XCTest
@testable import Senko

/// Chat spec part E (§E.1, §E.7, §E.12, test gaps E.24 1–5, 7–15): `senko://`
/// resolution with its session isolation, the cached resolver and media
/// fingerprint keys, share-URL sanitising, and the web load error mapping.
@MainActor
final class ChatSenkoResolverCharacterizationTests: XCTestCase {
    private var savedActive: String?
    private var cleanup: [URL] = []

    override func setUp() async throws {
        savedActive = AIChatViewModel.activeSessionId
    }

    override func tearDown() async throws {
        AIChatViewModel.activeSessionId = savedActive
        cleanup.forEach { try? FileManager.default.removeItem(at: $0) }
        cleanup = []
    }

    private func sessionFile(_ sid: String, _ relative: String, _ contents: String = "x") throws -> URL {
        let sessionDir = AIChatViewModel.senkoPersistentBase.appendingPathComponent(sid, isDirectory: true)
        let url = sessionDir.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: url)
        if !cleanup.contains(sessionDir) { cleanup.append(sessionDir) }
        return url
    }

    private func newSession() -> String { "char-res-\(UUID().uuidString)" }

    // MARK: - Resolution

    func testSessionLinksNeverResolveInAnotherSession() throws {
        let s1 = newSession(), s2 = newSession()
        let file = try sessionFile(s1, "attachments/a.png")
        let link = URL(string: "senko://attachments/a.png")!
        AIChatViewModel.activeSessionId = s1
        XCTAssertEqual(resolveSenkoFileURL(url: link)?.standardizedFileURL, file.standardizedFileURL)
        AIChatViewModel.activeSessionId = s2
        XCTAssertNil(resolveSenkoFileURL(url: link), "no cross-session fallback")
    }

    func testGlobalFoldersResolveWithoutASession() throws {
        AIChatViewModel.activeSessionId = nil
        let name = "char-\(UUID().uuidString.prefix(6)).md"
        let file = AIChatViewModel.senkoMemoryPersistentDir.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("m".utf8).write(to: file)
        cleanup.append(file)
        XCTAssertEqual(resolveSenkoFileURL(url: URL(string: "senko://memory/\(name)")!)?.standardizedFileURL,
                       file.standardizedFileURL)
        XCTAssertNil(resolveSenkoFileURL(url: URL(string: "senko://other/x")!))
        XCTAssertNil(resolveSenkoFileURL(url: URL(string: "senko:///nohost")!), "no host → nil")
    }

    func testDoubleEncodedLinksResolve() throws {
        let sid = newSession()
        let file = try sessionFile(sid, "attachments/my file.png")
        AIChatViewModel.activeSessionId = sid
        XCTAssertEqual(resolveSenkoFileURL(url: URL(string: "senko://attachments/my%2520file.png")!)?.standardizedFileURL,
                       file.standardizedFileURL)
        XCTAssertEqual(resolveSenkoFileURL(url: URL(string: "senko://attachments/my%20file.png")!)?.standardizedFileURL,
                       file.standardizedFileURL)
    }

    func testCachedResolverIsScopedBySession() throws {
        let s1 = newSession(), s2 = newSession()
        let file = try sessionFile(s1, "attachments/c.png")
        let link = URL(string: "senko://attachments/c.png")!
        AIChatViewModel.activeSessionId = s1
        XCTAssertEqual(resolveSenkoFileURLCached(url: link)?.standardizedFileURL, file.standardizedFileURL)
        AIChatViewModel.activeSessionId = s2
        XCTAssertNil(resolveSenkoFileURLCached(url: link), "not the S1 entry")
    }

    // MARK: - Fingerprint keys

    func testFingerprintKeyFormatAndTwoSecondCache() throws {
        let sid = newSession()
        let file = try sessionFile(sid, "attachments/f-\(UUID().uuidString.prefix(4)).txt", "12345")
        AIChatViewModel.activeSessionId = sid
        let link = "senko://attachments/\(file.lastPathComponent)"
        let key = senkoMediaCacheKey(for: link)
        var st = stat()
        XCTAssertEqual(stat(file.path, &st), 0)
        XCTAssertEqual(key, "\(link)|5|\(st.st_mtimespec.tv_sec).\(st.st_mtimespec.tv_nsec)")

        try Data("1234567".utf8).write(to: file)
        XCTAssertEqual(senkoMediaCacheKey(for: link), key, "within 2 s the cached fingerprint is served")
        let changed = expectation(description: "key changes after 2 s")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { changed.fulfill() }
        wait(for: [changed], timeout: 5)
        let later = senkoMediaCacheKey(for: link)
        XCTAssertNotEqual(later, key)
        XCTAssertTrue(later.hasPrefix("\(link)|7|"), later)

        XCTAssertEqual(senkoMediaCacheKey(for: "https://x.y/a.png"), "https://x.y/a.png")
        let missing = "senko://attachments/missing-\(UUID().uuidString).png"
        XCTAssertEqual(senkoMediaCacheKey(for: missing), missing, "an unresolvable link keys on itself")
        XCTAssertEqual(senkoMediaCacheKey(for: ""), "", "an unparseable string keys on itself")
        XCTAssertEqual(senkoMediaCacheKey(for: "not a url ¶"), "not%20a%20url%20%C2%B6",
                       "a string URL(string:) can encode keys on the encoded URL")
    }

    func testExtensionSets() {
        XCTAssertEqual(senkoAudioExtensions, ["mp3", "m4a", "wav", "aac", "ogg", "flac"])
        XCTAssertEqual(senkoVideoExtensions, ["mp4", "mov", "m4v", "avi", "mkv", "webm"])
        XCTAssertEqual(senkoImageExtensions, ["png", "jpg", "jpeg", "gif", "webp", "bmp", "tiff"])
        XCTAssertEqual(senkoMarkdownExtensions, ["md", "markdown"])
        XCTAssertEqual(senkoHTMLExtensions, ["html", "htm", "svg"])
        XCTAssertEqual(senkoDocumentExtensions, ["pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key", "rtf", "rtfd"])
        XCTAssertEqual(senkoTextExtensions.count, 34)
        XCTAssertTrue(senkoTextExtensions.isSuperset(of: ["txt", "json", "swift", "dockerfile", "gitignore", "env"]))
    }

    func testURLIsIdentifiableByItsAbsoluteString() {
        let url = URL(string: "senko://workspace/a.html")!
        XCTAssertEqual(url.id as? String, url.absoluteString)
    }

    // MARK: - Share sanitising

    private func temp(_ name: String, _ contents: String = "data") throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("char-share-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        cleanup.append(dir)
        let url = dir.appendingPathComponent(name)
        try Data(contents.utf8).write(to: url)
        return url
    }

    func testShareSanitising() throws {
        XCTAssertNil(SenkoShareSheet.sanitizedShareURL(try temp("report.pdf")), "a registered extension needs no copy")

        let weird = try temp("data.weird-ext!", "bytes")
        let copy = try XCTUnwrap(SenkoShareSheet.sanitizedShareURL(weird))
        let requestDirectory = copy.deletingLastPathComponent()
        cleanup.append(requestDirectory)
        XCTAssertNotNil(UUID(uuidString: requestDirectory.lastPathComponent))
        XCTAssertEqual(requestDirectory.deletingLastPathComponent().lastPathComponent, "SenkoSharedFiles")
        XCTAssertNotNil(copy.lastPathComponent.range(of: #"^data-\d+\.bin$"#, options: .regularExpression), copy.lastPathComponent)
        XCTAssertEqual(try Data(contentsOf: copy), Data("bytes".utf8))

        let second = try XCTUnwrap(SenkoShareSheet.sanitizedShareURL(try temp("data.weird-ext!", "new bytes")))
        cleanup.append(second.deletingLastPathComponent())
        XCTAssertNotEqual(copy, second)
        XCTAssertNotEqual(requestDirectory, second.deletingLastPathComponent())
        XCTAssertEqual(try Data(contentsOf: copy), Data("bytes".utf8), "a later share must not overwrite the first")
        XCTAssertEqual(try Data(contentsOf: second), Data("new bytes".utf8))

        let cjk = try XCTUnwrap(SenkoShareSheet.sanitizedShareURL(try temp("日本.zzzzzzzzz")))
        cleanup.append(cjk.deletingLastPathComponent())
        XCTAssertNotNil(cjk.lastPathComponent.range(of: #"^share-\d+\.bin$"#, options: .regularExpression), cjk.lastPathComponent)

        XCTAssertNil(SenkoShareSheet.sanitizedShareURL(URL(fileURLWithPath: "/nonexistent/\(UUID().uuidString).weird-ext!")))
        XCTAssertNil(SenkoShareSheet.sanitizedShareURL(URL(string: "https://x.y/a")!))
    }

    // MARK: - Web load errors

    private func urlError(_ code: Int, url: URL? = nil) -> NSError {
        var info: [String: Any] = [:]
        if let url { info[NSURLErrorFailingURLErrorKey] = url }
        return NSError(domain: NSURLErrorDomain, code: code, userInfo: info)
    }

    func testBenignCancellationsShowNoError() {
        XCTAssertNil(WebLoadError(error: urlError(NSURLErrorCancelled)))
        XCTAssertNil(WebLoadError(error: NSError(domain: WKError.errorDomain, code: 102)))
    }

    func testErrorGlyphsAndHostInMessage() throws {
        let host = URL(string: "https://nohost.invalid/")!
        let cannotFind = try XCTUnwrap(WebLoadError(error: urlError(NSURLErrorCannotFindHost, url: host)))
        XCTAssertEqual(cannotFind.systemImage, "wifi.exclamationmark")
        XCTAssertTrue(cannotFind.message.contains("nohost.invalid"), cannotFind.message)
        XCTAssertEqual(cannotFind.failedURL, host)

        XCTAssertEqual(WebLoadError(error: urlError(NSURLErrorNotConnectedToInternet))?.systemImage, "wifi.slash")
        XCTAssertEqual(WebLoadError(error: urlError(NSURLErrorTimedOut))?.systemImage, "clock.badge.exclamationmark")
        XCTAssertEqual(WebLoadError(error: urlError(NSURLErrorServerCertificateUntrusted))?.systemImage, "lock.slash")
        XCTAssertEqual(WebLoadError(error: urlError(NSURLErrorBadURL))?.systemImage, "exclamationmark.triangle")
        let posix = try XCTUnwrap(WebLoadError(error: NSError(domain: NSPOSIXErrorDomain, code: 1),
                                               failedURL: URL(string: "https://posix.example/")))
        XCTAssertEqual(posix.systemImage, "exclamationmark.triangle")
        XCTAssertTrue(posix.message.contains("posix.example"), posix.message)
    }

    func testTheErrorsOwnURLWinsOverTheHint() throws {
        let fromError = URL(string: "https://error.example/")!
        let e = try XCTUnwrap(WebLoadError(error: urlError(NSURLErrorTimedOut, url: fromError),
                                           failedURL: URL(string: "https://hint.example/")))
        XCTAssertEqual(e.failedURL, fromError)
        XCTAssertTrue(e.message.contains("error.example"), e.message)
    }
}
