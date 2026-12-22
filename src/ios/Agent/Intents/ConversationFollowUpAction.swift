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
        if waitForResult {
            return try await runSenkoTask { run in try await performTask(run: run) }
        }
        return try await performTask(run: nil)
    }

    /// Not private: tests run it with their own run, without the system's background task.
    @MainActor func performTask(run: IntentAgentRun?) async throws -> some IntentResult & ReturnsValue<SendPromptResult> & ProvidesDialog {
        let sid = session.id
        let service = BackgroundKeepAliveManager.shared
        service.setup()
        let activation = run == nil ? service.armEagerlyForShortcut(sessionId: sid, caller: "FollowUpSessionIntent")
            : (armed: false, skipReason: Optional("system-progress"))
        let record = IntentExecutionSupport.begin("FollowUpSessionIntent", session: sid, activation: activation)
        defer {
            if run != nil { ShortcutRunTracker.markCompleted(recordId: record, reason: "system-intent-exit") }
        }
        let (vm, created) = ViewModelCache.shared.getOrCreate(for: sid)
        if run != nil && vm.isProcessing { throw IntentAgentRun.RunError.busy }
        vm.suppressGeneralCompletionNotification = true
        if created { await vm.loadSession() }
        if run == nil { await IntentExecutionSupport.wait(vm) }
        IntentExecutionSupport.attach(files, to: vm)
        try run?.attach(vm)
        vm.inputText = prompt
        vm.pendingTurnSourceNote = SendPromptIntent.shortcutSourceNote
        vm.send()
        vm.pendingTurnSourceNote = nil
        run?.agentTask = vm.currentTask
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
            if let run { try await run.waitForCompletion() } else { await IntentExecutionSupport.wait(vm) }
            ShortcutRunTracker.markCompleted(recordId: record, reason: "waitForResult.done")
            let response = SendPromptIntent.extractResponseText(from: vm)
            completed(response)
            let status = run != nil && vm.errorMessage != nil ? "Failed" : "Completed"
            return .result(value: SendPromptResult(sessionId: sid, modelName: modelName, status: status, isNewSession: false,
                prompt: prompt, responseText: response, runId: run?.record.id ?? ""), dialog: IntentDialog(stringLiteral: String(response.prefix(500))))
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

extension FollowUpSessionIntent: LongRunningIntent, CancellableIntent {
    static var allowedExecutionTargets: IntentExecutionTargets { .main }
}
