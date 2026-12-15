import AppIntents
import Foundation

// Senko Docs for Siri (App Intents `wordProcessor` schemas). A document is a `.docx` directly in the Documents
// folder; its id is its file name there, as `senko-docs` names it.

@AppEntity(schema: .wordProcessor.document)
struct SenkoDocumentEntity {
    static let defaultQuery = SenkoDocumentEntityQuery()

    let id: String

    var name: String
    var creationDate: Date?
    var modificationDate: Date?

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", image: .init(systemName: "doc.text"))
    }

    init(_ document: DocSummary) {
        id = document.url.lastPathComponent
        name = document.title
        creationDate = (try? document.url.resourceValues(forKeys: [.creationDateKey]))?.creationDate
        modificationDate = document.modified
    }

    /// The document's file, or `missing` when it was renamed or deleted since Siri resolved it.
    func fileURL() throws -> URL {
        let url = OfficeEnvironment.documentsURL.appendingPathComponent(id)
        guard !id.contains("/"), DocumentStore.Kind.of(url) == .documents,
              FileManager.default.fileExists(atPath: url.path) else { throw OfficeSiriError.missing }
        return url
    }
}

struct SenkoDocumentEntityQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [String]) async throws -> [SenkoDocumentEntity] {
        let all = try available()
        return identifiers.compactMap { id in all.first { $0.id == id } }
    }

    @MainActor
    func suggestedEntities() async throws -> [SenkoDocumentEntity] { Array(try available().prefix(100)) }

    @MainActor
    func entities(matching string: String) async throws -> [SenkoDocumentEntity] {
        OfficeSiriRouter.rank(try available(), matching: string) { $0.name }
    }

    /// Newest first, as Documents lists them; nothing while App Lock is on.
    @MainActor
    private func available() throws -> [SenkoDocumentEntity] {
        guard !OfficeSiriRouter.isLocked else { return [] }
        return try OfficeEnvironment.store.list(.documents).map(SenkoDocumentEntity.init)
    }
}

@AppEntity(schema: .wordProcessor.template)
struct SenkoDocumentTemplateEntity {
    static let defaultQuery = SenkoDocumentTemplateEntityQuery()

    let id: String

    var name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    @MainActor
    init(_ template: OfficeDocumentsModel.Template) {
        id = template.id
        name = template.title
    }
}

/// The New Document sheet's templates (`OfficeDocumentsModel.templates`).
struct SenkoDocumentTemplateEntityQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [String]) async throws -> [SenkoDocumentTemplateEntity] {
        identifiers.compactMap { id in available().first { $0.id == id } }
    }

    @MainActor
    func suggestedEntities() async throws -> [SenkoDocumentTemplateEntity] { available() }

    @MainActor
    func entities(matching string: String) async throws -> [SenkoDocumentTemplateEntity] {
        OfficeSiriRouter.rank(available(), matching: string) { $0.name }
    }

    @MainActor
    private func available() -> [SenkoDocumentTemplateEntity] {
        OfficeDocumentsModel.templates.map(SenkoDocumentTemplateEntity.init)
    }
}

@AppIntent(schema: .wordProcessor.create)
struct SenkoCreateDocumentIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    static let supportedModes: IntentModes = .foreground

    var template: SenkoDocumentTemplateEntity?

    /// As New Document on the Documents screen: the template's copy, then its editor.
    @MainActor
    func perform() async throws -> some IntentResult {
        try OfficeSiriRouter.admit()
        let wanted = OfficeDocumentsModel.templates.first { $0.id == template?.id } ?? OfficeDocumentsModel.templates[0]
        let documents = OfficeDocumentsModel()
        guard let url = await documents.create(from: wanted) else { throw OfficeSiriError.failed(documents.errorMessage) }
        try OfficeSiriRouter.show(url)
        return .result()
    }
}

@AppIntent(schema: .wordProcessor.open)
struct SenkoOpenDocumentIntent: OpenIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    static let supportedModes: IntentModes = .foreground

    var target: SenkoDocumentEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        try OfficeSiriRouter.show(target.fileURL())
        return .result()
    }
}

@AppIntent(schema: .wordProcessor.createPage)
struct SenkoCreateDocumentPageIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    var target: SenkoDocumentEntity
    /// Senko has no page templates: the new page is always empty.
    var template: String?

    /// A page break after the last block, as `senko-docs append` writes one (`---`): through the editor's own
    /// session when the document is open (one undo step there), else on the file.
    @MainActor
    func perform() async throws -> some IntentResult {
        try OfficeSiriRouter.admit()
        let url = try target.fileURL()
        let write: @Sendable (Data) throws -> Void = { try $0.write(to: url, options: .atomic) }
        do {
            if let editor = OfficeOpenDocuments.model(for: url) {
                // Still opening: its session would load the file from before this page.
                guard let session = editor.coreSession else { throw OfficeSiriError.busy }
                _ = try await session.appendAgentMarkdown("---", write: write)
            } else {
                let bytes = try await Task.detached { try Data(contentsOf: url) }.value
                let session = try await DocsEngineCore.open(name: "document.docx", file: bytes)
                do {
                    _ = try await session.appendAgentMarkdown("---", write: write)
                    await session.close()
                } catch {
                    await session.close()
                    throw error
                }
            }
        } catch let error as OfficeSiriError {
            throw error
        } catch {
            throw OfficeSiriError.failed(nil)
        }
        return .result()
    }
}
