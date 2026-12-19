import AppIntents
import CoreSpotlight
import CoreTransferable
import Foundation
#if canImport(VisualIntelligence)
import VisualIntelligence
#endif

/// IndexedEntity so Spotlight results from SenkoSpotlightIndex resolve to this entity.
struct ArtifactEntity: IndexedEntity {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Artifact")
    static var defaultQuery = ArtifactEntityQuery()
    let id: String
    let title: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }

    /// Same visibility rules as Spotlight: missing files and artifacts from locked chats are never shared.
    @MainActor
    func resolvedURL() throws -> URL {
        let locks = SessionLockStore.shared
        guard !locks.appLockEnabled,
              let item = SenkoArtifactStore.shared.items.first(where: { SenkoArtifactStore.widgetID($0.id) == id }),
              let url = item.url, !url.isFileURL || FileManager.default.fileExists(atPath: url.path),
              !locks.lockedSessionIds.contains(where: { item.id.contains($0) }) else { throw SessionEntity.ExportError.unavailable }
        return url
    }
}

extension ArtifactEntity: Transferable {
    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation { entity in try await entity.resolvedURL() }
    }
}

struct ArtifactEntityQuery: EntityStringQuery, IndexedEntityQuery {
    @MainActor
    func entities(for identifiers: [String]) async throws -> [ArtifactEntity] {
        let items = available()
        return identifiers.compactMap { id in items.first { $0.id == id } }
    }
    @MainActor
    func suggestedEntities() async throws -> [ArtifactEntity] { available() }
    @MainActor
    func entities(matching string: String) async throws -> [ArtifactEntity] {
        available().filter { $0.title.localizedCaseInsensitiveContains(string) }
    }
    func reindexEntities(for identifiers: [String], indexDescription: CSSearchableIndexDescription) async throws {
        let entities = await Self.unlockedEntities(for: identifiers)
        let foundIDs = Set(entities.map(\.id))
        let missing = identifiers.filter { !foundIDs.contains($0) }
        let index = CSSearchableIndex.default()
        if !missing.isEmpty { try await index.deleteAppEntities(identifiedBy: missing, ofType: ArtifactEntity.self) }
        if !entities.isEmpty { try await index.indexAppEntities(entities) }
    }
    func reindexAllEntities(indexDescription: CSSearchableIndexDescription) async throws {
        let entities = await Self.allUnlockedEntities()
        let index = CSSearchableIndex.default()
        try await index.deleteAppEntities(ofType: ArtifactEntity.self)
        if !entities.isEmpty { try await index.indexAppEntities(entities) }
    }
    @MainActor
    static func unlockedEntities(for identifiers: [String]) -> [ArtifactEntity] {
        let items = allUnlockedEntities()
        return identifiers.compactMap { id in items.first { $0.id == id } }
    }
    @MainActor
    static func allUnlockedEntities() -> [ArtifactEntity] {
        let locks = SessionLockStore.shared
        guard !locks.appLockEnabled else { return [] }
        return SenkoArtifactStore.shared.items.compactMap { item in
            guard let url = item.url,
                  !url.isFileURL || FileManager.default.fileExists(atPath: url.path),
                  !locks.lockedSessionIds.contains(where: { item.id.contains($0) }) else { return nil }
            return ArtifactEntity(id: SenkoArtifactStore.widgetID(item.id), title: item.title)
        }
    }
    @MainActor
    private func available() -> [ArtifactEntity] {
        Self.allUnlockedEntities()
    }
}

/// Pure label-matching helper shared with Visual Intelligence queries and unit tests.
enum SenkoVisualIntelligenceMatcher {
    @MainActor
    static func matchSessions(labels: [String]) async -> [SessionEntity] {
        let locks = SessionLockStore.shared
        guard !locks.appLockEnabled else { return [] }
        let unlocked = await ChatStore.shared.listSessions().filter { !locks.isLocked($0.id) }
        return rankSessions(unlocked, labels: labels).map(SessionEntity.init(from:))
    }

    static func rankSessions(_ sessions: [ChatSession], labels: [String]) -> [ChatSession] {
        let cleaned = labels.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !cleaned.isEmpty else { return [] }
        var seen = Set<String>()
        var matches: [ChatSession] = []
        for label in cleaned {
            for session in SessionEntityQuery.rank(sessions, matching: label) where seen.insert(session.id).inserted {
                matches.append(session)
            }
        }
        return Array(matches.prefix(10))
    }
}

#if canImport(VisualIntelligence)
/// Visual Intelligence integration (iOS 26+/27): lets Camera Control and Visual Lookup
/// match unlocked Senko conversations from Apple's semantic content labels.
struct SenkoVisualIntelligenceQuery: IntentValueQuery {
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    func values(for input: SemanticContentDescriptor) async throws -> [SessionEntity] {
        await SenkoVisualIntelligenceMatcher.matchSessions(labels: input.labels)
    }
}
#endif

struct OpenArtifactIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Artifact"
    static var description = IntentDescription("Open a creation pinned to Senko Home.")
    static var openAppWhenRun = true
    @Parameter(title: "Artifact", requestValueDialog: "Which artifact would you like to open?")
    var artifact: ArtifactEntity
    static var parameterSummary: some ParameterSummary { Summary("Open \(\.$artifact)") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let item = SenkoArtifactStore.shared.items.first(where: { SenkoArtifactStore.widgetID($0.id) == artifact.id }),
              let url = item.url,
              !url.isFileURL || FileManager.default.fileExists(atPath: url.path) else {
            return .result(dialog: "That artifact is no longer available. Pin it again from its preview in Senko.")
        }
        DeepLinkCoordinator.shared.pendingArtifact = item
        return .result(dialog: "Opening \(item.title).")
    }
}

struct StartVoiceConversationIntent: AppIntent {
    static var title: LocalizedStringResource = "Start Voice Conversation"
    static var description = IntentDescription("Open a new Senko conversation ready for voice input. Microphone permissions and your voice settings still apply.")
    static var openAppWhenRun = true
    static var parameterSummary: some ParameterSummary { Summary("Start a voice conversation") }
    @MainActor
    func perform() async throws -> some IntentResult {
        QuickActionRouter.shared.openWidget(voice: true)
        return .result()
    }
}

struct StopTaskIntent: AppIntent {
    static var title: LocalizedStringResource = "Stop Task"
    static var description = IntentDescription("Cancel a running Senko task. If more than one chat is working, choose which one to stop. Completed device actions are not undone.")
    static var openAppWhenRun = false
    @Parameter(title: "Session") var session: SessionEntity?
    static var parameterSummary: some ParameterSummary { Summary("Stop task") { \.$session } }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let cache = ViewModelCache.shared
        let target: String
        if let session { target = session.id }
        else {
            let running = cache.runningSessionIDs
            guard !running.isEmpty else { return .result(dialog: "There’s no task running right now.") }
            if running.count == 1 { target = running[0] }
            else {
                var choices: [SessionEntity] = []
                for id in running {
                    if let stored = await ChatStore.shared.getSession(id) { choices.append(SessionEntity(from: stored)) }
                    else { choices.append(SessionEntity(id: id, displayName: "Running task", modelId: "")) }
                }
                target = try await $session.requestDisambiguation(among: choices, dialog: "Which task should I stop?").id
            }
        }
        // A run may finish while Siri is asking. Never reload or restart it.
        guard let vm = cache.get(for: target), vm.isProcessing || vm.isCompacting else {
            return .result(dialog: "That task is no longer running.")
        }
        if let run = vm.intentRun { run.cancel() } else { vm.cancel() }
        return .result(dialog: "I’ve requested that task to stop.")
    }
}
