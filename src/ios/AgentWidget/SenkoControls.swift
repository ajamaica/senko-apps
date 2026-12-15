import AppIntents
import SwiftUI
import WidgetKit

/// Controls for Control Center, the Lock Screen and the Action button. Action
/// intents live in `Shared/SenkoControlIntents.swift` and run in the app.

struct SenkoAskControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.usesenko.app.control.ask") {
            ControlWidgetButton(action: AskSenkoControlIntent()) {
                Label("Ask Senko", systemImage: "square.and.pencil")
            }
        }
        .displayName("Ask Senko")
        .description("Open a new Senko conversation.")
    }
}

struct SenkoVoiceChatControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.usesenko.app.control.voice") {
            ControlWidgetButton(action: VoiceChatControlIntent()) {
                Label("Voice Chat", systemImage: "mic")
            }
        }
        .displayName("Voice Chat")
        .description("Open Senko to speak a request.")
    }
}

struct SenkoStopTaskControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.usesenko.app.control.stop") {
            ControlWidgetButton(action: StopTaskControlIntent()) {
                Label("Stop Task", systemImage: "stop.circle")
            }
        }
        .displayName("Stop Task")
        .description("Cancel running Senko tasks.")
    }
}
