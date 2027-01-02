import XCTest
@testable import Senko

@MainActor final class ToolInterfaceBoundaryTests: XCTestCase {
    private let fixture = SharedSessionFixture()
    private var session = ""
    private var root = ""
    private var vm: AIChatViewModel!

    override func setUp() async throws {
        await SharedProviderConfigSwap.settleLaunchBootstrap()
        try await Task.detached { try SandboxKernel.shared.boot() }.value
        session = await fixture.makeSession()
        root = "/root/tool-interface-" + UUID().uuidString
        vm = AIChatViewModel(); vm.sessionId = session
        await ExecutionCoordinator.shared.mountForSession(session)
    }
    override func tearDown() async throws {
        let root = root, session = session
        try await Task.detached {
            try RuntimeBrowserFiles.command("rm -rf -- " + RuntimeBrowserFiles.quote(root), chat: session)
        }.value
        vm = nil
        await fixture.cleanUp()
    }
    private func put(_ name: String, data: Data) async throws -> String {
        let path = root + "/" + name, session = session
        try await Task.detached {
            try SandboxKernel.shared.withFiles(sessionID: session, writing: true) { files in
                try files.mkdir((path as NSString).deletingLastPathComponent)
                try data.write(to: files.path(path, writing: true))
            }
        }.value
        return path
    }
    private func json(_ values: [String: Any]) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: values, options: [.sortedKeys]), as: UTF8.self)
    }
    private func normalize(_ text: String) -> String {
        text.replacingOccurrences(of: root, with: "<root>").replacingOccurrences(of: session, with: "<session>")
    }

    private func blockContextArchiveDirectory() throws {
        let folder = AIChatViewModel.senkoOffloadsPersistentDir(for: session)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("fixture blocks creation of the tools subdirectory".utf8).write(to: folder.appendingPathComponent("tools"))
    }

    func testFailedContextArchiveKeepsOriginalToolResult() throws {
        try blockContextArchiveDirectory()
        let content = String(repeating: "original output\n", count: 1000)
        vm.agentHistory = [AgentMessage(role: .user, parts: [.toolResult(id: "fixture-archive-failure", name: "shell_execute", content: content, isError: false)])]
            + (0..<4).map { AgentMessage(role: .user, parts: [.text("recent \($0)")]) }
        vm.offloadContextIfNeeded(model: LLMModel(id: "fixture", displayName: "Fixture", provider: "p", contextWindow: 40000), lastContextTokens: 0, force: true)
        if case .toolResult(_, _, let actual, _, _, _, _, _) = vm.agentHistory[0].parts[0] {
            XCTAssertEqual(actual, content)
        } else { XCTFail("The original tool result must remain available") }
    }

    func testFailedImageArchiveKeepsOriginalHistoryBytes() throws {
        try blockContextArchiveDirectory()
        let bytes = Data([1, 2, 3, 4])
        vm.agentHistory = (0..<21).map { _ in AgentMessage(role: .user, parts: [.imageData(data: bytes, mimeType: "image/png")]) }
        vm.trimOldImagesFromHistory()
        if case .imageData(let actual, _, _) = vm.agentHistory[0].parts[0] {
            XCTAssertEqual(actual, bytes)
        } else { XCTFail("Unsaved image bytes must remain in history") }
    }

    func testOutputArchiveFailureDoesNotDiscardTheCompleteResult() async throws {
        let text = String(repeating: "complete output line\n", count: 1100)
        let path = try await put("full-output.txt", data: Data(text.utf8))
        let id = "archive-failure-output"
        let folder = AIChatViewModel.senkoOffloadsPersistentDir(for: session)
        let seconds = Int(Date().timeIntervalSince1970)
        // Block the complete filename, leaving the mounted root's inode intact.
        for second in (seconds - 5)...(seconds + 60) {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent("file_read_\(second)_\(id.prefix(8)).txt"), withIntermediateDirectories: true)
        }
        let args: [String: Any] = ["tool_title": "Read output", "path": path, "max_length": 80000]
        let entry = AIChatViewModel.StreamResult.ToolEntry(id: id, name: "file_read", args: args, blockIdx: 0, metadata: nil, inputChunkRing: [])
        let result = await vm.executeSingleToolUse(tu: entry, msgIdx: 0, tools: vm.makeAgentTools(), batchBudget: AIChatViewModel.BatchImageBudget(initial: 20))
        guard case .toolResult(_, _, let output, _, _, _, _, _) = result.resultPart else { return XCTFail("Expected file-read result") }
        XCTAssertTrue(output.contains(text), "Unsaved output must remain available to the conversation")
    }

    func testSessionAndSharedFilesAppearInSnapshotsAndResolveThroughLinks() async throws {
        let name = "tool-snapshot-" + UUID().uuidString + " space.txt"
        let sessionPath = "/var/senko/workspace/nested/" + name
        let sharedPath = "/var/senko/shared/" + name
        let sessionURL = AIChatViewModel.senkoWorkspacePersistentDir(for: session).appendingPathComponent("nested/" + name)
        let sharedURL = AIChatViewModel.senkoSharedPersistentDir.appendingPathComponent(name)
        defer { try? FileManager.default.removeItem(at: sharedURL) }
        for (path, value) in [(sessionPath, "session file"), (sharedPath, "shared file")] {
            let result = try await vm.executeFileWrite(from: json(["path": path, "content": value]))
            XCTAssertTrue(result.success, result.output)
        }
        // The runtime's view of each file carries the date the host keeps for it.
        let chat = session
        let dates = try SandboxKernel.shared.withFiles(sessionID: chat) { files in
            try [sessionPath, sharedPath].map { RuntimeBrowserFiles.date(try files.stat($0).modified) }
        }
        XCTAssertEqual(try XCTUnwrap(dates[0]).timeIntervalSince1970, try XCTUnwrap(sessionURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate).timeIntervalSince1970, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(dates[1]).timeIntervalSince1970, try XCTUnwrap(sharedURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate).timeIntervalSince1970, accuracy: 0.001)
        for (path, text) in [(sessionPath, "session file"), (sharedPath, "shared file")] {
            let link = try XCTUnwrap(vm.linuxPathToSenkoURL(path))
            let resolved = await vm.resolveSenkoPath(link)
            let direct = await vm.resolvePathForDirectRead(path)
            XCTAssertEqual(try String(contentsOf: XCTUnwrap(direct), encoding: .utf8), text)
            let record: [String: Any] = ["link": link.replacingOccurrences(of: name, with: "<name>"), "candidates": SenkoURLPathDecoding.subPathCandidates(for: try XCTUnwrap(URL(string: link))), "resolved": resolved != nil]
            print("SENKO_TOOL_LINK_BASE64=" + (try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])).base64EncodedString())
            XCTAssertEqual(try String(contentsOf: XCTUnwrap(resolved), encoding: .utf8), text)
        }
        let asciiPath = "/var/senko/workspace/ascii-link.txt"
        _ = try await vm.executeFileWrite(from: json(["path": asciiPath, "content": "ascii"]))
        let asciiLink = try XCTUnwrap(vm.linuxPathToSenkoURL(asciiPath))
        let ascii = await vm.resolveSenkoPath(asciiLink)
        XCTAssertNotNil(ascii)
        XCTAssertNil(vm.linuxPathToSenkoURL("/var/senko/workspace"))
        XCTAssertNil(vm.linuxPathToSenkoURL("/tmp/outside.txt"))
    }

    func testConcurrentEditsDoNotSilentlyOverwriteOneAnother() async throws {
        let body = String(repeating: "unchanged line\n", count: 10000) + "unique-marker"
        let path = try await put("competing.txt", data: Data(body.utf8))
        var tasks: [Task<AIChatViewModel.FileToolResult, Error>] = []
        for index in 0..<12 {
            let input = try json(["path": path, "old_string": "unique-marker", "new_string": "winner-\(index)"])
            tasks.append(Task { try await vm.executeFileEdit(from: input) })
        }
        var successes = 0
        for task in tasks { if try await task.value.success { successes += 1 } }
        XCTAssertEqual(successes, 1)
        let session = session
        let final = try await Task.detached {
            try SandboxKernel.shared.withFiles(sessionID: session) { files in
                try String(contentsOf: files.path(path), encoding: .utf8)
            }
        }.value
        XCTAssertTrue((0..<12).contains { final == body.replacingOccurrences(of: "unique-marker", with: "winner-\($0)") })
    }

    func testReadOnlyMountCannotBeEditedThroughAGuestSymlink() async throws {
        _ = try await put("anchor.txt", data: Data())
        let fm = FileManager.default
        let host = fm.temporaryDirectory.appendingPathComponent("ToolSymlinkReadOnly-" + UUID().uuidString)
        try fm.createDirectory(at: host, withIntermediateDirectories: true)
        let file = host.appendingPathComponent("existing.txt")
        try Data("protected".utf8).write(to: file)
        let previous = ExecutionCoordinator.runtimeExternalMounts
        let mount = "/tool-symlink-read-only-" + UUID().uuidString
        SandboxKernel.shared.setExternalMounts(previous + [.init(source: host, target: mount, readOnly: true)])
        defer { SandboxKernel.shared.setExternalMounts(previous); try? fm.removeItem(at: host) }
        let link = root + "/alias.txt", session = session
        try await Task.detached {
            try RuntimeBrowserFiles.command("ln -s " + RuntimeBrowserFiles.quote(mount + "/existing.txt") + " " + RuntimeBrowserFiles.quote(link), chat: session)
        }.value
        let result = try await vm.executeFileEdit(from: json(["path": link, "old_string": "protected", "new_string": "changed"]))
        XCTAssertFalse(result.success, result.output)
        XCTAssertEqual(try Data(contentsOf: file), Data("protected".utf8))
    }

    func testFileBoundaryGolden() async throws {
        var rows: [[String: Any]] = []
        func record(_ label: String, _ value: AIChatViewModel.FileToolResult) {
            rows.append(["label": label, "success": value.success, "output": normalize(value.output)])
        }
        let binary = try await put("binary.bin", data: Data([0, 1, 2, 127, 128, 255]))
        record("binary", try await vm.executeFileRead(from: json(["path": binary])))
        let lastChecked = try await put("nul-511.bin", data: Data(repeating: 65, count: 511) + Data([0, 66]))
        record("nul-within-prefix", try await vm.executeFileRead(from: json(["path": lastChecked])))
        let afterPrefix = try await put("nul-512.bin", data: Data(repeating: 65, count: 512) + Data([0, 66]))
        record("nul-after-prefix", try await vm.executeFileRead(from: json(["path": afterPrefix, "max_length": 20])))
        let invalid = try await put("invalid.txt", data: Data([0xC3, 0x28]))
        record("invalid-utf8-read", try await vm.executeFileRead(from: json(["path": invalid])))
        record("invalid-utf8-edit", try await vm.executeFileEdit(from: json(["path": invalid, "old_string": "x", "new_string": "y"])))
        let plain = try await put("plain.txt", data: Data("first\nsecond\nthird".utf8))
        record("nul-in-path", try await vm.executeFileRead(from: json(["path": plain + "\u{0}tail"])))
        record("empty-file", try await vm.executeFileRead(from: json(["path": try await put("empty.txt", data: Data())])))
        record("read-directory", try await vm.executeFileRead(from: json(["path": root])))
        record("boolean-offset", try await vm.executeFileRead(from: json(["path": plain, "offset": true, "lines": true])))
        record("negative-budget", try await vm.executeFileRead(from: json(["path": plain, "max_length": -1])))
        record("string-offset", try await vm.executeFileRead(from: json(["path": plain, "offset": "2", "lines": "1"])))
        record("append-missing", try await vm.executeFileWrite(from: json(["path": root + "/new/deep/appended.txt", "content": "héllo", "append": true, "create_dirs": false])))
        record("replace-empty", try await vm.executeFileEdit(from: json(["path": plain, "old_string": "second", "new_string": ""])))
        record("after-replace-empty", try await vm.executeFileRead(from: json(["path": plain])))
        record("read-json-array", try await vm.executeFileRead(from: "[]"))
        record("write-json-null", try await vm.executeFileWrite(from: "null"))
        record("edit-json-number", try await vm.executeFileEdit(from: "7"))

        let fm = FileManager.default
        let host = fm.temporaryDirectory.appendingPathComponent("ToolReadOnly-" + UUID().uuidString)
        try fm.createDirectory(at: host, withIntermediateDirectories: true)
        let existing = host.appendingPathComponent("existing.txt")
        try Data("unchanged".utf8).write(to: existing)
        let previous = ExecutionCoordinator.runtimeExternalMounts
        let target = "/tool-read-only-" + UUID().uuidString
        SandboxKernel.shared.setExternalMounts(previous + [.init(source: host, target: target, readOnly: true)])
        defer { SandboxKernel.shared.setExternalMounts(previous); try? fm.removeItem(at: host) }
        for (label, result) in [
            ("read-only-read", try await vm.executeFileRead(from: json(["path": target + "/existing.txt"]))),
            ("read-only-write", try await vm.executeFileWrite(from: json(["path": target + "/existing.txt", "content": "changed"]))),
            ("read-only-create", try await vm.executeFileWrite(from: json(["path": target + "/created.txt", "content": "created"]))),
            ("read-only-edit", try await vm.executeFileEdit(from: json(["path": target + "/existing.txt", "old_string": "unchanged", "new_string": "changed"])))
        ] {
            rows.append(["label": label, "success": result.success,
                         "output": result.output.replacingOccurrences(of: target, with: "<mount>").replacingOccurrences(of: host.path, with: "<host>")])
        }
        XCTAssertEqual(try Data(contentsOf: existing), Data("unchanged".utf8))
        XCTAssertFalse(fm.fileExists(atPath: host.appendingPathComponent("created.txt").path))
        let data = try JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys])
        if ProcessInfo.processInfo.environment["SENKO_RECORD_TOOL_EDGES"] == "1" {
            print("SENKO_TOOL_BOUNDARY_BASE64=" + data.base64EncodedString())
        } else {
            XCTAssertFalse(Self.golden.isEmpty, "Record and freeze the original before replacement")
            XCTAssertEqual(String(decoding: data, as: UTF8.self), Self.golden)
        }
    }
    private static let golden = #"""
[{"label":"binary","output":"[<root>\/binary.bin | 6 bytes | binary file]\nHex preview: 00 01 02 7f 80 ff","success":true},{"label":"nul-within-prefix","output":"[<root>\/nul-511.bin | 513 bytes | binary file]\nHex preview: 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41 41","success":true},{"label":"nul-after-prefix","output":"[<root>\/nul-512.bin | 514 bytes | 1 lines | showing lines 1-1 of 1 | truncated at 20 chars, retry with a smaller lines value]\nAAAAAAAAAAAAAAAAAAAA","success":true},{"label":"invalid-utf8-read","output":"Error: <root>\/invalid.txt is not valid UTF-8 text","success":false},{"label":"invalid-utf8-edit","output":"Error: Could not read <root>\/invalid.txt as UTF-8 text","success":false},{"label":"nul-in-path","output":"Error: Invalid path: <root>\/plain.txt\u0000tail","success":false},{"label":"empty-file","output":"[<root>\/empty.txt | 0 bytes | 1 lines | showing lines 1-1 of 1]\n","success":true},{"label":"read-directory","output":"Error: Invalid path: <root>","success":false},{"label":"boolean-offset","output":"[<root>\/plain.txt | 18 bytes | 3 lines | showing lines 1-1 of 3]\nfirst","success":true},{"label":"negative-budget","output":"[<root>\/plain.txt | 18 bytes | 3 lines | showing lines 1-1 of 3 | truncated at 1 chars, next_offset=2]\nf","success":true},{"label":"string-offset","output":"[<root>\/plain.txt | 18 bytes | 3 lines | showing lines 1-3 of 3]\nfirst\nsecond\nthird","success":true},{"label":"append-missing","output":"Appended to <root>\/new\/deep\/appended.txt (6 bytes)","success":true},{"label":"replace-empty","output":"Edited <root>\/plain.txt (1 replacement, 12 bytes)","success":true},{"label":"after-replace-empty","output":"[<root>\/plain.txt | 12 bytes | 3 lines | showing lines 1-3 of 3]\nfirst\n\nthird","success":true},{"label":"read-json-array","output":"Error: Missing required 'path' parameter","success":false},{"label":"write-json-null","output":"Error: Missing required absolute 'path' and\/or 'content' parameters","success":false},{"label":"edit-json-number","output":"Error: Missing required parameters (path, old_string, new_string)","success":false},{"label":"read-only-read","output":"[<mount>\/existing.txt | 9 bytes | 1 lines | showing lines 1-1 of 1]\nunchanged","success":true},{"label":"read-only-write","output":"Error writing <mount>\/existing.txt: Guest file operation failed: -30","success":false},{"label":"read-only-create","output":"Error writing <mount>\/created.txt: Guest file operation failed: -30","success":false},{"label":"read-only-edit","output":"Error writing <mount>\/existing.txt: Guest file operation failed: -30","success":false}]
"""#
}
