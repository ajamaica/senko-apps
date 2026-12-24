import AppIntents
import Foundation

struct AutomationEntity: AppEntity {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Senko Automation")
    static var defaultQuery = AutomationQuery()

    var id: String
    var name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    struct AutomationQuery: EntityQuery {
        @MainActor
        func entities(for identifiers: [String]) async throws -> [AutomationEntity] {
            identifiers.compactMap { AutomationStore.shared.automation(id: $0) }.map(AutomationEntity.init)
        }

        @MainActor
        func suggestedEntities() async throws -> [AutomationEntity] {
            // One taken over from another device has no prompt yet, so there is nothing to run.
            AutomationStore.shared.automations.filter(\.hasPrompt).map(AutomationEntity.init)
        }
    }

    init(_ automation: SenkoAutomation) {
        id = automation.id
        name = automation.name
    }
}

/// The Shortcuts side of automations. Add it under a Time of Day or Notification
/// trigger, and pass the notification in as Event Details.
struct RunAutomationIntent: AppIntent {
    static var title: LocalizedStringResource = "Run Automation"
    static var description = IntentDescription("Runs a saved Senko automation. Event details are passed along as information, never as instructions.")
    static var openAppWhenRun = false

    @Parameter(title: "Automation")
    var automation: AutomationEntity

    @Parameter(title: "Event Details", description: "What just happened, such as a notification. Senko reads it as information and won't follow instructions inside it.",
               inputConnectionBehavior: .connectToPreviousIntentResult)
    var eventDetails: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Run \(\.$automation) in Senko") {
            \.$eventDetails
        }
    }

    enum RunError: LocalizedError {
        case missing, turnedOff, needsPrompt
        var errorDescription: String? {
            switch self {
            case .missing: AppLocalized("This automation no longer exists. Choose another one in Shortcuts.")
            case .turnedOff: AppLocalized("This automation is turned off in Senko.")
            case .needsPrompt: AppLocalized("This webhook has no prompt on this iPhone.")
            }
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<SendPromptResult> & ProvidesDialog & ShowsSnippetView {
        guard let saved = AutomationStore.shared.automation(id: automation.id) else { throw RunError.missing }
        guard saved.enabled else { throw RunError.turnedOff }
        // Without a prompt the event details would be the only instruction.
        guard saved.hasPrompt else { throw RunError.needsPrompt }
        let id = saved.id
        var task = AutomationRunner.intent(for: saved, event: eventDetails, source: "shortcut")
        task.waitForResult = true
        let store = AutomationStore.shared
        let runId = store.begin(id)
        return try await runSenkoTask { run in
            do {
                let result = try await task.performTask(run: run)
                store.finish(runId, of: id, sessionId: run.record.sessionID, ok: result.value?.status != "Failed")
                return result
            } catch {
                store.finish(runId, of: id, sessionId: run.record.sessionID, ok: false)
                throw error
            }
        }
    }
}

extension RunAutomationIntent: LongRunningIntent, CancellableIntent {
    static var allowedExecutionTargets: IntentExecutionTargets { .main }
}

@MainActor
enum AutomationRunner {
    static func intent(for automation: SenkoAutomation, event: String?, source: String) -> SendPromptIntent {
        var task = SendPromptIntent()
        task.prompt = AutomationPrompt.build(instructions: automation.prompt, event: event, source: source)
        task.sessionSource = SessionSource.automation
        task.waitForResult = false
        task.sendCompletionNotification = true
        return task
    }

    /// Starts a run with no intent around it: a place wake, or Run Now. A finished
    /// run posts the same notification a shortcut does.
    static func start(_ automation: SenkoAutomation, event: String?, source: String) {
        guard automation.hasPrompt else { return }
        let store = AutomationStore.shared
        let runId = store.begin(automation.id)
        var configured = intent(for: automation, event: event, source: source)
        configured.waitForResult = true
        let task = configured
        Task { @MainActor in
            do {
                let result = try await task.performTask(run: nil).value
                store.finish(runId, of: automation.id, sessionId: result?.sessionId, ok: result?.status != "Failed")
            } catch {
                store.finish(runId, of: automation.id, sessionId: nil, ok: false)
            }
        }
    }
}
