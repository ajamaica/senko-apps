import XCTest
@testable import Senko

/// What the fake core did, shared by every session it opened.
private final class CoreLog: @unchecked Sendable {
    var pdfCalls = 0
    var edits: [Data] = []
    var writes = 0
    /// Runs while the PDF renders: between `--out`'s check and the write.
    var onRender: (() throws -> Void)?
}

/// The Rust core's place in the command layer, faked: a document is its text (a real `.docx` reads as "Fake
/// body"), Markdown is that text, and `.docx` and PDF are that text's bytes. The command layer's own rules
/// (paths, names, exports, open documents) are what these tests pin; WordCraft's model is
/// DocsCommandCoreTests' (the shared cases on the real core).
private final class FakeCore: DocsCoreSession, @unchecked Sendable {
    private var text: String
    private let log: CoreLog

    init(bytes: Data, log: CoreLog) {
        text = bytes.starts(with: [0x50, 0x4B]) ? "Fake body" : String(decoding: bytes, as: UTF8.self)
        self.log = log
    }

    private func json(_ object: Any) throws -> Data { try JSONSerialization.data(withJSONObject: object) }

    func readBlocks(format: String, blocks: [String]?, from: String?) async throws -> Data {
        try json(["format": format, "content": "<!-- b:1-fake -->\n\(text)\n", "ids": ["1-fake"]])
    }

    func outline() async throws -> Data {
        try json(["blocks": [["id": "1-fake", "type": "paragraph", "text": text]], "plainText": text])
    }

    func prepareAgentEdit(ops: Data) async throws -> (summary: Data, docx: Data) {
        log.edits.append(ops)
        return (try json(["revision": 2, "blocks": 1, "plainText": text, "changed": ["1-fake"]]), Data(text.utf8))
    }

    func applyAgentEdit(ops: Data, write: @escaping @Sendable (Data) throws -> Void) async throws -> Data {
        let prepared = try await prepareAgentEdit(ops: ops)
        do {
            try write(prepared.docx)
            log.writes += 1
        } catch {
            throw DocsAgentWriteError()
        }
        return prepared.summary
    }

    func commitEdit() async throws {}
    func cancelEdit() async {}
    func markdown() async throws -> String { text }
    func setMarkdown(_ markdown: String) async throws { text = markdown }
    func docx() async throws -> Data { Data(text.utf8) }

    func pdf() async throws -> Data {
        log.pdfCalls += 1
        try log.onRender?()
        return Data("%PDF-1.4 \(text)".utf8)
    }

    func close() async {}
}

/// A document "open in the editor": its own core session, which the command uses instead of the file.
@MainActor
private final class FakeOpenDocument: DocsOpenDocument {
    let core: FakeCore
    private(set) var prepared = 0

    init(_ core: FakeCore) { self.core = core }

    func prepareForAgent() { prepared += 1 }
    var coreSession: (any DocsCoreSession)? { core }
}

/// A temp Documents folder and a fake `DocsEnvironment`. `/var/senko/workspace/X` resolves to
/// `workspace/X`; input files come from `inputs`.
@MainActor
private final class Harness {
    let documents: URL
    let workspace: URL
    var inputs: [String: String] = [:]
    var binaries: [String: Data] = [:]
    var open: [String: FakeOpenDocument] = [:]
    var show: DocsShowResult = .shown
    var templatesMissing = false
    /// Where `/var/senko/workspace/docs/` points (tests aim it at Documents).
    var docsAlias: URL?
    private(set) var shown: [URL] = []
    let log = CoreLog()
    /// Guest folders the user locked.
    var locked: [String] = []
    /// The core the command opens documents in: the fake by default; the real one in DocsCommandCoreTests.
    var openCore: DocsOpenCore?

    init() throws {
        let root = try OfficeFixtures.temporaryDirectory()
        documents = root.appendingPathComponent("Documents")
        workspace = root.appendingPathComponent("workspace")
        try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
    }

    var env: DocsEnvironment {
        let log = log
        return DocsEnvironment(
            documentsDir: documents,
            template: { [unowned self] name in
                if templatesMissing { throw CocoaError(.fileNoSuchFile) }
                return try Data(contentsOf: OfficeFixtures.template(name))
            },
            readInput: { [unowned self] path in inputs[path] },
            readBinary: { [unowned self] path in binaries[path] },
            resolveOutput: { [unowned self] path in
                let prefix = "/var/senko/workspace/"
                guard path.hasPrefix(prefix) else { return nil }
                if let docsAlias, path.hasPrefix(prefix + "docs/") {
                    return docsAlias.appendingPathComponent(String(path.dropFirst(prefix.count + 5)))
                }
                return workspace.appendingPathComponent(String(path.dropFirst(prefix.count)))
            },
            openDocument: { [unowned self] url in open[url.lastPathComponent] },
            showInEditor: { [unowned self] url in
                shown.append(url)
                return show
            },
            isLocked: { [unowned self] path in locked.contains { path.hasPrefix($0) } },
            openCore: openCore ?? { _, file in FakeCore(bytes: file, log: log) })
    }

    func run(_ args: [String]) async -> DocsCommand.Output { await DocsCommand.run(args, env: env) }

    func url(_ name: String) -> URL { documents.appendingPathComponent(name) }

    func add(_ name: String, from source: String) throws {
        try FileManager.default.copyItem(at: OfficeFixtures.url("\(source).docx"), to: url(name))
    }

    func listing() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: documents.path).sorted()
    }
}

/// `senko-docs` (SPEC.md "Agent tool and Draft with Senko" B): parsing, names, paths, the Documents folder,
/// open documents, exports and the output, pinned by agent/help.txt, agent/name-cases.json and
/// agent/output-strings.json, with the core faked. The document work itself is the Rust core's
/// (DocsCommandCoreTests replays wordcraft/ai/command-cases.json on it). Android mirror: DocsCommandTest.kt.
final class DocsCommandTests: XCTestCase {
    // MARK: - Shared cases

    /// Replays a command-cases file with the document work on `openCore` (DocsCommandCoreTests passes the
    /// Rust core; it lives in SenkoTests/Docs, so this folder still builds without senko-core).
    @MainActor static func replay(_ path: String, openCore: @escaping DocsOpenCore) async throws {
        let root = try XCTUnwrap(OfficeFixtures.json(path) as? [String: Any])
        let cases = try XCTUnwrap(root["cases"] as? [[String: Any]])
        XCTAssertGreaterThan(cases.count, 30)
        for c in cases {
            let name = c["name"] as! String
            let h = try Harness()
            h.openCore = openCore
            for (file, source) in c["files"] as? [String: String] ?? [:] {
                if source.hasPrefix("text:") {
                    try Data(source.dropFirst(5).utf8).write(to: h.url(file))
                } else {
                    try h.add(file, from: source)
                }
            }
            h.inputs = c["inputs"] as? [String: String] ?? [:]
            h.templatesMissing = c["template"] as? String == "missing"
            h.locked = c["locked"] as? [String] ?? []
            if let show = c["show"] as? String {
                h.show = ["shown": .shown, "alreadyOpen": .alreadyOpen, "busy": .busy][show]!
            }
            let before = try h.listing()
            let result = await h.run(c["args"] as! [String])
            XCTAssertEqual(result.exit, Int32(c["exit"] as! Int), name)
            XCTAssertEqual(result.action, c["action"] as? String, name)
            XCTAssertEqual(result.code, c["code"] as? String, name)
            if let message = c["message"] as? String { XCTAssertEqual(result.message, message, name) }
            if let expected = c["data"] {
                let actual: Any = result.data ?? NSNull()
                XCTAssertTrue(OfficeFixtures.sameJSON(actual, expected), "\(name): \(String(describing: result.data))")
            }
            if c["code"] != nil {
                XCTAssertNil(result.data, name)
                XCTAssertEqual(try h.listing(), before, "\(name): a refused command writes nothing")
            }
            if let listing = c["listing"] as? [String] { XCTAssertEqual(try h.listing(), listing, name) }
            if let exported = c["exported"] as? [String: String] {
                for (path, text) in exported {
                    XCTAssertEqual(try String(contentsOf: h.workspace.appendingPathComponent(path), encoding: .utf8), text, name)
                }
            }
        }
    }

    func testTheCasesCoverEveryErrorCode() throws {
        let root = try XCTUnwrap(OfficeFixtures.json("wordcraft/ai/command-cases.json") as? [String: Any])
        let codes = Set((root["cases"] as! [[String: Any]]).compactMap { $0["code"] as? String })
        XCTAssertEqual(codes, ["invalid_args", "outside_documents", "not_found", "unsupported", "stale_ids", "invalid_ops",
                               "protected_block", "unknown_style", "busy", "io_error"])
    }

    func testSharedNameCases() throws {
        let root = try XCTUnwrap(OfficeFixtures.json("agent/name-cases.json") as? [String: Any])
        let cases = try XCTUnwrap(root["cases"] as? [[String: Any]])
        XCTAssertEqual(Set(cases.map { $0["name"] as! String }).isSuperset(of: ["different case", "NFC request, NFD on disk",
                                                                                 "ambiguous by case"]), true)
        for c in cases {
            let name = c["name"] as! String
            let result = DocsCommand.matchName(c["request"] as! String, in: c["entries"] as! [String])
            // Compare code points: Swift `==` treats NFC and NFD as equal.
            XCTAssertEqual(result.match.map { Array($0.unicodeScalars) }, (c["match"] as? String).map { Array($0.unicodeScalars) }, name)
            XCTAssertEqual(result.ambiguous.map { Array($0.unicodeScalars) },
                           (c["ambiguous"] as! [String]).map { Array($0.unicodeScalars) }, name)
        }
    }


    // MARK: - Open documents

    /// A document open in the editor is read and edited through the editor's own session, by whatever spelling the agent
    /// uses; the command writes nothing itself (the editor's session writes and keeps the file).
    @MainActor func testADifferentSpellingStillEditsThroughTheOpenEditor() async throws {
        let h = try Harness()
        try h.add("Plain.docx", from: "fixtures/01-plain")
        let original = try Data(contentsOf: h.url("Plain.docx"))
        let open = FakeOpenDocument(FakeCore(bytes: Data("Typing in the editor".utf8), log: h.log))
        h.open["Plain.docx"] = open
        let read = await h.run(["read", "senko://shared/Documents/PLAIN.docx"])
        XCTAssertTrue((read.data?["content"] as? String)?.contains("Typing in the editor") == true, "what the editor shows")
        h.inputs["/in/more.md"] = "More"
        let result = await h.run(["append", "senko://shared/Documents/PLAIN.docx", "--markdown", "/in/more.md"])
        XCTAssertEqual(result.exit, 0, String(describing: result.message))
        XCTAssertEqual(result.data?["path"] as? String, "/var/senko/shared/Documents/Plain.docx")
        XCTAssertEqual(h.log.edits.count, 1, "one edit on the editor's session")
        XCTAssertEqual(try Data(contentsOf: h.url("Plain.docx")).count, Data("Typing in the editor".utf8).count,
                       "the editor's session wrote its document")
        XCTAssertNotEqual(try Data(contentsOf: h.url("Plain.docx")), original)
    }

    @MainActor func testExportRefusesAnOutputThatResolvesIntoDocuments() async throws {
        let h = try Harness()
        try h.add("Plain.docx", from: "fixtures/01-plain")
        h.docsAlias = h.documents
        let before = try h.listing()
        let result = await h.run(["export", "Plain", "--to", "md", "--out", "/var/senko/workspace/docs/Plain.md"])
        XCTAssertEqual(result.code, "invalid_args")
        XCTAssertEqual(result.message?.contains("exports don't go in /var/senko/shared/Documents"), true)
        XCTAssertEqual(try h.listing(), before)
    }

    // MARK: - create

    @MainActor func testCreateWritesTheCoresDocumentWithACardAndALink() async throws {
        let h = try Harness()
        h.inputs["/in/a.md"] = "Hello  world"
        let result = await h.run(["create", "Q3 Report", "--from-markdown", "/in/a.md"])
        XCTAssertEqual(result.exit, 0, String(describing: result.message))
        XCTAssertEqual(try String(contentsOf: h.url("Q3 Report.docx"), encoding: .utf8), "Hello  world", "the core's .docx")
        let data = try XCTUnwrap(result.data)
        XCTAssertEqual(data["link"] as? String, "senko://shared/Documents/Q3%20Report.docx")
        XCTAssertEqual(data["words"] as? Int, 2)
        let card = try XCTUnwrap(data["card"] as? String)
        let body = String(card.dropFirst("```document\n".count).dropLast("\n```".count))
        let parsed = try XCTUnwrap(DocsCard.parse(body))
        XCTAssertEqual(parsed.path, "/var/senko/shared/Documents/Q3 Report.docx")
        XCTAssertEqual(parsed.title, "Q3 Report")
        XCTAssertEqual(parsed.preview, "Hello  world")
        XCTAssertEqual(parsed.link, data["link"] as? String)
        // Without Markdown the template goes in as it is.
        let blank = await h.run(["create", "Blank"])
        XCTAssertEqual(blank.exit, 0)
        XCTAssertEqual(try Data(contentsOf: h.url("Blank.docx")), try Data(contentsOf: OfficeFixtures.template("blank")))
    }

    @MainActor func testCreateNeverOverwrites() async throws {
        let h = try Harness()
        try h.add("Notes.docx", from: "fixtures/01-plain")
        let before = try Data(contentsOf: h.url("Notes.docx"))
        let result = await h.run(["create", "notes"])
        XCTAssertEqual(result.data?["path"] as? String, "/var/senko/shared/Documents/notes 2.docx")
        XCTAssertEqual(try Data(contentsOf: h.url("Notes.docx")), before)
        XCTAssertEqual(try h.listing(), ["Notes.docx", "notes 2.docx"])
    }

    func testHelpMatchesTheSharedText() throws {
        let text = try String(contentsOf: OfficeFixtures.url("agent/help.txt"), encoding: .utf8)
        XCTAssertEqual(DocsCommand.help + "\n", text)
        XCTAssertTrue(DocsCommand.help.contains("\n  senko-docs list\n"), "an example for list")
        for command in ["create", "read", "outline", "edit", "append", "export", "open"] {
            XCTAssertTrue(DocsCommand.help.contains("\n  senko-docs \(command) \""), "an example for \(command)")
        }
    }

    @MainActor func testListReturnsDocxFilesInDocuments() async throws {
        let h = try Harness()
        try h.add("Report.docx", from: "fixtures/01-plain")
        try h.add("alpha.docx", from: "fixtures/01-plain")
        try "ignored".write(to: h.url("notes.txt"), atomically: true, encoding: .utf8)
        h.open["Report.docx"] = FakeOpenDocument(FakeCore(bytes: Data("open".utf8), log: h.log))
        let out = await h.run(["list"])
        XCTAssertEqual(out.exit, 0)
        XCTAssertEqual(out.action, "list")
        let docs = try XCTUnwrap(out.data?["documents"] as? [[String: Any]])
        XCTAssertEqual(docs.map { $0["name"] as? String }, ["alpha.docx", "Report.docx"])
        XCTAssertEqual(docs[0]["open"] as? Bool, false)
        XCTAssertEqual(docs[1]["open"] as? Bool, true)
    }

    @MainActor func testInsertImagePathExpandsToBase64Data() async throws {
        let h = try Harness()
        try h.add("Plain.docx", from: "fixtures/01-plain")
        let png = Data([0x89, 0x50, 0x4E, 0x47])
        h.binaries["/var/senko/attachments/pic.png"] = png
        h.inputs["/in/ops.json"] = #"[{"op":"insert_image","id":"1-fake","path":"/var/senko/attachments/pic.png","width":240}]"#
        let out = await h.run(["edit", "Plain", "--ops", "/in/ops.json"])
        XCTAssertEqual(out.exit, 0, out.message ?? "")
        let raw = try XCTUnwrap(h.log.edits.first)
        let arr = try XCTUnwrap(JSONSerialization.jsonObject(with: raw) as? [[String: Any]])
        XCTAssertEqual(arr.first?["op"] as? String, "insert_image")
        XCTAssertNil(arr.first?["path"])
        XCTAssertEqual(arr.first?["data"] as? String, png.base64EncodedString())
        XCTAssertEqual(arr.first?["width"] as? Int, 240)

        h.inputs["/in/missing.json"] = #"[{"op":"insert_image","id":"1-fake","path":"/var/senko/attachments/missing.png"}]"#
        let failed = await h.run(["edit", "Plain", "--ops", "/in/missing.json"])
        XCTAssertEqual(failed.code, "invalid_args")
        XCTAssertEqual(failed.exit, 2)
    }

    @MainActor func testHelpFlagPrintsTheHelp() async throws {
        let h = try Harness()
        for args in [[], ["--help"], ["read", "x", "-h"]] {
            let result = await h.run(args)
            XCTAssertEqual(result.exit, 0)
            XCTAssertEqual(result.action, "help")
            XCTAssertEqual(result.message, DocsCommand.help)
        }
    }

    func testIsWrite() {
        XCTAssertTrue(DocsCommand.isWrite(["create", "x"]))
        XCTAssertTrue(DocsCommand.isWrite(["edit", "x", "--ops", "/o"]))
        XCTAssertTrue(DocsCommand.isWrite(["append", "x", "--markdown", "/m"]))
        XCTAssertTrue(DocsCommand.isWrite(["--compact", "export", "x", "--to", "md"]))
        XCTAssertFalse(DocsCommand.isWrite(["list"]))
        XCTAssertFalse(DocsCommand.isWrite(["read", "x"]))
        XCTAssertFalse(DocsCommand.isWrite(["outline", "x"]))
        XCTAssertFalse(DocsCommand.isWrite(["open", "x"]))
        XCTAssertFalse(DocsCommand.isWrite([]))
        XCTAssertFalse(DocsCommand.isWrite(["frob"]))
        XCTAssertFalse(DocsCommand.isWrite(["create", "x", "--help"]))
    }

    func testDocumentURLAndLink() throws {
        let dir = try OfficeFixtures.temporaryDirectory()
        func name(_ raw: String) -> String? { DocsCommand.documentURL(raw, in: dir)?.lastPathComponent }
        XCTAssertEqual(name("Notes"), "Notes.docx")
        XCTAssertEqual(name("Notes.DOCX"), "Notes.DOCX")
        XCTAssertEqual(name("/var/senko/shared/Documents/Q3 Report.docx"), "Q3 Report.docx")
        XCTAssertEqual(name("senko://shared/Documents/Q3%20Report.docx"), "Q3 Report.docx")
        XCTAssertEqual(name("senko://shared/Documents/R%C3%A9sum%C3%A9.docx"), "Résumé.docx")
        XCTAssertEqual(name("..."), "....docx")
        for raw in ["", ".", "..", ".docx", "..docx", "a/b", "../x.docx", "/var/senko/shared/Documents/Notes",
                    "/var/senko/shared/Documents/sub/x.docx", "/var/senko/workspace/x.docx", "senko://shared/x.docx",
                    "senko://shared/Documents/a%2Fb.docx", "senko://shared/Documents/%zz.docx", "senko://shared/Documents/%C3.docx",
                    "x\u{0}y"] {
            XCTAssertNil(DocsCommand.documentURL(raw, in: dir), raw)
        }
        XCTAssertEqual(DocsCommand.link(for: dir.appendingPathComponent("Résumé 2026 (draft).docx")),
                       "senko://shared/Documents/R%C3%A9sum%C3%A9%202026%20%28draft%29.docx")
    }


    // MARK: - export and open

    @MainActor func testExportMarkdownAndPDF() async throws {
        let h = try Harness()
        try h.add("Plain.docx", from: "fixtures/01-plain")
        let md = await h.run(["export", "Plain", "--to", "md"])
        XCTAssertEqual(md.exit, 0)
        XCTAssertEqual(md.data?["out"] as? String, "/var/senko/workspace/Plain.md")
        XCTAssertEqual(md.data?["link"] as? String, "senko://workspace/Plain.md")
        XCTAssertEqual(try String(contentsOf: h.workspace.appendingPathComponent("Plain.md"), encoding: .utf8), "Fake body")
        XCTAssertEqual(h.log.pdfCalls, 0)

        let pdf = await h.run(["export", "Plain", "--to", "pdf", "--out", "/var/senko/workspace/My Plain.pdf"])
        XCTAssertEqual(pdf.exit, 0, String(describing: pdf.message))
        XCTAssertEqual(h.log.pdfCalls, 1)
        XCTAssertEqual(pdf.data?["link"] as? String, "senko://workspace/My%20Plain.pdf")
        XCTAssertTrue(try String(contentsOf: h.workspace.appendingPathComponent("My Plain.pdf"), encoding: .utf8).hasPrefix("%PDF"))
        // An existing export is replaced.
        _ = await h.run(["export", "Plain", "--to", "pdf", "--out", "/var/senko/workspace/My Plain.pdf"])
        XCTAssertEqual(h.log.pdfCalls, 2)
    }

    /// The default export replaces the earlier one: the same name, and a name differing only in case
    /// (left by a renamed document). An explicit --out never removes another file.
    @MainActor func testReexportingReplacesTheEarlierExport() async throws {
        let h = try Harness()
        try h.add("Plain.docx", from: "fixtures/01-plain")
        try "stale".write(to: h.workspace.appendingPathComponent("Plain.md"), atomically: true, encoding: .utf8)
        let expected = "Fake body"
        for _ in 0..<2 {
            let out = await h.run(["export", "Plain", "--to", "md"])
            XCTAssertEqual(out.exit, 0, out.message ?? "")
            XCTAssertEqual(try String(contentsOf: h.workspace.appendingPathComponent("Plain.md"), encoding: .utf8), expected)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: h.workspace.path).sorted(), ["Plain.md"])

        try FileManager.default.removeItem(at: h.workspace.appendingPathComponent("Plain.md"))
        try "old".write(to: h.workspace.appendingPathComponent("plain.md"), atomically: true, encoding: .utf8)
        let renamed = await h.run(["export", "Plain", "--to", "md"])
        XCTAssertEqual(renamed.exit, 0, renamed.message ?? "")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: h.workspace.path).sorted(), ["Plain.md"])
        XCTAssertEqual(try String(contentsOf: h.workspace.appendingPathComponent("Plain.md"), encoding: .utf8), expected)

        try "keep".write(to: h.workspace.appendingPathComponent("notes.md"), atomically: true, encoding: .utf8)
        _ = await h.run(["export", "Plain", "--to", "md", "--out", "/var/senko/workspace/Notes.md"])
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: h.workspace.path).contains("notes.md"),
                      "an explicit --out never removes a file whose name differs only in case")
    }

    /// A folder with the export's name is never replaced or removed: the export is io_error.
    @MainActor func testADefaultExportLeavesAFolderWithItsName() async throws {
        let h = try Harness()
        try h.add("Plain.docx", from: "fixtures/01-plain")
        let folder = h.workspace.appendingPathComponent("Plain.md")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "inside".write(to: folder.appendingPathComponent("keep.txt"), atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: h.workspace.appendingPathComponent("plain.MD.d"), withIntermediateDirectories: true)
        let out = await h.run(["export", "Plain", "--to", "md"])
        XCTAssertEqual(out.code, "io_error")
        XCTAssertEqual(out.exit, 1)
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("keep.txt"), encoding: .utf8), "inside")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: h.workspace.path).sorted(), ["Plain.md", "plain.MD.d"])
    }

    /// A link swapped into `--out`'s path while the PDF renders (between the check and the write)
    /// is refused: nothing lands behind the link, nor in the folder that was moved away.
    @MainActor func testALinkSwappedInWhileRenderingIsRefused() async throws {
        let h = try Harness()
        try h.add("Plain.docx", from: "fixtures/01-plain")
        let folder = h.workspace.appendingPathComponent("out")
        let moved = h.workspace.appendingPathComponent("out.bak")
        let outside = h.workspace.deletingLastPathComponent().appendingPathComponent("outside")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        h.log.onRender = {
            try FileManager.default.moveItem(at: folder, to: moved)
            try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: outside)
        }
        let out = await h.run(["export", "Plain", "--to", "pdf", "--out", "/var/senko/workspace/out/x.pdf"])
        XCTAssertEqual(out.code, "io_error")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: outside.path), [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: moved.path), [])
        // A link that was already there when checked is followed to its real folder, which is used.
        h.log.onRender = nil
        let followed = await h.run(["export", "Plain", "--to", "pdf", "--out", "/var/senko/workspace/out/y.pdf"])
        XCTAssertEqual(followed.exit, 0, followed.message ?? "")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: outside.path), ["y.pdf"])
    }

    @MainActor func testALockedFolderIsNeverWritten() async throws {
        let h = try Harness()
        try h.add("Plain.docx", from: "fixtures/01-plain")
        try FileManager.default.createDirectory(at: h.workspace.appendingPathComponent("locked"), withIntermediateDirectories: true)
        h.locked = ["/var/senko/workspace/locked/"]
        for out in ["/var/senko/workspace/locked/x.md", "/var/senko/workspace/other/../locked/x.md"] {
            let refused = await h.run(["export", "Plain", "--to", "md", "--out", out])
            XCTAssertEqual(refused.code, "invalid_args", out)
            XCTAssertTrue(refused.message?.contains("that folder is locked") == true, out)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: h.workspace.appendingPathComponent("locked").path), [])
    }

    /// The output never escapes `/` (B.12), pinned by agent/output-strings.json (shared with Android).
    func testOutputStringsMatchTheSharedCases() throws {
        let root = try XCTUnwrap(try OfficeFixtures.json("agent/output-strings.json") as? [String: Any])
        let cases = try XCTUnwrap(root["cases"] as? [[String: Any]])
        XCTAssertEqual(cases.count, 13)
        for c in cases {
            let name = try XCTUnwrap(c["name"] as? String)
            let value = try XCTUnwrap(c["value"] as? String)
            XCTAssertEqual(DocsCommand.json(value, compact: true), c["json"] as? String, name)
            // Inside an object, pretty or compact, the same text.
            let pretty = try XCTUnwrap(DocsCommand.json(["k": value], compact: false))
            XCTAssertTrue(pretty.contains(try XCTUnwrap(c["json"] as? String)), name)
        }
    }

    func testGuestPathsAreNormalized() {
        XCTAssertEqual(DocsCommand.normalizedGuestPath("/var/senko/workspace/../../s2/workspace/x.md"), "/var/s2/workspace/x.md")
        XCTAssertEqual(DocsCommand.normalizedGuestPath("/var/senko/workspace/../.."), "/var")
        XCTAssertEqual(DocsCommand.normalizedGuestPath("/../../etc/./passwd"), "/etc/passwd")
        XCTAssertEqual(DocsCommand.normalizedGuestPath("/var/senko/shared/../workspace//x.md"), "/var/senko/workspace/x.md")
        XCTAssertEqual(DocsCommand.normalizedGuestPath("/.."), "/")
        XCTAssertEqual(DocsCommand.normalizedGuestPath("x/../y"), "x/../y")
    }

    @MainActor func testAnOutThatCollapsesIntoDocumentsIsRefused() async throws {
        let h = try Harness()
        try h.add("Plain.docx", from: "fixtures/01-plain")
        for out in ["/var/senko/workspace/../shared/Documents/x.md", "/var/senko/shared/./Documents/x.md",
                    "/var/senko/shared/Documents/../Documents/Plain.docx"] {
            let refused = await h.run(["export", "Plain", "--to", "md", "--out", out])
            XCTAssertEqual(refused.code, "invalid_args", out)
            XCTAssertTrue(refused.message?.contains("exports don't go in /var/senko/shared/Documents") == true, out)
        }
        XCTAssertEqual(try h.listing(), ["Plain.docx"])
    }

    @MainActor func testOpenMapsTheEditorResult() async throws {
        let h = try Harness()
        try h.add("Plain.docx", from: "fixtures/01-plain")
        let shown = await h.run(["open", "Plain"])
        XCTAssertEqual(shown.exit, 0)
        XCTAssertTrue(OfficeFixtures.sameJSON(shown.data!, ["path": "/var/senko/shared/Documents/Plain.docx", "title": "Plain", "opened": true]))
        XCTAssertEqual(h.shown, [h.url("Plain.docx")])
        h.show = .alreadyOpen
        let again = await h.run(["open", "Plain"])
        XCTAssertTrue(OfficeFixtures.sameJSON(again.data!, ["path": "/var/senko/shared/Documents/Plain.docx", "title": "Plain",
                                                             "opened": true, "already_open": true]))
        h.show = .busy
        let busy = await h.run(["open", "Plain"])
        XCTAssertEqual(busy.code, "busy")
        XCTAssertEqual(busy.exit, 1)
        XCTAssertEqual(busy.message, "Another document is open in the editor. Ask the user to close it first.")
        h.show = .covered
        let covered = await h.run(["open", "Plain"])
        XCTAssertEqual(covered.code, "busy")
        XCTAssertEqual(covered.exit, 1)
        XCTAssertNil(covered.data)
        XCTAssertEqual(covered.message, "Another screen is open in Senko, so the editor can't show. Ask the user to close it first.")
    }

    // MARK: - Paths (Review Focus 5)

    @MainActor func testPathsOutsideTheDocumentsFolderAreRefused() async throws {
        let h = try Harness()
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).docx")
        try FileManager.default.copyItem(at: OfficeFixtures.fixture("01-plain.docx"), to: outside)
        try FileManager.default.createSymbolicLink(at: h.url("link.docx"), withDestinationURL: outside)
        try FileManager.default.createDirectory(at: h.url("sub"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: OfficeFixtures.fixture("01-plain.docx"), to: h.url("sub/x.docx"))
        let outsideBytes = try Data(contentsOf: outside)
        let before = try h.listing()
        h.inputs["/in/a.md"] = "Hi"
        h.inputs["/in/ops.json"] = #"[{"op":"insert_after","id":"start","markdown":"Hi"}]"#
        for path in ["../x.docx", "/var/senko/shared/Documents/sub/x.docx", "/var/senko/workspace/x.docx",
                     "senko://shared/x.docx", "link.docx", "/var/senko/shared/Documents/link.docx"] {
            for args in [["create", path], ["read", path], ["edit", path, "--ops", "/in/ops.json"],
                         ["append", path, "--markdown", "/in/a.md"], ["export", path, "--to", "md"], ["open", path]] {
                let result = await h.run(args)
                XCTAssertEqual(result.code, "outside_documents", args.joined(separator: " "))
                XCTAssertEqual(result.exit, 2, args.joined(separator: " "))
            }
        }
        XCTAssertEqual(try h.listing(), before)
        XCTAssertEqual(try Data(contentsOf: outside), outsideBytes)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: h.workspace.path), [])
        XCTAssertTrue(h.shown.isEmpty)
    }

    @MainActor func testNamesWithSpacesAndUnicodeWork() async throws {
        let h = try Harness()
        h.inputs["/in/a.md"] = "Hola"
        let created = await h.run(["create", "Résumé 2026 (draft)", "--from-markdown", "/in/a.md"])
        XCTAssertEqual(created.exit, 0)
        XCTAssertEqual(created.data?["path"] as? String, "/var/senko/shared/Documents/Résumé 2026 (draft).docx")
        XCTAssertEqual(created.data?["link"] as? String, "senko://shared/Documents/R%C3%A9sum%C3%A9%202026%20%28draft%29.docx")
        for path in ["Résumé 2026 (draft)", "Résumé 2026 (draft).docx", "/var/senko/shared/Documents/Résumé 2026 (draft).docx",
                     "senko://shared/Documents/R%C3%A9sum%C3%A9%202026%20%28draft%29.docx"] {
            let read = await h.run(["read", path])
            XCTAssertEqual(read.exit, 0, path)
            XCTAssertEqual(read.data?["title"] as? String, "Résumé 2026 (draft)", path)
            XCTAssertTrue((read.data?["content"] as? String)?.contains("Hola") == true, path)
        }
    }
}
