import Foundation
import MLXLLM
import MLXLMCommon
import Tokenizers
import UIKit

/// A curated MLX model the user can download from Hugging Face and run on device.
/// Weights are never bundled; they live in Application Support and are excluded
/// from backups. Installed models surface as Apple provider models, so they appear
/// in the model picker next to Apple's on-device model.
struct LocalModelSpec: Identifiable, Hashable, Sendable {
    /// Hugging Face repository, e.g. "mlx-community/Qwen3-1.7B-4bit".
    let repo: String
    let displayName: String
    let summary: String
    /// Approximate download size, shown before the file list is fetched.
    let approximateBytes: Int64
    /// Devices with less physical memory cannot load the model reliably.
    let minimumMemoryGB: Int
    let contextWindow: Int
    let supportsTools: Bool
    let supportsReasoning: Bool
    let extraEOSTokens: Set<String>

    var id: String { LocalModelCatalog.idPrefix + repo }

    /// Thinking models spend much of a reply reasoning before they call a tool;
    /// with 2048 tokens Qwen3 often ran out mid tool call (`incomplete_output`).
    var maxOutputTokens: Int { supportsReasoning ? 4096 : 2048 }

    var configuration: ModelConfiguration {
        ModelConfiguration(id: repo, extraEOSTokens: extraEOSTokens)
    }

    var llmModel: LLMModel {
        LLMModel(id: id, displayName: String(localized: "On device · \(displayName)"), provider: "Apple",
                 modalityOverride: .textOnly, contextWindow: contextWindow,
                 maxOutputTokens: maxOutputTokens, supportsReasoning: supportsReasoning)
    }
}

enum LocalModelCatalog {
    static let idPrefix = "mlx:"

    static let all: [LocalModelSpec] = [
        LocalModelSpec(repo: "mlx-community/Qwen3-1.7B-4bit", displayName: "Qwen3 1.7B",
                       summary: String(localized: "Fast and small. Good for short chats and simple tools."),
                       approximateBytes: 1_000_000_000, minimumMemoryGB: 6, contextWindow: 16_384,
                       supportsTools: true, supportsReasoning: true, extraEOSTokens: ["<|im_end|>"]),
        LocalModelSpec(repo: "mlx-community/Llama-3.2-1B-Instruct-4bit", displayName: "Llama 3.2 1B",
                       summary: String(localized: "Smallest download. Best for quick replies."),
                       approximateBytes: 700_000_000, minimumMemoryGB: 6, contextWindow: 16_384,
                       supportsTools: true, supportsReasoning: false, extraEOSTokens: ["<|eot_id|>"]),
        LocalModelSpec(repo: "mlx-community/gemma-3-1b-it-qat-4bit", displayName: "Gemma 3 1B",
                       summary: String(localized: "Compact chat model. Text only, no phone tools."),
                       approximateBytes: 750_000_000, minimumMemoryGB: 6, contextWindow: 16_384,
                       supportsTools: false, supportsReasoning: false, extraEOSTokens: ["<end_of_turn>"]),
        LocalModelSpec(repo: "mlx-community/Llama-3.2-3B-Instruct-4bit", displayName: "Llama 3.2 3B",
                       summary: String(localized: "Better answers. Needs a newer device."),
                       approximateBytes: 1_800_000_000, minimumMemoryGB: 8, contextWindow: 16_384,
                       supportsTools: true, supportsReasoning: false, extraEOSTokens: ["<|eot_id|>"]),
        LocalModelSpec(repo: "mlx-community/Qwen3-4B-4bit", displayName: "Qwen3 4B",
                       summary: String(localized: "Most capable. Best on iPad and Pro iPhones."),
                       approximateBytes: 2_300_000_000, minimumMemoryGB: 8, contextWindow: 16_384,
                       supportsTools: true, supportsReasoning: true, extraEOSTokens: ["<|im_end|>"]),
    ]

    static func spec(for modelID: String) -> LocalModelSpec? {
        guard modelID.hasPrefix(idPrefix) else { return nil }
        return all.first { $0.id == modelID }
    }

    static func isLocalModelID(_ modelID: String) -> Bool { modelID.hasPrefix(idPrefix) }

    /// Models whose weights are fully downloaded on this device.
    static var installedModels: [LLMModel] {
        all.filter(LocalModelFiles.isInstalled).map(\.llmModel)
    }

    static var deviceMemoryGB: Int {
        Int((Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824).rounded())
    }

    static func fitsDevice(_ spec: LocalModelSpec) -> Bool { deviceMemoryGB >= spec.minimumMemoryGB }

    static func unavailableReason(for spec: LocalModelSpec) -> String? {
        #if targetEnvironment(simulator)
        return String(localized: "On-device models need a real device. The Simulator does not support MLX.")
        #else
        guard LocalModelFiles.isInstalled(spec) else {
            return String(localized: "\(spec.displayName) is not downloaded on this device. Download it in Settings → Advanced → On-device models.")
        }
        guard fitsDevice(spec) else {
            return String(localized: "\(spec.displayName) needs at least \(spec.minimumMemoryGB) GB of memory. Choose a smaller on-device model.")
        }
        return nil
        #endif
    }
}

/// On-disk layout. Nonisolated so provider code can check installation synchronously.
enum LocalModelFiles {
    private static let completeMarker = ".senko-complete"

    static var rootDirectory: URL {
        URL.applicationSupportDirectory.appending(path: "LocalModels", directoryHint: .isDirectory)
    }

    static func directory(for spec: LocalModelSpec) -> URL {
        rootDirectory.appending(path: spec.repo.replacingOccurrences(of: "/", with: "--"), directoryHint: .isDirectory)
    }

    static func stagingDirectory(for spec: LocalModelSpec) -> URL {
        rootDirectory.appending(path: ".partial-" + spec.repo.replacingOccurrences(of: "/", with: "--"), directoryHint: .isDirectory)
    }

    static func isInstalled(_ spec: LocalModelSpec) -> Bool {
        FileManager.default.fileExists(atPath: directory(for: spec).appending(path: completeMarker).path(percentEncoded: false))
    }

    static func markInstalled(_ directory: URL) throws {
        try Data().write(to: directory.appending(path: completeMarker))
    }

    static func sizeOnDisk(_ spec: LocalModelSpec) -> Int64 {
        let directory = directory(for: spec)
        guard let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in files {
            total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }

    static func excludeFromBackup(_ url: URL) throws {
        var url = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }
}

// MARK: - Download

/// Downloads, cancels and deletes local models. Keeps the Apple provider's model
/// list in sync so installed models show up in the picker.
@MainActor
final class LocalModelStore: ObservableObject {
    static let shared = LocalModelStore()

    enum Status: Equatable {
        case notInstalled
        case downloading(received: Int64, total: Int64)
        case installed(bytes: Int64)
        case failed(String)
    }

    @Published private(set) var statuses: [String: Status] = [:]
    private var tasks: [String: Task<Void, Never>] = [:]

    private init() { reload() }

    func status(for spec: LocalModelSpec) -> Status { statuses[spec.id] ?? .notInstalled }

    func reload() {
        for spec in LocalModelCatalog.all where tasks[spec.id] == nil {
            statuses[spec.id] = LocalModelFiles.isInstalled(spec) ? .installed(bytes: LocalModelFiles.sizeOnDisk(spec)) : .notInstalled
        }
    }

    func download(_ spec: LocalModelSpec) {
        guard tasks[spec.id] == nil, !LocalModelFiles.isInstalled(spec) else { return }
        statuses[spec.id] = .downloading(received: 0, total: spec.approximateBytes)
        // The store is an app-lifetime singleton, so capturing it strongly is fine.
        tasks[spec.id] = Task { [self] in
            do {
                try await LocalModelDownloader.download(spec) { received, total in
                    Task { @MainActor in
                        guard self.tasks[spec.id] != nil else { return }
                        self.statuses[spec.id] = .downloading(received: received, total: total)
                    }
                }
                tasks[spec.id] = nil
                statuses[spec.id] = .installed(bytes: LocalModelFiles.sizeOnDisk(spec))
                syncProviderModels(ensureInstance: true)
            } catch {
                tasks[spec.id] = nil
                if error is CancellationError || (error as? URLError)?.code == .cancelled {
                    statuses[spec.id] = .notInstalled
                } else {
                    statuses[spec.id] = .failed(error.localizedDescription)
                }
            }
        }
    }

    func cancel(_ spec: LocalModelSpec) {
        tasks[spec.id]?.cancel()
    }

    func delete(_ spec: LocalModelSpec) async {
        await LocalModelRuntime.evict(spec)
        try? FileManager.default.removeItem(at: LocalModelFiles.directory(for: spec))
        try? FileManager.default.removeItem(at: LocalModelFiles.stagingDirectory(for: spec))
        statuses[spec.id] = .notInstalled
        syncProviderModels(ensureInstance: false)
    }

    /// Installed models are listed by `AppleAI.models`; refresh the Apple
    /// provider's entries, adding the provider if this is the first local model.
    private func syncProviderModels(ensureInstance: Bool) {
        let store = ProviderConfigStore.shared
        if let instance = store.instances.first(where: { $0.providerType == .apple }) {
            store.replaceEntries(for: instance.id, models: AppleAI.models, caller: "LocalModelStore")
        } else if ensureInstance {
            // Credential mode is a storage compatibility field; Apple never reads a key.
            store.addInstance(ProviderInstance(label: "Apple Intelligence", providerType: .apple, credentialType: .apiKey))
        }
    }
}

enum LocalModelDownloader {
    struct RemoteFile: Decodable {
        let type: String
        let path: String
        let size: Int64?
    }

    static func shouldDownload(_ path: String) -> Bool {
        // Matches MLX's own model + tokenizer download patterns.
        [".safetensors", ".json", ".jinja"].contains { path.hasSuffix($0) }
    }

    static func download(_ spec: LocalModelSpec, progress: @escaping @Sendable (Int64, Int64) -> Void) async throws {
        let listURL = URL(string: "https://huggingface.co/api/models/\(spec.repo)/tree/main?recursive=true")!
        let (data, response) = try await URLSession.shared.data(from: listURL)
        try check(response)
        let files = try JSONDecoder().decode([RemoteFile].self, from: data)
            .filter { $0.type == "file" && shouldDownload($0.path) }
        guard files.contains(where: { $0.path.hasSuffix(".safetensors") }) else {
            throw LocalModelError(message: String(localized: "This model has no MLX weights to download."))
        }
        let total = max(files.reduce(0) { $0 + ($1.size ?? 0) }, 1)

        let fileManager = FileManager.default
        try fileManager.createDirectory(at: LocalModelFiles.rootDirectory, withIntermediateDirectories: true)
        try LocalModelFiles.excludeFromBackup(LocalModelFiles.rootDirectory)
        let staging = LocalModelFiles.stagingDirectory(for: spec)
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)

        var finished: Int64 = 0
        progress(0, total)
        for file in files {
            try Task.checkCancellation()
            let destination = staging.appending(path: file.path)
            // A previous attempt may already have this file; keep it if complete.
            if let size = file.size,
               let existing = try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize,
               Int64(existing) == size {
                finished += size
                progress(finished, total)
                continue
            }
            try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encodedPath = file.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? file.path
            let url = URL(string: "https://huggingface.co/\(spec.repo)/resolve/main/\(encodedPath)")!
            let base = finished
            let temporary = try await downloadFile(url) { received in progress(base + received, total) }
            try? fileManager.removeItem(at: destination)
            try fileManager.moveItem(at: temporary, to: destination)
            finished += file.size ?? 0
            progress(finished, total)
        }

        let final = LocalModelFiles.directory(for: spec)
        try? fileManager.removeItem(at: final)
        try fileManager.moveItem(at: staging, to: final)
        try LocalModelFiles.markInstalled(final)
    }

    /// URLSession's async download API does not report progress, so poll the task.
    private static func downloadFile(_ url: URL, progress: @escaping @Sendable (Int64) -> Void) async throws -> URL {
        let box = DownloadTaskBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let task = URLSession.shared.downloadTask(with: url) { location, response, error in
                    box.stopPolling()
                    if let error { continuation.resume(throwing: error); return }
                    do {
                        try check(response)
                        guard let location else { throw URLError(.badServerResponse) }
                        // The system deletes `location` when this handler returns.
                        let kept = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
                        try FileManager.default.moveItem(at: location, to: kept)
                        continuation.resume(returning: kept)
                    } catch { continuation.resume(throwing: error) }
                }
                box.start(task, progress: progress)
            }
        } onCancel: {
            box.cancel()
        }
    }

    private static func check(_ response: URLResponse?) throws {
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (200..<300).contains(http.statusCode) else {
            throw LocalModelError(message: String(localized: "Download failed (HTTP \(http.statusCode)). Try again later."))
        }
    }
}

private final class DownloadTaskBox: @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionDownloadTask?
    private var timer: DispatchSourceTimer?
    private var cancelled = false

    func start(_ task: URLSessionDownloadTask, progress: @escaping @Sendable (Int64) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        self.task = task
        if cancelled { task.cancel(); return }
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        timer.schedule(deadline: .now(), repeating: .milliseconds(250))
        timer.setEventHandler { [weak task] in
            if let task { progress(task.countOfBytesReceived) }
        }
        self.timer = timer
        timer.resume()
        task.resume()
    }

    func stopPolling() {
        lock.lock()
        defer { lock.unlock() }
        timer?.cancel()
        timer = nil
    }

    func cancel() {
        lock.lock()
        defer { lock.unlock() }
        cancelled = true
        timer?.cancel()
        timer = nil
        task?.cancel()
    }
}

struct LocalModelError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

// MARK: - Runtime

/// A tool call from an on-device model, ready for Senko's tools.
struct LocalToolCall {
    let name: String
    let arguments: [String: Any]
}

/// Rules that make small on-device models usable: when they think, which
/// cards Senko shows for them, and how a broken tool call is repaired.
/// `LocalModelEngine` runs the model itself.
enum LocalModelRuntime {
    /// Whether a reply reasons first: only when the user turned thinking on.
    /// Tool turns used to think out of sight even with thinking off, because
    /// Qwen3 then described a tool instead of calling it. With each command
    /// offered as its own tool it calls them without thinking, and a turn
    /// takes 15 to 25 seconds on a phone instead of 45 to 120.
    static func thinks(_ spec: LocalModelSpec, thinkingLevel: ThinkingLevel) -> Bool {
        spec.supportsReasoning && thinkingLevel.isEnabled
    }

    /// Read-only subcommands that return a native card with `--block`.
    static let cardCommands = ["apple-weather report", "apple-calendar list", "apple-reminders list",
                               "apple-healthkit dashboard", "apple-homekit list", "apple-sensors snapshot"]

    /// Small models pick the right subcommand but rarely add `--block`, so Senko
    /// adds it to a plain card command (bare `apple-weather` becomes a report).
    /// Pipelines, compound commands and help or quiet output stay as written.
    static func addingCardFlag(_ command: String) -> String {
        var trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "apple-weather" || trimmed == "apple-weather current" { trimmed = "apple-weather report" }
        let words = trimmed.split(separator: " ")
        guard trimmed.rangeOfCharacter(from: CharacterSet(charactersIn: "|;&<>`$\n")) == nil,
              cardCommands.contains(where: { trimmed == $0 || trimmed.hasPrefix($0 + " ") }),
              !words.contains(where: { ["--block", "--help", "-h", "-q", "--quiet"].contains($0) })
        else { return command }
        return trimmed + " --block"
    }

    /// Native cards (`*_block` fields) from this turn's tool results that the
    /// reply does not show yet. Small models summarize or reformat a block
    /// instead of copying it, which breaks the card, so Senko appends them.
    static func missingCards(in messages: [AgentMessage], reply: String) -> [String] {
        // The editor's note-only message after a tool round isn't the user's turn.
        let turnStart = messages.lastIndex { message in
            message.role == .user && !EditorContextNote.isNoteOnly(message)
                && message.parts.contains { if case .text = $0 { return true }; return false }
        } ?? 0
        var written = reply
        var cards: [String] = []
        for message in messages[turnStart...] {
            for part in message.parts {
                switch part {
                case .text(let value) where message.role == .assistant: written += value
                case .toolResult(_, _, let content, false, _, _, _, _): cards += self.cards(in: content)
                default: break
                }
            }
        }
        var seen = Set<String>()
        return cards.filter { card in
            // A fence of the same kind already in the reply counts as shown.
            let fence = card.prefix { $0 != "\n" }
            return seen.insert(card).inserted && !written.contains(fence)
        }
    }

    /// A JSON tool output made small enough for an on-device model: compact,
    /// with every list cut to its first four items (`limit`) and numbers to two decimals.
    /// A weather report is about 23,000 characters, mostly 48 hourly rows that
    /// the card already shows. The card field stays whole, since Senko reads
    /// it to draw the card. `dropped` says whether list items were left out,
    /// so the caller can keep the full output where the model can read it.
    /// Output that is not one JSON object is returned as it is.
    static func digest(_ output: String, keeping limit: Int = 4) -> (text: String, dropped: Bool) {
        guard output.count > 1_500,
              let object = try? JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any] else { return (output, false) }
        var dropped = false
        func shortened(_ value: Any) -> Any {
            if let list = value as? [Any] {
                let kept = list.prefix(limit).map(shortened)
                guard list.count > limit else { return kept }
                dropped = true
                return kept + ["(\(list.count - limit) more not shown)"]
            }
            if let fields = value as? [String: Any] { return fields.mapValues(shortened) }
            // 16.100000000000001 costs a small model eight tokens; 16.1 costs three.
            if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
               number.doubleValue != number.doubleValue.rounded() {
                return NSDecimalNumber(string: String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), number.doubleValue))
            }
            return value
        }
        guard let data = try? JSONSerialization.data(withJSONObject: shortened(object), options: [.sortedKeys, .withoutEscapingSlashes]) else { return (output, false) }
        return (String(decoding: data, as: UTF8.self), dropped)
    }

    /// A tool output as the model reads it: a card field is replaced by a note.
    /// The card is for the user's eyes and repeats data the output already has.
    static func withoutCards(_ output: String) -> String {
        output.replacing(#/("[a-z]+_block"\s*:\s*)"(?:[^"\\]|\\.)*"/#) { match in
            match.1 + "\"(shown to the user as a card)\""
        }
    }

    /// App cards for the web pages this turn wrote that the reply does not show.
    /// A small model writes the file but rarely the ```artifact card that opens
    /// it, and without the card the user only sees a sentence.
    static func missingArtifacts(in messages: [AgentMessage], reply: String) -> [String] {
        let turnStart = messages.lastIndex { message in
            message.role == .user && !EditorContextNote.isNoteOnly(message)
                && message.parts.contains { if case .text = $0 { return true }; return false }
        } ?? 0
        var written = reply
        var pages: [String: String] = [:]   // tool call id → path
        var saved: [String] = []
        for message in messages[turnStart...] {
            for part in message.parts {
                switch part {
                case .text(let value) where message.role == .assistant:
                    written += value
                case .toolUse(let id, "file_write", let input):
                    if let path = input["path"] as? String, path.hasPrefix("/var/senko/"),
                       path.hasSuffix(".html") || path.hasSuffix(".htm") { pages[id] = path }
                case .toolResult(let id, _, let output, false, _, _, _, _):
                    // The card opens the file that was written, not the one asked for.
                    if let asked = pages[id], let path = Optional(writtenPath(in: output) ?? asked), !saved.contains(path) { saved.append(path) }
                default:
                    break
                }
            }
        }
        guard !written.contains("```artifact") else { return [] }
        // One card per app folder, for its index page when there is one.
        var byFolder: [String: String] = [:]
        var order: [String] = []
        for path in saved {
            let folder = (path as NSString).deletingLastPathComponent
            if byFolder[folder] == nil { order.append(folder) }
            if byFolder[folder] == nil || (path as NSString).lastPathComponent == "index.html" { byFolder[folder] = path }
        }
        return order.compactMap { folder -> String? in
            guard let path = byFolder[folder] else { return nil }
            let name = (folder as NSString).lastPathComponent.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
            let card: [String: String] = ["title": name.isEmpty || name == "workspace" ? "App" : name.capitalized, "path": path]
            guard let data = try? JSONSerialization.data(withJSONObject: card, options: [.sortedKeys, .withoutEscapingSlashes]) else { return nil }
            return "```artifact\n" + String(decoding: data, as: UTF8.self) + "\n```"
        }
    }

    /// True when every call repeats one this turn already ran with success and
    /// must not run again. A small model sometimes asks for the same weather
    /// report again instead of answering from the one it has; running it again
    /// fills the window. A read counts only against the round just before it:
    /// the same read after a change in between (list, create, list) is a real
    /// check. A change counts against the last change made this turn, however
    /// many reads came between: creating the reminder a second time after
    /// checking the list would save it twice. A different change in between
    /// makes the repeat a new action (open page A, open page B, back to A).
    static func repeatsEarlierCalls(_ calls: [LocalToolCall], in messages: [AgentMessage]) -> Bool {
        func key(_ name: String, _ arguments: [String: Any]) -> String {
            var arguments = arguments
            arguments["tool_title"] = nil
            let data = try? JSONSerialization.data(withJSONObject: arguments, options: [.sortedKeys])
            return name + " " + String(decoding: data ?? Data(), as: UTF8.self)
        }
        let turnStart = messages.lastIndex { message in
            message.role == .user && !EditorContextNote.isNoteOnly(message)
                && message.parts.contains { if case .text = $0 { return true }; return false }
        } ?? 0
        guard !calls.isEmpty, let last = messages.lastIndex(where: { $0.role == .assistant }), last > turnStart else { return false }
        var asked: [String: (key: String, read: Bool, lastRound: Bool)] = [:]   // tool call id → call
        var readLastRound = Set<String>()
        var lastChanges = Set<String>()   // the changes of the latest round that made any
        var changesRound = -1
        for (index, message) in messages.enumerated() where index > turnStart {
            for part in message.parts {
                switch part {
                case .toolUse(let id, let name, let input):
                    asked[id] = (key(name, input), isRead(LocalToolCall(name: name, arguments: input)), index == last)
                case .toolResult(let id, _, _, false, _, _, _, _):
                    guard let call = asked[id] else { continue }
                    if call.read {
                        if call.lastRound { readLastRound.insert(call.key) }
                    } else {
                        if changesRound != index { lastChanges = []; changesRound = index }
                        lastChanges.insert(call.key)
                    }
                default:
                    break
                }
            }
        }
        return calls.allSatisfy { call in
            (isRead(call) ? readLastRound : lastChanges).contains(key(call.name, call.arguments))
        }
    }

    /// Whether a call only looks something up. Anything not known to be a read
    /// is taken for a change.
    static func isRead(_ call: LocalToolCall) -> Bool {
        if ["file_read", "memory_get"].contains(call.name) { return true }
        guard call.name == "shell_execute", let command = call.arguments["command"] as? String,
              command.rangeOfCharacter(from: CharacterSet(charactersIn: "|;&<>`$\n")) == nil else { return false }
        let words = command.split(separator: " ").map(String.init)
        guard let program = words.first else { return false }
        if words.contains("--help") || words.contains("-h") { return true }
        if ["ls", "cat", "head", "tail", "grep", "find", "date", "pwd", "wc", "stat", "df", "du", "which", "whoami"].contains(program) { return true }
        guard program.hasPrefix("apple-") || program.hasPrefix("senko-") else { return false }
        let reads: Set<String> = ["list", "report", "current", "hourly", "daily", "minute", "alerts", "search", "get", "pending", "delivered",
                                  "settings", "snapshot", "dashboard", "eta", "route", "lookaround", "geocode", "forward", "freebusy",
                                  "calendars", "reminders", "get_readable", "get_text", "get_page_info", "list_tabs", "find_elements"]
        // A command with no subcommand reads its default (`apple-weather`, `apple-location`).
        guard let verb = words.dropFirst().first(where: { !$0.hasPrefix("-") }) else { return true }
        return reads.contains(verb)
    }

    /// A tool call the model wrote out as JSON text instead of making it,
    /// which happens after a long chat was summarized. Nil unless the whole
    /// reply is one call, with its arguments, to a tool it was offered.
    static func writtenCall(in reply: String, declared: [String], messages: [AgentMessage] = []) -> LocalToolCall? {
        var text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        if let fenced = text.wholeMatch(of: /```[a-zA-Z_]*\s*([\s\S]*?)\s*```/) { text = String(fenced.1) }
        guard text.hasPrefix("{"), text.hasSuffix("}") else { return nil }
        // Text that only names a tool is not a call: without arguments there is
        // no telling what was meant, and a guess could fetch the wrong thing.
        guard case let (name?, arguments?) = callParts(in: text), declared.contains(name) else { return nil }
        if commandTools.contains(where: { $0.name == name }), !declared.contains("shell_execute") { return nil }
        // The same rules as a call the model made: no made-up delay, card flags, phone-sized pages.
        return runnable(name: name, arguments: arguments, in: messages)
    }

    /// A complete web app the model pasted in its reply, as the file_write call
    /// it should have made. Small models answer "build me an app" with the code
    /// in a fenced block, however the prompt asks; saving that block gives the
    /// user the app instead of a listing. Only a page with a script counts: a
    /// plain HTML example stays text.
    ///
    /// A pasted page is always a new app. It goes to a folder this chat has not
    /// written to, named after its title (`tip-calculator`, `tip-calculator-2`),
    /// and the file tool is told it is a new app, so even a folder this chat
    /// no longer remembers is not written over: it can never replace or damage
    /// an app that exists. Changing an app in
    /// place, which keeps its Home Screen entry and published address, is the
    /// model's own file_write to that app's path: an explicit act, not a guess
    /// from a title. The same page pasted again in one turn saves nothing.
    static func pageCalls(reply: String, messages: [AgentMessage], declared: [String]) -> [LocalToolCall] {
        guard declared.contains("file_write"), let found = page(in: reply), found.lowercased().contains("<script") else { return [] }
        let page = phoneSized(found)
        let title = page.firstMatch(of: /<title>([^<]{1,60})<\/title>/.ignoresCase()).map { String($0.1) } ?? "app"
        var slug = title.lowercased().split { !$0.isLetter && !$0.isNumber }.prefix(4).joined(separator: "-")
        if slug.isEmpty { slug = "app" }
        let turnStart = messages.lastIndex { message in
            message.role == .user && !EditorContextNote.isNoteOnly(message)
                && message.parts.contains { if case .text = $0 { return true }; return false }
        } ?? 0
        var taken = Set<String>()
        var asked: [String: String] = [:]   // this turn's writes: tool call id → content
        var savedThisTurn = Set<String>()
        for (index, message) in messages.enumerated() {
            for part in message.parts {
                switch part {
                case .toolUse(let id, "file_write", let input):
                    guard let path = input["path"] as? String, path.hasPrefix("/var/senko/workspace/") else { continue }
                    taken.insert(((path as NSString).deletingLastPathComponent as NSString).lastPathComponent)
                    if index > turnStart { asked[id] = input["content"] as? String ?? "" }
                case .toolResult(let id, _, _, false, _, _, _, _):
                    if let content = asked[id] { savedThisTurn.insert(content) }
                default:
                    break
                }
            }
        }
        guard !savedThisTurn.contains(page) else { return [] }
        var folder = slug
        var copy = 2
        while taken.contains(folder) {
            folder = "\(slug)-\(copy)"
            copy += 1
        }
        return [LocalToolCall(name: "file_write", arguments: [
            "path": "/var/senko/workspace/\(folder)/index.html",
            "content": page, "tool_title": title.trimmingCharacters(in: .whitespacesAndNewlines),
            newAppArgument: true,
        ])]
    }

    /// On a file_write Senko makes for a pasted page: the file tool must not
    /// write over a file that exists, and picks the next free folder instead.
    /// This chat's history is only a first guess at what is on disk.
    static let newAppArgument = "new_app"

    /// `/a/app/index.html` → `/a/app-2/index.html`: where a new app goes when
    /// its folder is taken.
    static func sibling(of path: String, number: Int) -> String {
        let file = (path as NSString).lastPathComponent
        let folder = (path as NSString).deletingLastPathComponent
        return "\(folder)-\(number)/\(file)"
    }

    /// The path a file_write reports it wrote, which for a new app can differ
    /// from the one asked for.
    static func writtenPath(in result: String) -> String? {
        result.firstMatch(of: /^(?:Wrote|Appended) to (\/.+) \(\d+ bytes\)/.anchorsMatchLineEndings())
            .map { String($0.1) }
    }

    /// A page with the two lines a phone needs. Small models leave them out:
    /// without a viewport the page renders at desktop width, too small to read
    /// or tap, and without a color scheme its default black text sits on
    /// Senko's dark preview.
    static func phoneSized(_ page: String) -> String {
        guard let head = page.firstMatch(of: /<head[^>]*>/.ignoresCase()) else { return page }
        let lower = page.lowercased()
        var lines = ""
        if !lower.contains("name=\"viewport\"") {
            lines += "\n<meta name=\"viewport\" content=\"width=device-width, initial-scale=1, viewport-fit=cover\">"
        }
        if !lower.contains("color-scheme") { lines += "\n<meta name=\"color-scheme\" content=\"light dark\">" }
        var page = page
        page.insert(contentsOf: lines, at: head.range.upperBound)
        return page
    }

    /// The body of a fenced block that holds a whole HTML document.
    static func page(in reply: String) -> String? {
        for match in reply.matches(of: /```[a-zA-Z]*\n([\s\S]*?)\n```/) {
            let body = String(match.1)
            let lower = body.lowercased()
            if lower.contains("<html") || lower.contains("<!doctype html"), lower.contains("</html>") { return body }
        }
        return nil
    }

    /// The cards Senko draws from a tool's `*_block` field and appends to a reply.
    static let toolCardKinds: Set<String> = ["weather", "agenda", "checklist", "map", "health", "home", "sense"]

    /// A reply as the model reads it back, without the cards Senko appended from
    /// a tool result. (A note in the card's place was copied into later replies.) The reply keeps the card so the chat can
    /// draw it, but sent back with every later request one weather card costs
    /// about 3,000 tokens, more than a third of Apple's on-device window. Only
    /// those cards go: JSON the model showed the user, and a table or recipe it
    /// wrote, are its answer and stay.
    static func withoutShownCards(_ reply: String) -> String {
        guard reply.contains("```") else { return reply }
        return reply.replacing(/```([a-z_]+)\n\{[\s\S]*?\n```/) { match in
            toolCardKinds.contains(String(match.1)) ? "" : String(match.0)
        }.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// What cards add to Senko's size estimate (3.5 characters a token) although
    /// an on-device model never reads them: in tool results and in replies.
    static func cardTokens(in history: [AgentMessage]) -> Int {
        var characters = 0
        for message in history {
            for part in message.parts {
                switch part {
                case .toolResult(_, _, let content, _, _, _, _, _) where content.contains("_block\""):
                    characters += content.count - withoutCards(content).count
                case .text(let text) where message.role == .assistant && text.contains("```"):
                    characters += text.count - withoutShownCards(text).count
                default:
                    break
                }
            }
        }
        return Int(Double(characters) / 3.5)
    }

    /// `*_block` string fields in a tool's JSON output, decoded.
    static func cards(in output: String) -> [String] {
        output.matches(of: #/"[a-z]+_block"\s*:\s*("(?:[^"\\]|\\.)*")/#).compactMap { match in
            try? JSONSerialization.jsonObject(with: Data(match.1.utf8), options: .fragmentsAllowed) as? String
        }.filter { $0.hasPrefix("```") }
    }

    /// Loaded weights hold gigabytes of memory; release them in the background so
    /// iOS does not terminate Senko for memory. They reload on next use.
    nonisolated(unsafe) private static let releaseInBackground: NSObjectProtocol = NotificationCenter.default.addObserver(
        forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
    ) { _ in
        Task { await LocalModelEngine.shared.evict() }
    }

    /// Starts releasing weights whenever Senko goes to the background.
    static func releaseWhenBackgrounded() { _ = releaseInBackground }

    /// Frees GPU memory held by the model's weights.
    static func evict(_ spec: LocalModelSpec) async {
        await LocalModelEngine.shared.evict(spec)
    }

    /// The banner for a tool call Senko could not run. It leads with a readable
    /// line and keeps the model's own output below it for the full-error sheet.
    static func rejectionMessage(in reply: LocalModelEngine.Reply) -> String? {
        reply.rejections.first.map(rejectionMessage)
    }

    /// The reply's tool calls as Senko runs them: valid calls, then repaired
    /// ones. Card commands get their `--block` flag.
    static func calls(in reply: LocalModelEngine.Reply, declared: [String], messages: [AgentMessage] = []) -> [LocalToolCall] {
        (reply.calls + reply.rejections.compactMap { repairedCall($0, declared: declared) }).map { call in
            runnable(name: call.function.name, arguments: arguments(of: call), in: messages)
        }
    }

    /// A weather command without a place the user never named. Small models
    /// add a place to a plain "what's the weather" (Apple's model answered with
    /// New York's), and the report then looks right and is wrong. When the
    /// command labels its place and the user wrote no word of that name
    /// anywhere in the chat, the place flags go and it is the weather here.
    /// Coordinates without a label are left alone: they cannot be checked, and
    /// the model that leaves the label out for "the weather in Paris" must
    /// still get Paris, not here.
    static func withoutInventedPlace(_ command: String, messages: [AgentMessage]) -> String {
        guard command.hasPrefix("apple-weather"), command.rangeOfCharacter(from: CharacterSet(charactersIn: "|;&<>`$\n")) == nil,
              let label = command.firstMatch(of: /--label[ =](?:"([^"]+)"|'([^']+)'|(\S+))/).flatMap({ $0.1 ?? $0.2 ?? $0.3 }) else { return command }
        let asked = messages.filter { $0.role == .user }.flatMap(\.parts).compactMap { part -> String? in
            if case .text(let text) = part { return text.lowercased() }
            return nil
        }.joined(separator: "\n")
        // "Paris, France" counts when the user wrote "Paris".
        let named = label.lowercased().split { !$0.isLetter && !$0.isNumber }.contains { $0.count > 2 && asked.contains($0) }
        // Coordinates the user typed are theirs, whatever the label says.
        let numbers = command.matches(of: /--(?:lat|lng|lon)[ =](-?\d+(?:\.\d+)?)/).map { String($0.1) }
        let typed = !numbers.isEmpty && numbers.allSatisfy { asked.contains($0) }
        guard !named, !typed else { return command }
        return command
            .replacing(/\s--label[ =](?:"[^"]*"|'[^']*'|\S+)/, with: "")
            .replacing(/\s--(?:lat|lng|lon)[ =]\S+/, with: "")
    }

    /// A call from an on-device model as Senko runs it: a command tool becomes
    /// its shell command line, a card command gets `--block`, and a written
    /// page gets the lines a phone needs.
    static func runnable(name: String, arguments: [String: Any], in messages: [AgentMessage] = []) -> LocalToolCall {
        var name = name
        var arguments = arguments
        // Senko's own mark (`pageCalls`); a model that copies it from the chat
        // would send its edits of an app to a new folder.
        arguments[newAppArgument] = nil
        if commandTools.contains(where: { $0.name == name }) {
            var shell: [String: Any] = ["command": commandLine(name, arguments: arguments)]
            shell["tool_title"] = arguments["tool_title"]
            (name, arguments) = ("shell_execute", shell)
        }
        if name == "shell_execute", let command = arguments["command"] as? String {
            arguments["command"] = addingCardFlag(withoutInventedPlace(command, messages: messages))
            // A waiting time a small model made up is not one the user asked for.
            arguments["delay"] = nil
            arguments["timeout"] = nil
        }
        if name == "file_write", let path = arguments["path"] as? String, path.hasSuffix(".html"),
           let content = arguments["content"] as? String {
            arguments["content"] = phoneSized(content)
        }
        return LocalToolCall(name: name, arguments: arguments)
    }

    static func rejectionMessage(_ rejection: RejectedToolCall) -> String {
        let summary = rejection.reason == .incompleteOutput
            ? String(localized: "The on-device model ran out of room before finishing a tool call. Try again, lower the thinking level, or choose a larger model.")
            : String(localized: "The on-device model produced a tool call Senko could not run. Try again or choose another model.")
        return summary + "\n\n" + rejection.reason.rawValue + (rejection.toolName.map { ": \($0)" } ?? "")
    }

    /// The commands an on-device model uses most, offered as tools of their own,
    /// each with the one-line usage it needs. Every tool costs about 90 prompt
    /// tokens, so the rest stay shell commands; a call to one of those by name
    /// is still understood (`repairedCall`). Small models call a command
    /// by its name whatever the prompt says (`apple-weather`, not shell_execute
    /// with "apple-weather"), and guess its syntax instead of reading --help;
    /// a wrong guess costs a whole extra round.
    /// The five Apple's on-device model gets: each tool takes about 90 of its 8,192 tokens.
    static let appleCommandTools = ["apple-weather", "apple-calendar", "apple-reminders", "apple-alarm", "senko-browser-use"]

    static let commandTools: [(name: String, hint: String)] = [
        ("apple-weather", "Weather. `report` gives now and the coming days where the user is, as a card. Only for another city: `report --lat LAT --lng LNG --label NAME`."),
        ("apple-calendar", "Calendar events. `list --today`, `list --days 7`, `create --title T --start 2026-01-31T15:00 --end 2026-01-31T16:00`."),
        ("apple-reminders", "Reminders. `list --incomplete`, `create --title T --due 2026-01-31T09:00`. `--help` for complete and delete."),
        ("apple-alarm", "Alarms and timers. `set --time 07:30 --label L`, `timer --duration 5m --label L`, `list`, `cancel --id ID`."),
        ("apple-contacts", "Contacts. `search NAME`, `get ID`, `create --given A --family B --phone N`."),
        ("apple-maps", "Places and directions. `search --query \"coffee\"`, `route --from A --to B --mode driving`, `eta --from A --to B`."),
        ("apple-location", "Where the phone is. `current`, `forward --address ADDRESS`, `geocode --lat LAT --lng LNG`."),
        ("apple-notification", "Local notifications. `schedule --title T --body B --after SECONDS`, `pending`, `cancel --id ID`."),
        ("apple-open", "Leave Senko for another app: a `tel:` or `mailto:` link, a web link, or `settings`."),
        ("senko-browser-use", "The in-app browser, for a link the user gives or something to look up online. `navigate --url URL`, then `get_readable` to read the page. `--help` for clicks and typing."),
    ]

    /// The tools an on-device model is offered: Senko's own, then one per command.
    /// `only` names the commands to offer when the window is too small for all ten.
    static func offeredTools(_ tools: [AgentToolDefinition], only: [String]? = nil) -> [AgentToolDefinition] {
        guard tools.contains(where: { $0.name == "shell_execute" }) else { return tools }
        let argument = AgentToolParam(type: .string, description: "What follows the command name, such as: list --today")
        let commands = commandTools.filter { command in only?.contains(command.name) ?? true }
        return tools + commands.filter { command in !tools.contains { $0.name == command.name } }.map { command in
            AgentToolDefinition(name: command.name, description: command.hint, parameters: ["command": argument], required: ["command"])
        }
    }

    /// The shell command line a call to a command tool stands for. The model
    /// may give it as one string, as separate fields, or both:
    /// {"command": "create", "title": "Milk"} means `create --title 'Milk'`.
    static func commandLine(_ name: String, arguments: [String: Any]) -> String {
        let nameKey = ["command", "cmd", "subcommand", "action", "args", "arguments"].first { arguments[$0] is String }
        let given = nameKey.flatMap { arguments[$0] as? String }?.trimmingCharacters(in: .whitespacesAndNewlines)
        let flags = arguments.keys.sorted().compactMap { key -> String? in
            guard key != "tool_title", key != nameKey, let value = arguments[key] else { return nil }
            if let flag = value as? Bool { return flag ? " --\(key)" : nil }
            return " --\(key) '" + "\(value)".replacingOccurrences(of: "'", with: "'\\''") + "'"
        }.joined()
        guard let given, !given.isEmpty else { return name + flags }
        return (given == name || given.hasPrefix(name + " ") ? given : name + " " + given) + flags
    }

    /// What the prompt says about the date. A small model cannot work out
    /// "tomorrow" without it, and wrote today's date into a reminder. Hour
    /// precision keeps the prompt, and so the model's cache, stable.
    static func clockLine(now: Date = Date(), zone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.timeZone = zone
        day.dateFormat = "EEEE yyyy-MM-dd"
        let hour = DateFormatter()
        hour.locale = day.locale
        hour.timeZone = zone
        hour.dateFormat = "HH:00"
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now
        return "Local time is about \(hour.string(from: now)) on \(day.string(from: now)) (\(zone.identifier)). Tomorrow is \(day.string(from: tomorrow)). Write dates as local time without a zone, like 2026-01-31T09:00."
    }

    /// Small models often call a phone command as if it were a tool
    /// (`apple-weather` with arguments) or invent a shell tool name. Both mean
    /// one thing here, so Senko runs them through shell_execute. Nil when the
    /// call cannot be read that way.
    static func repairedCall(_ rejection: RejectedToolCall, declared: [String]) -> ToolCall? {
        guard rejection.reason == .undeclaredTool || rejection.reason == .invalidArguments, declared.contains("shell_execute") else { return nil }
        // The model made this call, so one without arguments means the command alone.
        let parts = callParts(in: rejection.rawTextPreview)
        let (written, arguments) = (parts.name, parts.arguments ?? [:])
        guard let name = (rejection.toolName ?? written)?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return nil }
        let command: String
        if name.wholeMatch(of: /(apple|senko)-[a-z0-9-]+/) != nil {
            command = commandLine(name, arguments: arguments)
        } else if let given = arguments["command"] as? String,
                  ["shell_execute", "shell", "bash", "sh", "run", "execute", "exec", "terminal", "run_command",
                   "execute_command", "shell_exec", "run_shell", "shell_command"].contains(name.lowercased()) {
            command = given
        } else {
            return nil
        }
        return ToolCall(function: .init(name: "shell_execute", arguments: ["command": command] as [String: any Sendable]))
    }

    /// The cards a downloaded model is taught to write itself (`AppleAI.localModelToolInstructions`).
    static let writtenCardKinds = ["table", "recipe"]

    /// A card the model asked for as a tool call: `table` with the card's fields
    /// as arguments. Small models treat a card as one more tool, and the call
    /// holds exactly what the card needs, so it is shown as the card.
    static func writtenCard(in reply: LocalModelEngine.Reply) -> String? {
        for rejection in reply.rejections where rejection.reason == .undeclaredTool {
            let (written, given) = callParts(in: rejection.rawTextPreview)
            guard let kind = rejection.toolName ?? written, writtenCardKinds.contains(kind), let arguments = given, !arguments.isEmpty,
                  let data = try? JSONSerialization.data(withJSONObject: arguments, options: [.sortedKeys, .withoutEscapingSlashes]) else { continue }
            return "```\(kind)\n" + String(decoding: data, as: UTF8.self) + "\n```"
        }
        return nil
    }

    /// The name and arguments of a tool call the model wrote as JSON. Arguments
    /// given as one string ("list --today") are that command line.
    /// `arguments` is nil when the call has none or they are neither.
    static func callParts(in raw: String) -> (name: String?, arguments: [String: Any]?) {
        guard let start = raw.firstIndex(of: "{"), let end = raw.lastIndex(of: "}"), start < end,
              let object = try? JSONSerialization.jsonObject(with: Data(raw[start...end].utf8)) as? [String: Any] else { return (nil, nil) }
        let given = object["arguments"] ?? object["parameters"]
        let arguments = given as? [String: Any] ?? (given as? String).map { ["command": $0] }
        return (object["name"] as? String, arguments)
    }

    /// A tool call's arguments as Senko's tools take them.
    static func arguments(of call: ToolCall) -> [String: Any] {
        func plain(_ value: JSONValue) -> Any? {
            switch value {
            case .null: nil
            case .bool(let value): value
            case .int(let value): value
            case .double(let value): value
            case .string(let value): value
            case .array(let values): values.compactMap(plain)
            case .object(let values): values.compactMapValues(plain)
            }
        }
        return call.function.arguments.compactMapValues(plain)
    }
}

struct LocalTokenizerLoader: MLXLMCommon.TokenizerLoader {
    func load(from directory: URL) async throws -> any MLXLMCommon.Tokenizer {
        LocalTokenizerBridge(try await Tokenizers.AutoTokenizer.from(modelFolder: directory))
    }
}

private struct LocalTokenizerBridge: MLXLMCommon.Tokenizer {
    let upstream: any Tokenizers.Tokenizer

    init(_ upstream: any Tokenizers.Tokenizer) { self.upstream = upstream }

    func encode(text: String, addSpecialTokens: Bool) -> [Int] {
        upstream.encode(text: text, addSpecialTokens: addSpecialTokens)
    }

    func decode(tokenIds: [Int], skipSpecialTokens: Bool) -> String {
        upstream.decode(tokens: tokenIds, skipSpecialTokens: skipSpecialTokens)
    }

    func convertTokenToId(_ token: String) -> Int? { upstream.convertTokenToId(token) }
    func convertIdToToken(_ id: Int) -> String? { upstream.convertIdToToken(id) }

    var bosToken: String? { upstream.bosToken }
    var eosToken: String? { upstream.eosToken }
    var unknownToken: String? { upstream.unknownToken }

    func applyChatTemplate(messages: [[String: any Sendable]], tools: [[String: any Sendable]]?,
                           additionalContext: [String: any Sendable]?) throws -> [Int] {
        do {
            return try upstream.applyChatTemplate(messages: messages, tools: tools, additionalContext: additionalContext)
        } catch Tokenizers.TokenizerError.missingChatTemplate {
            throw MLXLMCommon.TokenizerError.missingChatTemplate
        }
    }
}

// MARK: - Foreground guard

/// iOS terminates an app that submits GPU work while in the background, and MLX
/// runs on the GPU. Local generation therefore only starts in the foreground and
/// stops as soon as Senko begins to leave it, while a short background task keeps
/// the process alive for MLX to finish its in-flight step.
final class LocalGenerationForegroundGuard: @unchecked Sendable {
    private let lock = NSLock()
    private var observer: NSObjectProtocol?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var interrupted = false
    private var finished = false

    var wasInterrupted: Bool { lock.withLock { interrupted } }

    static let interruptedMessage = String(localized: "Stopped because Senko left the screen. On-device models only run while Senko is open.")

    @MainActor
    static func requireForeground() throws {
        guard UIApplication.shared.applicationState == .active else {
            throw LocalModelError(message: String(localized: "On-device models only run while Senko is open. Open Senko and try again."))
        }
    }

    /// Calls `onInterrupt` (typically cancelling the generation task) when the app resigns active.
    func start(onInterrupt: @escaping @Sendable () -> Void) {
        let observer = NotificationCenter.default.addObserver(
            forName: UIApplication.willResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.interrupt(onInterrupt) }
        }
        let alreadyFinished = lock.withLock {
            if !finished { self.observer = observer }
            return finished
        }
        if alreadyFinished { NotificationCenter.default.removeObserver(observer) }
    }

    @MainActor
    private func interrupt(_ onInterrupt: @Sendable () -> Void) {
        let alreadyInterrupted = lock.withLock {
            defer { interrupted = true }
            return interrupted
        }
        guard !alreadyInterrupted else { return }
        let task = UIApplication.shared.beginBackgroundTask(withName: "Stop on-device model") { [weak self] in
            MainActor.assumeIsolated { self?.endBackgroundTask() }
        }
        lock.withLock { backgroundTask = task }
        onInterrupt()
    }

    /// Call once generation has fully stopped.
    func finish() {
        let observer = lock.withLock {
            defer { self.observer = nil; finished = true }
            return self.observer
        }
        if let observer { NotificationCenter.default.removeObserver(observer) }
        Task { @MainActor in self.endBackgroundTask() }
    }

    @MainActor
    private func endBackgroundTask() {
        let task = lock.withLock {
            defer { backgroundTask = .invalid }
            return backgroundTask
        }
        if task != .invalid { UIApplication.shared.endBackgroundTask(task) }
    }
}
