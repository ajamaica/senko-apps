import Combine
import Foundation
import UIKit

private let sessionLifecycleLog = AppLogger(category: "SessionLifecycle")

@MainActor
final class SessionActivityTracker: ObservableObject {
    static let shared = SessionActivityTracker()
    @Published var activeSessions: Set<String> = []
    @Published var draftAliases: [String: String] = [:]
    /// What the running tools are doing. Read when the Live Activity is brought up to date
    /// (`deliverActivity`), never shown by a view: a change here must not redraw the views
    /// that watch which sessions are active, which is the whole window.
    var currentToolStatus = ""
    struct SessionToolInfo {
        var title = ""
        var toolName = ""
        var toolStatus = ""
        var loopIteration = 0
        var lastToolChange = Date.distantPast
    }
    var sessionToolInfo: [String: SessionToolInfo] = [:]

    private final class ActivitySnapshot: @unchecked Sendable {
        let lock = NSLock()
        var sessions: Set<String> = []
        var aliases: [String: String] = [:]
    }
    nonisolated private static let snapshot = ActivitySnapshot()
    private var lastDelivery = Date.distantPast
    private var trailingDelivery: DispatchWorkItem?

    nonisolated static func isActiveThreadSafe(_ sessionId: String) -> Bool {
        snapshot.lock.lock()
        defer { snapshot.lock.unlock() }
        return snapshot.sessions.contains(sessionId)
            || snapshot.aliases[sessionId].map { snapshot.sessions.contains($0) } == true
    }

    private func publishActivitySnapshot() {
        Self.snapshot.lock.lock()
        Self.snapshot.sessions = activeSessions
        Self.snapshot.aliases = draftAliases
        Self.snapshot.lock.unlock()
    }

    func setActive(_ sessionId: String, source: String = #function) {
        activeSessions.insert(sessionId)
        sessionLifecycleLog.info("Session active: \(sessionId) source=\(source) count=\(activeSessions.count)")
        publishActivitySnapshot()
    }

    func setInactive(_ sessionId: String, source: String = #function) {
        activeSessions.remove(sessionId)
        sessionLifecycleLog.info("Session inactive: \(sessionId) source=\(source) count=\(activeSessions.count)")
        sessionToolInfo.removeValue(forKey: sessionId)
        draftAliases = draftAliases.filter { $0.value != sessionId }
        publishActivitySnapshot()
    }

    func setDraftAlias(draft draftId: String, real realId: String) {
        draftAliases[draftId] = realId
        publishActivitySnapshot()
    }

    func isActive(_ sessionId: String) -> Bool {
        activeSessions.contains(sessionId)
            || draftAliases[sessionId].map { activeSessions.contains($0) } == true
    }

    func latestToolName() -> String? {
        activeSessions.compactMap { sessionToolInfo[$0] }
            .filter { !$0.toolName.isEmpty }
            .max { $0.lastToolChange < $1.lastToolChange }?.toolName
    }

    func updateToolInfo(sessionId: String, toolName: String, toolStatus: String) {
        var next = sessionToolInfo[sessionId] ?? SessionToolInfo()
        let renamed = next.toolName != toolName
        let changed = next.toolStatus != toolStatus
        next.toolName = toolName
        next.toolStatus = toolStatus
        if renamed { next.lastToolChange = Date() }
        sessionToolInfo[sessionId] = next
        guard renamed || changed else { return }
        if renamed || Date().timeIntervalSince(lastDelivery) >= 5 {
            trailingDelivery?.cancel()
            trailingDelivery = nil
            deliverActivity("tool changed")
        } else if trailingDelivery == nil {
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    self?.trailingDelivery = nil
                    self?.deliverActivity("tool status settled")
                }
            }
            trailingDelivery = work
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, 5 - Date().timeIntervalSince(lastDelivery)), execute: work)
        }
    }

    func updateLoopIteration(_ sessionId: String, iteration: Int) {
        var next = sessionToolInfo[sessionId] ?? SessionToolInfo()
        next.loopIteration = iteration
        sessionToolInfo[sessionId] = next
    }

    func updateSessionTitle(_ sessionId: String, title: String) {
        var next = sessionToolInfo[sessionId] ?? SessionToolInfo()
        guard next.title != title else { return }
        next.title = title
        sessionToolInfo[sessionId] = next
        BackgroundKeepAliveManager.shared.updateLiveActivityIfNeeded(source: "session title changed")
    }

    private func deliverActivity(_ source: String) {
        lastDelivery = Date()
        BackgroundKeepAliveManager.shared.updateLiveActivityIfNeeded(source: source)
    }
}

@MainActor
final class KeepScreenAwakeController {
    static let shared = KeepScreenAwakeController()
    static let userDefaultsKey = "keepScreenAwakeDuringTasks"
    private var subscriptions: Set<AnyCancellable> = []
    private var started = false
    private var background = false
    private var holding = false
    private var lifecycleEpoch: UInt64 = 0

    func start() {
        guard !started else { return }
        started = true
        // Start as foreground. This runs from app init, where a scene-based app
        // still reports `.background`, and a cold launch is not guaranteed to
        // post willEnterForeground to clear it.
        background = false
        SessionActivityTracker.shared.$activeSessions
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &subscriptions)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &subscriptions)
        NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.lifecycleEpoch &+= 1
                    self?.background = true
                    self?.refresh()
                }
            }.store(in: &subscriptions)
        NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleForegroundRefresh() }
            }.store(in: &subscriptions)
        refresh()
    }

    private func scheduleForegroundRefresh() {
        lifecycleEpoch &+= 1
        let event = lifecycleEpoch
        Task { @MainActor [weak self] in
            await Task.yield()
            guard let self, self.lifecycleEpoch == event else { return }
            self.background = false
            self.refresh()
        }
    }

    private func refresh() {
        let desired = UserDefaults.standard.bool(forKey: Self.userDefaultsKey)
            && !SessionActivityTracker.shared.activeSessions.isEmpty && !background
        guard desired != holding else { return }
        holding = desired
        sessionLifecycleLog.info("Task screen-awake state: \(desired)")
        UIApplication.shared.isIdleTimerDisabled = desired
    }
}

@MainActor
final class SessionConcurrencyManager: ObservableObject {
    static let shared = SessionConcurrencyManager()
    let maxConcurrent = 5
    @Published private(set) var runningSessions: Set<String> = []
    @Published private(set) var suspendedSessions: [String] = []
    private struct Request {
        let session: String
        let ticket: UUID
        let continuation: CheckedContinuation<UUID, Error>
    }
    private var owners: [String: UUID] = [:]
    private var queue: [Request] = []

    @discardableResult
    func acquireSlot(sessionId: String) async throws -> UUID {
        try Task.checkCancellation()
        let ticket = UUID()
        return try await withTaskCancellationHandler {
            let acquired: UUID = try await withCheckedThrowingContinuation { continuation in
                if owners.count < maxConcurrent && owners[sessionId] == nil {
                    owners[sessionId] = ticket
                    runningSessions.insert(sessionId)
                    continuation.resume(returning: ticket)
                } else {
                    queue.append(Request(session: sessionId, ticket: ticket, continuation: continuation))
                    suspendedSessions = queue.map(\.session)
                }
            }
            if Task.isCancelled {
                releaseSlot(sessionId: sessionId, ticket: acquired)
                throw CancellationError()
            }
            return acquired
        } onCancel: {
            Task { @MainActor in self.cancelAcquisition(ticket) }
        }
    }

    func releaseSlot(sessionId: String, ticket: UUID? = nil) {
        guard let owner = owners[sessionId], ticket == nil || ticket == owner else { return }
        owners.removeValue(forKey: sessionId)
        runningSessions.remove(sessionId)
        admitWaitingSessions()
    }

    func cancelWait(sessionId: String) {
        let cancelled = queue.filter { $0.session == sessionId }
        queue.removeAll { $0.session == sessionId }
        suspendedSessions = queue.map(\.session)
        for request in cancelled { request.continuation.resume(throwing: CancellationError()) }
    }

    private func cancelAcquisition(_ ticket: UUID) {
        if let index = queue.firstIndex(where: { $0.ticket == ticket }) {
            let cancelled = queue.remove(at: index)
            suspendedSessions = queue.map(\.session)
            cancelled.continuation.resume(throwing: CancellationError())
        }
        // A resumed acquisition checks cancellation before returning its ticket.
        // Its owner releases the reservation there, so late callbacks cannot
        // cancel a newer acquisition of the same session.
    }

    private func admitWaitingSessions() {
        while owners.count < maxConcurrent,
              let index = queue.firstIndex(where: { owners[$0.session] == nil }) {
            let request = queue.remove(at: index)
            owners[request.session] = request.ticket
            runningSessions.insert(request.session)
            suspendedSessions = queue.map(\.session)
            request.continuation.resume(returning: request.ticket)
        }
    }
}

@MainActor
final class ViewModelCache {
    static let shared = ViewModelCache()
    private var models: [String: AIChatViewModel] = [:]
    private var recency: [String] = []
    private var stale: Set<String> = []
    private var draftAliases: [String: String] = [:]
    /// Draft view models of documents that have no chat yet, until their first send.
    private var documentDrafts: [String: AIChatViewModel] = [:]
    private struct UnsentDraft { weak var model: AIChatViewModel? }
    /// New chats on screen that were never sent, by draft id. Weak: leaving one drops it.
    private var unsentDrafts: [String: UnsentDraft] = [:]
    /// Document key to the session its cached view model holds. Filled when a draft
    /// is cached, so a lookup whose store read started before the first send still finds it.
    private var documentSessions: [String: String] = [:]
    private var memorySubscription: AnyCancellable?

    init() {
        memorySubscription = NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.releaseIdleDocumentDrafts(); self?.evict(to: 0) }
            }
    }

    var runningSessionIDs: [String] {
        Array(Set(models.values.filter { $0.isProcessing || $0.isCompacting }.compactMap(\.sessionId))).sorted()
    }

    func getOrCreate(for sessionId: String) -> (vm: AIChatViewModel, isNew: Bool) {
        if let model = get(for: sessionId) { return (model, false) }
        let model = AIChatViewModel()
        model.sessionId = sessionId
        models[sessionId] = model
        touch(sessionId)
        stale.remove(sessionId)
        evict(to: 6)
        return (model, true)
    }

    func hasDraft(for ref: DocumentRef) -> Bool { documentDrafts[Self.key(ref)] != nil }

    private static func key(_ ref: DocumentRef) -> String { ref.kind + "\u{1F}" + ref.id }

    /// Drops a document draft that never got a chat (the editor closed unsent).
    func releaseDocumentDraft(_ vm: AIChatViewModel) {
        documentDrafts = documentDrafts.filter { $0.value !== vm }
    }

    /// Memory pressure: drafts with no editor and no run go; the editor makes a new one.
    private func releaseIdleDocumentDrafts() {
        documentDrafts = documentDrafts.filter { $0.value.isEmbedded || $0.value.isProcessing }
    }

    /// The one view model for a document's chat: an attached or running draft, else the
    /// newest stored chat's cached model, else a draft that holds the ref. No row is made
    /// until the first send.
    func vm(for ref: DocumentRef) async -> AIChatViewModel {
        let key = Self.key(ref)
        if let draft = documentDrafts[key], draft.isEmbedded || draft.isProcessing { return draft }
        let row = await ChatStore.shared.newestSession(for: ref)
        // The store read suspended: the draft may have been sent (cached) or attached meanwhile,
        // and a read that began before the send says "no row", so look in memory first.
        if let draft = documentDrafts[key], draft.isEmbedded || draft.isProcessing { return draft }
        if let sid = documentSessions[key] {
            if let cached = get(for: sid) { return cached }
            documentSessions.removeValue(forKey: key)
        }
        if let session = row {
            documentDrafts.removeValue(forKey: key)
            let (vm, isNew) = getOrCreate(for: session.id)
            if isNew || vm.documentRef == nil { vm.documentRef = session.documentRef ?? ref }
            documentSessions[key] = session.id
            return vm
        }
        if let draft = documentDrafts[key] { return draft }
        let draft = createDraft()
        draft.documentRef = ref
        documentDrafts[key] = draft
        return draft
    }

    func get(for sessionId: String) -> AIChatViewModel? {
        guard let model = models[sessionId] else { return nil }
        touch(sessionId)
        return model
    }

    func get(forDraft draftId: String) -> AIChatViewModel? {
        guard let sessionId = draftAliases[draftId] else { return unsentDrafts[draftId]?.model }
        guard let model = models[sessionId] else {
            draftAliases.removeValue(forKey: draftId)
            return nil
        }
        touch(sessionId)
        return model
    }

    func remove(sessionId: String) {
        recency.removeAll { $0 == sessionId }
        draftAliases = draftAliases.filter { $0.value != sessionId }
        documentSessions = documentSessions.filter { $0.value != sessionId }
        guard let model = models.removeValue(forKey: sessionId) else { return }
        model.cancel()
        // A removed chat is no longer on screen: the editor's hold ends with it
        // (a tools-only hold too; the run was cancelled above).
        if model.editorHost != nil { model.detach() }
    }

    func createDraft() -> AIChatViewModel { AIChatViewModel() }

    /// A new chat's model, found again by its draft id for as long as something holds it.
    func createDraft(id: String) -> AIChatViewModel {
        let model = createDraft()
        unsentDrafts = unsentDrafts.filter { $0.value.model != nil }
        unsentDrafts[id] = UnsentDraft(model: model)
        return model
    }

    /// Holds a new chat's model while its screen is rebuilt for another layout, so what was typed and attached stays.
    /// The rebuilt screen holds it from then on.
    func keepDraftThroughRebuild(_ id: String?) {
        guard let id, let model = unsentDrafts[id]?.model else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            withExtendedLifetime(model) {}
        }
    }

    func cacheDraft(_ vm: AIChatViewModel, sessionId: String) {
        models[sessionId] = vm
        if let ref = vm.documentRef {
            let key = Self.key(ref)
            if documentDrafts[key] === vm { documentDrafts.removeValue(forKey: key) }
            documentSessions[key] = sessionId
        }
        // Recorded here, not read from `vm.draftId` at lookup time: a view that
        // opens the chat by its real id resets `vm.draftId` to nil.
        if let draftId = vm.draftId {
            draftAliases[draftId] = sessionId
            unsentDrafts.removeValue(forKey: draftId)
        }
        touch(sessionId)
        evict(to: 6)
    }

    func markStale(sessionId: String) {
        if models[sessionId] != nil { stale.insert(sessionId) }
    }

    func consumeStaleFlag(sessionId: String) -> Bool { stale.remove(sessionId) != nil }

    private func touch(_ sessionId: String) {
        recency.removeAll { $0 == sessionId }
        recency.append(sessionId)
    }

    private func evict(to limit: Int) {
        for id in recency {
            guard models.count > limit else { break }
            // An attached editor (embedded or tools-only) holds this model: keep it, so the
            // session never gets a second view model while the editor still uses this one.
            guard let model = models[id], !model.isProcessing, model.editorHost == nil,
                  !AIChatViewModel.isOnScreen(id),
                  !SessionActivityTracker.shared.activeSessions.contains(id) else { continue }
            sessionLifecycleLog.info("Evicting cached session: \(id) targetCount=\(limit)")
            remove(sessionId: id)
            stale.remove(id)
        }
    }

    func suspendAllStreamingUI() {
        for model in models.values where model.isProcessing { model.setStreamingUIUpdatesSuspended(true) }
    }

    func resumeAllStreamingUI() {
        let suspended = models.values.filter(\.streamingUIUpdatesSuspended)
        for model in suspended { model.setStreamingUIUpdatesSuspended(false) }
        if !suspended.isEmpty {
            for (id, model) in models where model.isProcessing {
                NotificationCenter.default.post(name: .sessionDidUpdate, object: id)
            }
        }
    }

    func suspendAllForTreeRemount(resumeAfter seconds: TimeInterval = 0.4) {
        let held = models.values.filter(\.isProcessing)
        for model in held { model.setSuspendedForTransition(true) }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            for model in held { model.setSuspendedForTransition(false) }
        }
    }

    struct PendingTransfer {
        let targetId: String
        let inputText: String
        let attachments: [InputAttachment]
        let createdAt: Date
        /// `ChatSession.source` to give the chat that takes this transfer, if any.
        let source: String?
        static let staleAfter: TimeInterval = 30
        var isStale: Bool { Date().timeIntervalSince(createdAt) > Self.staleAfter }
        init(targetId: String, inputText: String, attachments: [InputAttachment], source: String? = nil) {
            self.source = source
            self.targetId = targetId
            self.inputText = inputText
            self.attachments = attachments
            createdAt = Date()
        }
    }
    static var pendingTransfer: PendingTransfer?

    static func discardPendingTransfer(reason: String) {
        let discarded = pendingTransfer
        pendingTransfer = nil
        for attachment in discarded?.attachments ?? [] { try? FileManager.default.removeItem(at: attachment.cacheURL) }
    }
}
