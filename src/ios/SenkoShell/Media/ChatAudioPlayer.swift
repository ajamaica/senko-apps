import AVFoundation
import Combine
import SwiftUI

/// One owner for chat attachment playback, including its pending load and audio hold.
@MainActor final class GlobalAudioPlayer: ObservableObject {
    static let shared = GlobalAudioPlayer()

    @Published var isPlaying = false
    @Published var currentTime: TimeInterval = 0
    @Published var duration: TimeInterval = 0
    @Published var rate: Float = 1
    @Published var isLoaded = false
    @Published var activeFileURL: URL?
    @Published var fileName = ""
    @Published var showFullPreview = false
    var isPiPActive: Bool { isLoaded }

    private var loadingFileURL: URL?
    private var audio: AVAudioPlayer?
    private var clock: Timer?
    private var pendingSeek: DispatchWorkItem?
    private var load: Task<Void, Never>?
    private var revision: UInt64 = 0
    private var ownsAudioHold = false
    private var interruptionObserver: NSObjectProtocol?

    // The decoder is constructed off the main thread, then handed off exactly once.
    private struct PreparedAudio: @unchecked Sendable { let value: AVAudioPlayer }

    private init() {
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] notification in
            guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  raw == AVAudioSession.InterruptionType.began.rawValue else { return }
            MainActor.assumeIsolated {
                guard let self, self.isPlaying else { return }
                self.pause()
                AudioSessionCoordinator.shared.end(.mediaAttachment)
            }
        }
    }

    func isActive(url: URL) -> Bool { isLoaded && activeFileURL == url }
    func isLoading(url: URL) -> Bool { loadingFileURL == url }

    func play(url: URL) {
        if isActive(url: url) {
            if !isPlaying { resume() }
            return
        }
        stop()
        ownsAudioHold = true
        BackgroundKeepAliveManager.shared.suspendSilentAudioForMedia()
        let request = revision
        loadingFileURL = url
        load = Task { [weak self] in
            let prepared = await Task.detached(priority: .userInitiated) { () -> PreparedAudio? in
                guard let decoder = try? AVAudioPlayer(contentsOf: url) else { return nil }
                decoder.enableRate = true
                guard decoder.prepareToPlay() else { return nil }
                return PreparedAudio(value: decoder)
            }.value
            guard let self, !Task.isCancelled, self.revision == request else { return }
            self.load = nil
            self.loadingFileURL = nil
            guard let prepared else {
                self.releaseAudioHold()
                return
            }
            self.audio = prepared.value
            self.activeFileURL = url
            self.fileName = url.deletingPathExtension().lastPathComponent
            self.duration = prepared.value.duration
            self.rate = 1
            self.isLoaded = true
            self.resume()
        }
    }

    func togglePlayPause() {
        guard isLoaded else { return }
        if isPlaying { pause() } else { resume() }
    }

    func seek(to time: TimeInterval) {
        guard time.isFinite, let audio else { return }
        pendingSeek?.cancel()
        pendingSeek = nil
        currentTime = time
        audio.currentTime = time
    }

    func debouncedSeek(to time: TimeInterval) {
        guard time.isFinite, isLoaded else { return }
        pendingSeek?.cancel()
        currentTime = time
        let request = revision
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.revision == request else { return }
            self.audio?.currentTime = time
            self.pendingSeek = nil
        }
        pendingSeek = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    func setRate(_ value: Float) {
        guard value.isFinite else { return }
        rate = value
        audio?.rate = value
    }

    func skip(by delta: TimeInterval) {
        guard delta.isFinite else { return }
        seek(to: min(duration, max(0, currentTime + delta)))
    }

    func activatePiP() { showFullPreview = false }

    func stop() {
        revision &+= 1
        load?.cancel()
        load = nil
        loadingFileURL = nil
        pendingSeek?.cancel()
        pendingSeek = nil
        clock?.invalidate()
        clock = nil
        audio?.stop()
        audio = nil
        AudioSessionCoordinator.shared.end(.mediaAttachment)
        releaseAudioHold()
        isPlaying = false
        isLoaded = false
        currentTime = 0
        duration = 0
        activeFileURL = nil
        fileName = ""
        showFullPreview = false
    }

    private func releaseAudioHold() {
        guard ownsAudioHold else { return }
        ownsAudioHold = false
        BackgroundKeepAliveManager.shared.resumeSilentAudioForMedia()
    }

    private func pause() {
        audio?.pause()
        clock?.invalidate()
        clock = nil
        isPlaying = false
    }

    private func resume() {
        guard let audio else { return }
        if duration > 0 && currentTime >= duration { seek(to: 0) }
        AudioSessionCoordinator.shared.begin(.mediaAttachment)
        audio.rate = rate
        isPlaying = audio.play()
        guard isPlaying else {
            AudioSessionCoordinator.shared.end(.mediaAttachment)
            return
        }
        clock?.invalidate()
        let request = revision
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.revision == request, let audio = self.audio else { return }
                if self.pendingSeek == nil { self.currentTime = audio.currentTime }
                if !audio.isPlaying {
                    self.clock?.invalidate()
                    self.clock = nil
                    self.isPlaying = false
                    AudioSessionCoordinator.shared.end(.mediaAttachment)
                }
            }
        }
        clock = timer
        RunLoop.main.add(timer, forMode: .common)
    }
}

struct AudioPiPCapsule: View {
    @ObservedObject private var player = GlobalAudioPlayer.shared
    @State private var position: CGPoint?
    @GestureState private var dragOffset = CGSize.zero
    @Environment(\.layoutDirection) private var direction
    private let capsuleWidth: CGFloat = 160
    private let capsuleHeight: CGFloat = 40

    private func defaultPosition(in size: CGSize) -> CGPoint {
        CGPoint(x: size.width - 90, y: size.height - 185)
    }

    private func clamp(_ point: CGPoint, in size: CGSize) -> CGPoint {
        let horizontal = capsuleWidth / 2 + 6
        let vertical = capsuleHeight / 2 + 6
        return CGPoint(
            x: max(horizontal, min(point.x, size.width - horizontal)),
            y: max(vertical, min(point.y, size.height - vertical))
        )
    }

    var body: some View {
        GeometryReader { geometry in
            if player.isPiPActive && !player.showFullPreview {
                let anchor = position ?? defaultPosition(in: geometry.size)
                capsuleContent
                    .environment(\.layoutDirection, direction)
                    .position(x: anchor.x + dragOffset.width, y: anchor.y + dragOffset.height)
                    .gesture(DragGesture()
                        .updating($dragOffset) { value, offset, _ in offset = value.translation }
                        .onEnded { value in
                            position = clamp(CGPoint(x: anchor.x + value.translation.width,
                                                     y: anchor.y + value.translation.height), in: geometry.size)
                        })
                    .onChange(of: geometry.size) { _, size in
                        if let position { self.position = clamp(position, in: size) }
                    }
            }
        }
        // The capsule follows the finger: drag translations are physical (DragGestureDirectionTests), so it is placed
        // in a left-to-right island; its buttons keep the reading direction.
        .keepsLeftToRight()
        .sheet(isPresented: $player.showFullPreview) {
            if let url = player.activeFileURL { SenkoAudioPreviewView(fileURL: url) }
        }
    }

    private var capsuleContent: some View {
        HStack(spacing: 0) {
            Button { player.showFullPreview = true } label: {
                Image(systemName: "waveform").senkoIcon(SenkoIconSize.inline).foregroundStyle(SenkoColor.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
            }
            Button { player.togglePlayPause() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .senkoIcon(SenkoIconSize.control, weight: .semibold).foregroundStyle(SenkoColor.ink)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
            }
            Button { player.stop() } label: {
                Image(systemName: "xmark").senkoIcon(SenkoIconSize.small, weight: .semibold).foregroundStyle(SenkoColor.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 11)
        .frame(width: capsuleWidth, height: capsuleHeight)
        .background(.ultraThinMaterial, in: Capsule())
        .shadow(color: SenkoColor.shadow, radius: SenkoElevation.menu, y: 4)
    }
}
