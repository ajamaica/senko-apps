import WebKit
import XCTest
@testable import Senko

/// The `senko://` scheme handler, the download center's agent report and
/// badge, and the history store (browser-automation spec §3.6, §6.4, §8.1;
/// scenarios 17, 18, 20).
@MainActor
final class BrowserSupportCharacterizationTests: XCTestCase {
    private var files: [URL] = []
    private var managers: [BrowserUseManager] = []

    override func tearDown() {
        for f in files { try? FileManager.default.removeItem(at: f) }
        for m in managers { m.webView.removeFromSuperview() }
    }

    // MARK: - senko:// (scenario 20)

    private func serve(_ ext: String, _ body: String = "x") async throws -> (contentType: String?, charset: String?, error: Bool) {
        let name = "char-scheme-\(UUID().uuidString).\(ext)"
        let url = SenkoPaths.shared.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: SenkoPaths.shared, withIntermediateDirectories: true)
        try Data(body.utf8).write(to: url)
        files.append(url)
        return try await load("senko://shared/\(name)")
    }

    private func load(_ address: String) async throws -> (contentType: String?, charset: String?, error: Bool) {
        let m = BrowserUseManager()
        managers.append(m)
        m.loadURL(address)
        for _ in 0..<200 {
            try await Task.sleep(nanoseconds: 50_000_000)
            if !m.isLoading { break }
        }
        if m.loadError != nil { return (nil, nil, true) }
        let ct = try await m.webView.evaluateJavaScript("document.contentType") as? String
        let cs = try await m.webView.evaluateJavaScript("document.characterSet") as? String
        return (ct, cs, false)
    }

    func testMimeTable() async throws {
        let table: [(String, String)] = [
            ("html", "text/html"), ("htm", "text/html"), ("css", "text/css"), ("txt", "text/plain"),
            ("log", "text/plain"), ("md", "text/markdown"), ("json", "application/json"),
            ("xml", "application/xml"), ("svg", "image/svg+xml"),
        ]
        for (ext, mime) in table {
            let got = try await serve(ext, ext == "svg" ? "<svg xmlns='http://www.w3.org/2000/svg'/>" : ext == "xml" ? "<a/>" : "x")
            XCTAssertEqual(got.contentType, mime, ext)
        }
        let v1 = try await serve("txt")
        XCTAssertEqual(v1.charset, "UTF-8", "text types declare UTF-8")
        // text/csv is served: iOS WebKit turns it into a download (leaving a blank text/html page),
        // while macOS WebKit renders it directly as text/csv.
        let csv = try await serve("csv", "a,b")
        #if targetEnvironment(macCatalyst)
        XCTAssertTrue(csv.contentType == "text/csv" || csv.contentType == "text/html")
        #else
        XCTAssertEqual(csv.contentType, "text/html")
        #endif
    }

    func testMissingFileFails() async throws {
        let got = try await load("senko://shared/char-missing-\(UUID().uuidString).txt")
        XCTAssertTrue(got.error)
    }

    func testSchemeHandlerAndPrintBridgeNames() {
        // Each tab has its own handler, bound to the tab's chat.
        let manager = BrowserUseManager()
        XCTAssertNotNil(manager.webView.configuration.urlSchemeHandler(forURLScheme: "senko") as? SenkoURLSchemeHandler)
        let script = BrowserUseManager.printBridgeScript()
        XCTAssertEqual(script.injectionTime, .atDocumentStart)
        XCTAssertTrue(script.isForMainFrameOnly)
        XCTAssertTrue(script.source.contains("senkoPrint"))
    }

    // MARK: - Download center (scenario 18)

    func testAgentReportAndBadge() {
        let c = BrowserDownloadCenter.shared
        let sid = "char-dl-\(UUID().uuidString)"
        XCTAssertNil(c.agentReport(for: sid))
        let progress = Progress(totalUnitCount: 2_000_000)
        progress.completedUnitCount = 500_000
        let a = c.began(sessionId: sid, filename: "a.zip", progress: progress)
        let b = c.began(sessionId: sid, filename: "b.pdf", progress: Progress(totalUnitCount: 0))
        XCTAssertEqual(c.badgeCount(for: sid), 2)
        c.finished(id: b, sizeText: "12 KB")
        let report = c.agentReport(for: sid)
        XCTAssertEqual(report, """
        [browser_downloads] The browser is handling file download(s) NATIVELY (triggered by page navigation/click, saved into this session's workspace):
        - a.zip: downloading 25% (500 KB / 2 MB) → saving to senko://workspace/a.zip
        - b.pdf: download COMPLETED (12 KB) → senko://workspace/b.pdf (shell path: /var/senko/workspace/b.pdf)
        Do NOT re-download these files with curl/wget in shell_execute. Completed files are already fully saved at the given path; for in-progress downloads, wait and check again (e.g. via a later browser_use call or shell `ls -l /var/senko/workspace/`) instead of downloading in parallel.
        """)
        let again = c.agentReport(for: sid)
        XCTAssertEqual(again, """
        [browser_downloads] The browser is handling file download(s) NATIVELY (triggered by page navigation/click, saved into this session's workspace):
        - a.zip: downloading 25% (500 KB / 2 MB) → saving to senko://workspace/a.zip
        Do NOT re-download these files with curl/wget in shell_execute. Completed files are already fully saved at the given path; for in-progress downloads, wait and check again (e.g. via a later browser_use call or shell `ls -l /var/senko/workspace/`) instead of downloading in parallel.
        """, "queued events are consumed once; in-flight lines repeat")

        var cancelled = false
        let x = c.began(sessionId: sid, filename: "x.bin", progress: Progress(totalUnitCount: -1), onCancel: { cancelled = true })
        c.cancel(id: x)
        XCTAssertTrue(cancelled)
        c.cancel(id: b)   // not downloading: ignored
        let entry = c.downloads(for: sid).first { $0.id == x }
        XCTAssertEqual(entry?.seen, true)
        XCTAssertEqual(entry?.state, .failed(reason: "Cancelled"))
        let cancelReport = c.agentReport(for: sid) ?? ""
        XCTAssertTrue(cancelReport.contains("- x.bin: download CANCELLED by the user — the partial file was removed. Do not assume this file exists."),
                      cancelReport)
        XCTAssertEqual(c.badgeCount(for: sid), 2, "a (downloading) + b (unseen); x was marked seen")
        c.markAllSeen(for: sid)
        XCTAssertEqual(c.badgeCount(for: sid), 1)
        c.failed(id: a, reason: "net")
        XCTAssertEqual(c.badgeCount(for: sid), 1, "failure re-marks unseen")
        c.clearFinished(for: sid)
        XCTAssertTrue(c.downloads(for: sid).isEmpty)
        _ = c.agentReport(for: sid)
    }

    func testEventReplacementPerFilename() {
        let c = BrowserDownloadCenter.shared
        let sid = "char-dl-\(UUID().uuidString)"
        let id = c.began(sessionId: sid, filename: "f.zip", progress: Progress(totalUnitCount: 1))
        c.failed(id: id, reason: "boom")
        let report = c.agentReport(for: sid) ?? ""
        XCTAssertFalse(report.contains("download started"))
        XCTAssertTrue(report.contains("- f.zip: download FAILED — boom"))
        c.dismiss(id: id)
        XCTAssertTrue(c.downloads(for: sid).isEmpty)
    }

    // MARK: - History (scenario 17)

    func testHistoryRecordDedupeAndFile() throws {
        let store = BrowserHistoryStore.shared
        let fileURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SenkoChat/browser_history.json")
        let saved = try? Data(contentsOf: fileURL)
        let savedEntries = store.entries
        defer {
            store.clearAll()
            if let saved { try? saved.write(to: fileURL) }
            _ = savedEntries
        }
        store.clearAll()
        XCTAssertEqual(try String(contentsOf: fileURL, encoding: .utf8), "[]")
        store.record(url: "", title: "x")
        store.record(url: "about:blank", title: "x")
        store.record(url: "https://a.chartest/", title: "A")
        store.record(url: "https://a.chartest/", title: "A again")
        store.record(url: "https://b.chartest/", title: "")
        store.record(url: "https://a.chartest/", title: "A")
        XCTAssertEqual(store.entries.map(\.url), ["https://a.chartest/", "https://b.chartest/", "https://a.chartest/"])
        XCTAssertEqual(store.entries[1].domain, "b.chartest")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: fileURL)) as? [[String: Any]])
        XCTAssertEqual(json.count, 3)
        XCTAssertEqual(json[0].keys.sorted(), ["id", "timestamp", "title", "url"])
        let ts = try XCTUnwrap(json[0]["timestamp"] as? Double)
        XCTAssertEqual(ts, Date().timeIntervalSinceReferenceDate, accuracy: 60, "reference-date seconds (R10)")
        XCTAssertEqual(store.groupedByDay.count, 1)
        XCTAssertEqual(store.groupedByDay.first?.entries.first?.url, "https://a.chartest/")
    }
}
