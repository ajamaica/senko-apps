import AppIntents
import Foundation

/// Action intents for the Control Center / Lock Screen / Action button controls
/// (`AgentWidget/SenkoControls.swift`). Compiled into BOTH the main app and the
/// AgentWidget extension: a control's action type has to exist in the extension
/// that declares it, but the real work lives in main-app types the extension
/// can't see. The widget build defines `WIDGET_EXTENSION`, so there `perform()`
/// is an empty stub; the system always runs these in the app process anyway
/// (`openAppWhenRun` for the two launchers, `LiveActivityIntent` for Stop —
/// same trick as `AudioTogglePlaybackIntent`).
///
/// Each one delegates to the existing Siri/Shortcuts path so the controls can't
/// drift from it. Hidden from Shortcuts (`isDiscoverable = false`) because the
/// full intents are already listed there.

struct AskSenkoControlIntent: AppIntent {
    static var title: LocalizedStringResource = "Ask Senko"
    static var description = IntentDescription("Open a new Senko conversation.")
    static var openAppWhenRun = true
    static var isDiscoverable = false

    @MainActor
    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        // `AskSenkoIntent` needs a typed prompt, which a control can't collect,
        // so land on the same fresh chat as the "New chat" widget instead.
        QuickActionRouter.shared.openWidget()
        #endif
        return .result()
    }
}

struct VoiceChatControlIntent: AppIntent {
    static var title: LocalizedStringResource = "Voice Chat"
    static var description = IntentDescription("Open a new Senko conversation ready for voice input.")
    static var openAppWhenRun = true
    static var isDiscoverable = false

    @MainActor
    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        _ = try await StartVoiceConversationIntent().perform()
        #endif
        return .result()
    }
}

struct StopTaskControlIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Stop Task"
    static var description = IntentDescription("Cancel every running Senko task. Completed device actions are not undone.")
    static var openAppWhenRun = false
    static var isDiscoverable = false

    @MainActor
    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        // A control has no UI for StopTaskIntent's "which task?" disambiguation,
        // so stop each running session explicitly through the same intent.
        for id in ViewModelCache.shared.runningSessionIDs {
            var stop = StopTaskIntent()
            stop.session = SessionEntity(id: id, displayName: "Running task", modelId: "")
            _ = try await stop.perform()
        }
        #endif
        return .result()
    }
}
