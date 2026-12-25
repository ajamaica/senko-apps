import AppIntents
import CryptoKit
import Foundation

private final class IntentRunCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
}

/// Local write-ahead record. A crashed process never automatically replays a tool.
@MainActor
final class IntentAgentRun {
    enum State: String, Codable { case running, completed, failed, cancelled, interrupted }
    struct Receipt: Codable {
        var toolID: String
        var name: String
        var output: String?
        var succeeded: Bool?
    }
    struct Record: Codable {
        var id: String
        var sessionID: String?
        var state: State = .running
        var startedAt = Date()
        var partialResponse = ""
        var receipts: [String: Receipt] = [:]
    }
    enum RunError: LocalizedError {
        case busy, unavailable, uncertain
        var errorDescription: String? {
            switch self {
            case .busy: "This chat is already working. Wait for it to finish or stop it first."
            case .unavailable: "Senko could not create a conversation for this task."
            case .uncertain: "This task was interrupted. Check its saved results before starting another device action."
            }
        }
    }
    static var systemProgressSessions: Set<String> = []
    let url: URL
    private(set) var record: Record
    private nonisolated let cancellation = IntentRunCancellation()
    var cancellationRequested: Bool { cancellation.isCancelled }
    var agentTask: Task<Void, Never>?
    weak var viewModel: AIChatViewModel?
    var progress: Progress?
    private let recovered: Bool

    init(directory: URL = IntentAgentRun.directory, startedAt: Date = Date()) throws {
        record = Record(id: UUID().uuidString, startedAt: startedAt)
        url = directory.appendingPathComponent(record.id).appendingPathExtension("json")
        recovered = false
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try save()
    }
    private init(url: URL, record: Record) {
        self.url = url
        self.record = record
        recovered = true
    }
    nonisolated static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SenkoIntentRuns", isDirectory: true)
    }
    private static func sessionURL(_ sessionID: String, directory: URL) -> URL {
        let name = SHA256.hash(data: Data(sessionID.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent("session-" + name).appendingPathExtension("json")
    }
    static func recover(sessionID: String, directory: URL = directory) -> IntentAgentRun? {
        let url = sessionURL(sessionID, directory: directory)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        // A corrupt receipt must never become permission to repeat a device write.
        var record = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Record.self, from: $0) }
            ?? Record(id: UUID().uuidString, sessionID: sessionID, state: .interrupted)
        if record.state == .running { record.state = .interrupted }
        return IntentAgentRun(url: url, record: record)
    }
    func bindSession(_ sessionID: String) throws {
        record.sessionID = sessionID
        try save()
    }
    func attach(_ vm: AIChatViewModel) throws {
        try checkCancellation()
        guard !vm.isProcessing else { throw RunError.busy }
        guard let sid = vm.sessionId else { throw RunError.unavailable }
        try bindSession(sid)
        viewModel = vm
        vm.intentRun = self
        Self.systemProgressSessions.insert(sid)
        // A previous resting activity must not compete with system intent UI.
        if SessionActivityTracker.shared.activeSessions.subtracting(Self.systemProgressSessions).isEmpty {
            AgentLiveActivityManager.shared.endActivity()
        }
        reportProgress()
    }
    func checkCancellation() throws {
        if cancellationRequested || Task.isCancelled { throw CancellationError() }
    }
    func noteCancellation() { cancellation.cancel() }
    nonisolated func requestCancellation() {
        cancellation.cancel()
        Task { @MainActor in self.cancel() }
    }
    func cancel() {
        cancellation.cancel()
        if let vm = viewModel, vm.intentRun === self { vm.cancel() }
    }
    func save() throws {
        let data = try JSONEncoder().encode(record)
        let options: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        try data.write(to: url, options: options)
        if let sid = record.sessionID {
            try data.write(to: Self.sessionURL(sid, directory: url.deletingLastPathComponent()), options: options)
        }
    }
    func checkpoint(_ text: String) throws {
        record.partialResponse = text
        try save()
    }
    func finish(_ state: State, response: String) throws {
        record.state = state
        record.partialResponse = response
        try save()
        reportProgress()
    }
    func releaseProgress() {
        if let sid = record.sessionID { Self.systemProgressSessions.remove(sid) }
        progress = nil
    }
    static func key(name: String, args: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: args, options: [.sortedKeys])
        return SHA256.hash(data: Data(name.utf8) + data).map { String(format: "%02x", $0) }.joined()
    }
    /// Shell receipts are conservative: scripts can contain several native writes.
    /// An ambiguous shell is never replayed, even if it only partially completed.
    func beginTool(id: String, name: String, args: [String: Any]) throws -> (String, Receipt?) {
        try checkCancellation()
        let fingerprint = try Self.key(name: name, args: args)
        let key = name == "shell_execute" ? fingerprint : id
        if name == "shell_execute", let receipt = record.receipts[key] {
            guard receipt.output != nil else { throw RunError.uncertain }
            return (key, receipt)
        }
        if name == "shell_execute", recovered || record.state != .running {
            throw RunError.uncertain
        }
        record.receipts[key] = Receipt(toolID: id, name: name)
        try save() // Fail closed before executing any side effect.
        reportProgress()
        return (key, nil)
    }
    func completeTool(key: String, output: String, succeeded: Bool, cancelled: Bool) throws {
        guard !cancelled else { return } // Partial/unknown outcomes remain uncertain.
        record.receipts[key]?.output = output
        record.receipts[key]?.succeeded = succeeded
        try save()
        reportProgress()
    }
    func reportProgress() {
        guard let progress else { return }
        let completed = record.receipts.values.filter { $0.output != nil }.count
        // The agent discovers work dynamically. Reserve one unit for its final reply;
        // never invent a planned number of steps or advance on elapsed time.
        progress.totalUnitCount = Int64(max(record.receipts.count, completed) + 1)
        progress.completedUnitCount = Int64(completed + (record.state == .completed ? 1 : 0))
        progress.localizedDescription = record.state == .completed ? "Task completed" : "Senko is working"
        progress.localizedAdditionalDescription = "\(completed) steps completed"
    }

    func waitForCompletion() async throws {
        guard let vm = viewModel else { throw RunError.unavailable }
        let task = agentTask ?? vm.currentTask
        while vm.isProcessing && !cancellationRequested && !Task.isCancelled {
            try await Task.sleep(for: .milliseconds(100))
        }
        if cancellationRequested || Task.isCancelled { cancel() }
        await task?.value
        await vm.flushIntentPersistence()
        let response = SendPromptIntent.extractResponseText(from: vm)
        try checkpoint(response)
        try checkCancellation()
    }
}

@available(iOS 27.0, *)
extension SendPromptIntent: LongRunningIntent, CancellableIntent {
    static var allowedExecutionTargets: IntentExecutionTargets { .main }
}

@available(iOS 27.0, *)
extension QuickTaskIntent: LongRunningIntent, CancellableIntent {
    static var allowedExecutionTargets: IntentExecutionTargets { .main }
}

@available(iOS 27.0, *)
@MainActor
extension LongRunningIntent where Self: CancellableIntent {
    func runSenkoTask<Result>(operation: @escaping @MainActor (IntentAgentRun) async throws -> Result) async throws -> Result {
        let run = try IntentAgentRun()
        run.progress = progress
        run.reportProgress()
        defer { run.releaseProgress() }
        do {
            let result = try await performBackgroundTask {
                try await operation(run)
            } onCancel: { _ in
                run.requestCancellation()
            }
            try run.checkCancellation()
            try run.finish(run.viewModel?.errorMessage == nil ? .completed : .failed,
                           response: run.viewModel.map { SendPromptIntent.extractResponseText(from: $0) } ?? "")
            return result
        } catch {
            // This independent cleanup task can still await persistence when the
            // intent's task is cancelled. Do not announce completion before it ends.
            let finalState: IntentAgentRun.State = run.cancellationRequested || error is CancellationError ? .cancelled : .interrupted
            let cleanup = Task { @MainActor in
                let agentTask = run.agentTask ?? run.viewModel?.currentTask
                run.cancel()
                await agentTask?.value
                await run.viewModel?.flushIntentPersistence()
                try run.finish(finalState,
                               response: run.viewModel.map { SendPromptIntent.extractResponseText(from: $0) } ?? "")
            }
            try await cleanup.value
            throw error
        }
    }
}
