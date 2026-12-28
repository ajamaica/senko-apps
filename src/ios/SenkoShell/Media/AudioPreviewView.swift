import SwiftUI
import UIKit

/// Full player for one audio file. `GlobalAudioPlayer` owns playback, so closing
/// this leaves the mini player running.
struct SenkoAudioPreviewView: View {
    let fileURL: URL
    private let startsPlayback: Bool
    @ObservedObject private var player = GlobalAudioPlayer.shared
    @StateObject private var cover = AudioPreviewArtworkState()
    @Environment(\.dismiss) private var dismiss
    @State private var destination: Destination?
    @State private var sideRail = WindowMetrics.hasSideRail()

    private enum Destination: String, Identifiable {
        case share, export
        var id: String { rawValue }
    }

    init(fileURL: URL, startsPlayback: Bool = true) {
        self.fileURL = fileURL
        self.startsPlayback = startsPlayback
    }

    var body: some View {
        NavigationStack {
            GeometryReader { space in
                let side = min(300, max(96, min(space.size.width - 48, space.size.height * 0.45)))
                ScrollView {
                    VStack(spacing: 24) {
                        AudioCover(image: cover.image).frame(width: side, height: side).frame(maxWidth: .infinity)
                        AudioTitleBlock(url: fileURL)
                        AudioScrubber(player: player)
                        AudioTransport(player: player)
                    }
                    .padding(24).frame(maxWidth: 540).frame(maxWidth: .infinity)
                }
                .scrollContentBackground(.hidden)
            }
            .background { backdrop }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            // On iPhone Duo's side rail the ✕ and Save/Share leave the bar and stack there as rail circles.
            .sideRailActions(sideRail) {
                closeButton
                Button { destination = .export } label: { SenkoCircleLabel(symbol: "square.and.arrow.down") }
                    .buttonStyle(.senkoCircle).accessibilityLabel("Save").accessibilityIdentifier("audio.save")
                Button { destination = .share } label: { SenkoCircleLabel(symbol: "square.and.arrow.up") }
                    .buttonStyle(.senkoCircle).accessibilityLabel("Share").accessibilityIdentifier("audio.share")
            }
            .tracksSideRail($sideRail)
        }
        // An audio file the mini player already holds keeps playing where it is.
        .task(id: fileURL) {
            if startsPlayback && !player.isActive(url: fileURL) { player.play(url: fileURL) }
            await cover.load(fileURL)
        }
        .sheet(item: $destination) { target in
            switch target {
            case .share: SenkoShareSheet(url: fileURL)
            case .export: AudioPreviewExport(url: fileURL)
            }
        }
    }

    private var closeButton: some View {
        Button { dismiss() } label: { SenkoCircleLabel(symbol: "xmark") }
            .buttonStyle(.senkoCircle).accessibilityLabel("Close").accessibilityIdentifier("audio.close")
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if !sideRail {
            ToolbarItem(placement: .cancellationAction) { closeButton }
                .sharedBackgroundVisibility(.hidden)
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Save", systemImage: "square.and.arrow.down") { destination = .export }
                    .accessibilityIdentifier("audio.save")
                Button("Share", systemImage: "square.and.arrow.up") { destination = .share }
                    .accessibilityIdentifier("audio.share")
            }
        }
        ToolbarItemGroup(placement: .bottomBar) {
            AudioSpeedMenu(player: player)
            Spacer()
            Button("Minimize", systemImage: "pip") { dismiss() }.accessibilityIdentifier("audio.minimize")
        }
    }

    @ViewBuilder private var backdrop: some View {
        if let image = cover.image {
            Image(uiImage: image).resizable().scaledToFill().overlay(.ultraThinMaterial)
                .overlay(cover.tint.opacity(0.25)).ignoresSafeArea().clipped()
        } else {
            SenkoColor.paper.ignoresSafeArea()
        }
    }
}

private struct AudioCover: View {
    let image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit().accessibilityIdentifier("audio.artwork")
            } else {
                RoundedRectangle(cornerRadius: SenkoRadius.lg).fill(SenkoColor.surface)
                    .overlay {
                        // style: exception (Camera and media overlays: the waveform stands in for the recording's artwork)
                        Image(systemName: "waveform").font(.system(size: 64, weight: .light)).foregroundStyle(SenkoColor.ember)
                    }
                    .accessibilityIdentifier("audio.placeholder")
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: SenkoRadius.lg))
        .shadow(color: SenkoColor.shadow, radius: SenkoElevation.menu, y: 6)
    }
}

private struct AudioTitleBlock: View {
    let url: URL

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(url.deletingPathExtension().lastPathComponent)
                .senkoType(.title).lineLimit(2).accessibilityIdentifier("audio.title")
            Text(AudioPreviewFormat.kind(of: url)).senkoType(.body).foregroundStyle(SenkoColor.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct AudioScrubber: View {
    @ObservedObject var player: GlobalAudioPlayer

    private var duration: Double { AudioPreviewFormat.duration(player.duration) }
    private var position: Binding<Double> {
        Binding(get: { AudioPreviewFormat.position(player.currentTime, duration: duration) },
                set: { player.debouncedSeek(to: AudioPreviewFormat.position($0, duration: duration)) })
    }

    var body: some View {
        VStack(spacing: 8) {
            // style: exception (Camera and media overlays: the audio scrubber, a position bar on media)
            Slider(value: position, in: 0...max(1, duration)) { Text("Playback position") }
                .disabled(duration == 0).accessibilityIdentifier("audio.seek")
            HStack {
                Text(AudioPreviewFormat.time(player.currentTime)).accessibilityIdentifier("audio.elapsed")
                Spacer()
                Text(AudioPreviewFormat.time(duration)).accessibilityIdentifier("audio.duration")
            }
            .senkoType(.caption).monospacedDigit().foregroundStyle(SenkoColor.secondary)
        }
        // A media scrubber: time runs left to right in every language.
        .keepsLeftToRight()
    }
}

private struct AudioTransport: View {
    @ObservedObject var player: GlobalAudioPlayer

    var body: some View {
        HStack(spacing: 40) {
            Button { player.skip(by: -10) } label: {
                Image(systemName: "gobackward.10").senkoIcon(SenkoIconSize.large)
            }
            .accessibilityLabel(Text("Back 10 seconds"))
            .accessibilityIdentifier("audio.back")
            Button { player.togglePlayPause() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").senkoIcon(SenkoIconSize.display)
            }
            .accessibilityLabel(player.isPlaying ? Text("Pause") : Text("Play"))
            .accessibilityIdentifier("audio.play")
            Button { player.skip(by: 10) } label: {
                Image(systemName: "goforward.10").senkoIcon(SenkoIconSize.large)
            }
            .accessibilityLabel(Text("Forward 10 seconds"))
            .accessibilityIdentifier("audio.forward")
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, minHeight: 52).disabled(!player.isLoaded)
        // Transport: back on the left, forward on the right, in every language.
        .keepsLeftToRight()
    }
}

// style: exception (System alerts, menus and lists: the player's system speed menu)
private struct AudioSpeedMenu: View {
    @ObservedObject var player: GlobalAudioPlayer

    var body: some View {
        Menu {
            ForEach(AudioPreviewFormat.rates, id: \.self) { rate in
                Button { player.setRate(rate) } label: {
                    if player.rate == rate {
                        Label("Speed \(AudioPreviewFormat.rate(rate))", systemImage: "checkmark")
                    } else {
                        Text("Speed \(AudioPreviewFormat.rate(rate))")
                    }
                }
                .accessibilityIdentifier("audio.rate.\(rate)")
            }
        } label: {
            Label(AudioPreviewFormat.rate(player.rate), systemImage: "speedometer")
        }
        .accessibilityIdentifier("audio.rate")
    }
}

/// Copies the file out through the system document picker.
struct AudioPreviewExport: UIViewControllerRepresentable {
    let url: URL

    static func controller(for url: URL) -> UIDocumentPickerViewController {
        UIDocumentPickerViewController(forExporting: [url], asCopy: true)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController { Self.controller(for: url) }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
}
