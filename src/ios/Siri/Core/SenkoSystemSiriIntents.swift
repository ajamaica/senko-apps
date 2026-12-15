import AppIntents
import Foundation

/// "Activate Senko" for Siri and the Action button: opens a new chat ready for voice.
@AppIntent(schema: .assistant.activate)
struct SenkoActivateAssistantIntent {
    static let supportedModes: IntentModes = .foreground

    @MainActor
    func perform() async throws -> some IntentResult {
        QuickActionRouter.shared.openWidget(voice: true)
        return .result()
    }
}

/// "Open my chat about …": the schema form of Open Session, which keeps its own parameter name for saved shortcuts.
@AppIntent(schema: .system.open)
struct SenkoOpenChatIntent: OpenIntent {
    var target: SessionEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        NotificationNavigationStore.shared.setPending(target.id)
        NotificationCenter.default.post(name: .openSessionFromIntent, object: nil, userInfo: ["sessionId": target.id])
        return .result()
    }
}
