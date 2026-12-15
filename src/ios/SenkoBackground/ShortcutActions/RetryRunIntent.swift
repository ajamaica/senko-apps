import AppIntents
import Combine
import Foundation
import UniformTypeIdentifiers

struct RetryRunIntent: AppIntent {
    static var title: LocalizedStringResource = "Retry Run"
    static var description = IntentDescription("Re-runs the AI agent from a specific user message in a session. Presents a list of user messages to choose from, then retries from that point.")
    static var openAppWhenRun = false
    @Parameter(title: "Session") var session: SessionEntity
    @Parameter(title: "Message") var message: UserMessageEntity?
    @Parameter(title: "Attachments", description: "Images, videos, or files to replace existing attachments. Accepts output from previous Shortcuts actions. If empty, keeps original attachments.", supportedContentTypes: [.image, .movie, .data], inputConnectionBehavior: .connectToPreviousIntentResult) var files: [IntentFile]?
    @Parameter(title: "Wait for Result", description: "When enabled, waits for the AI to finish and returns the full response for use in subsequent actions.", default: false) var waitForResult: Bool
    @Parameter(title: "Send Notifications", description: "When enabled, posts a system notification when the task starts and again when it finishes. Turn this off for automations that run silently. The app's global task-notification setting still applies.", default: true) var sendCompletionNotification: Bool
    static var parameterSummary: some ParameterSummary {
        Summary("Retry \(\.$session) from \(\.$message)") {
            \.$files
            \.$waitForResult
            \.$sendCompletionNotification
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<SendPromptResult> & ProvidesDialog {
        try IntentLockGate.admit(fileCount: files?.count ?? 0)
        let keepAlive = BackgroundKeepAliveManager.shared
        keepAlive.setup()
        let eager = keepAlive.armEagerlyForShortcut(sessionId: session.id, caller: "RetryRunIntent")
        ShortcutRunTracker.logPerformEntry(intent: "RetryRunIntent", sessionId: session.id,
            eagerKeepAliveArmed: eager.armed, eagerKeepAliveSkippedReason: eager.skipReason)
        let record = ShortcutRunTracker.markPending(intent: "RetryRunIntent", sessionId: session.id,
            eagerKeepAliveArmed: eager.armed, eagerKeepAliveSkippedReason: eager.skipReason)
        let (vm, created) = ViewModelCache.shared.getOrCreate(for: session.id)
        vm.suppressGeneralCompletionNotification = true
        if created { await vm.loadSession() }
        await waitUntilFinished(vm)
        // The transcript loader presents user bubbles here; tool-result carriers
        // are folded into assistant messages before they reach this collection.
        let messages = vm.messages.filter { $0.role == .user }
        guard !messages.isEmpty else {
            ShortcutRunTracker.markCompleted(recordId: record, reason: "earlyReturn.noUserMessages")
            if eager.armed { SessionActivityTracker.shared.setInactive(session.id, source: "RetryRunIntent.noUserMessages") }
            return .result(value: SendPromptResult(sessionId: session.id, modelName: "N/A", status: "Error", isNewSession: false),
                           dialog: IntentDialog(stringLiteral: AppLocalized("No user messages found in this session.")))
        }
        let choices = messages.enumerated().map { offset, row in
            UserMessageEntity(id: "\(session.id):\(offset)", sessionId: session.id,
                preview: UserMessageEntity.previewText(row.content), index: offset + 1, sessionTitle: session.displayName)
        }
        let choice: UserMessageEntity
        if let message { choice = message }
        else if choices.count == 1 { choice = choices[0] }
        else { choice = try await $message.requestDisambiguation(among: choices, dialog: "Which message do you want to retry from?") }
        let index = messages.indices.contains(choice.index - 1) ? choice.index - 1 : messages.count - 1
        let selected = messages[index]
        var replacements: [InputAttachment]?
        if let files, !files.isEmpty {
            let existingCount = vm.attachments.count
            for file in files { vm.addDataAttachment(data: file.data, fileName: SendPromptIntent.resolvedFileName(for: file)) }
            replacements = Array(vm.attachments.dropFirst(existingCount))
            vm.attachments.removeSubrange(existingCount...)
        }
        vm.retryFromMessage(selected.id, replacementAttachments: replacements)
        let sid = vm.sessionId ?? session.id
        let model = modelName(vm, sessionID: sid)
        if sendCompletionNotification {
            let prompt = selected.content
            let preview = String(prompt.prefix(50)) + (prompt.count > 50 ? "…" : "")
            ShortcutNotification.post(id: "shortcut-retry-\(sid)", title: AppLocalized("Senko: Retrying"), body: "\(model): \(preview)", sessionId: sid)
        }
        if waitForResult {
            await waitUntilFinished(vm)
            ShortcutRunTracker.markCompleted(recordId: record, reason: "waitForResult.done")
            let response = SendPromptIntent.extractResponseText(from: vm)
            notifyDone(sessionID: sid, model: model, response: response)
            return .result(value: SendPromptResult(sessionId: sid, modelName: model, status: "Completed", isNewSession: false,
                prompt: selected.content, responseText: response), dialog: IntentDialog(stringLiteral: String(response.prefix(500))))
        }
        Task { @MainActor in
            await waitUntilFinished(vm)
            ShortcutRunTracker.markCompleted(recordId: record, reason: "async.done")
            notifyDone(sessionID: sid, model: model, response: SendPromptIntent.extractResponseText(from: vm))
        }
        let preview = String(selected.content.prefix(80)) + (selected.content.count > 80 ? "…" : "")
        return .result(value: SendPromptResult(sessionId: sid, modelName: model, status: "Retrying", isNewSession: false,
            prompt: selected.content), dialog: IntentDialog(stringLiteral: AppLocalized("Retrying from message: \(preview)")))
    }

    @MainActor private func waitUntilFinished(_ vm: AIChatViewModel) async {
        guard vm.isProcessing else { return }
        for await processing in vm.$isProcessing.values { if !processing { break } }
    }

    @MainActor private func modelName(_ vm: AIChatViewModel, sessionID: String) -> String {
        let store = ProviderConfigStore.shared
        guard let binding = store.binding(for: sessionID) else { return vm.selectedModel.displayName }
        let reference: String
        switch binding.primarySource {
        case .group(_, let resolved): reference = resolved
        case .directEntry(let id, let key): reference = key ?? id
        }
        return store.entry(for: reference)?.model.displayName ?? vm.selectedModel.displayName
    }

    @MainActor private func notifyDone(sessionID: String, model: String, response: String) {
        guard sendCompletionNotification else { return }
        ShortcutNotification.post(id: "shortcut-retry-done-\(sessionID)", title: AppLocalized("Senko: Retry Done"),
            body: "\(model): \(String(response.prefix(200)))", sessionId: sessionID)
    }
}
