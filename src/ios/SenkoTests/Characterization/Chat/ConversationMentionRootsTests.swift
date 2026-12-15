import XCTest
import ObjectiveC
import CryptoKit
@testable import Senko

@MainActor final class ConversationMentionRootsTests: XCTestCase {
    func testSharedAndMountedRootsWithoutASession() async throws {
        let tag = "mention-roots-" + String(UUID().uuidString.prefix(8))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(tag)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let modified = Date(timeIntervalSince1970: 1_500_000_000)
        var sharedFiles: [URL] = []
        defer { for file in sharedFiles { try? FileManager.default.removeItem(at: file) } }
        for root in [AIChatViewModel.senkoSkillsPersistentDir, AIChatViewModel.senkoMemoryPersistentDir] {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let file = root.appendingPathComponent(tag + ".txt")
            try Data("root fixture".utf8).write(to: file)
            try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: file.path)
            sharedFiles.append(file)
        }
        for path in ["root.txt", "one/two/third.txt", "one/two/three/fourth.txt", ".hidden", "node_modules/excluded"] {
            let file = directory.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(path.utf8).write(to: file)
        }
        func setFixtureDates() throws {
            let walker = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil)!
            for case let file as URL in walker {
                try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: file.path)
            }
        }
        try setFixtureDates()
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: directory.path)

        // Only the public Foundation access result is controlled. The real mount
        // store, root planning, traversal and publication still execute.
        let begin = try XCTUnwrap(class_getInstanceMethod(NSURL.self, NSSelectorFromString("startAccessingSecurityScopedResource")))
        let end = try XCTUnwrap(class_getInstanceMethod(NSURL.self, NSSelectorFromString("stopAccessingSecurityScopedResource")))
        let beginOriginal = method_getImplementation(begin), endOriginal = method_getImplementation(end)
        typealias Begin = @convention(c) (AnyObject, Selector) -> Bool
        typealias End = @convention(c) (AnyObject, Selector) -> Void
        let beginBlock: @convention(block) (NSURL) -> Bool = { url in
            if url.path?.contains(tag) == true { return true }
            return unsafeBitCast(beginOriginal, to: Begin.self)(url, NSSelectorFromString("startAccessingSecurityScopedResource"))
        }
        let endBlock: @convention(block) (NSURL) -> Void = { url in
            if url.path?.contains(tag) != true {
                unsafeBitCast(endOriginal, to: End.self)(url, NSSelectorFromString("stopAccessingSecurityScopedResource"))
            }
        }
        let beginReplacement = imp_implementationWithBlock(beginBlock), endReplacement = imp_implementationWithBlock(endBlock)
        method_setImplementation(begin, beginReplacement); method_setImplementation(end, endReplacement)
        defer {
            method_setImplementation(begin, beginOriginal); method_setImplementation(end, endOriginal)
            imp_removeBlock(beginReplacement); imp_removeBlock(endReplacement)
        }
        let manager = MountedFoldersManager.shared
        let mount = try manager.add(pickedURL: directory, customName: tag, userAllowWrite: false)
        defer { manager.remove(id: mount.id) }
        XCTAssertNotNil(manager.resolvedURL(for: mount.id))
        let index = FileMentionIndex.shared
        var records: [[String: Any]] = []
        for (label, session) in [("nil-session", Optional<String>.none), ("empty-session", ""), ("missing-session", tag)] {
            index.forceRefresh(sessionId: session, keepingEntries: false)
            let start = Date()
            while index.isScanning && Date().timeIntervalSince(start) < 10 { try await Task.sleep(nanoseconds: 10_000_000) }
            XCTAssertFalse(index.isScanning)
            let entries: [[String: Any]] = index.entries.filter { $0.linuxPath.contains(tag) }.sorted { $0.linuxPath < $1.linuxPath }.map {
                ["path": $0.linuxPath.replacingOccurrences(of: tag, with: "fixture"),
                 "scope": $0.scope.rawValue, "directory": $0.isDirectory,
                 "modified": $0.modifiedAt.timeIntervalSince1970,
                 "mount": $0.mountName?.replacingOccurrences(of: tag, with: "fixture") ?? "<nil>"]
            }
            records.append(["case": label, "entries": entries])
        }
        manager.remove(id: mount.id)
        index.forceRefresh(sessionId: nil, keepingEntries: false)
        let start = Date()
        while index.isScanning && Date().timeIntervalSince(start) < 10 { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertFalse(index.entries.contains { $0.mountName == tag })
        let bytes = try JSONSerialization.data(withJSONObject: records, options: [.sortedKeys])
        XCTAssertEqual(SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(), "95954de8bb6244905657ef5aef7e91e166d92bfc4702718ef7164a1d9f85486e")
        let encoded = bytes.base64EncodedString()
        for (n, start) in stride(from: 0, to: encoded.count, by: 2048).enumerated() {
            let a = encoded.index(encoded.startIndex, offsetBy: start)
            let b = encoded.index(a, offsetBy: min(2048, encoded.count - start))
            print("MENTION_ROOTS_CHUNK \(n) \(encoded[a..<b]) END_CHUNK")
        }
        print("MENTION_ROOTS_SHA256 " + SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
        XCTAssertEqual(records.count, 3)
    }
}
