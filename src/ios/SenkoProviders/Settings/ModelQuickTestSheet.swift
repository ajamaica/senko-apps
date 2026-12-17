import SwiftUI
import AVFoundation
import OSLog

@MainActor struct ModelQuickTestSheet: View {
    typealias Kind = ModelProbeKind
    let entry: ModelEntry
    @StateObject private var session: TestSession
    @StateObject private var playback = ProbePlayback()
    @State private var playedBatch: Int?
    @Environment(\.dismiss) private var dismiss

    init(entry: ModelEntry) {
        self.entry = entry
        _session = StateObject(wrappedValue: TestSession(entry: entry))
    }
    init(entry: ModelEntry, session: TestSession) {
        self.entry = entry
        _session = StateObject(wrappedValue: session)
    }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.model.displayName).senkoType(.headline)
                        Text(entry.model.id).senkoType(.caption).monospaced().foregroundStyle(SenkoColor.secondary).textSelection(.enabled)
                    }
                }
                ForEach(session.runs) { row in
                    Section {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Label(title(row.kind), systemImage: symbol(row.kind)).senkoType(.headline)
                                Spacer()
                                switch row.state {
                                case .running: SenkoSpinner()
                                case .failure: Image(systemName: "exclamationmark.circle").foregroundStyle(SenkoColor.error)
                                default:
                                    Image(systemName: "checkmark.circle").foregroundStyle(SenkoColor.success)
                                    Text(String(format: "%.1f s", row.elapsed)).senkoType(.caption).monospacedDigit().foregroundStyle(SenkoColor.secondary)
                                }
                            }
                            result(row)
                        }.padding(.vertical, 4)
                    }.id("\(session.generation)-\(row.kind.rawValue)")
                }
                Section {
                    Button {
                        playback.stop()
                        session.runAll()
                    } label: { Label("Run again", systemImage: "arrow.clockwise") }
                        .disabled(session.isRunning).accessibilityIdentifier("probe.rerun")
                }
            }
            .senkoSettingsPage()
            .senkoNavigationTitle(Text(String(format: AppLocalized("Quick Test %@"), entry.model.displayName)))
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .onAppear { session.runAllIfNeeded(); autoplay() }
        .onChange(of: session.runs.map(\.state)) { _, _ in autoplay() }
        .onDisappear { session.cancel(); playback.stop() }
    }
    @ViewBuilder private func result(_ row: TestSession.Row) -> some View {
        switch row.state {
        case .running: Text("Testing…").foregroundStyle(SenkoColor.secondary)
        case .text(let text): Text(text).textSelection(.enabled).accessibilityIdentifier("probe.result." + row.kind.rawValue)
        case .failure(let error): Text(error).foregroundStyle(SenkoColor.error).textSelection(.enabled).accessibilityIdentifier("probe.result." + row.kind.rawValue)
        case .image(let data):
            if let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 220).accessibilityLabel("Generated image").accessibilityIdentifier("probe.result." + row.kind.rawValue)
            } else {
                Text("Image received: \(data.count) bytes. Preview unavailable.").accessibilityIdentifier("probe.result." + row.kind.rawValue)
            }
        case .audio(let data):
            Button { playback.play(data) } label: { Label("Play audio", systemImage: "play.fill") }.accessibilityIdentifier("probe.result." + row.kind.rawValue)
        case .transcript(let spoken, let heard):
            VStack(alignment: .leading, spacing: 8) {
                Text("Spoken").senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                Text(spoken).textSelection(.enabled)
                Text("Heard").senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                Text(heard).textSelection(.enabled)
            }.accessibilityIdentifier("probe.result." + row.kind.rawValue)
        }
    }
    private func autoplay() {
        guard playedBatch != session.generation else { return }
        for row in session.runs {
            if case .audio(let data) = row.state { playedBatch = session.generation; playback.play(data); return }
        }
    }
    private func title(_ kind: Kind) -> LocalizedStringKey {
        switch kind {
        case .text: "Text reply"
        case .imageGen: "Image generation"
        case .speechOut: "Speech output"
        case .transcription: "Transcription"
        }
    }
    private func symbol(_ kind: Kind) -> String {
        switch kind {
        case .text: "text.bubble"
        case .imageGen: "photo"
        case .speechOut: "speaker.wave.2"
        case .transcription: "mic"
        }
    }
}

@MainActor private final class ProbePlayback: ObservableObject {
    private let logger = Logger(subsystem: "com.usesenko", category: "QuickTestAudio")
    private var player: AVAudioPlayer?
    func play(_ data: Data) {
        stop()
        do {
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.playback, mode: .spokenAudio, options: .duckOthers)
            try audio.setActive(true)
            let player = try AVAudioPlayer(data: data)
            self.player = player
            if !player.play() { logger.error("The audio preview did not start."); stop() }
        } catch { logger.error("Audio preview failed: \(error.localizedDescription, privacy: .public)"); stop() }
    }
    func stop() {
        player?.stop()
        player = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
