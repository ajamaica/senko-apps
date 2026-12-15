import Foundation

/// How the Docs editor gets its WordCraft session: every Docs document opens in the Docs editor with
/// the WordCraft canvas, and the engine warms up when Office opens.
enum DocsEditorSetup {
    /// Opens the model's file in WordCraft and attaches the canvas session: from now on the editor's
    /// commands run on WordCraft and its `.docx` is what the model's session writes.
    @MainActor
    static func attach(_ model: OfficeEditorModel) throws {
        let data = try Data(contentsOf: model.session.url)
        let canvas = DocsCanvasSession()
        model.attachWordCraft(canvas)
        canvas.open(name: model.session.url.lastPathComponent, data: data)
    }

    enum OpenError: LocalizedError {
        case refused(String)
        var errorDescription: String? {
            switch self { case .refused(let message): message }
        }
    }

    /// The Docs editor on `url` (D2 review I-3): the file is read off the main actor and WordCraft
    /// opens it. Throws when the file can't be read or WordCraft refuses it, so the screen shows its
    /// read-only preview.
    @MainActor
    static func open(_ url: URL, scheduler: DocAutosaveScheduler?) async throws -> OfficeEditorModel {
        let data = try await Task.detached(priority: .userInitiated) { try Data(contentsOf: url) }.value
        let model = OfficeEditorModel(url: url, scheduler: scheduler)
        let canvas = DocsCanvasSession()
        model.attachWordCraft(canvas)
        canvas.open(name: url.lastPathComponent, data: data)
        await canvas.idle()
        guard canvas.isOpen else {
            OfficeOpenDocuments.unregister(model)
            throw OpenError.refused(canvas.failure ?? AppLocalized("Senko can't edit this document."))
        }
        return model
    }

    /// Takes the font feed and WordCraft's first layout off the first open (D2 gate c), once per launch, when Office
    /// opens (D2 review M-1).
    @MainActor
    static func warmUp() {
        guard !warmed else { return }
        warmed = true
        Task.detached(priority: .utility) { await DocsEngine.warmUp() }
    }

    @MainActor private static var warmed = false
}
