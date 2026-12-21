#if !targetEnvironment(macCatalyst)
import ActivityKit
import AppIntents
import Foundation

/// Live Activity shown while Voice › Meeting notes is recording, so a meeting
/// can keep going with Senko in the background. Compiled into BOTH the main app
/// and the AgentWidget extension.
struct MeetingRecordingAttributes: ActivityAttributes {
    var meetingTitle: String

    public struct ContentState: Codable, Hashable {
        /// False once recording stopped (the final state before the activity ends).
        var recording: Bool
        /// Start of the current recording stretch; the timer counts up from here.
        var startedAt: Date
    }
}

/// Stops the meeting recording from the Lock Screen / Dynamic Island without
/// opening the app. The transcript so far is already saved. Compiled into both
/// targets; as a `LiveActivityIntent` the system runs `perform()` in the app
/// process, so it calls the meeting model directly (no Darwin notification,
/// which any process could post). The widget build is a stub.
struct StopMeetingRecordingIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Stop Meeting Recording"
    static var description = IntentDescription("Stops recording meeting notes in Senko.")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        MeetingRecordingActivity.shared.onStop?()
        #endif
        return .result()
    }
}
#endif
