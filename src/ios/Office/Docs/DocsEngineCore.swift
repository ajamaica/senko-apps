import Foundation

/// The agent tool's view of one WordCraft document (`DocsCoreSession`, Office/Core/DocsCommand.swift):
/// a `DocsEngine` and its current revision. `DocsEnvironment.openCore` is `DocsEngineCore.open`.
/// Android: DocsEngineCore.kt.
actor DocsEngineCore: DocsCoreSession {
    private let engine: DocsEngine
    /// The session's revision: 1 after opening, then what each write returns.
    private var revision: UInt64 = 1

    private init(engine: DocsEngine) {
        self.engine = engine
    }

    /// Opens file bytes in the core; `name`'s extension picks the format.
    static func open(name: String, file: Data) async throws -> any DocsCoreSession {
        do {
            return DocsEngineCore(engine: try await DocsEngine(name: name, file: file))
        } catch {
            throw mapped(error)
        }
    }

    /// The bridge's error as the command layer's.
    private static func mapped(_ error: Error) -> Error {
        guard let bridge = error as? DocsEngine.BridgeError else { return error }
        return DocsCoreError(code: bridge.code, message: bridge.message, ids: bridge.ids)
    }

    func readBlocks(format: String, blocks: [String]?, from: String?) async throws -> Data {
        do { return try await engine.readBlocks(format: format, blocks: blocks, from: from).bytes } catch { throw Self.mapped(error) }
    }

    func outline() async throws -> Data {
        do { return try await engine.outline().bytes } catch { throw Self.mapped(error) }
    }

    func prepareAgentEdit(ops: Data) async throws -> (summary: Data, docx: Data) {
        do {
            let prepared = try await engine.prepareAgentEdit(ops: ops, revision: revision)
            return (prepared.summary, prepared.docx)
        } catch {
            throw Self.mapped(error)
        }
    }

    func commitEdit() async throws {
        do { revision = try await engine.commitEdit(revision: revision).revision } catch { throw Self.mapped(error) }
    }

    func cancelEdit() async {
        try? await engine.cancelEdit()
    }

    func markdown() async throws -> String {
        do { return try await engine.markdown() } catch { throw Self.mapped(error) }
    }

    func setMarkdown(_ markdown: String) async throws {
        do { revision = try await engine.setMarkdown(markdown, revision: revision).revision } catch { throw Self.mapped(error) }
    }

    func docx() async throws -> Data {
        do { return try await engine.save(as: "docx").bytes } catch { throw Self.mapped(error) }
    }

    /// WordCraft's PDF, with the fonts its scripts need fed first (as the editor feeds them on open).
    func pdf() async throws -> Data {
        _ = try? await engine.feedMissingFonts()
        do { return try await engine.save(as: "pdf").bytes } catch { throw Self.mapped(error) }
    }

    func close() async {
        try? await engine.close()
    }
}
