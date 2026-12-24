import Foundation

/// A `@senko` request run by the app's own chat engine, on this phone: Senko's own model only, the person's tools
/// with a question before every use, and nothing of the run kept in their chats.
@MainActor final class PeopleChatSenkoEngine: PeopleChatSenkoRunning {
    private static let managedGroup = "senko-managed-default"

    func answer(request: String, context: String) async -> PeopleChatSenkoOutcome {
        let model = ViewModelCache.shared.createDraft()
        let host = Host(context: context)
        model.suppressGeneralCompletionNotification = true
        // Embedded: no Live Activity, no notification, and the run is not the app's chat in front.
        model.attach(host, mode: .embedded)
        let session = await model.ensureSessionReturningId()
        defer { Task { await Self.forget(model, session: session) } }
        guard bindSenkoModel(session), model.resolveCurrentEntry()?.providerInstanceId == SenkoManaged.instanceID else {
            return .unavailable
        }
        // The answer goes to other people: what Senko remembers about this person stays out of it.
        await ChatStore.shared.setMemoryEnabled(sessionId: session, enabled: false)
        model.memoryEnabled = false
        model.toolApproval = { name, arguments in await Self.allow(name, arguments) }
        var allowanceReached = false
        let watch = Task { @MainActor in
            for await _ in NotificationCenter.default.notifications(named: .senkoAllowanceReached).map({ _ in true }) {
                allowanceReached = true
            }
        }
        defer { watch.cancel() }
        model.inputText = request
        model.send()
        await withTaskCancellationHandler {
            await IntentExecutionSupport.wait(model)
        } onCancel: {
            Task { @MainActor in model.cancel() }
        }
        // The allowance notice is posted a turn of the main queue after the request fails.
        try? await Task.sleep(for: .milliseconds(150))
        if allowanceReached { return .allowance }
        guard !Task.isCancelled, model.errorMessage == nil,
              let reply = model.messages.last(where: { $0.role == .assistant && !$0.isInternalBridge }),
              reply.error == nil else { return .failed }
        let text = reply.blocks.filter { $0.kind == .text }.map(\.content).joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? .failed : .answer(text)
    }

    /// Binds the run to Senko's own model, whatever the person chose for their chats.
    private func bindSenkoModel(_ session: String) -> Bool {
        let store = ProviderConfigStore.shared
        guard let group = store.group(for: Self.managedGroup),
              let entry = ModelGroupRouter.resolve(group: group, sessionId: session, store: store),
              store.entry(for: entry)?.providerInstanceId == SenkoManaged.instanceID else { return false }
        store.setBinding(SessionModelBinding(sessionId: session,
                                             primarySource: .group(groupId: group.id, resolvedEntryId: entry)), for: session)
        return true
    }

    /// Asks before one tool call. Saved choices do not count here.
    private static func allow(_ tool: String, _ arguments: [String: Any]) async -> Bool {
        // The one command that would run another model: a group chat's Senko is Senko's own model only.
        if tool == "shell_execute", (arguments["command"] as? String)?.contains("senko-model-use") == true { return false }
        let summary = PeopleChatSenko.summary(tool: tool, arguments: arguments)
        let card = ActionConfirmation(
            title: AppLocalized("Allow Senko to do this for the group chat?"), app: AppLocalized("Group chat"),
            subject: summary.subject,
            detail: AppLocalized("Senko uses your things only when you allow it. Its answer is posted to everyone in the chat."),
            icon: "person.2", code: summary.code)
        return await OffloadPermissionManager.shared.confirm(card) == .allowed
    }

    /// The run leaves no chat behind in the person's History.
    private static func forget(_ model: AIChatViewModel, session: String) async {
        model.toolApproval = nil
        model.detach()
        ViewModelCache.shared.remove(sessionId: session)
        ProviderConfigStore.shared.removeBinding(for: session)
        await ChatStore.shared.deleteSession(session)
    }

    /// The engine's side of the run: no tools of its own, the group's recent messages with every request.
    private final class Host: ChatEditorHost {
        let documentRef = DocumentRef(kind: "group-chat", id: UUID().uuidString, name: "Group chat")
        let tools: [AgentToolDefinition] = []
        let promptSection = PeopleChatSenko.promptSection
        private let context: String

        init(context: String) { self.context = context }

        var runsToolsOneAtATime: Bool { true }
        func contextNote() async -> String { PeopleChatSenko.contextNote(context) }
        func handle(name: String, argumentsJSON: String) async -> EditorHostToolResult {
            EditorHostToolResult(text: "Unknown tool.", success: false)
        }
        func beginMessage() {}
        func endMessage(_ outcome: EditorMessageOutcome) {}
    }
}
