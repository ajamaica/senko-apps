import AppIntents
import CoreSpotlight
import CoreTransferable
import Foundation
import UniformTypeIdentifiers

struct SessionEntity: AppEntity, IndexedEntity, Transferable {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Session", numericFormat: "Session")
    static var defaultQuery = SessionEntityQuery()
    let id: String
    let displayName: String
    let modelId: String

    init(id: String, displayName: String, modelId: String) {
        self.id = id
        self.displayName = displayName
        self.modelId = modelId
    }
    init(from session: ChatSession) {
        self.init(id: session.id, displayName: session.title ?? "Untitled", modelId: session.modelId)
    }
    var displayRepresentation: DisplayRepresentation { .init(title: "\(displayName)") }
    var attributeSet: CSSearchableItemAttributeSet {
        let result = CSSearchableItemAttributeSet(contentType: .plainText)
        result.title = displayName
        return result
    }
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .plainText) { entity in
            Data(try await entity.exportedTranscript().utf8)
        }
    }
    enum ExportError: Error { case unavailable }

    @MainActor func exportedTranscript() async throws -> String {
        let lock = SessionLockStore.shared
        guard !lock.appLockEnabled, !lock.isLocked(id),
              let session = await ChatStore.shared.getSession(id) else {
            throw ExportError.unavailable
        }
        let messages = await ChatStore.shared.loadMessages(sessionId: id)
        return Self.transcript(of: messages, title: session.title ?? "Untitled")
    }
    static func transcript(of messages: [RawMessage], title: String, limit: Int = 100_000) -> String {
        let rendered = messages.compactMap { message -> String? in
            guard !message.isInternalBridge, !message.isToolResultOnly else { return nil }
            let text = message.parts.compactMap { part -> String? in
                if case .text(let value) = part { return value }
                return nil
            }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return (message.role == .user ? "User: " : "Senko: ") + text
        }.joined(separator: "\n\n")
        let bound = max(0, limit)
        let body = rendered.count > bound ? "…" + String(rendered.suffix(bound)) : rendered
        return title + "\n\n" + body
    }
}

struct SessionEntityQuery: EntityStringQuery, IndexedEntityQuery {
    func entities(for identifiers: [String]) async throws -> [SessionEntity] {
        var resolved: [SessionEntity] = []
        for id in identifiers {
            if let session = await ChatStore.shared.getSession(id) { resolved.append(.init(from: session)) }
        }
        return resolved
    }
    func suggestedEntities() async throws -> [SessionEntity] {
        await ChatStore.shared.listSessions().prefix(100).map(SessionEntity.init(from:))
    }
    func entities(matching string: String) async throws -> [SessionEntity] {
        Self.rank(await ChatStore.shared.listSessions(), matching: string).map(SessionEntity.init(from:))
    }
    func reindexEntities(for identifiers: [String], indexDescription: CSSearchableIndexDescription) async throws {
        let entities = await Self.unlockedEntities(for: identifiers)
        let foundIDs = Set(entities.map(\.id))
        let missing = identifiers.filter { !foundIDs.contains($0) }
        let index = CSSearchableIndex.default()
        if !missing.isEmpty { try await index.deleteAppEntities(identifiedBy: missing, ofType: SessionEntity.self) }
        if !entities.isEmpty { try await index.indexAppEntities(entities) }
    }
    func reindexAllEntities(indexDescription: CSSearchableIndexDescription) async throws {
        let entities = await Self.allUnlockedEntities()
        let index = CSSearchableIndex.default()
        try await index.deleteAppEntities(ofType: SessionEntity.self)
        if !entities.isEmpty { try await index.indexAppEntities(entities) }
    }
    @MainActor
    static func unlockedEntities(for identifiers: [String]) async -> [SessionEntity] {
        let locks = SessionLockStore.shared
        guard !locks.appLockEnabled else { return [] }
        var resolved: [SessionEntity] = []
        for id in identifiers where !locks.isLocked(id) {
            if let session = await ChatStore.shared.getSession(id) { resolved.append(.init(from: session)) }
        }
        return resolved
    }
    @MainActor
    static func allUnlockedEntities() async -> [SessionEntity] {
        let locks = SessionLockStore.shared
        guard !locks.appLockEnabled else { return [] }
        return await ChatStore.shared.listSessions()
            .filter { !locks.isLocked($0.id) }
            .map(SessionEntity.init(from:))
    }
    static func rank(_ sessions: [ChatSession], matching query: String) -> [ChatSession] {
        func folded(_ value: String) -> String { value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current) }
        let needle = folded(query.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !needle.isEmpty else { return [] }
        let words = needle.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        return sessions.enumerated().compactMap { offset, session -> (Int, Int, ChatSession)? in
            guard let rawTitle = session.title else { return nil }
            let title = folded(rawTitle)
            let priority: Int
            if title == needle { priority = 0 }
            else if title.hasPrefix(needle) { priority = 1 }
            else if title.contains(needle) { priority = 2 }
            else if words.allSatisfy({ title.contains($0) }) { priority = 3 }
            else { return nil }
            return (priority, offset, session)
        }.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map { $0.2 }
    }
}
