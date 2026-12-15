import AVFoundation
import UIKit

@MainActor enum AudioPreviewFixtures {
    static func png(_ color: UIColor) -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16)).pngData { drawing in
            color.setFill(); drawing.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        }
    }
    static func wave(in folder: URL, seconds: Int = 60) throws -> URL {
        let url = folder.appendingPathComponent("Plain.wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: 8000, channels: 1)!
        let frames = AVAudioFrameCount(8000 * seconds)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        buffer.floatChannelData![0].initialize(repeating: 0, count: Int(frames))
        let output = try AVAudioFile(forWriting: url, settings: format.settings)
        try output.write(from: buffer)
        return url
    }
    static func covered(_ wave: URL, data: Data, name: String = "Covered") async throws -> URL {
        let url = wave.deletingLastPathComponent().appendingPathComponent(name + ".m4a")
        let asset = AVURLAsset(url: wave)
        let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A)!
        let artwork = AVMutableMetadataItem()
        artwork.identifier = .iTunesMetadataCoverArt
        artwork.value = data as NSData
        exporter.metadata = [artwork]
        try await exporter.export(to: url, as: .m4a)
        return url
    }
}
