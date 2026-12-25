import Foundation
import UniformTypeIdentifiers

/// A `@senko` request run by the app's own chat engine, on this phone: Senko's own model only, the person's tools
/// with a question before every use, and nothing of the run kept in their chats.
@MainActor final class PeopleChatSenkoEngine: PeopleChatSenkoRunning {
    private static let managedGroup = "senko-managed-default"

    func answer(request: String, context: String, progress: @escaping @MainActor (PeopleChatSenkoLive) -> Void) async -> PeopleChatSenkoOutcome {
        let model = ViewModelCache.shared.createDraft()
        let host = Host(context: context)
        model.suppressGeneralCompletionNotification = true
        // Embedded: no Live Activity, no notification, and the run is not the app's chat in front.
        model.attach(host, mode: .embedded)
        let session = await model.ensureSessionReturningId()
        let outcome = await run(model, session: session, request: request, progress: progress)
        // The run leaves no chat behind in the person's History.
        await Self.forget(model, session: session)
        withExtendedLifetime(host) {}
        return outcome
    }

    private func run(_ model: AIChatViewModel, session: String, request: String,
                     progress: @escaping @MainActor (PeopleChatSenkoLive) -> Void) async -> PeopleChatSenkoOutcome {
        guard bindSenkoModel(session), model.resolveCurrentEntry()?.providerInstanceId == SenkoManaged.instanceID else {
            return .unavailable
        }
        // The answer goes to other people: what Senko remembers about this person stays out of it.
        await ChatStore.shared.setMemoryEnabled(sessionId: session, enabled: false)
        model.memoryEnabled = false
        model.toolApproval = { name, arguments in await Self.allow(name, arguments) }
        let watch = Watch()
        let allowance = Task { @MainActor in
            for await _ in NotificationCenter.default.notifications(named: .senkoAllowanceReached).map({ _ in true }) {
                watch.allowanceReached = true
            }
        }
        model.inputText = request
        model.send()
        // What Senko does on the way, for this person only.
        let steps = Self.report(model, to: progress)
        await withTaskCancellationHandler {
            await IntentExecutionSupport.wait(model)
        } onCancel: {
            Task { @MainActor in model.cancel() }
        }
        steps.cancel()
        // The allowance notice is posted a turn of the main queue after the request fails.
        try? await Task.sleep(for: .milliseconds(150))
        allowance.cancel()
        if watch.allowanceReached { return .allowance }
        guard !Task.isCancelled, model.errorMessage == nil,
              let reply = model.messages.last(where: { $0.role == .assistant && !$0.isInternalBridge }),
              reply.error == nil else { return .failed }
        let text = reply.blocks.filter { $0.kind == .text }.map(\.content).joined(separator: "\n")
        // Before the run's chat is deleted: the answer's pictures and files are copied aside, if the person agrees.
        let files = await Self.share(text, session: session)
        let words = PeopleChatSenko.withoutReferences(text, shared: Set(files.map(\.address)))
        var shared = PeopleChatSenko.shareable(words, cards: PeopleChatSenko.knownCards)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Only files: the message still needs words.
        if shared.isEmpty { shared = files.map(\.file.name).joined(separator: ", ") }
        return shared.isEmpty ? .failed : .answer(shared, files: files.map(\.file))
    }

    private final class Watch { var allowanceReached = false }

    /// Hands `progress` the run's reply (its thinking, tool rows and words) as soon as there is one, and again if the
    /// run starts another, until cancelled. The reply draws its own changes.
    private static func report(_ model: AIChatViewModel, to progress: @escaping @MainActor (PeopleChatSenkoLive) -> Void) -> Task<Void, Never> {
        Task { @MainActor in
            var told: ChatMessage?
            while !Task.isCancelled {
                if let reply = model.messages.last(where: { $0.role == .assistant }), reply !== told {
                    told = reply
                    progress(PeopleChatSenkoLive(reply: reply, model: model))
                }
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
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

    /// The pictures and files the answer points at, with the address it used for each: found on this phone, shown to
    /// the person by name, and copied aside only when they agree. A file that is missing, empty or too large is left
    /// out.
    private static func share(_ answer: String, session: String) async -> [(address: String, file: PeopleChatSenkoFile)] {
        var found: [(address: String, url: URL)] = []
        for reference in PeopleChatSenko.references(in: answer) where found.count < PeopleChatSenko.maxFiles {
            guard let link = URL(string: reference.url), let url = resolveSenkoFileURL(url: link, sessionID: session),
                  let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                  values.isRegularFile == true, let size = values.fileSize,
                  size > 0, size <= PeopleChatSenko.maxFileBytes else { continue }
            found.append((reference.url, url))
        }
        guard !found.isEmpty else { return [] }
        let card = ActionConfirmation(
            title: AppLocalized("Share with the group chat?"), app: AppLocalized("Group chat"),
            subject: found.map(\.url.lastPathComponent).joined(separator: ", "),
            detail: AppLocalized("Everyone in the chat will be able to open them."), icon: "person.2", code: nil)
        guard await OffloadPermissionManager.shared.confirm(card) == .allowed else { return [] }
        let outbox = FileManager.default.temporaryDirectory.appendingPathComponent("people-chat-outbox/\(UUID().uuidString)")
        var copied: [(address: String, file: PeopleChatSenkoFile)] = []
        for (index, item) in found.enumerated() {
            let folder = outbox.appendingPathComponent(String(index))
            let copy = folder.appendingPathComponent(item.url.lastPathComponent)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: item.url, to: copy)
            } catch { continue }
            let mime = UTType(filenameExtension: item.url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            copied.append((item.address, PeopleChatSenkoFile(name: item.url.lastPathComponent, mime: mime, url: copy)))
        }
        return copied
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

extension PeopleChatSenko {
    /// Every card language this app draws.
    static var knownCards: Set<String> { Set(RichBlockRegistry.renderers.map { $0.language }) }
}
