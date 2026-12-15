import XCTest
@testable import Senko

/// Exporting chats as JSON and plain text, and what deleting chats would
/// remove, compared against output recorded before the ContentView PR CV3
/// rewrite.
@MainActor
final class SessionExportCharacterisationTests: XCTestCase {
    private let fx = SharedSessionFixture()
    private var folder: URL!
    private var savedZone: TimeZone!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("cv3-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        savedZone = NSTimeZone.default
        NSTimeZone.default = TimeZone(identifier: "UTC")!
    }

    override func tearDown() async throws {
        NSTimeZone.default = savedZone
        await fx.cleanUp()
        try? FileManager.default.removeItem(at: folder)
    }

    private typealias F = SessionRows

    /// Progress calls, in order, from whichever thread the export runs on.
    final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var calls: [String] = []
        func add(_ done: Int, _ total: Int) { lock.lock(); calls.append("\(done)/\(total)"); lock.unlock() }
        var all: [String] { lock.lock(); defer { lock.unlock() }; return calls }
    }

    /// Two chats with every kind of part, and one with no user message.
    private func fixtures() async -> [ChatSession] {
        let a = await fx.makeSession(title: "Trip: plans/ideas")
        let b = await fx.makeSession(title: nil)
        let c = await fx.makeSession(title: "Assistant only")
        let t = { (s: TimeInterval) in 1_700_000_000 + s }
        var reply = F.row(a, .assistant, [.text("Here is a plan."), F.call("shell_execute", #"{"command":"ls"}"#, id: "t1", description: "List files"),
                                         F.call("file_read", "", id: "t2")], at: t(60))
        reply.tokenUsage = StoredTokenUsage(inputTokens: 10, outputTokens: 5, cacheCreationTokens: 1, cacheReadTokens: 2, latestContextTokens: 13)
        reply.reasoningContent = "thinking it over"
        var noReasoning = F.row(a, .assistant, [.text("Done.")], at: t(200))
        noReasoning.reasoningContent = ""
        await fx.append([
            F.row(a, .assistant, [.text("greeting before the first user turn")], at: t(0)),
            F.row(a, .user, [.text("Plan a trip"), .mediaRef(MediaRef(id: "m1", relativePath: "attachments/p.png", mimeType: "image/png", originalFileName: "p.png"))], at: t(30)),
            reply,
            F.row(a, .user, [F.result(String(repeating: "o", count: 2100), id: "t1", snapshot: F.textSnapshot("snap text " + String(repeating: "s", count: 250), duration: 1.5)),
                             F.result("", id: "t2", success: false, status: "error")], at: t(90)),
            F.row(a, .user, [.text(""), .text("second question")], at: t(120)),
            noReasoning,
            F.row(b, .user, [.text("Hi")], at: t(1000)),
            F.row(b, .assistant, [.text("")], at: t(1010)),
            F.row(b, .assistant, [F.result("short", id: "t9")], at: t(1020)),
            F.row(c, .assistant, [.text("no user here")], at: t(5)),
        ])
        func session(_ id: String, _ title: String?, _ category: String?, _ s: TimeInterval) -> ChatSession {
            ChatSession(id: id, title: title, category: category, modelId: "model-x", createdAt: Date(timeIntervalSince1970: t(s)),
                        updatedAt: Date(timeIntervalSince1970: t(s + 500)))
        }
        return [session(a, "Trip: plans/ideas", "travel", 0), session(b, nil, nil, 1000), session(c, "Assistant only", "chat", 5)]
    }

    private func describe(_ summary: ExportSummary) -> String {
        "summary messages=\(summary.totalMessages) attachments=\(summary.attachmentCount) earliest=\(summary.earliest?.timeIntervalSince1970 ?? -1) latest=\(summary.latest?.timeIntervalSince1970 ?? -1) format=\(summary.format.debugDescription) sessions=\(summary.sessionCount) size=\(summary.fileSizeBytes)"
    }

    private func redact(_ text: String, _ sessions: [ChatSession]) -> String {
        sessions.enumerated().reduce(text) { $0.replacingOccurrences(of: $1.element.id, with: "<session\($1.offset)>") }
    }

    func testJSONExport() async throws {
        let sessions = await fixtures()
        let url = folder.appendingPathComponent("out.json")
        let progress = Calls()
        let summary = try await SessionExport.writeJSON(sessions, to: url) { progress.add($0, $1) }
        let json = try String(contentsOf: url, encoding: .utf8)
        let one = folder.appendingPathComponent("one.json")
        let single = try await SessionExport.writeJSON([sessions[1]], to: one) { _, _ in }
        let out = [redact(json, sessions), describe(summary), "progress \(progress.all)", redact(try String(contentsOf: one, encoding: .utf8), sessions), describe(single)]
        XCTAssertEqual(out.joined(separator: "\n=====\n"), Self.jsonGolden, "golden json")
    }

    func testPlainTextExport() async throws {
        let sessions = await fixtures()
        let url = folder.appendingPathComponent("out.txt")
        let progress = Calls()
        let summary = try await SessionExport.writePlainText(sessions, to: url) { progress.add($0, $1) }
        let text = try String(contentsOf: url, encoding: .utf8)
        let empty = try await SessionExport.writePlainText([], to: folder.appendingPathComponent("none.txt")) { _, _ in }
        let out = [redact(text, sessions), describe(summary), "progress \(progress.all)",
                   "empty: \(try String(contentsOf: folder.appendingPathComponent("none.txt"), encoding: .utf8).debugDescription) \(describe(empty))"]
        XCTAssertEqual(out.joined(separator: "\n=====\n"), Self.textGolden, "golden text")
    }

    func testDeleteInfo() async throws {
        let fm = FileManager.default
        let base = fm.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("SenkoChat/senko", isDirectory: true)
        let ids = ["cv3-del-\(UUID().uuidString.prefix(6))", "cv3-del-\(UUID().uuidString.prefix(6))", "cv3-del-\(UUID().uuidString.prefix(6))"]
        defer { ids.forEach { try? fm.removeItem(at: base.appendingPathComponent($0)) } }
        try fm.createDirectory(at: base.appendingPathComponent(ids[0]).appendingPathComponent("attachments"), withIntermediateDirectories: true)
        try Data(count: 100).write(to: base.appendingPathComponent(ids[0]).appendingPathComponent("attachments/a.png"))
        try Data(count: 50).write(to: base.appendingPathComponent(ids[0]).appendingPathComponent("notes.txt"))
        try fm.createDirectory(at: base.appendingPathComponent(ids[1]).appendingPathComponent("workspace/deep"), withIntermediateDirectories: true)
        for name in ["b.pdf", "c.csv", "d.md"] { try Data(count: 10).write(to: base.appendingPathComponent(ids[1]).appendingPathComponent("workspace/deep/\(name)")) }
        let database = LegacyStorageMigration.chatDatabase(in: fm.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("SenkoChat", isDirectory: true))
        let dbSize = (try? fm.attributesOfItem(atPath: database.path)[.size] as? Int64) ?? 0
        var lines: [String] = []
        for (label, set, total) in [("first only", Set([ids[0]]), 10), ("all three", Set(ids), 4), ("none on disk", Set([ids[2]]), 0), ("nothing", Set<String>(), 3)] {
            let info = SessionDeleteInfo.measure(set, of: total)
            let dbShare = dbSize * Int64(set.count) / Int64(max(total, 1))
            lines.append("\(label): sessions=\(info.sessionCount) files=\(info.totalFileCount) names=\(info.fileNames.count) of \(info.fileNames.allSatisfy { ["a.png", "notes.txt", "b.pdf", "c.csv", "d.md"].contains($0) }) fileBytes=\(info.totalSize - dbShare)")
        }
        XCTAssertEqual(lines.joined(separator: "\n"), Self.deleteGolden, "golden delete")
    }

    static let jsonGolden = """
        [
        {
          "category" : "travel",
          "createdAt" : "2023-11-14T22:13:20Z",
          "id" : "<session0>",
          "modelId" : "model-x",
          "title" : "Trip: plans\\/ideas",
          "updatedAt" : "2023-11-14T22:21:40Z"
        ,
          "messages": [
        {
          "createdAt" : "2023-11-14T22:13:50Z",
          "parts" : [
            {
              "text" : "Plan a trip",
              "type" : "text"
            },
            {
              "note" : "image\\/file attachment",
              "type" : "media"
            }
          ],
          "role" : "user"
        },
        {
          "createdAt" : "2023-11-14T22:14:20Z",
          "parts" : [
            {
              "text" : "Here is a plan.",
              "type" : "text"
            },
            {
              "description" : "List files",
              "input" : "{\\"command\\":\\"ls\\"}",
              "name" : "shell_execute",
              "type" : "tool_use"
            },
            {
              "name" : "file_read",
              "type" : "tool_use"
            }
          ],
          "reasoning" : "thinking it over",
          "role" : "assistant",
          "tokenUsage" : {
            "cacheCreationTokens" : 1,
            "cacheReadTokens" : 2,
            "inputTokens" : 10,
            "latestContextTokens" : 13,
            "outputTokens" : 5
          }
        },
        {
          "createdAt" : "2023-11-14T22:15:20Z",
          "parts" : [
            {
              "text" : "",
              "type" : "text"
            },
            {
              "text" : "second question",
              "type" : "text"
            }
          ],
          "role" : "user"
        },
        {
          "createdAt" : "2023-11-14T22:16:40Z",
          "parts" : [
            {
              "text" : "Done.",
              "type" : "text"
            }
          ],
          "role" : "assistant"
        }
          ]
        },
        {
          "createdAt" : "2023-11-14T22:30:00Z",
          "id" : "<session1>",
          "modelId" : "model-x",
          "updatedAt" : "2023-11-14T22:38:20Z"
        ,
          "messages": [
        {
          "createdAt" : "2023-11-14T22:30:00Z",
          "parts" : [
            {
              "text" : "Hi",
              "type" : "text"
            }
          ],
          "role" : "user"
        },
        {
          "createdAt" : "2023-11-14T22:30:20Z",
          "parts" : [
            {
              "output" : "short",
              "success" : true,
              "tool" : "t9",
              "type" : "tool_result"
            }
          ],
          "role" : "assistant"
        }
          ]
        }
        ]
        
        =====
        summary messages=6 attachments=1 earliest=1700000030.0 latest=1700001020.0 format="" sessions=0 size=0
        =====
        progress ["0/5", "5/5", "5/7", "7/7"]
        =====
        [
        {
          "createdAt" : "2023-11-14T22:30:00Z",
          "id" : "<session1>",
          "modelId" : "model-x",
          "updatedAt" : "2023-11-14T22:38:20Z"
        ,
          "messages": [
        {
          "createdAt" : "2023-11-14T22:30:00Z",
          "parts" : [
            {
              "text" : "Hi",
              "type" : "text"
            }
          ],
          "role" : "user"
        },
        {
          "createdAt" : "2023-11-14T22:30:20Z",
          "parts" : [
            {
              "output" : "short",
              "success" : true,
              "tool" : "t9",
              "type" : "tool_result"
            }
          ],
          "role" : "assistant"
        }
          ]
        }
        ]
        
        =====
        summary messages=2 attachments=0 earliest=1700001000.0 latest=1700001020.0 format="" sessions=0 size=0
        """
    static let textGolden = """
        # Trip: plans/ideas
        Model: model-x
        Created: Nov 14, 2023 at 10:13 PM
        ----------------------------------------
        
        [User] 22:13
        Plan a trip
        [Attachment]
        ---
        
        [Senko] 22:14
        Here is a plan.
        [Tool: List files]
        [Tool: file_read]
        ---
        
        [User] 22:15
        second question
        ---
        
        [Senko] 22:16
        Done.
        ---
        
        
        ============================================================
        
        # Untitled
        Model: model-x
        Created: Nov 14, 2023 at 10:30 PM
        ----------------------------------------
        
        [User] 22:30
        Hi
        ---
        
        [Senko] 22:30
        [Result: ok]
        ---
        
        
        ============================================================
        
        # Assistant only
        Model: model-x
        Created: Nov 14, 2023 at 10:13 PM
        ----------------------------------------
        
        =====
        summary messages=6 attachments=1 earliest=1700000030.0 latest=1700001020.0 format="" sessions=0 size=0
        =====
        progress ["0/5", "5/5", "5/7", "7/7"]
        =====
        empty: "" summary messages=0 attachments=0 earliest=-1.0 latest=-1.0 format="" sessions=0 size=0
        """
    static let deleteGolden = """
        first only: sessions=1 files=2 names=2 of true fileBytes=150
        all three: sessions=3 files=5 names=3 of true fileBytes=180
        none on disk: sessions=1 files=0 names=0 of true fileBytes=0
        nothing: sessions=0 files=0 names=0 of true fileBytes=0
        """
}
