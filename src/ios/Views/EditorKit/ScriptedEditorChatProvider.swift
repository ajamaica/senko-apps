import Foundation

#if DEBUG
/// The scripted chat model the editors' Ask Senko panels run on in UI tests and screenshots (`-slidesAskFake`,
/// `-sheetsAskFake`, `-imagesAskFake`, `-videosAskFake`). Each app gives its turns (`ScriptedEditorTurns`): `script` gets
/// the conversation so far and returns the next turn's events, which play paced by `delay` and stop on cancel. No
/// network. It is set on the chat's view model only (`entryOverride`), never added to the provider config.
final class ScriptedEditorChatProvider: AgentProvider, @unchecked Sendable {
    typealias Script = @Sendable ([AgentMessage]) -> [AgentStreamEvent]

    let name: String
    let model: LLMModel
    var defaultMaxTokens: Int { 4096 }
    var sendsDataToThirdParty: Bool { false }
    private let delay: Duration
    private let script: Script

    init(name: String, model: LLMModel, delay: Duration = .milliseconds(250), script: @escaping Script) {
        self.name = name
        self.model = model
        self.delay = delay
        self.script = script
    }

    func streamAgentMessageClamped(messages: [AgentMessage], systemPrompt: String?, tools: [AgentToolDefinition],
                                   maxTokens: Int, thinkingLevel: ThinkingLevel) async throws
        -> AsyncThrowingStream<AgentStreamEvent, Error> {
        let events = script(messages)
        let delay = delay
        return AsyncThrowingStream { continuation in
            let task = Task {
                for event in events {
                    try? await Task.sleep(for: delay)
                    if Task.isCancelled { break }
                    continuation.yield(event)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// The model entry for `app` ("slides": `slides-scripted-entry`, shown as "<displayName> (scripted)").
    static func entry(_ app: String, displayName: String) -> ModelEntry {
        ModelEntry(uuid: "\(app)-scripted-entry", providerInstanceId: "\(app)-scripted",
                   model: LLMModel(id: "\(app)-scripted", displayName: "\(displayName) (scripted)", // l10n-ok: a test model's name
                                   provider: ProviderType.apple.rawValue))
    }

    /// An editor panel's chat for a `-<app>AskFake` `mode`: `NOMODEL` is a chat with no model set up; any other mode plays
    /// `script` on the scripted model. Neither asks a model for a title.
    @MainActor
    static func loadVM(mode: String, app: String, displayName: String, delay: Duration = .milliseconds(250),
                       script: @escaping Script) -> (DocumentRef) async -> AIChatViewModel {
        { ref in
            let vm = await ViewModelCache.shared.vm(for: ref)
            // No title request to a model that isn't there.
            vm.titleGenAttempts = 3
            if mode == "NOMODEL" {
                vm.forcesNoModel = true
                return vm
            }
            let name = "\(displayName) (scripted)" // l10n-ok: a test model's name
            vm.entryOverride = entry(app, displayName: displayName)
            vm.agentProviderOverride = { ScriptedEditorChatProvider(name: name, model: $0.model, delay: delay, script: script) }
            return vm
        }
    }

    /// The `-<flag>` launch argument's value, if given.
    static func launchValue(_ flag: String) -> String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }
}

/// Each editor's scripted turns, as their old UI-test runners gave them (the apps add theirs in their Ask launch files),
/// and the pieces they share.
enum ScriptedEditorTurns {
    /// The newest user turn that isn't the context note alone.
    static func newestTurn(_ messages: [AgentMessage]) -> AgentMessage? {
        messages.last { $0.role == .user && !EditorContextNote.isNoteOnly($0) }
    }

    /// The tool-result ids the newest user turn carries.
    static func resultIDs(_ messages: [AgentMessage]) -> [String] {
        newestTurn(messages)?.parts.compactMap { part in
            if case .toolResult(let id, _, _, _, _, _, _, _) = part { return id } else { return nil }
        } ?? []
    }

    /// Whether the newest user turn carries a tool result (the call was answered).
    static func answered(_ messages: [AgentMessage]) -> Bool { !resultIDs(messages).isEmpty }

    /// The latest context note's text (with its wrapper), if any.
    static func latestNote(_ messages: [AgentMessage]) -> String? {
        messages.flatMap(\.parts).compactMap { part -> String? in
            if case .text(let text) = part, text.contains(EditorContextNote.open) { return text }
            return nil
        }.last
    }

    /// A tool call to `name` with `args`, its id starting with `prefix`.
    static func call(_ name: String, _ args: [String: Any], idPrefix prefix: String) -> [AgentStreamEvent] {
        let json = (try? JSONSerialization.data(withJSONObject: args, options: [.sortedKeys]))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        let id = prefix + UUID().uuidString.prefix(8)
        return [.contentBlockStart(.toolUse(id: id, name: name)),
                .toolInputDelta(name: name, accumulated: json),
                .toolCallComplete(id: id, name: name, args: args, metadata: nil),
                .done(stopReason: .toolUse)]
    }

    /// A text answer streamed in `words`, ending the turn.
    static func say(_ words: [String]) -> [AgentStreamEvent] {
        [.contentBlockStart(.text)] + words.map { .textDelta($0) } + [.done(stopReason: .endTurn)]
    }
}
#endif
