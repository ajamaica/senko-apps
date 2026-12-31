import Foundation
import Combine

/// Synchronous entry points serve the guest command thread. Async overloads
/// let tests use an isolated store without replacing the application singleton.
enum SessionsOffloadBridge {
    static func querySessions(sessionIds: [String]?, keywords: [String]?, startDate: Date?, endDate: Date?, limit: Int) -> SessionBridgeResult {
        blocking { await querySessions(sessionIds: sessionIds, keywords: keywords, startDate: startDate, endDate: endDate, limit: limit, store: .shared) }
    }

    static func querySessions(sessionIds: [String]?, keywords: [String]?, startDate: Date?, endDate: Date?, limit: Int, store: ChatStore) async -> SessionBridgeResult {
        let rows = await store.querySessionsMeta(sessionIds: sessionIds, keywords: keywords, limit: limit, startDate: startDate, endDate: endDate)
        return .sessions(rows.map { .init(id: $0.id, title: $0.title, preview: $0.preview, source: $0.source,
            startedAt: minutes($0.startedAt), lastActive: minutes($0.lastActive), messageCount: $0.messageCount) })
    }

    static func searchMessages(sessionIds: [String]?, keywords: [String], startDate: Date?, endDate: Date?, limit: Int) -> SessionBridgeResult {
        blocking { await searchMessages(sessionIds: sessionIds, keywords: keywords, startDate: startDate, endDate: endDate, limit: limit, store: .shared) }
    }

    static func searchMessages(sessionIds: [String]?, keywords: [String], startDate: Date?, endDate: Date?, limit: Int, store: ChatStore) async -> SessionBridgeResult {
        let rows = await store.searchMessages(sessionIds: sessionIds, keywords: keywords, limit: limit, startDate: startDate, endDate: endDate)
        return .matches(rows.map { row in
            .init(sessionID: row.sessionId, sessionTitle: row.sessionTitle ?? "Untitled",
                  messageID: row.messageId, role: row.role, createdAt: minutes(row.createdAt), snippet: row.snippet)
        })
    }

    static func loadMessages(sessionId: String, offset: Int, limit: Int, full: Bool, startDate: Date?, endDate: Date?) -> SessionBridgeResult {
        blocking { await loadMessages(sessionId: sessionId, offset: offset, limit: limit, full: full, startDate: startDate, endDate: endDate, store: .shared) }
    }

    static func loadMessages(sessionId: String, offset: Int, limit: Int, full: Bool, startDate: Date?, endDate: Date?, store: ChatStore) async -> SessionBridgeResult {
        let cap = full ? 50_000 : 1000
        let rows = await store.loadMessagePage(sessionId: sessionId, offset: offset, limit: limit, maxChars: cap, startDate: startDate, endDate: endDate)
        let total = await store.messageCount(sessionId: sessionId, startDate: startDate, endDate: endDate)
        return .page(.init(sessionID: sessionId, offset: offset, limit: limit, full: full, maxChars: cap, total: total,
            messages: rows.map { .init(id: $0.messageId, role: $0.role, createdAt: minutes($0.createdAt), text: $0.text, truncated: $0.truncated) }))
    }

    static func openSession(sessionId: String) -> SessionBridgeResult {
        blocking { await openSession(sessionId: sessionId, store: .shared) }
    }

    @MainActor
    static func openSession(sessionId: String, store: ChatStore) async -> SessionBridgeResult {
        guard let session = await store.getSession(sessionId) else {
            return .failure(code: "session_not_found", sessionID: sessionId, action: "open")
        }
        NotificationCenter.default.post(name: .openSessionFromIntent, object: nil, userInfo: ["sessionId": session.id])
        return .opened(id: session.id, title: session.title ?? "")
    }

    static func getSessionStatus(sessionId: String) -> SessionBridgeResult {
        blocking { await getSessionStatus(sessionId: sessionId, store: .shared) }
    }

    @MainActor
    static func getSessionStatus(sessionId: String, store: ChatStore) async -> SessionBridgeResult {
        let running = SessionActivityTracker.shared.isActive(sessionId)
        guard let session = await store.getSession(sessionId) else {
            return .failure(code: "session_not_found", sessionID: sessionId)
        }
        var message = session.lastMessage ?? ""
        var tool = ""
        if let bubble = ViewModelCache.shared.get(for: sessionId)?.messages.last(where: { $0.role == .assistant }) {
            let text = bubble.blocks.filter { $0.kind == .text }.map(\.content).joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { message = text }
            if let block = bubble.blocks.last(where: { $0.kind != .text && $0.kind != .thinking && $0.kind != .info }) {
                tool = block.toolSummary ?? block.toolDescription
            }
        }
        return .status(.init(sessionID: session.id, title: session.title ?? "", modelName: modelName(for: session.id, fallback: session.modelId),
            running: running, lastMessage: message, lastTool: tool, updatedAt: minutes(session.updatedAt)))
    }

    static func sendPrompt(sessionId: String?, prompt: String, attachmentPaths: [String], modelEntryId: String?, source: String) -> SessionBridgeResult {
        blocking { await sendPrompt(sessionId: sessionId, prompt: prompt, attachmentPaths: attachmentPaths, modelEntryId: modelEntryId, source: source, store: .shared) }
    }

    @MainActor
    static func sendPrompt(sessionId: String?, prompt: String, attachmentPaths: [String], modelEntryId: String?, source: String, store: ChatStore) async -> SessionBridgeResult {
        let providers = ProviderConfigStore.shared
        let override = modelEntryId.flatMap { $0.isEmpty ? nil : $0 }
        if let override, providers.entry(for: override) == nil {
            return .failure(code: "model_not_found", modelEntryID: override)
        }
        let existing = sessionId.flatMap { $0.isEmpty ? nil : $0 }
        let vm: AIChatViewModel
        if let existing {
            guard await store.getSession(existing) != nil else { return .failure(code: "session_not_found", sessionID: existing) }
            let resolved = ViewModelCache.shared.getOrCreate(for: existing)
            vm = resolved.vm
            if resolved.isNew { await vm.loadSession() }
        } else {
            vm = ViewModelCache.shared.createDraft()
            vm.sessionSource = source.isEmpty ? "cli" : source
            _ = await vm.ensureSessionReturningId()
        }
        guard let id = vm.sessionId else { return .failure(code: "session_unavailable") }
        if let override {
            providers.setBinding(SessionModelBinding(sessionId: id, primarySource: .directEntry(modelEntryId: override)), for: id)
        }

        let draftText = vm.inputText, draftAttachments = vm.attachments
        vm.inputText = ""; vm.attachments = []
        let attachments = stage(attachmentPaths, in: vm)
        vm.inputText = prompt
        let stagedIDs = vm.attachments.map(\.id)
        let wasBusy = vm.isProcessing, queueBefore = vm.promptQueue.count, hadPendingSend = vm.pendingSendText != nil
        if wasBusy { vm.enqueuePrompt() } else { vm.send() }
        // A prompt near the context limit is accepted into the queue behind a
        // compaction before any turn is processing; that still counts as sent.
        let queued = vm.promptQueue.count > queueBefore
        if !hadPendingSend, vm.pendingSendText != nil {
            // Parked behind a compact dialog nobody asked for from
            // the CLI. Withdraw it so the failure below is true and a retry
            // cannot send the prompt twice.
            vm.pendingSendText = nil; vm.pendingSendAttachments = []; vm.pendingSendSourceNote = nil; vm.pendingSendAnswersTap = nil
            vm.showCompactBeforeSendPrompt = false
        }
        let started = queued || (!wasBusy && vm.isProcessing)
        let emptyComposer = vm.inputText.isEmpty && vm.attachments.isEmpty
        let refusedUnchangedComposer = !started && vm.inputText == prompt && vm.attachments.map(\.id) == stagedIDs
        if emptyComposer || refusedUnchangedComposer {
            vm.inputText = draftText; vm.attachments = draftAttachments
        }
        guard started else { return .failure(code: "send_not_started", sessionID: id) }
        return .turn(.init(action: .send, sessionID: id, modelName: modelName(for: id, fallback: vm.selectedModel.displayName),
            status: queued ? "Queued" : "Running", prompt: prompt, isNewSession: existing == nil,
            attachmentsAdded: attachments.added, attachmentsSkipped: attachments.skipped))
    }

    static func retryMessage(sessionId: String, messageId: String?, attachmentPaths: [String]) -> SessionBridgeResult {
        blocking { await retryMessage(sessionId: sessionId, messageId: messageId, attachmentPaths: attachmentPaths, store: .shared) }
    }

    @MainActor
    static func retryMessage(sessionId: String, messageId: String?, attachmentPaths: [String], store: ChatStore, idleWaitSeconds: TimeInterval = 30) async -> SessionBridgeResult {
        guard await store.getSession(sessionId) != nil else { return .failure(code: "session_not_found", sessionID: sessionId) }
        let resolved = ViewModelCache.shared.getOrCreate(for: sessionId)
        let vm = resolved.vm
        if resolved.isNew { await vm.loadSession() }
        if vm.isProcessing { await IdleObservation().wait(for: vm, seconds: idleWaitSeconds) }
        guard !vm.isProcessing else { return .failure(code: "session_busy", sessionID: sessionId) }
        guard let (target, reportID) = await retryTarget(messageId, in: vm, sessionID: sessionId, store: store) else {
            return .failure(code: "message_not_found", sessionID: sessionId)
        }
        guard !vm.isProcessing else { return .failure(code: "session_busy", sessionID: sessionId) }
        var added = 0
        var skipped: [String] = []
        var replacement: [InputAttachment]?
        if !attachmentPaths.isEmpty {
            let draft = vm.attachments
            vm.attachments = []
            let staged = stage(attachmentPaths, in: vm)
            added = staged.added; skipped = staged.skipped
            if !vm.attachments.isEmpty { replacement = vm.attachments }
            vm.attachments = draft
        }
        vm.retryFromMessage(target.id, replacementAttachments: replacement)
        return .turn(.init(action: .retry, sessionID: sessionId, modelName: modelName(for: sessionId, fallback: vm.selectedModel.displayName),
            status: "Retrying", prompt: String(target.content.prefix(100)), messageID: reportID,
            attachmentsAdded: added, attachmentsSkipped: skipped))
    }

    @MainActor
    static func retryTarget(_ requested: String?, in vm: AIChatViewModel, sessionID: String, store: ChatStore) async -> (ChatMessage, String)? {
        let requested = requested.flatMap { $0.isEmpty ? nil : $0 }
        if let requested, let bubble = vm.messages.first(where: { $0.role == .user && $0.id.uuidString.caseInsensitiveCompare(requested) == .orderedSame }) {
            return (bubble, bubble.id.uuidString)
        }
        guard vm.messages.contains(where: { $0.role == .user }) else { return nil }
        // One character is sufficient to distinguish text-bearing rows; no
        // transcript-sized strings are needed to align persisted user IDs.
        let rows = await store.loadMessagePage(sessionId: sessionID, offset: 0, limit: Int(Int32.max), maxChars: 1, startDate: nil, endDate: nil)
            .filter { $0.role == "user" }
        let bubbles = vm.messages.filter { $0.role == .user && !$0.isQueued }
        if let requested {
            guard rows.count == bubbles.count,
                  let index = rows.firstIndex(where: { $0.messageId.caseInsensitiveCompare(requested) == .orderedSame }) else { return nil }
            return (bubbles[index], rows[index].messageId)
        }
        guard let last = vm.messages.last(where: { $0.role == .user }) else { return nil }
        if rows.count == bubbles.count, let index = bubbles.firstIndex(where: { $0.id == last.id }) {
            return (last, rows[index].messageId)
        }
        return (last, last.id.uuidString)
    }

    @MainActor
    private static func stage(_ paths: [String], in vm: AIChatViewModel) -> (added: Int, skipped: [String]) {
        var added = 0
        var skipped: [String] = []
        for path in paths {
            let url = URL(fileURLWithPath: path)
            guard !path.isEmpty, let data = try? Data(contentsOf: url), !data.isEmpty else { skipped.append(path); continue }
            let count = vm.attachments.count
            vm.addDataAttachment(data: data, fileName: url.lastPathComponent)
            let appended = vm.attachments.count - count
            if appended > 0 { added += appended } else { skipped.append(path) }
        }
        return (added, skipped)
    }

    @MainActor
    private static func modelName(for id: String, fallback: String) -> String {
        let store = ProviderConfigStore.shared
        guard let binding = store.binding(for: id) else { return fallback }
        let reference: String
        switch binding.primarySource {
        case .directEntry(let id, _): reference = id
        case .group(_, let resolved): reference = resolved
        }
        return store.entry(for: reference)?.model.displayName ?? fallback
    }

    static func minutes(_ date: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.calendar = Calendar(identifier: .gregorian)
        format.timeZone = NSTimeZone.default
        format.dateFormat = "yyyy-MM-dd HH:mm"
        return format.string(from: date)
    }

    private final class ResponseSlot<Value: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Value?
        func put(_ value: Value) { lock.lock(); self.value = value; lock.unlock() }
        func take() -> Value { lock.lock(); defer { lock.unlock() }; return value! }
    }

    private static func blocking<Value: Sendable>(_ operation: @escaping @Sendable () async -> Value) -> Value {
        assert(!Thread.isMainThread, "Session CLI calls must run on a worker thread")
        let ready = DispatchSemaphore(value: 0)
        let response = ResponseSlot<Value>()
        Task.detached {
            response.put(await operation())
            ready.signal()
        }
        ready.wait()
        return response.take()
    }

    @MainActor
    private final class IdleObservation {
        private var subscription: AnyCancellable?
        private var timeout: Task<Void, Never>?
        private var continuation: CheckedContinuation<Void, Never>?

        func wait(for vm: AIChatViewModel, seconds: TimeInterval) async {
            guard vm.isProcessing else { return }
            await withCheckedContinuation { continuation in
                self.continuation = continuation
                subscription = vm.$isProcessing.sink { [weak self] busy in if !busy { self?.finish() } }
                guard self.continuation != nil else { subscription = nil; return }
                timeout = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
                    self?.finish()
                }
            }
        }

        private func finish() {
            guard let continuation else { return }
            self.continuation = nil
            subscription?.cancel(); subscription = nil
            timeout?.cancel(); timeout = nil
            continuation.resume()
        }
    }
}
