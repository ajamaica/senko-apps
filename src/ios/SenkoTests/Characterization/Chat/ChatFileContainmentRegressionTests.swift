import Foundation
import XCTest
@testable import Senko

@MainActor
final class ChatFileContainmentRegressionTests: XCTestCase {
    private var active: String?
    private var directories: [URL] = []
    private var first = ""
    private var second = ""

    override func setUp() async throws {
        active = AIChatViewModel.activeSessionId
        first = "containment-\(UUID().uuidString)"
        second = first + "-sibling"
        for session in [first, second] {
            let root = AIChatViewModel.senkoPersistentBase.appendingPathComponent(session, isDirectory: true)
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
            directories.append(root)
            try FileManager.default.createDirectory(at: root.appendingPathComponent("outputs/nested"), withIntermediateDirectories: true)
            try Data(session.utf8).write(to: root.appendingPathComponent("outputs/owned.txt"))
        }
        AIChatViewModel.activeSessionId = first
    }

    override func tearDown() async throws {
        AIChatViewModel.activeSessionId = active
        for directory in directories.reversed() {
            try FileManager.default.removeItem(at: directory)
            XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        }
        directories = []
    }

    private func output(_ session: String) -> URL {
        AIChatViewModel.senkoPersistentBase.appendingPathComponent(session).appendingPathComponent("outputs")
    }

    private func assertDenied(_ url: URL, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNil(resolveSenkoFileURL(url: url, sessionID: first), file: file, line: line)
        XCTAssertNil(resolveSenkoFileURLCached(url: url, sessionID: first), file: file, line: line)
        XCTAssertNil(resolveSenkoFileURLForNativeText(url: url, sessionId: first), file: file, line: line)
        AIChatViewModel.activeSessionId = first
        XCTAssertNil(resolveSenkoFileURL(url: url), file: file, line: line)
        XCTAssertNil(resolveSenkoFileURLCached(url: url), file: file, line: line)
        XCTAssertNil(resolveSenkoFileURLForNativeText(url: url, sessionId: nil), file: file, line: line)
    }

    private func assertOwnFile(_ url: URL, file: StaticString = #filePath, line: UInt = #line) throws {
        let values = [resolveSenkoFileURL(url: url, sessionID: first),
                      resolveSenkoFileURLCached(url: url, sessionID: first),
                      resolveSenkoFileURLForNativeText(url: url, sessionId: first)]
        for value in values {
            let resolved = try XCTUnwrap(value, file: file, line: line)
            XCTAssertEqual(try Data(contentsOf: resolved), Data(first.utf8), file: file, line: line)
        }
    }

    func testParentTraversalCannotReadSiblingChat() throws {
        let url = try XCTUnwrap(URL(string: "senko://outputs/../../\(second)/outputs/owned.txt"))
        for selected in [nil, first, second] {
            AIChatViewModel.activeSessionId = selected
            assertDenied(url)
        }
    }

    func testEncodedTraversalCannotReadSiblingChat() throws {
        for parent in ["%2e%2e", "%2E%2E", "%252e%252e"] {
            assertDenied(try XCTUnwrap(URL(string: "senko://outputs/\(parent)/\(parent)/\(second)/outputs/owned.txt")))
        }
    }

    func testSymlinkCannotReadSiblingWithMatchingSessionPrefix() throws {
        try FileManager.default.createSymbolicLink(at: output(first).appendingPathComponent("alias"), withDestinationURL: output(second))
        assertDenied(try XCTUnwrap(URL(string: "senko://outputs/alias/owned.txt")))
    }

    func testSymlinkCannotEscapeSessionStorage() throws {
        let external = FileManager.default.temporaryDirectory.appendingPathComponent("containment-external-\(UUID().uuidString)", isDirectory: true)
        directories.append(external)
        try FileManager.default.createDirectory(at: external, withIntermediateDirectories: true)
        try Data("owned external fixture".utf8).write(to: external.appendingPathComponent("owned.txt"))
        try FileManager.default.createSymbolicLink(at: output(first).appendingPathComponent("external"), withDestinationURL: external)
        assertDenied(try XCTUnwrap(URL(string: "senko://outputs/external/owned.txt")))
    }

    func testSafeParentTraversalWithinChatStillResolves() throws {
        try assertOwnFile(try XCTUnwrap(URL(string: "senko://outputs/nested/../owned.txt")))
    }

    func testSafeSymlinkWithinChatStillResolves() throws {
        try FileManager.default.createSymbolicLink(at: output(first).appendingPathComponent("alias"), withDestinationURL: output(first).appendingPathComponent("owned.txt"))
        try assertOwnFile(try XCTUnwrap(URL(string: "senko://outputs/alias")))
    }

    func testCachedURLIsRecheckedAfterSymlinkRetargeting() throws {
        let alias = output(first).appendingPathComponent("changing")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: output(first).appendingPathComponent("owned.txt"))
        let url = try XCTUnwrap(URL(string: "senko://outputs/changing"))
        try assertOwnFile(url)
        try FileManager.default.removeItem(at: alias)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: output(second).appendingPathComponent("owned.txt"))
        assertDenied(url)
    }

    func testNormalExplicitSessionDoesNotFollowActiveChat() throws {
        AIChatViewModel.activeSessionId = second
        try assertOwnFile(try XCTUnwrap(URL(string: "senko://outputs/owned.txt")))
    }

    func testGlobalMemoryFileStillResolvesWithoutSession() throws {
        let root = AIChatViewModel.senkoMemoryPersistentDir
        let folder = root.appendingPathComponent("containment-\(UUID().uuidString)", isDirectory: true)
        directories.append(folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("owned.txt")
        try Data("global fixture".utf8).write(to: file)
        AIChatViewModel.activeSessionId = nil
        let url = try XCTUnwrap(URL(string: "senko://memory/\(folder.lastPathComponent)/owned.txt"))
        for resolved in [resolveSenkoFileURL(url: url), resolveSenkoFileURLCached(url: url), resolveSenkoFileURLForNativeText(url: url, sessionId: nil)] {
            XCTAssertEqual(try XCTUnwrap(resolved).standardizedFileURL, file.standardizedFileURL)
        }
    }
}
