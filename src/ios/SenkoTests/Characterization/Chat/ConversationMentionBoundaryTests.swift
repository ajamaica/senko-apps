import XCTest
import CryptoKit
@testable import Senko

@MainActor final class ConversationMentionBoundaryTests: XCTestCase {
    private var harness: AgentLoopHarness?

    override func tearDown() async throws {
        if let harness { await harness.stop() }
        harness = nil
    }

    func testSessionCacheRetentionExpiryAndStaleScans() async throws {
        let h = AgentLoopHarness()
        harness = h
        await h.start()
        let second = await h.fx.makeSession(modelId: h.entries[0].model.id, title: "Mention fixture B")
        let tag = "mention-" + String(UUID().uuidString.prefix(8)) + "-"
        let modified = Date(timeIntervalSince1970: 1_500_000_000)
        func write(_ directory: URL, _ name: String) throws -> URL {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent(tag + name)
            try Data(name.utf8).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
            return url
        }
        let shared = try write(AIChatViewModel.senkoSharedPersistentDir, "shared.txt")
        defer {
            try? FileManager.default.removeItem(at: shared)
            FileMentionIndex.shared.invalidateCache(reason: "fixture cleanup")
        }
        _ = try write(AIChatViewModel.senkoWorkspacePersistentDir(for: h.sid), "a.txt")
        _ = try write(AIChatViewModel.senkoAttachmentsPersistentDir(for: h.sid), "attachment.txt")
        _ = try write(AIChatViewModel.senkoBrowserPersistentDir(for: h.sid), "excluded-browser.jpg")
        _ = try write(AIChatViewModel.senkoWorkspacePersistentDir(for: second), "b.txt")
        let index = FileMentionIndex.shared
        var elapsed: TimeInterval = 0
        index.now = { Date().addingTimeInterval(elapsed) }
        defer { index.now = { Date() } }
        var records: [[String: Any]] = []
        func capture(_ stage: String) {
            let entries: [[String: Any]] = index.entries.filter { $0.linuxPath.contains(tag) }.sorted { $0.linuxPath < $1.linuxPath }.map {
                ["path": $0.linuxPath.replacingOccurrences(of: tag, with: "fixture-"),
                 "scope": $0.scope.rawValue, "directory": $0.isDirectory,
                 "modified": $0.modifiedAt.timeIntervalSince1970,
                 "name": $0.basename.replacingOccurrences(of: tag, with: "fixture-")]
            }
            records.append(["stage": stage, "entries": entries, "scanning": index.isScanning,
                "matches": index.matches(for: tag, limit: 100).map { $0.linuxPath.replacingOccurrences(of: tag, with: "fixture-") }])
        }
        func settle() async {
            let done = await h.waitUntil(timeout: 10) { !index.isScanning }
            XCTAssertTrue(done)
        }
        index.forceRefresh(sessionId: h.sid, keepingEntries: false)
        await settle()
        capture("session-a")
        _ = try write(AIChatViewModel.senkoWorkspacePersistentDir(for: h.sid), "new.txt")
        index.refreshIfNeeded(sessionId: h.sid)
        capture("fresh-cache-kept")
        elapsed += 31
        index.refreshIfNeeded(sessionId: h.sid)
        capture("expired-cache-keeps-visible-rows")
        await settle()
        capture("expired-cache-refreshed")
        index.forceRefresh(sessionId: second, keepingEntries: true)
        capture("session-switch-clears-old-rows")
        await settle()
        capture("session-b")
        index.forceRefresh(sessionId: h.sid, keepingEntries: false)
        index.forceRefresh(sessionId: second, keepingEntries: false)
        await settle()
        capture("stale-a-scan-discarded")
        index.invalidateCache(reason: "fixture")
        capture("invalidate-keeps-rows")
        index.refreshIfNeeded(sessionId: second)
        capture("invalidated-cache-restarts")
        await settle()
        capture("invalidated-cache-finished")
        index.forceRefresh(sessionId: nil, keepingEntries: false)
        await settle()
        let bytes = try JSONSerialization.data(withJSONObject: records, options: [.sortedKeys])
        XCTAssertEqual(SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(), "ec3eef0bd1e3d9f872f69af3a10f2217c2ac6e4385355ade6b4335243c8afdb3")
        let encoded = bytes.base64EncodedString()
        for (n, start) in stride(from: 0, to: encoded.count, by: 2048).enumerated() {
            let a = encoded.index(encoded.startIndex, offsetBy: start)
            let b = encoded.index(a, offsetBy: min(2048, encoded.count - start))
            print("MENTION_BOUNDARY_CHUNK \(n) \(encoded[a..<b]) END_CHUNK")
        }
        print("MENTION_BOUNDARY_SHA256 " + SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
        XCTAssertEqual(records.count, 10)
    }
}
