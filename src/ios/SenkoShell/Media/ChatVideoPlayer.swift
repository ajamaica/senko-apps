import AVFoundation
import Combine
import Photos
import SwiftUI
import UIKit

@MainActor private final class ChatVideoPlayback: ObservableObject {
    enum ExportState { case idle, saving, saved, failed }

    let player: AVPlayer
    @Published var playing = false
    @Published var elapsed: Double = 0
    @Published var length: Double = 0
    @Published var controlsVisible = true
    @Published var scrubbing = false
    @Published var exportState = ExportState.idle

    private let startsAutomatically: Bool
    private var mounted = false
    private var clockToken: Any?
    private var rateObservation: NSKeyValueObservation?
    private var metadataTask: Task<Void, Never>?
    private var hideTask: Task<Void, Never>?
    private var exportTask: Task<Void, Never>?

    init(url: URL, supplied: AVPlayer?) {
        player = supplied ?? AVPlayer(url: url)
        startsAutomatically = supplied == nil
    }

    func attach() {
        guard !mounted else { return }
        mounted = true
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        rateObservation = player.observe(\.rate, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self, self.mounted else { return }
                self.playing = self.player.rate != 0
            }
        }
        clockToken = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, self.mounted, !self.scrubbing else { return }
                self.elapsed = time.seconds.isFinite ? max(0, time.seconds) : 0
                if self.length == 0, let duration = self.player.currentItem?.duration.seconds, duration.isFinite {
                    self.length = max(0, duration)
                }
                if self.length > 0, self.elapsed >= self.length - 0.1 { self.playing = false }
            }
        }
        if let item = player.currentItem {
            metadataTask = Task { [weak self] in
                let duration = try? await item.asset.load(.duration)
                guard !Task.isCancelled, let self, self.mounted, self.player.currentItem === item else { return }
                let seconds = duration?.seconds ?? 0
                self.length = seconds.isFinite ? max(0, seconds) : 0
            }
        }
        if startsAutomatically { player.play() }
        playing = player.rate != 0
        elapsed = player.currentTime().seconds.isFinite ? max(0, player.currentTime().seconds) : 0
        scheduleHide()
    }

    func detach() {
        mounted = false
        hideTask?.cancel()
        hideTask = nil
        metadataTask?.cancel()
        metadataTask = nil
        exportTask?.cancel()
        exportTask = nil
        rateObservation?.invalidate()
        rateObservation = nil
        if let token = clockToken {
            player.removeTimeObserver(token)
            clockToken = nil
        }
        player.pause()
        playing = false
    }

    deinit {
        hideTask?.cancel()
        metadataTask?.cancel()
        exportTask?.cancel()
        rateObservation?.invalidate()
        if let token = clockToken { player.removeTimeObserver(token) }
    }

    func togglePlayback() {
        if player.rate != 0 { player.pause() }
        else {
            if length > 0, elapsed >= length - 0.5 {
                player.seek(to: .zero)
                elapsed = 0
            }
            player.play()
        }
        playing = player.rate != 0
        scheduleHide()
    }

    func toggleControls() {
        controlsVisible.toggle()
        if controlsVisible { scheduleHide() }
        else { hideTask?.cancel(); hideTask = nil }
    }

    func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            guard let self, self.mounted, !self.scrubbing else { return }
            withSenkoAnimation(.standard) { self.controlsVisible = false }
        }
    }

    func editSeek(_ editing: Bool) {
        scrubbing = editing
        if editing { hideTask?.cancel(); hideTask = nil }
        else {
            player.seek(to: CMTime(seconds: min(length, max(0, elapsed)), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            scheduleHide()
        }
    }

    func save(_ url: URL) {
        guard exportState != .saving && exportState != .saved else { return }
        exportState = .saving
        // A record's private copy stays until the save has read it, even if the player closes.
        let lease = SenkoOpenRecord.lease(url)
        exportTask = Task { [weak self] in
            defer { lease?.release() }
            let authorization = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard !Task.isCancelled else { return }
            guard authorization == .authorized || authorization == .limited else {
                self?.exportState = .failed
                return
            }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
                }
                guard !Task.isCancelled else { return }
                self?.exportState = .saved
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                guard !Task.isCancelled else { return }
                self?.exportState = .idle
            } catch {
                guard !Task.isCancelled else { return }
                self?.exportState = .failed
            }
        }
    }
}

struct SenkoVideoFullscreenPlayer: View {
    let fileURL: URL
    let externalPlayer: AVPlayer?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var playback: ChatVideoPlayback
    @State private var sharing = false
    @State private var dragOffset: CGFloat = 0
    @State private var dismissArmed = false
    @State private var sideRail = WindowMetrics.hasSideRail()

    init(fileURL: URL, externalPlayer: AVPlayer? = nil) {
        self.fileURL = fileURL
        self.externalPlayer = externalPlayer
        _playback = StateObject(wrappedValue: ChatVideoPlayback(url: fileURL, supplied: externalPlayer))
    }

    private func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let bounded = min(seconds, Double(Int.max / 2))
        let whole = Int(bounded)
        return "\(whole / 60):" + String(format: "%02d", whole % 60)
    }

    var body: some View {
        ZStack {
            // style: exception (Camera and media overlays: the player's black backdrop)
            Color.black.opacity(1 - 0.4 * min(1, max(0, dragOffset) / 120)).ignoresSafeArea()
            SenkoAVPlayerLayerView(player: playback.player)
                .ignoresSafeArea()
                .offset(y: dragOffset)
            if playback.controlsVisible {
                VStack {
                    if !sideRail {
                        HStack(spacing: 8) { topControls(rail: false) }
                            .padding(.horizontal, 16)
                            .padding(.top, 7)
                    }
                    Spacer()
                    HStack(spacing: 16) {
                        Button { playback.togglePlayback() } label: {
                            Image(systemName: playback.playing ? "pause.fill" : "play.fill")
                                // style: exception (Camera and media overlays: the play button over the video)
                                .font(.system(size: 20, weight: .bold))
                                .frame(width: 44, height: 44)
                        }
                        .accessibilityLabel(playback.playing ? Text("Pause") : Text("Play"))
                        // style: exception (Camera and media overlays: elapsed time in white over the video)
                        Text(formatTime(playback.elapsed)).monospacedDigit().foregroundStyle(.white.opacity(0.7))
                        // style: exception (Camera and media overlays: the video scrubber, a position bar on media)
                        Slider(value: $playback.elapsed, in: 0...max(playback.length, 1), onEditingChanged: playback.editSeek)
                            // style: exception (Camera and media overlays: the scrubber in white over the video)
                            .tint(.white)
                        // style: exception (Camera and media overlays: duration in white over the video)
                        Text(formatTime(playback.length)).monospacedDigit().foregroundStyle(.white.opacity(0.7))
                    }
                    // Transport and scrubber: time runs left to right in every language.
                    .keepsLeftToRight()
                    // style: exception (Camera and media overlays: the transport row's type over the video)
                    .font(.system(size: 12))
                    // style: exception (Camera and media overlays: white transport over the video)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 12)
                }
                .background {
                    VStack {
                        LinearGradient(colors: [.black.opacity(0.5), .clear], startPoint: .top, endPoint: .bottom).frame(height: 120)
                        Spacer()
                        LinearGradient(colors: [.clear, .black.opacity(0.5)], startPoint: .top, endPoint: .bottom).frame(height: 120)
                    }.allowsHitTesting(false)
                }
                .transition(.opacity)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { withSenkoAnimation(.standard) { playback.toggleControls() } }
        .simultaneousGesture(DragGesture()
            .onChanged { value in
                guard !playback.scrubbing, abs(value.translation.height) > abs(value.translation.width) else { return }
                dragOffset = SenkoSettle.resisted(value.translation.height, in: 0 ... .infinity)
                let armed = DismissGesture.isArmed(translation: dragOffset)
                if armed, !dismissArmed { SenkoHaptics.play(.thresholdCrossed) }
                dismissArmed = armed
            }
            .onEnded { value in
                dismissArmed = false
                // Velocity counts only for a drag this view followed (vertical, not a scrub).
                if DismissGesture.shouldDismiss(translation: dragOffset, velocity: dragOffset > 0 ? value.velocity.height : 0) {
                    playback.player.pause(); dismiss()
                } else { withAnimation(reduceMotion ? nil : SenkoMotion.settle) { dragOffset = 0 } }
            })
        // On iPhone Duo's side rail ✕, Save and Share stack there as rail circles, outside the video, so they stay
        // put while the overlay controls fade.
        .sideRailActions(sideRail) { topControls(rail: true) }
        .tracksSideRail($sideRail)
        .statusBarHidden()
        .sheet(isPresented: $sharing) { SenkoShareSheet(url: fileURL) }
        .onAppear { playback.attach() }
        .onDisappear { playback.detach() }
    }

    /// Close, Save and Share: a row over the video, or the rail's column (`rail`) on iPhone Duo.
    @ViewBuilder private func topControls(rail: Bool) -> some View {
        roundControl("xmark", label: "Close", rail: rail) { playback.player.pause(); dismiss() }
        if !rail { Spacer() }
        Button { playback.save(fileURL) } label: {
            Group {
                switch playback.exportState {
                case .idle: Image(systemName: "square.and.arrow.down")
                // style: exception (Camera and media overlays: the save spinner on the video's glass circle)
                case .saving: ProgressView()
                // style: exception (Camera and media overlays: the saved tick on the video's glass circle)
                case .saved: Image(systemName: "checkmark").foregroundStyle(.green)
                case .failed: Image(systemName: "exclamationmark.triangle")
                }
            }
            .roundControlStyle(rail: rail)
        }
        .disabled(playback.exportState == .saving || playback.exportState == .saved)
        .accessibilityLabel(Text("Save"))
        roundControl("square.and.arrow.up", label: "Share", rail: rail) { sharing = true }
    }

    private func roundControl(_ symbol: String, label: LocalizedStringKey, rail: Bool,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).roundControlStyle(rail: rail)
        }
        .accessibilityLabel(Text(label))
    }
}

private extension View {
    /// The video's glass circle over the picture, or the side rail's circle in iPhone Duo's rail.
    @ViewBuilder func roundControlStyle(rail: Bool) -> some View {
        if rail {
            sideRailCircle()
        } else {
            // style: exception (Camera and media overlays: the glass circle glyphs over the video)
            font(.system(size: 18, weight: .semibold))
                .foregroundStyle(ChatColors.primaryText)
                .frame(width: 44, height: 44)
                .background(.ultraThinMaterial, in: Circle())
        }
    }
}

/// The bare picture of a playing video, with no system controls over it.
private struct SenkoAVPlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerLayerHostView {
        let view = PlayerLayerHostView()
        // style: exception (Camera and media overlays: the black behind the picture)
        view.backgroundColor = .black
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ view: PlayerLayerHostView, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
    }

    static func dismantleUIView(_ view: PlayerLayerHostView, coordinator: ()) {
        view.playerLayer.player = nil
    }
}

private final class PlayerLayerHostView: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}
