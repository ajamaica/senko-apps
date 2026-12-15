import AVFoundation
import CoreImage.CIFilterBuiltins
import SwiftUI

enum AudioPreviewFormat {
    static let rates: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 2]

    static func duration(_ value: Double) -> Double { value.isFinite && value > 0 ? value : 0 }

    static func position(_ value: Double, duration: Double) -> Double {
        min(Self.duration(value), Self.duration(duration))
    }

    static func time(_ value: Double) -> String {
        guard let total = Int(exactly: value.rounded(.down)), total >= 0 else { return "0:00" }
        let seconds = total % 60
        return "\(total / 60):\(seconds < 10 ? "0" : "")\(seconds)"
    }

    static func rate(_ value: Float) -> String {
        value.formatted(.number.locale(Locale(identifier: "en_US_POSIX")).precision(.fractionLength(0...2))) + "x"
    }

    /// "MP3 audio", or plain "Audio" for a file with no extension.
    static func kind(of url: URL) -> String {
        let name = url.pathExtension.uppercased()
        return name.isEmpty ? AppLocalized("Audio") : AppLocalized("\(name) audio")
    }
}

/// Embedded cover art with its average color.
struct AudioPreviewArtwork: Sendable {
    let data: Data
    let red: Double
    let green: Double
    let blue: Double
}

actor AudioPreviewArtworkLoader {
    static let shared = AudioPreviewArtworkLoader()
    private let renderer = CIContext(options: [.workingColorSpace: NSNull()])

    func load(_ url: URL) async -> AudioPreviewArtwork? {
        let asset = AVURLAsset(url: url)
        for format in [AVMetadataFormat.iTunesMetadata, .id3Metadata, .isoUserData] {
            guard !Task.isCancelled else { return nil }
            if let items = try? await asset.loadMetadata(for: format), let artwork = await firstArtwork(in: items) {
                return artwork
            }
        }
        guard !Task.isCancelled, let common = try? await asset.load(.commonMetadata) else { return nil }
        return await firstArtwork(in: common)
    }

    private func firstArtwork(in items: [AVMetadataItem]) async -> AudioPreviewArtwork? {
        for item in items where item.commonKey == .commonKeyArtwork {
            guard !Task.isCancelled else { return nil }
            if let data = try? await item.load(.dataValue), let artwork = sampled(data) { return artwork }
        }
        return nil
    }

    private func sampled(_ data: Data) -> AudioPreviewArtwork? {
        guard let image = CIImage(data: data) else { return nil }
        let average = CIFilter.areaAverage()
        average.inputImage = image
        average.extent = image.extent
        guard let output = average.outputImage else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        renderer.render(output, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                        format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        return AudioPreviewArtwork(data: data, red: Double(pixel[0]) / 255,
                                   green: Double(pixel[1]) / 255, blue: Double(pixel[2]) / 255)
    }
}

@MainActor
final class AudioPreviewArtworkState: ObservableObject {
    private static var blankTint: Color { SenkoColor.surface }

    @Published private(set) var image: UIImage?
    @Published private(set) var tint = AudioPreviewArtworkState.blankTint
    private var request = UUID()

    func load(_ url: URL, using read: @Sendable (URL) async -> AudioPreviewArtwork? = {
        await AudioPreviewArtworkLoader.shared.load($0)
    }, decode: @escaping @Sendable (Data) async -> UIImage? = { AudioPreviewArtworkState.decode($0) }) async {
        let token = UUID()
        request = token
        image = nil
        tint = Self.blankTint
        guard let artwork = await read(url), request == token, !Task.isCancelled else { return }
        let data = artwork.data
        let decoded = await Task.detached(priority: .userInitiated) { await decode(data) }.value
        guard request == token, !Task.isCancelled, let decoded else { return }
        // style: exception (Camera and media overlays: a tint taken from the track's own artwork)
        tint = Color(red: artwork.red, green: artwork.green, blue: artwork.blue)
        image = decoded
    }

    /// `UIImage(data:)` alone defers the pixels to the first draw, which is on main.
    nonisolated static func decode(_ data: Data) -> UIImage? {
        guard let image = UIImage(data: data) else { return nil }
        return image.preparingForDisplay() ?? image
    }
}
