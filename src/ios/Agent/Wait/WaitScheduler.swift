#if !targetEnvironment(macCatalyst)
import BackgroundTasks
#endif
import Foundation
import UIKit
import UserNotifications

protocol WaitChecker { func run(sessionId: String, command: String) async -> (exit: Int, output: String) }
/// What happened when a chat was asked to continue.
enum WaitResumeResult: Equatable {
    /// A new turn started.
    case started
    /// The chat stayed busy (or the wait for it was cancelled); nothing was sent.
    case busy
    /// The turn could not start.
    case failed
    /// Every wait was cancelled while the chat was busy; nothing was sent.
    case nothingToSend
}

protocol WaitResumer {
    /// `content` is read only once the chat is idle, so waits cancelled meanwhile are left out.
    /// It returns nil when nothing is left to send.
    func resume(sessionId: String,
                content: @escaping @Sendable @MainActor () -> (hiddenNote: String, visibleText: String)?) async -> WaitResumeResult
}

/// The waits a resume actually sent, filled in by its content closure.
@MainActor private final class SentWaits { var items: [(Wait, WaitReason)] = [] }
protocol WaitNotifier {
    func schedule(_ wait: Wait, at: Date, title: String, body: String)
    func remove(waitIds: [String])
    func post(sessionId: String, title: String, body: String)
}
protocol WaitRefreshScheduler { func submit(earliest: Date?) }

/// Keeps senko-wait waits, fires them while Senko runs or iOS grants background time, and resumes chats.
@MainActor
final class WaitScheduler: ObservableObject {
    nonisolated static let refreshTaskId = "com.usesenko.app.wait-check"
    static let shared = WaitScheduler(store: WaitStore(persistence: FileWaitPersistence.standard),
                                      clock: { Int(Date().timeIntervalSince1970) },
                                      checker: ShellWaitChecker(), resumer: ChatWaitResumer(),
                                      notifier: LocalWaitNotifier(), refresh: BGWaitRefresh(),
                                      isForeground: { UIApplication.shared.applicationState == .active })

    @Published private(set) var waits: [Wait]
    private let store: WaitStore
    private let clock: () -> Int
    private let checker: WaitChecker
    private let resumer: WaitResumer
    private let notifier: WaitNotifier
    private let refresh: WaitRefreshScheduler
    private let isForeground: @MainActor () -> Bool
    private var timer: Task<Void, Never>?
    private var ticking = false
    /// Pending deliveries, still durable until the resumer confirms their outcome.
    private var inFlight: [String: [Wait]] = [:]
    /// In-flight wait ids cancelled or deleted during their resume; never put back.
    private var withdrawn: Set<String> = []

    init(store: WaitStore, clock: @escaping () -> Int, checker: WaitChecker, resumer: WaitResumer,
         notifier: WaitNotifier, refresh: WaitRefreshScheduler, isForeground: @escaping @MainActor () -> Bool) {
        self.store = store; self.clock = clock; self.checker = checker
        self.resumer = resumer; self.notifier = notifier; self.refresh = refresh; self.isForeground = isForeground
        waits = store.all
    }

    func create(_ request: WaitCommand.Request, sessionId: String) -> Result<Wait, WaitCommand.ParseError> {
        let now = clock()
        if let error = WaitPlanner.admit(active: store.all, resumes: store.resumes(sessionId, now: now), sessionId: sessionId, now: now) {
            return .failure(.init(message: error))
        }
        let wait = WaitPlanner.make(request, sessionId: sessionId, now: now, id: WaitCommand.newId())
        store.put(wait)
        if wait.kind == .wait {
            notifier.schedule(wait, at: Date(timeIntervalSince1970: TimeInterval(wait.nextAt)),
                              title: AppLocalized("Senko is ready to continue"), body: "⏰ \(wait.note)")
        }
        changed()
        return .success(wait)
    }

    func cancel(sessionId: String, id: String?) -> [String] {
        let matches: (Wait) -> Bool = { id == nil || $0.id == id }
        let stored = store.forSession(sessionId).filter(matches).map(\.id)
        // Withdraw pending deliveries too, so their eventual content excludes cancellation.
        let flying = (inFlight[sessionId] ?? []).filter(matches).map(\.id).filter { !withdrawn.contains($0) }
        withdrawn.formUnion(flying)
        store.remove(stored)
        let gone = stored + flying.filter { !stored.contains($0) }
        notifier.remove(waitIds: gone)
        changed()
        return gone
    }

    func sessionDeleted(_ sessionId: String) {
        let gone = store.removeSession(sessionId).map(\.id)
        withdrawn.formUnion((inFlight[sessionId] ?? []).map(\.id))
        notifier.remove(waitIds: gone)
        changed()
    }

    /// Fires everything due now. Safe to call often (launch, foreground, timer, background refresh).
    /// Cooperative: once cancelled it stops before the next chat and leaves that chat's waits stored.
    func tick() async {
        guard !ticking else { return }
        ticking = true
        defer { ticking = false; changed() }
        let due = WaitPlanner.due(store.all, now: clock())
        var order: [String] = []
        var fired: [String: [(Wait, WaitReason)]] = [:]
        func fire(_ wait: Wait, _ reason: WaitReason) {
            if fired[wait.sessionId] == nil { order.append(wait.sessionId) }
            fired[wait.sessionId, default: []].append((wait, reason))
        }
        for wait in due {
            if Task.isCancelled { return }
            switch wait.kind {
            case .wait:
                fire(wait, .delayElapsed)
            case .watch:
                let (exit, output) = await checker.run(sessionId: wait.sessionId, command: wait.until ?? "")
                // Cancelled or deleted while the check ran: drop it, never re-add or resume it.
                guard let current = store.get(wait.id) else { continue }
                switch WaitPlanner.checkOutcome(current, exitCode: exit, output: output, now: clock()) {
                case .reschedule(let next): store.put(next)
                case .resume(let reason): fire(current, reason)
                }
            }
        }
        for sessionId in order {
            if Task.isCancelled { return }
            // Earlier resumes awaited; drop anything cancelled or deleted meanwhile.
            let items = (fired[sessionId] ?? []).compactMap { item in store.get(item.0.id).map { ($0, item.1) } }
            guard !items.isEmpty else { continue }
            let ids = items.map { $0.0.id }
            inFlight[sessionId] = items.map(\.0)
            defer { inFlight[sessionId] = nil; withdrawn.subtract(ids) }
            let sent = SentWaits()
            let result = await resumer.resume(sessionId: sessionId) { [weak self] in
                // Read once the chat is idle: leave out waits cancelled or deleted while it was busy.
                guard let self else { return nil }
                let remaining = items.filter { !self.withdrawn.contains($0.0.id) }
                sent.items = remaining
                guard !remaining.isEmpty else { return nil }
                return (WaitPlanner.hiddenNote(remaining), WaitPlanner.visibleText(remaining.map(\.0)))
            }
            // A busy chat can suspend this call for minutes. Keep the waits on
            // disk throughout that window so process termination cannot lose
            // an undelivered note. Only confirmed terminal outcomes consume it.
            if result != .busy {
                let completed = ids.filter { store.get($0) != nil }
                store.remove(completed)
                notifier.remove(waitIds: completed)
            }
            switch result {
            case .started:
                store.recordResume(sessionId, now: clock())
                if !isForeground(), let first = sent.items.first {
                    notifier.post(sessionId: sessionId, title: AppLocalized("Senko continued this chat"), body: first.0.note)
                }
            case .nothingToSend:
                break
            case .busy:
                // The chat stayed busy: try again in a minute. Not a resume, so it doesn't count.
                let retry = clock() + 60
                for (wait, _) in items where !withdrawn.contains(wait.id) {
                    var again = wait
                    again.nextAt = retry
                    store.put(again)
                }
            case .failed:
                let first = sent.items.first ?? items[0]
                notifier.post(sessionId: sessionId, title: AppLocalized("A waiting chat couldn't resume"), body: first.0.note)
            }
        }
    }

    #if !targetEnvironment(macCatalyst)
    /// Background refresh entry point (registered in AppDelegate). Completes the task exactly once.
    func handleRefresh(_ task: BGAppRefreshTask) {
        let completion = OnceCompletion { task.setTaskCompleted(success: $0) }
        let work = Task { @MainActor in
            await tick()
            completion.finish(success: true)
        }
        task.expirationHandler = {
            work.cancel()
            completion.finish(success: false)
        }
    }
    #endif

    private func changed() {
        waits = store.all
        let next = waits.map(\.nextAt).min()
        refresh.submit(earliest: next.map { Date(timeIntervalSince1970: TimeInterval($0)) })
        timer?.cancel()
        guard let next else { return }
        let delay = max(0, next - clock())
        timer = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            // Unstructured, so a later timer.cancel() (from changed()) never cancels a running tick.
            Task { @MainActor in await self.tick() }
        }
    }
}

// MARK: - Production adapters

struct ShellWaitChecker: WaitChecker {
    func run(sessionId: String, command: String) async -> (exit: Int, output: String) {
        guard await RuntimeBoot.ensureBooted() else { return (1, "the shell is not available") }
        // A wait kept from a Code project's conversation never runs its check in the chat's shell (stored kind, fail
        // closed).
        if await ShellScopeRegistry.owns(sessionId) {
            return (1, "unavailable: checks don't run for a Code project's conversation")
        }
        // Mark the check's process tree so privacy offloads refuse to run in it unless they are set to
        // "Allow" (checked at run time; the scan when the wait is created can be defeated by quoting).
        do {
            let r = try await ExecutionCoordinator.shared.execute(
                sessionId: sessionId, command: command, timeout: 60, backgroundCheck: true, lineCallback: { _ in },
                pidCallback: { _ in })
            // The coordinator can return a wait(2)-encoded status (see AIChatViewModel+ShellCommand).
            let exit = r.exitCode > 255 ? r.exitCode >> 8 : r.exitCode
            return (exit, r.output)
        } catch {
            return (1, error.localizedDescription)
        }
    }
}

/// Swift face of the run-time permission guard for senko-wait checks (NativeTool).
enum WaitCheckGuard {
    /// True when `tool`'s stored permission is not "Allow", so a check may not use it.
    static func permissionBlocks(_ tool: String) -> Bool { NativeTool.permissionBlocksBackgroundCheck(tool) }
}

struct ChatWaitResumer: WaitResumer {
    @MainActor func resume(sessionId: String,
                           content: @escaping @Sendable @MainActor () -> (hiddenNote: String, visibleText: String)?) async -> WaitResumeResult {
        let (vm, isNew) = ViewModelCache.shared.getOrCreate(for: sessionId)
        if isNew { await vm.loadSession() }
        // Wait for the chat to go idle before staging the note, so a running turn never consumes it.
        // Give a running turn up to 5 minutes to finish; otherwise report busy and send nothing.
        var waited = 0
        while vm.isProcessing, waited < 300, !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
            waited += 1
        }
        guard !vm.isProcessing, !Task.isCancelled else { return .busy }
        guard let (hiddenNote, visibleText) = content() else { return .nothingToSend }
        // send() consumes the composer: text, staged attachments and card-action notes. Set the user's
        // composer aside so the automatic turn sends only the resume text, then put it back.
        let draft = vm.inputText, staged = vm.attachments, notes = vm.pendingCardActionNotes
        let usedVoice = vm.voiceUsedInComposition, editing = vm.editingMessageIndex
        // An in-progress edit of an earlier message would make send() truncate the conversation.
        vm.editingMessageIndex = nil
        vm.attachments = []
        vm.pendingCardActionNotes = []
        vm.pendingTurnSourceNote = hiddenNote
        vm.inputText = visibleText
        let countBefore = vm.messages.count
        vm.send()
        vm.pendingTurnSourceNote = nil
        // send() sets isProcessing synchronously when a turn starts; any guard return leaves it false.
        let started = vm.isProcessing
        let sent = started && vm.messages.count > countBefore ? vm.messages[countBefore] : nil
        vm.inputText = draft
        vm.attachments = staged
        vm.pendingCardActionNotes = notes
        vm.voiceUsedInComposition = usedVoice
        vm.editingMessageIndex = editing
        guard started else { return .failed }
        // isProcessing is set before the provider and subscription checks, so a turn with no AI access
        // still looks started here and fails a moment later. Wait for its first real outcome.
        let deadline = Date().addingTimeInterval(Self.outcomeTimeout)
        while !Task.isCancelled, Date() < deadline {
            switch ResumeTurnSnapshot(vm, after: sent).verdict {
            case .started: return .started
            case .failed: return .failed
            case .undecided: try? await Task.sleep(for: .milliseconds(250))
            }
        }
        // Still undecided (a slow provider) or cancelled: the turn was sent, so count it as started.
        return .started
    }

    /// How long a resume waits for the turn's first output or error.
    static let outcomeTimeout: TimeInterval = 60
}

/// What a resumed chat showed so far, used to tell a turn that started from one that failed at once.
struct ResumeTurnSnapshot: Equatable {
    struct Reply: Equatable {
        var error: String?
        var hasOutput: Bool
    }
    enum Verdict: Equatable { case started, failed, undecided }

    var isProcessing: Bool
    var errorMessage: String?
    /// Assistant rows after the resume's own message, oldest first.
    var replies: [Reply]

    var verdict: Verdict {
        // Output began: the turn really runs, even if it fails later.
        if replies.contains(where: \.hasOutput) { return .started }
        if errorMessage != nil || replies.contains(where: { $0.error != nil }) { return .failed }
        // The turn ended with no output and no error.
        if !isProcessing { return .started }
        return .undecided
    }
}

extension ResumeTurnSnapshot {
    @MainActor init(_ vm: AIChatViewModel, after sent: ChatMessage?) {
        let index = sent.flatMap { message in vm.messages.lastIndex { $0 === message } }
        let later = index.map { vm.messages[($0 + 1)...] } ?? []
        self.init(isProcessing: vm.isProcessing, errorMessage: vm.errorMessage,
                  replies: later.filter { $0.role == .assistant }.map { message in
                      Reply(error: message.error,
                            hasOutput: !message.content.isEmpty || message.blocks.contains {
                                !$0.content.isEmpty || !$0.thinkingContentBuffer.isEmpty || $0.toolUseId != nil
                            })
                  })
    }
}

/// The parts of UNUserNotificationCenter the wait notifier uses (a seam for tests).
protocol WaitNotificationCenter {
    func addRequest(_ request: UNNotificationRequest)
    func removePendingNotificationRequests(withIdentifiers identifiers: [String])
    func removeDeliveredNotifications(withIdentifiers identifiers: [String])
}

extension UNUserNotificationCenter: WaitNotificationCenter {
    func addRequest(_ request: UNNotificationRequest) { add(request, withCompletionHandler: nil) }
}

struct LocalWaitNotifier: WaitNotifier {
    var center: WaitNotificationCenter = UNUserNotificationCenter.current()

    private func request(_ id: String, sessionId: String, title: String, body: String, at: Date?) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = ["sessionId": sessionId]
        let trigger = at.map { date in
            UNTimeIntervalNotificationTrigger(timeInterval: max(1, date.timeIntervalSinceNow), repeats: false)
        }
        return UNNotificationRequest(identifier: id, content: content, trigger: trigger)
    }

    func schedule(_ wait: Wait, at: Date, title: String, body: String) {
        center.addRequest(request("wait-\(wait.id)", sessionId: wait.sessionId, title: title, body: body, at: at))
    }

    func remove(waitIds: [String]) {
        let ids = waitIds.map { "wait-\($0)" }
        center.removePendingNotificationRequests(withIdentifiers: ids)
        // A reminder already shown would otherwise stay in Notification Center (and open a deleted chat).
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    func post(sessionId: String, title: String, body: String) {
        center.addRequest(request("wait-result-\(UUID().uuidString)", sessionId: sessionId, title: title, body: body, at: nil))
    }
}

struct BGWaitRefresh: WaitRefreshScheduler {
    func submit(earliest: Date?) {
        #if !targetEnvironment(macCatalyst)
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: WaitScheduler.refreshTaskId)
        guard let earliest else { return }
        let request = BGAppRefreshTaskRequest(identifier: WaitScheduler.refreshTaskId)
        request.earliestBeginDate = earliest
        Task.detached { try? await BGTaskScheduler.shared.submitTaskRequest(request) }
        #endif
    }
}

/// Calls its completion at most once, from any thread.
final class OnceCompletion: @unchecked Sendable {
    private let lock = NSLock()
    private var complete: ((Bool) -> Void)?

    init(_ complete: @escaping (Bool) -> Void) { self.complete = complete }

    func finish(success: Bool) {
        let run = lock.withLock { () -> ((Bool) -> Void)? in defer { complete = nil }; return complete }
        run?(success)
    }
}
