import Combine
import UIKit
#if !targetEnvironment(macCatalyst)
import WatchConnectivity
#endif

/// The phone remains the sole owner of providers, permissions, tools and execution.
@MainActor
final class SenkoWatchBridge: NSObject {
    static let shared = SenkoWatchBridge()
    #if !targetEnvironment(macCatalyst)
    private var ledger: SenkoWatchLedger?
    private var activeRunID: String?
    private var activeVM: AIChatViewModel?
    private var observers = Set<AnyCancellable>()
    private var started = false
    #endif

    func activate() {
        #if !targetEnvironment(macCatalyst)
        guard !started, WCSession.isSupported() else { return }
        started = true
        loadLedgerIfNeeded()
        SenkoSessionKeychain.allowUseWhileLocked()
        WCSession.default.delegate = self
        WCSession.default.activate()
        SessionLockStore.shared.objectWillChange
            .sink { [weak self] in Task { @MainActor in await self?.publish() } }
            .store(in: &observers)
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .merge(with: NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification))
            .sink { [weak self] _ in Task { @MainActor in
                self?.loadLedgerIfNeeded()
                SenkoSessionKeychain.allowUseWhileLocked()
                await self?.publish()
            } }
            .store(in: &observers)
        NotificationCenter.default.publisher(for: UIApplication.protectedDataWillBecomeUnavailableNotification)
            .sink { [weak self] _ in Task { @MainActor in await self?.publish() } }
            .store(in: &observers)
        #endif
    }

    #if !targetEnvironment(macCatalyst)

    /// The ledger, like the chat database, is readable from the first unlock
    /// after a restart, including while the phone is locked again. Before that
    /// first unlock the read fails and the ledger stays nil.
    private func loadLedgerIfNeeded() {
        guard ledger == nil else { return }
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = directory.appendingPathComponent("SenkoWatch/runs.json")
        do {
            ledger = try SenkoWatchLedger(url: url)
        } catch is DecodingError where UIApplication.shared.isProtectedDataAvailable {
            // The file was read but is not a ledger: it is damaged, which used to
            // disable the Watch for good. Start it again. The lost receipts could
            // have covered any task sent before now, so those are refused. The
            // boundary is saved before the file goes, so stopping in between
            // cannot leave an empty ledger that accepts an old task again. If
            // the boundary cannot be saved the damaged file stays and the Watch
            // stays blocked: that is safer than forgetting what already ran.
            guard Self.saveLedgerReset(Date(), beside: url) else { return }
            try? FileManager.default.removeItem(at: url)
            ledger = try? SenkoWatchLedger(url: url)
        } catch {
            // Protected until the first unlock, or the disk refused the read or
            // the write. The receipts may be fine: leave the file alone.
        }
    }

    /// The phone has not been unlocked since it restarted: nothing can be read yet.
    private var awaitsFirstUnlock: Bool {
        loadLedgerIfNeeded()
        return ledger == nil
    }

    /// Senko's own app lock hides everything while it is due or Senko is not
    /// in front. A phone that is merely locked in a pocket does not block: an
    /// unlocked Watch on the wrist is the paired, authenticated device.
    private var isBlocked: Bool {
        awaitsFirstUnlock ||
        (SessionLockStore.shared.appLockEnabled &&
         (SessionLockStore.shared.isLockDueNow || UIApplication.shared.applicationState != .active))
    }

    /// When a damaged ledger was last started again, kept in a file beside it.
    private static func ledgerResetURL(beside ledger: URL) -> URL {
        ledger.deletingLastPathComponent().appendingPathComponent("reset.json")
    }

    /// True only once the date is on disk.
    private static func saveLedgerReset(_ date: Date, beside ledger: URL) -> Bool {
        do {
            try JSONEncoder().encode(date).write(to: ledgerResetURL(beside: ledger),
                                                 options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return true
        } catch { return false }
    }

    /// The first version of this recovery kept the date in UserDefaults. A build
    /// with it may have reset a ledger, so that date still counts.
    private static let earlierLedgerResetKey = "senkoWatchLedgerResetAt"

    private var ledgerReset: Date? {
        let saved = ledger.flatMap { try? Data(contentsOf: Self.ledgerResetURL(beside: $0.url)) }
            .flatMap { try? JSONDecoder().decode(Date.self, from: $0) }
        let earlier = UserDefaults.standard.object(forKey: Self.earlierLedgerResetKey) as? Date
        return [saved, earlier].compactMap { $0 }.max()
    }
    #endif

    /// A failure as a sentence for a small screen. The chat's own text names the
    /// provider twice and adds a warning sign ("Provider error: ⚠️ Senko (Senko):
    /// Provider error: A Senko subscription is required…"); the Watch shows the reason.
    nonisolated static func watchFailureText(_ failure: String) -> String {
        var text = failure.trimmingCharacters(in: .whitespacesAndNewlines)
        // The raw response body ("… HTTP 401: {"error": …}") is for the chat on the phone.
        if let payload = text.range(of: #"\s*:?\s*HTTP \d{3}:\s*[\{\[][\s\S]*$"#, options: .regularExpression) {
            text.removeSubrange(payload)
        }
        // "Provider error:", the warning sign, and "Model (Provider):" in front of the reason.
        let wrappers = [#"^Provider error:\s*"#, #"^⚠️\s*"#, #"^[^:\n]{1,80}\):\s*"#]
        var changed = true
        while changed {
            changed = false
            for pattern in wrappers {
                guard let range = text.range(of: pattern, options: .regularExpression) else { continue }
                text.removeSubrange(range)
                changed = true
            }
        }
        // The same reason is often given twice, once as a title.
        var lines: [String] = []
        for line in text.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) }) where !line.isEmpty {
            if lines.last != line { lines.append(line) }
        }
        text = lines.joined(separator: "\n")
        return String((text.isEmpty ? failure : text).prefix(2_000))
    }

    /// The reply's markdown as the Watch shows it: formatted blocks and cards, plus plain words
    /// for Siri. The chat's own text has markdown signs and each card as raw JSON.
    nonisolated static func setReply(of run: inout SenkoWatchProtocol.Run, to markdown: String) {
        let projected = SenkoWatchProjection.project(markdown)
        run.reply = String(projected.plain.prefix(2_000))
        run.blocks = projected.blocks.isEmpty ? nil : projected.blocks
    }

    static let consentNotice = "Waiting for you on your iPhone: allow Senko to use AI services to start this task."

    #if !targetEnvironment(macCatalyst)
    private var blockedNotice: String {
        awaitsFirstUnlock ? "Unlock your iPhone once after restarting it." : "Unlock Senko on your iPhone to continue."
    }

    private func snapshot() async -> SenkoWatchProtocol.Snapshot {
        var result = SenkoWatchProtocol.Snapshot()
        guard !isBlocked else {
            result.blocked = true
            result.notice = blockedNotice
            return result
        }
        let sessions = await ChatStore.shared.listSessions()
        // Recheck after the database await: a lock may have changed meanwhile.
        guard !isBlocked else {
            result.blocked = true
            result.notice = blockedNotice
            return result
        }
        let visible = sessions.filter { !$0.isRemote && !SessionLockStore.shared.isLocked($0.id) }
        let visibleIDs = Set(visible.map(\.id))
        result.runs = Array((ledger?.runs ?? []).filter {
            $0.sessionID.map { visibleIDs.contains($0) } ?? true
        }.suffix(6).reversed())
        result.conversations = visible.prefix(6).map {
            .init(id: $0.id, title: String(($0.title ?? "New chat").prefix(80)), preview: String(SenkoWatchProjection.plainText($0.lastMessage ?? "").prefix(180)))
        }
        let pins = SenkoHomeTask.pinned(UserDefaults.standard.string(forKey: "homeTaskPinsV1") ?? SenkoHomeTask.defaultPins)
        if !pins.isEmpty {
            result.quickTasks = pins.map { .init(id: $0.id, title: $0.title, icon: $0.icon, prompt: $0.prompt) }
        }
        return result.bounded()
    }

    private func publish() async {
        guard WCSession.default.activationState == .activated, WCSession.default.isWatchAppInstalled else { return }
        let state = await snapshot()
        guard let data = try? JSONEncoder().encode(state), data.count < SenkoWatchProtocol.maximumMessageBytes else { return }
        try? WCSession.default.updateApplicationContext([SenkoWatchProtocol.contextKey: data])
    }

    private func handle(_ command: SenkoWatchProtocol.Command) async -> SenkoWatchProtocol.Reply {
        do {
            try command.validate()
            guard !isBlocked else { throw SenkoWatchProtocol.Failure(blockedNotice) }
            switch command.action {
            case .refresh: break
            case .cancel:
                guard let id = command.runID, id == activeRunID,
                      var run = ledger?.runs.first(where: { $0.id == id }), run.isActive else { break }
                activeVM?.cancel()
                run.state = .stopped
                run.updatedAt = Date()
                try ledger?.update(run)
            case .submit:
                guard ledger != nil else { throw SenkoWatchProtocol.Failure("Open Senko on your iPhone, then try again.") }
                if ledger?.runs.contains(where: { $0.id == command.id }) == true {
                    return .init(snapshot: await snapshot(), acceptedRunID: command.id)
                }
                if let reset = ledgerReset, command.createdAt <= reset {
                    throw SenkoWatchProtocol.Failure("This request expired. Check the chat on your iPhone before sending again.")
                }
                guard activeRunID == nil else { throw SenkoWatchProtocol.Failure("Finish or stop your current Watch task first.") }
                guard try ledger?.accept(command) == true else { throw SenkoWatchProtocol.Failure("Could not save this task. Open Senko on your iPhone.") }
                activeRunID = command.id
                // Reply promptly. Long work belongs to the existing phone agent,
                // not the WatchConnectivity delegate's reply-handler lifetime.
                Task { await execute(command) }
                return .init(snapshot: await snapshot(), acceptedRunID: command.id)
            }
            return .init(snapshot: await snapshot())
        } catch {
            return .init(snapshot: await snapshot(), error: error.localizedDescription)
        }
    }

    private func execute(_ command: SenkoWatchProtocol.Command) async {
        defer { activeRunID = nil; activeVM = nil }
        var ownsAgent = false
        do {
            let vm: AIChatViewModel
            if let sessionID = command.sessionID {
                let sessions = await ChatStore.shared.listSessions()
                guard sessions.contains(where: { $0.id == sessionID && !$0.isRemote }),
                      !SessionLockStore.shared.isLocked(sessionID) else {
                    throw SenkoWatchProtocol.Failure("Open this conversation on your iPhone.")
                }
                let cached = ViewModelCache.shared.getOrCreate(for: sessionID)
                vm = cached.vm
                if cached.isNew { await vm.loadSession() }
            } else {
                vm = ViewModelCache.shared.createDraft()
                vm.sessionSource = "watch"
                _ = await vm.ensureSessionReturningId()
            }
            guard !isBlocked else { throw SenkoWatchProtocol.Failure(blockedNotice) }
            if let id = vm.sessionId, SessionLockStore.shared.isLocked(id) {
                throw SenkoWatchProtocol.Failure("Open this protected conversation on your iPhone.")
            }
            guard !vm.isProcessing, !vm.isCompacting,
                  vm.editingMessageIndex == nil,
                  vm.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, vm.attachments.isEmpty else {
                throw SenkoWatchProtocol.Failure("This chat is busy or has a draft on your iPhone. Start a new task instead.")
            }
            guard case .ok = vm.checkContextBeforeSend() else {
                throw SenkoWatchProtocol.Failure("This chat needs compacting. Open it on your iPhone, or start a new Watch task.")
            }
            guard var run = ledger?.runs.first(where: { $0.id == command.id }), run.isActive else { return }
            run.sessionID = vm.sessionId
            run.state = .running
            try ledger?.update(run)
            activeVM = vm
            BackgroundKeepAliveManager.shared.setup()
            let previousAssistantIDs = Set(vm.messages.filter { $0.role == .assistant }.map(\.id))
            vm.inputText = command.prompt
            ownsAgent = true
            vm.send(byPerson: true)
            let agentTask = vm.currentTask
            let monitor = Task { @MainActor in
                while !Task.isCancelled && (vm.isProcessing || vm.isCompacting) {
                    guard var current = ledger?.runs.first(where: { $0.id == command.id }), current.isActive else { return }
                    if vm.backgroundSuspended {
                        current.state = .interrupted
                        try? ledger?.update(current)
                        vm.cancel()
                        return
                    }
                    if let reply = vm.messages.last(where: { $0.role == .assistant && !previousAssistantIDs.contains($0.id) && !$0.isInternalBridge }) {
                        Self.setReply(of: &current, to: reply.blocks.filter { $0.kind == .text }.map(\.content).joined(separator: "\n"))
                    }
                    // The task cannot start until the question on the phone is answered.
                    // Without this the Watch would only say it is working.
                    if current.reply.isEmpty, AIDataSharingConsent.shared.isAsking {
                        current.reply = Self.consentNotice
                        current.blocks = nil
                    }
                    current.updatedAt = Date()
                    try? ledger?.update(current)
                    await publish()
                    try? await Task.sleep(for: .seconds(2))
                }
            }
            await agentTask?.value
            ownsAgent = false
            monitor.cancel()
            let savedState = ledger?.runs.first(where: { $0.id == command.id })?.state
            if savedState == .interrupted || vm.backgroundSuspended { run.state = .interrupted }
            else if savedState == .stopped || vm.userDidCancel { run.state = .stopped }
            else { run.state = .completed }
            var failure = vm.errorMessage
            if let reply = vm.messages.last(where: { $0.role == .assistant && !previousAssistantIDs.contains($0.id) && !$0.isInternalBridge }) {
                Self.setReply(of: &run, to: reply.blocks.filter { $0.kind == .text }.map(\.content).joined(separator: "\n"))
                failure = failure ?? reply.error
            }
            if let failure, run.state == .completed {
                run.state = .failed
                run.reply = Self.watchFailureText(failure)
                run.blocks = nil
            }
            run.updatedAt = Date()
            try ledger?.update(run)
            await vm.flushIntentPersistence()
        } catch {
            if ownsAgent { activeVM?.cancel() }
            if var run = ledger?.runs.first(where: { $0.id == command.id }) {
                run.state = .failed
                run.reply = Self.watchFailureText(error.localizedDescription)
                run.blocks = nil
                run.updatedAt = Date()
                try? ledger?.update(run)
            }
        }
        await publish()
    }
    #endif
}

#if !targetEnvironment(macCatalyst)
extension SenkoWatchBridge: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, didReceiveMessageData messageData: Data, replyHandler: @escaping (Data) -> Void) {
        guard messageData.count < SenkoWatchProtocol.maximumMessageBytes,
              let command = try? JSONDecoder().decode(SenkoWatchProtocol.Command.self, from: messageData) else {
            let reply = SenkoWatchProtocol.Reply(snapshot: .init(), error: "Update Senko on both devices.")
            replyHandler((try? JSONEncoder().encode(reply)) ?? Data())
            return
        }
        Task { @MainActor in
            let reply = await handle(command)
            replyHandler((try? JSONEncoder().encode(reply)) ?? Data())
        }
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in await publish() }
    }
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }
}
#endif
