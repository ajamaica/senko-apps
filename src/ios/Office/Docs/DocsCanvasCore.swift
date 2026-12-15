import Foundation

/// The agent tool's view of a document open in the WordCraft editor (D2): D3's `DocsCoreSession`
/// on the editor's own `wd_call` session, through the canvas session's queue, so reads see what the
/// editor shows, an edit is one "Senko Edit" undo step there and the canvas redraws it. The
/// editor owns the session: `close` does nothing. `edited` runs once an edit is kept (the model
/// takes the written file as saved and shows the banner). Android: DocsCanvasCore.kt.
final class DocsCanvasCore: DocsCoreSession, @unchecked Sendable {
    private weak var canvas: DocsCanvasSession?
    private let edited: @MainActor () -> Void
    private let beforeWrite: @MainActor () -> Void
    private let prepare: @MainActor () -> Void
    private let canWrite: @MainActor () -> DocsCoreError?

    /// `prepare` runs before an edit (the editor commits its composition and closes find, SPEC F.2); `beforeWrite`
    /// before the file is written (the editor holds its autosave); `edited` once the edit is kept. `canWrite` refuses a
    /// write before anything runs (Ask Senko holds the document for another chat: busy); reads always go through.
    @MainActor
    init(canvas: DocsCanvasSession, prepare: @escaping @MainActor () -> Void = {}, beforeWrite: @escaping @MainActor () -> Void = {},
         canWrite: @escaping @MainActor () -> DocsCoreError? = { nil }, edited: @escaping @MainActor () -> Void) {
        self.canvas = canvas
        self.prepare = prepare
        self.beforeWrite = beforeWrite
        self.canWrite = canWrite
        self.edited = edited
    }

    /// Prepare, write and commit in one step on the editor's queue (review I-2); then the editor takes the
    /// written file as saved and shows the banner.
    func applyAgentEdit(ops: Data, write: @escaping @Sendable (Data) throws -> Void) async throws -> Data {
        let beforeWrite = beforeWrite
        return try await apply(write: write) { canvas, writing in
            try await canvas.agentApply(ops: ops, beforeWrite: beforeWrite, write: writing)
        }
    }

    /// `append` in one step on the editor's queue (review I-2).
    func appendAgentMarkdown(_ markdown: String, write: @escaping @Sendable (Data) throws -> Void) async throws -> Data {
        let beforeWrite = beforeWrite
        return try await apply(write: write) { canvas, writing in
            try await canvas.agentAppend(markdown: markdown, beforeWrite: beforeWrite, write: writing)
        }
    }

    private func apply(write: @escaping @Sendable (Data) throws -> Void,
                       _ step: @MainActor (DocsCanvasSession, @escaping (Data) throws -> Void) async throws -> Data) async throws -> Data {
        if let refusal = await canWrite() { throw refusal }
        await prepare()
        do {
            let canvas = try await session()
            let summary = try await step(canvas) { data in
                do { try write(data) } catch { throw DocsAgentWriteError() }
            }
            await edited()
            return summary
        } catch let error as DocsAgentWriteError {
            throw error
        } catch {
            throw Self.mapped(error)
        }
    }

    /// The bridge's error as the command layer's.
    private static func mapped(_ error: Error) -> Error {
        guard let bridge = error as? DocsEngine.BridgeError else { return error }
        return DocsCoreError(code: bridge.code, message: bridge.message, ids: bridge.ids)
    }

    @MainActor
    private func session() throws -> DocsCanvasSession {
        guard let canvas else { throw DocsCoreError(code: "io_error", message: "The editor closed.") }
        return canvas
    }

    func readBlocks(format: String, blocks: [String]?, from: String?) async throws -> Data {
        do { return try await session().queued { try await $0.readBlocks(format: format, blocks: blocks, from: from).bytes } } catch { throw Self.mapped(error) }
    }

    func outline() async throws -> Data {
        do { return try await session().queued { try await $0.outline().bytes } } catch { throw Self.mapped(error) }
    }

    func prepareAgentEdit(ops: Data) async throws -> (summary: Data, docx: Data) {
        if let refusal = await canWrite() { throw refusal }
        do {
            let prepared = try await session().agentPrepare(ops: ops)
            return (prepared.summary, prepared.docx)
        } catch {
            throw Self.mapped(error)
        }
    }

    /// The command wrote the prepared `.docx` to the file: keep the edit, and let the editor's
    /// DocumentSession take that file as its own save (no conflict) and show the banner.
    func commitEdit() async throws {
        do {
            try await session().agentCommit()
            await edited()
        } catch {
            throw Self.mapped(error)
        }
    }

    func cancelEdit() async {
        await (try? session())?.agentCancel()
    }

    func markdown() async throws -> String {
        do { return try await session().queued { try await $0.markdown() } } catch { throw Self.mapped(error) }
    }

    func setMarkdown(_ markdown: String) async throws {
        throw DocsCoreError(code: "unsupported", message: "The editor's document can't be replaced while it is open.")
    }

    func docx() async throws -> Data {
        do { return try await session().queued { try await $0.save(as: "docx").bytes } } catch { throw Self.mapped(error) }
    }

    /// WordCraft's PDF of what the editor shows (fonts shared, not copied: Senko patch 0004).
    func pdf() async throws -> Data {
        do { return try await session().queued { try await $0.save(as: "pdf").bytes } } catch { throw Self.mapped(error) }
    }

    func close() async {}
}
