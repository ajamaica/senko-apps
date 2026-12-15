import AppIntents
import CoreTransferable
import Foundation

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

struct ArtifactEntityQuery: EntityStringQuery {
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
    @MainActor
    private func available() -> [ArtifactEntity] {
        SenkoArtifactStore.shared.items.compactMap { item in
            guard let url = item.url, !url.isFileURL || FileManager.default.fileExists(atPath: url.path) else { return nil }
            return ArtifactEntity(id: SenkoArtifactStore.widgetID(item.id), title: item.title)
        }
    }
}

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
