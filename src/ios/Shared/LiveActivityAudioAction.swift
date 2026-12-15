import AppIntents
import Foundation

/// Play/pause for the narration button on the agent Live Activity. Compiled into
/// BOTH the main app and the AgentWidget extension, because the widget renders
/// `Button(intent:)` with this type. As a `LiveActivityIntent` the system runs
/// `perform()` in the app process (launching it in the background if needed),
/// so it calls the narration state directly. There is no cross-process signal:
/// the old Darwin notification could be posted by any process on the device.
/// The widget build (`WIDGET_EXTENSION`) cannot see app types, so there it is a stub.
struct AudioTogglePlaybackIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Play or Pause Narration"
    static var description = IntentDescription("Toggles play/pause on Senko audio narration from the Live Activity.")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        VoiceOutputState.shared.handleLiveActivityToggle()
        #endif
        return .result()
    }
}
