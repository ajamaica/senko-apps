import AppIntents
import CoreSpotlight
import Combine
import CryptoKit
import UniformTypeIdentifiers
import UIKit

extension Notification.Name {
    static let senkoSearchContentChanged = Notification.Name("senkoSearchContentChanged")
}

/// A local search projection of titles and recent chat previews, without attachment or artifact file bodies.
struct SenkoSearchDocument: Equatable {
    enum Kind: String { case chat, artifact }
    let kind: Kind
    let id: String
    let title: String
    let summary: String
    var modelId = ""
    var identifier: String { "senko.\(kind.rawValue).\(id)" }
    var fingerprint: String {
        let data = Data("\(title.utf8.count):\(title)\(summary)".utf8)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    static func destination(_ identifier: String) -> (Kind, String)? {
        for kind in [Kind.chat, .artifact] {
            let prefix = "senko.\(kind.rawValue)."
            if identifier.hasPrefix(prefix) {
                let id = String(identifier.dropFirst(prefix.count))
                return id.isEmpty ? nil : (kind, id)
            }
        }
        return nil
    }
    func searchableItem() -> CSSearchableItem {
        let attributes = CSSearchableItemAttributeSet(contentType: .text)
        attributes.title = title
        attributes.contentDescription = summary
        // Core Spotlight uses title and textContent to build its semantic index.
        attributes.textContent = [title, summary].joined(separator: "\n")
        attributes.keywords = kind == .chat ? ["Senko", "conversation", "chat"] : ["Senko", "artifact", "creation"]
        let item = CSSearchableItem(uniqueIdentifier: identifier, domainIdentifier: SenkoSpotlightIndex.domain, attributeSet: attributes)
        item.expirationDate = .distantFuture
        // Lets Siri and Spotlight resolve the result to the entity the intents accept.
        switch kind {
        case .chat: item.associateAppEntity(SessionEntity(id: id, displayName: title, modelId: modelId), priority: 0)
        case .artifact: item.associateAppEntity(ArtifactEntity(id: id, title: title), priority: 0)
        }
        return item
    }
}

@MainActor
final class SenkoSpotlightIndex: NSObject, CSSearchableIndexDelegate {
    static let shared = SenkoSpotlightIndex()
    nonisolated static let domain = "com.usesenko.content"
    /// NSUserActivity type for the visible chat; declared in Info.plist NSUserActivityTypes.
    nonisolated static let chatActivityType = "com.usesenko.app.chat"
    private let index = CSSearchableIndex(name: "SenkoContent", protectionClass: .complete)
    // V2: items now carry app entity associations, so V1 items are re-indexed once.
    private let stateKey = "senkoSpotlightFingerprintsV2"
    private var subscriptions = Set<AnyCancellable>()
    private var debounce: Task<Void, Never>?
    private var worker: Task<Void, Never>?
    private var revision = 0
    private var rebuild = false
    private var started = false
    private let logger = AppLogger(category: "Spotlight")

    func start() {
        guard !started else { return }
        started = true
        index.indexDelegate = self
        rebuild = UserDefaults.standard.bool(forKey: stateKey + ".writing")
        if UserDefaults.standard.object(forKey: "senkoSpotlightFingerprintsV1") != nil {
            UserDefaults.standard.removeObject(forKey: "senkoSpotlightFingerprintsV1")
            UserDefaults.standard.removeObject(forKey: "senkoSpotlightFingerprintsV1.writing")
            rebuild = true
        }
        for name in [Notification.Name.senkoSearchContentChanged, UIApplication.didBecomeActiveNotification] {
            NotificationCenter.default.publisher(for: name)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.schedule() }
                .store(in: &subscriptions)
        }
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .map { _ in SessionLockStore.shared.appLockEnabled }
            .removeDuplicates()
            .sink { [weak self] _ in self?.schedule() }
            .store(in: &subscriptions)
        SessionLockStore.shared.$lockedSessionIds
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.schedule() }
            .store(in: &subscriptions)
        schedule()
    }

    private func schedule() {
        debounce?.cancel()
        debounce = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            guard let self else { return }
            self.revision += 1
            await self.refresh()
            // Session titles are the vocabulary for "Open/Continue <session>
            // in Senko"; re-donate them whenever the session list changes.
            if #available(iOS 17.0, *) {
                SenkoShortcutsProvider.updateAppShortcutParameters()
            }
        }
    }

    private func documents() async -> [SenkoSearchDocument] {
        let sessions = await ChatStore.shared.listSessions()
        // Read lock state after the suspension so a concurrent lock isn't missed.
        let locks = SessionLockStore.shared
        let documents = Self.project(sessions: sessions, artifacts: SenkoArtifactStore.shared.items,
                                     locked: locks.lockedSessionIds, appLockEnabled: locks.appLockEnabled)
        // The widget's conversation picker shares this lock-aware projection.
        SenkoWidgetSessionStore.sync(documents.filter { $0.kind == .chat }
            .prefix(SenkoWidgetSessionStore.limit).map { SenkoWidgetSessionItem(id: $0.id, title: $0.title) })
        // So does the Artifacts widget: a lock turned on or off reaches it from here.
        SenkoArtifactStore.shared.syncWidget()
        return documents
    }

    static func project(sessions: [ChatSession], artifacts: [SenkoArtifact], locked: Set<String>, appLockEnabled: Bool) -> [SenkoSearchDocument] {
        guard !appLockEnabled else { return [] }
        var result = sessions.filter { !locked.contains($0.id) }.map {
            SenkoSearchDocument(kind: .chat, id: $0.id,
                title: String(($0.title ?? "Untitled conversation").prefix(300)),
                summary: String(($0.lastMessage ?? "").prefix(4_000)), modelId: $0.modelId)
        }
        result += artifacts.compactMap { artifact in
            guard let url = artifact.url,
                  !url.isFileURL || FileManager.default.fileExists(atPath: url.path),
                  !locked.contains(where: { artifact.id.contains($0) }) else { return nil }
            return SenkoSearchDocument(kind: .artifact, id: SenkoArtifactStore.widgetID(artifact.id),
                title: String(artifact.title.prefix(300)), summary: "Saved Senko artifact")
        }
        return result
    }

    /// One writer prevents an older async snapshot from winning over a deletion or rename.
    private func refresh() async {
        if let worker { await worker.value; return }
        let task = Task { [weak self] in
            guard let self else { return }
            repeat {
                let version = self.revision
                let reset = self.rebuild
                self.rebuild = false
                do {
                    let documents = await self.documents()
                    var previous = UserDefaults.standard.dictionary(forKey: self.stateKey) as? [String: String] ?? [:]
                    if reset {
                        UserDefaults.standard.set(true, forKey: self.stateKey + ".writing")
                        try await self.index.deleteSearchableItems(withDomainIdentifiers: [Self.domain])
                        previous = [:]
                    }
                    let current = Dictionary(uniqueKeysWithValues: documents.map { ($0.identifier, $0.fingerprint) })
                    let removed = previous.keys.filter { current[$0] == nil }
                    let changed = documents.filter { previous[$0.identifier] != $0.fingerprint }
                    let writes = reset || !removed.isEmpty || !changed.isEmpty
                    // Recover partial writes after a crash without leaving orphaned search results.
                    if writes { UserDefaults.standard.set(true, forKey: self.stateKey + ".writing") }
                    if !removed.isEmpty { try await self.index.deleteSearchableItems(withIdentifiers: Array(removed)) }
                    // Bound batches for large imported histories.
                    for offset in stride(from: 0, to: changed.count, by: 100) {
                        try await self.index.indexSearchableItems(changed[offset..<min(offset + 100, changed.count)].map { $0.searchableItem() })
                    }
                    if writes {
                        UserDefaults.standard.set(current, forKey: self.stateKey)
                        UserDefaults.standard.set(false, forKey: self.stateKey + ".writing")
                    }
                } catch {
                    self.rebuild = true
                    self.logger.error("Spotlight refresh failed; will retry on next content change or foreground: \(error.localizedDescription)")
                    break
                }
                if self.revision == version && !self.rebuild { break }
            } while true
        }
        worker = task
        await task.value
        worker = nil
    }

    nonisolated func searchableIndex(_ searchableIndex: CSSearchableIndex, reindexAllSearchableItemsWithAcknowledgementHandler acknowledgementHandler: @escaping () -> Void) {
        Task { @MainActor in
            self.rebuild = true
            self.revision += 1
            await self.refresh()
            acknowledgementHandler()
        }
    }
    nonisolated func searchableIndex(_ searchableIndex: CSSearchableIndex, reindexSearchableItemsWithIdentifiers identifiers: [String], acknowledgementHandler: @escaping () -> Void) {
        self.searchableIndex(searchableIndex, reindexAllSearchableItemsWithAcknowledgementHandler: acknowledgementHandler)
    }

    func open(_ identifier: String) async {
        guard let (kind, id) = SenkoSearchDocument.destination(identifier) else { return }
        switch kind {
        case .chat:
            guard await ChatStore.shared.getSession(id) != nil else { schedule(); return }
            DeepLinkCoordinator.shared.pendingSessionId = id
        case .artifact:
            guard let item = SenkoArtifactStore.shared.items.first(where: { SenkoArtifactStore.widgetID($0.id) == id }),
                  let url = item.url, !url.isFileURL || FileManager.default.fileExists(atPath: url.path) else { schedule(); return }
            DeepLinkCoordinator.shared.pendingArtifact = item
        }
    }
}

/// Apple Intelligence Siri entry for "search Senko for …": opens Home's chat
/// history filtered by the query, the same search the history drawer runs.
@AppIntent(schema: .system.search)
struct SearchSenkoIntent: ShowInAppSearchResultsIntent {
    static var searchScopes: [StringSearchScope] = [.general]
    var criteria: StringSearchCriteria

    @MainActor
    func perform() async throws -> some IntentResult {
        DeepLinkCoordinator.shared.pendingSearchQuery = criteria.term
        return .result()
    }
}
