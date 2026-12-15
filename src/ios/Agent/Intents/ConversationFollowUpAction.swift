import AppIntents
import Foundation
import Combine
import SwiftUI
import UniformTypeIdentifiers

struct FollowUpSessionIntent: AppIntent {
    static var title: LocalizedStringResource = "Follow Up Session"
    static var description = IntentDescription("Sends a follow-up prompt to an existing Senko session, continuing the conversation with the AI agent.")
    static var openAppWhenRun = false
    @Parameter(title: "Session") var session: SessionEntity
    @Parameter(title: "Prompt") var prompt: String
    @Parameter(title: "Attachments", description: "Images, videos, or files to attach to the prompt. Accepts output from previous Shortcuts actions (e.g. filtered photos or documents).", supportedContentTypes: [.image, .movie, .data], inputConnectionBehavior: .connectToPreviousIntentResult) var files: [IntentFile]?
    @Parameter(title: "Wait for Result", description: "When enabled, waits for the AI to finish and returns the full response for use in subsequent actions.", default: false) var waitForResult: Bool
    @Parameter(title: "Send Notifications", description: "When enabled, posts a system notification when the task starts and again when it finishes. Turn this off for automations that run silently. The app's global task-notification setting still applies.", default: true) var sendCompletionNotification: Bool
    static var parameterSummary: some ParameterSummary {
        Summary("Send \(\.$prompt) to \(\.$session)") {
            \.$files
            \.$waitForResult
            \.$sendCompletionNotification
        }
    }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<SendPromptResult> & ProvidesDialog {
        try IntentLockGate.admit(fileCount: files?.count ?? 0)
        let sid = session.id
        let service = BackgroundKeepAliveManager.shared
        service.setup()
        let activation = service.armEagerlyForShortcut(sessionId: sid, caller: "FollowUpSessionIntent")
        let record = IntentExecutionSupport.begin("FollowUpSessionIntent", session: sid, activation: activation)
        let (vm, created) = ViewModelCache.shared.getOrCreate(for: sid)
        vm.suppressGeneralCompletionNotification = true
        if created { await vm.loadSession() }
        await IntentExecutionSupport.wait(vm)
        IntentExecutionSupport.attach(files, to: vm)
        vm.inputText = prompt
        vm.pendingTurnSourceNote = SendPromptIntent.shortcutSourceNote
        vm.send()
        vm.pendingTurnSourceNote = nil
        let modelName = IntentExecutionSupport.modelName(vm, session: sid)
        if sendCompletionNotification {
            let preview = String(prompt.prefix(50)) + (prompt.count > 50 ? "…" : "")
            ShortcutNotification.post(id: "shortcut-followup-" + sid, title: AppLocalized("Senko: Follow-up Sent"),
                body: "\(modelName): \(preview)", sessionId: sid)
        }
        func completed(_ response: String) {
            guard sendCompletionNotification else { return }
            ShortcutNotification.post(id: "shortcut-followup-done-" + sid, title: AppLocalized("Senko: Follow-up Done"),
                body: "\(modelName): \(String(response.prefix(200)))", sessionId: sid)
        }
        if waitForResult {
            await IntentExecutionSupport.wait(vm)
            ShortcutRunTracker.markCompleted(recordId: record, reason: "waitForResult.done")
            let response = SendPromptIntent.extractResponseText(from: vm)
            completed(response)
            return .result(value: SendPromptResult(sessionId: sid, modelName: modelName, status: "Completed", isNewSession: false,
                prompt: prompt, responseText: response), dialog: IntentDialog(stringLiteral: String(response.prefix(500))))
        }
        Task { @MainActor in
            await IntentExecutionSupport.wait(vm)
            ShortcutRunTracker.markCompleted(recordId: record, reason: "async.done")
            completed(SendPromptIntent.extractResponseText(from: vm))
        }
        return .result(value: SendPromptResult(sessionId: sid, modelName: modelName, status: "Running", isNewSession: false, prompt: prompt),
            dialog: IntentDialog(stringLiteral: AppLocalized("Follow-up sent to \(session.displayName) with \(modelName).")))
    }
}
