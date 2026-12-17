import SwiftUI

/// The chat title bar's control for spoken replies. It exists only while the chat offers them.
// style: exception (System alerts, menus and lists: the chat title bar's system menu for spoken replies)
struct ChatSpeechMenu: View {
    let sessionId: String?
    let onSetSpeed: (Float) -> Void

    private static let speeds: [Float] = [1, 1.25, 1.5, 2]

    @ObservedObject private var output = VoiceOutputState.shared
    @ObservedObject private var player = VoiceOutputPlayer.shared
    @ObservedObject private var providers = ProviderConfigStore.shared
    @State private var choosingVoice = false

    private var isActive: Bool { output.isReadingAloud || output.speechPaused || player.isPlaying }

    var body: some View {
        Menu {
            Toggle(isOn: Binding(get: { output.isEnabled }, set: setRepliesRead)) {
                Label("Read replies aloud", systemImage: "speaker.wave.2")
            }
            Button {
                output.isMuted.toggle()
            } label: {
                if output.isMuted {
                    Label("Unmute", systemImage: "speaker.wave.2")
                } else {
                    Label("Mute", systemImage: "speaker.slash")
                }
            }
            if providers.usesSenko(sessionId: sessionId) {
                Label("Senko Voice · Automatic", systemImage: "waveform")
            } else {
                Button { choosingVoice = true } label: { Label("Choose voice", systemImage: "person.wave.2") }
            }
            if isActive {
                Button {
                    output.togglePause()
                } label: {
                    if output.speechPaused {
                        Label("Resume", systemImage: "play")
                    } else {
                        Label("Pause", systemImage: "pause")
                    }
                }
                Button { output.stop() } label: { Label("Stop reading", systemImage: "stop") }
            }
            Menu {
                ForEach(Self.speeds, id: \.self) { speed in
                    Button { onSetSpeed(speed) } label: {
                        if output.speechSpeed == speed {
                            Label(Self.speedLabel(speed), systemImage: "checkmark")
                        } else {
                            Text(verbatim: Self.speedLabel(speed))
                        }
                    }
                }
            } label: {
                Label("Reading speed", systemImage: "gauge.with.dots.needle.50percent")
            }
        } label: {
            Image(systemName: output.isMuted ? "speaker.slash" : "speaker.wave.2")
                .senkoIcon(SenkoIconSize.inline, weight: .medium)
                .foregroundStyle(SenkoColor.ember)
                .frame(width: SenkoControl.hitArea, height: SenkoControl.hitArea)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Spoken reply settings")
        .accessibilityValue(Self.status(muted: output.isMuted, synthesizing: player.isSynthesizing,
                                        reading: isActive, enabled: output.isEnabled))
        .sheet(isPresented: $choosingVoice) {
            NavigationStack { UnifiedModelPicker(config: .voiceOutput()) }
        }
    }

    private func setRepliesRead(_ on: Bool) {
        if on {
            output.isMuted = false
            output.isEnabled = true
        } else {
            output.disable()
        }
    }

    static func speedLabel(_ speed: Float) -> String { String(format: "%g×", Double(speed)) }

    static func status(muted: Bool, synthesizing: Bool, reading: Bool, enabled: Bool) -> String {
        if muted { return AppLocalized("Muted") }
        if synthesizing { return AppLocalized("Preparing audio") }
        if reading { return AppLocalized("Reading reply") }
        return enabled ? AppLocalized("Replies on") : AppLocalized("Replies off")
    }
}
