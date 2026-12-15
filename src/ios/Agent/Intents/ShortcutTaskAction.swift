import AppIntents
import Foundation
import Combine
import SwiftUI
import UniformTypeIdentifiers

struct QuickTaskIntent: AppIntent {
    static var title: LocalizedStringResource = "Quick Task"
    static var description = IntentDescription("Runs a predefined Senko task like sleep analysis, weather check, or morning briefing.")
    static var openAppWhenRun = false
    @Parameter(title: "Task") var task: QuickTask
    @Parameter(title: "Attachments", description: "Images, videos, or files to attach to the task. Accepts output from previous Shortcuts actions (e.g. filtered photos or documents).", supportedContentTypes: [.image, .movie, .data], inputConnectionBehavior: .connectToPreviousIntentResult) var files: [IntentFile]?
    @Parameter(title: "Model", description: "Specify a model or model group to use. Leave empty to use the app default.") var model: ModelSelectionEntity?
    @Parameter(title: "Wait for Result", description: "When enabled, waits for the AI to finish and returns the full response for use in subsequent actions.", default: false) var waitForResult: Bool
    @Parameter(title: "Send Notifications", description: "When enabled, posts a system notification when the task starts and again when it finishes. Turn this off for automations that run silently. The app's global task-notification setting still applies.", default: true) var sendCompletionNotification: Bool
    static var parameterSummary: some ParameterSummary {
        Summary("Run \(\.$task) in Senko") {
            \.$files
            \.$model
            \.$waitForResult
            \.$sendCompletionNotification
        }
    }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<SendPromptResult> & ProvidesDialog {
        try IntentLockGate.admit(fileCount: files?.count ?? 0)
        if #available(iOS 27.0, *), waitForResult {
            return try await runSenkoTask { run in try await performTask(run: run) }
        }
        return try await performTask(run: nil)
    }

    @MainActor func performTask(run: IntentAgentRun?) async throws -> some IntentResult & ReturnsValue<SendPromptResult> & ProvidesDialog {
        let service = BackgroundKeepAliveManager.shared
        service.setup()
        let reservation = "intent-eager:" + UUID().uuidString
        let activation = run == nil ? service.armEagerlyForShortcut(sessionId: reservation, caller: "QuickTaskIntent")
            : (armed: false, skipReason: Optional("system-progress"))
        let record = IntentExecutionSupport.begin("QuickTaskIntent", session: reservation, activation: activation)
        defer {
            if run != nil { ShortcutRunTracker.markCompleted(recordId: record, reason: "system-intent-exit") }
            if activation.armed { SessionActivityTracker.shared.setInactive(reservation, source: "QuickTaskIntent.exit") }
        }
        let vm = ViewModelCache.shared.createDraft()
        vm.sessionSource = "shortcut"
        vm.suppressGeneralCompletionNotification = true
        let sid = await vm.ensureSessionReturningId()
        if run == nil {
            _ = service.armEagerlyForShortcut(sessionId: sid, caller: "QuickTaskIntent.swap")
            SessionActivityTracker.shared.setInactive(reservation, source: "QuickTaskIntent.sessionReady")
        }
        let providers = ProviderConfigStore.shared
        if let binding = model?.toSessionModelBinding(sessionId: sid, store: providers) { providers.setBinding(binding, for: sid) }
        IntentExecutionSupport.attach(files, to: vm)
        try run?.attach(vm)
        let prompt = task.prompt
        vm.inputText = prompt
        vm.send()
        run?.agentTask = vm.currentTask
        let modelName = IntentExecutionSupport.modelName(vm, session: sid)
        let label = QuickTask.caseDisplayRepresentations[task].map { AppLocalized($0.title) } ?? AppLocalized("Task")
        if sendCompletionNotification {
            ShortcutNotification.post(id: "shortcut-start-" + sid, title: AppLocalized("Senko: \(label)"),
                body: AppLocalized("\(modelName) is working on it…"), sessionId: sid)
        }
        func completed(_ response: String) {
            guard sendCompletionNotification else { return }
            ShortcutNotification.post(id: "shortcut-done-" + sid, title: AppLocalized("Senko: \(label) Done"),
                body: "\(modelName): \(String(response.prefix(200)))", sessionId: sid)
        }
        if waitForResult {
            if let run { try await run.waitForCompletion() } else { await IntentExecutionSupport.wait(vm) }
            ShortcutRunTracker.markCompleted(recordId: record, reason: "waitForResult.done")
            let response = SendPromptIntent.extractResponseText(from: vm)
            completed(response)
            return .result(value: SendPromptResult(sessionId: sid, modelName: modelName,
                status: run != nil && vm.errorMessage != nil ? "Failed" : "Completed", isNewSession: true,
                prompt: prompt, responseText: response, runId: run?.record.id ?? ""),
                dialog: IntentDialog(stringLiteral: String(response.prefix(500))))
        }
        Task { @MainActor in
            await IntentExecutionSupport.wait(vm)
            ShortcutRunTracker.markCompleted(recordId: record, reason: "async.done")
            completed(SendPromptIntent.extractResponseText(from: vm))
        }
        return .result(value: SendPromptResult(sessionId: sid, modelName: modelName, status: "Running", isNewSession: true, prompt: prompt),
            dialog: IntentDialog(stringLiteral: AppLocalized("\(label) started with \(modelName).")))
    }
}

enum QuickTask: String, AppEnum {
    case analyzeSleep, healthReport, checkWeather, morningBriefing, checkCalendar, takePhoto, setAlarm, controlHome
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Quick Task", numericFormat: "Quick Task")
    static var caseDisplayRepresentations: [QuickTask: DisplayRepresentation] = [
        .analyzeSleep: "Analyze Sleep", .healthReport: "Health Report", .checkWeather: "Check Weather",
        .morningBriefing: "Morning Briefing", .checkCalendar: "Check Calendar", .takePhoto: "Take Photo",
        .setAlarm: "Set Alarm", .controlHome: "Control Home"
    ]
    var prompt: String {
        switch self {
        case .analyzeSleep: return "Use the HealthKit tool (apple-healthkit sleep) to review my latest sleep data and explain the duration, sleep stages, and any patterns."
        case .healthReport: return "Use the HealthKit tool (apple-healthkit steps --today, apple-healthkit heart-rate --today) to summarize today's steps, heart rate, and blood oxygen readings. Explain which measurements are available."
        case .checkWeather: return "Check the weather where I am (apple-weather) and suggest suitable clothing for today's conditions."
        case .morningBriefing: return "Prepare a morning briefing with local weather (apple-weather), today's calendar events (apple-calendar), and current news found with the browser tool. Include the news sources."
        case .checkCalendar: return "Use the calendar tool (apple-calendar) to show my appointments for today and tomorrow, including their times."
        case .takePhoto: return "Use the camera tool (apple-media camera) to take a photo, then describe what is visible in it."
        case .setAlarm: return "Use the alarm tool to create an alarm for 5 minutes from now."
        case .controlHome: return "Use the HomeKit tool (apple-homekit list) to list the available devices and their current states."
        }
    }
}

@MainActor enum IntentExecutionSupport {
    static func begin(_ intent: String, session: String, activation: (armed: Bool, skipReason: String?)) -> String {
        ShortcutRunTracker.logPerformEntry(intent: intent, sessionId: session,
            eagerKeepAliveArmed: activation.armed, eagerKeepAliveSkippedReason: activation.skipReason)
        return ShortcutRunTracker.markPending(intent: intent, sessionId: session,
            eagerKeepAliveArmed: activation.armed, eagerKeepAliveSkippedReason: activation.skipReason)
    }
    static func attach(_ files: [IntentFile]?, to vm: AIChatViewModel) {
        for file in files ?? [] { vm.addDataAttachment(data: file.data, fileName: SendPromptIntent.resolvedFileName(for: file)) }
    }
    static func wait(_ vm: AIChatViewModel) async {
        guard vm.isProcessing else { return }
        for await processing in vm.$isProcessing.values { if !processing { return } }
    }
    static func modelName(_ vm: AIChatViewModel, session: String) -> String {
        let store = ProviderConfigStore.shared
        guard let binding = store.binding(for: session) else { return vm.selectedModel.displayName }
        let id: String
        switch binding.primarySource {
        case .group(_, let resolved): id = resolved
        case .directEntry(let entry, let composite): id = composite ?? entry
        }
        return store.entry(for: id)?.model.displayName ?? vm.selectedModel.displayName
    }
}
