import XCTest
@testable import Senko

/// A document open in the WordCraft editor, as the agent tool sees it: the editor's own session.
@MainActor
private final class WordCraftOpenDocument: DocsOpenDocument {
    let canvas: DocsCanvasSession
    private(set) var edited = 0

    init(_ canvas: DocsCanvasSession) { self.canvas = canvas }

    func prepareForAgent() {}
    var coreSession: (any DocsCoreSession)? {
        DocsCanvasCore(canvas: canvas) { [weak self] in self?.edited += 1 }
    }
}

/// D2: the agent's edits and `export --to pdf`
/// on the WordCraft editor's own `wd_call` session. Android: DocsWordCraftAITest.kt.
@MainActor
final class DocsWordCraftAITests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("wordcraft-ai-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Documents"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("workspace"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// A blank WordCraft document holding `text`.
    private func canvas(_ text: String) async throws -> DocsCanvasSession {
        let canvas = DocsCanvasSession()
        canvas.create()
        canvas.insert(text)
        await canvas.idle()
        XCTAssertNil(canvas.failure)
        return canvas
    }

    private func undoLabel(_ canvas: DocsCanvasSession) async throws -> String? {
        try await canvas.queued { engine in (try (try await engine.inspect()).json() as? [String: Any])?["undo"] as? String }
    }

    private func environment(_ open: WordCraftOpenDocument) -> DocsEnvironment {
        let documents = root.appendingPathComponent("Documents"), workspace = root.appendingPathComponent("workspace")
        return DocsEnvironment(
            documentsDir: documents,
            template: { name in try Data(contentsOf: OfficeFixtures.template(name)) },
            readInput: { [root] path in
                guard path.hasPrefix(DocsCommand.workspace) else { return nil }
                let url = root!.appendingPathComponent("workspace").appendingPathComponent(String(path.dropFirst(DocsCommand.workspace.count)))
                return try? String(contentsOf: url, encoding: .utf8)
            },
            resolveOutput: { path in
                guard path.hasPrefix(DocsCommand.workspace) else { return nil }
                return workspace.appendingPathComponent(String(path.dropFirst(DocsCommand.workspace.count)))
            },
            openDocument: { url in url.lastPathComponent == "Doc.docx" ? open : nil },
            showInEditor: { _ in .shown },
            openCore: { _, _ in
                XCTFail("Doc.docx is open: the agent goes through the editor's session")
                throw CocoaError(.featureUnsupported)
            })
    }

    func testTheAgentReadsEditsAndExportsWhatTheEditorShows() async throws {
        let canvas = try await canvas("First line")
        let open = WordCraftOpenDocument(canvas)
        let file = root.appendingPathComponent("Documents/Doc.docx")
        try await canvas.queued { engine in try await engine.save(as: "docx").bytes }.write(to: file)
        let env = environment(open)

        // Typed after the last save: the agent reads the editor's document, not the file.
        canvas.insert(" and more")
        await canvas.idle()
        let read = await DocsCommand.run(["read", "Doc"], env: env)
        XCTAssertEqual(read.exit, 0, read.message ?? "")
        XCTAssertTrue((read.data?["content"] as? String ?? "").contains("First line and more"))

        let outline = await DocsCommand.run(["outline", "Doc"], env: env)
        let ids = try XCTUnwrap(outline.data?["blocks"] as? [[String: Any]]).compactMap { $0["id"] as? String }
        XCTAssertEqual(ids.count, 1)
        try #"[{"op":"replace","id":"\#(ids[0])","markdown":"Rewritten by Senko"}]"#
            .write(to: root.appendingPathComponent("workspace/ops.json"), atomically: true, encoding: .utf8)
        let edited = await DocsCommand.run(["edit", "Doc", "--ops=/var/senko/workspace/ops.json"], env: env)
        XCTAssertEqual(edited.exit, 0, edited.message ?? "")
        let shown = try await canvas.text()
        XCTAssertEqual(shown, "Rewritten by Senko", "the canvas shows the edit")
        let label = try await undoLabel(canvas)
        XCTAssertEqual(label, "Senko Edit", "one undo step")
        XCTAssertEqual(open.edited, 1, "the editor took the written file as saved")
        let reopened = try await DocsEngine(name: "Doc.docx", file: Data(contentsOf: file))
        let persisted = try await reopened.run(Data(#"{"id":"document.text","params":{}}"#.utf8), revision: 1)
        XCTAssertEqual(((try persisted.json() as? [String: Any])?["result"] as? [String: Any])?["text"] as? String,
                       "Rewritten by Senko", "the file holds the edit")
        try await reopened.close()

        // Undo takes the one step back on the canvas.
        canvas.perform(.undo)
        await canvas.idle()
        let undone = try await canvas.text()
        XCTAssertEqual(undone, "First line and more")

        let pdf = await DocsCommand.run(["export", "Doc", "--to", "pdf"], env: env)
        XCTAssertEqual(pdf.exit, 0, pdf.message ?? "")
        let bytes = try Data(contentsOf: root.appendingPathComponent("workspace/Doc.pdf"))
        XCTAssertTrue(bytes.starts(with: Array("%PDF".utf8)), "WordCraft's PDF")
        canvas.close()
    }
}
