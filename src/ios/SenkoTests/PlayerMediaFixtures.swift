import AVFoundation
import CoreVideo
import Foundation

struct PlayerMediaFixtures {
    let folder: URL
    let audio: URL
    let clip: URL
    let silent: URL
    let text: URL

    static func make() async throws -> Self {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("player-bridge-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let wave = folder.appendingPathComponent("tone.wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 88_200)!
        buffer.frameLength = 88_200
        for index in 0..<88_200 { buffer.floatChannelData![0][index] = Float(sin(Double(index) * 2 * .pi * 440 / 44_100)) * 0.001 }
        do { let file = try AVAudioFile(forWriting: wave, settings: format.settings); try file.write(from: buffer) }
        let audio = folder.appendingPathComponent("tone.m4a")
        guard let audioExport = AVAssetExportSession(asset: AVURLAsset(url: wave), presetName: AVAssetExportPresetAppleM4A) else { throw Failure.cannotExport }
        try await audioExport.export(to: audio, as: .m4a)
        let video = try await makeVideo(folder.appendingPathComponent("video.mov"), width: 320, height: 240)
        let silent = try await makeVideo(folder.appendingPathComponent("noaudio.mov"), width: 160, height: 90)
        let composition = AVMutableComposition()
        let videoAsset = AVURLAsset(url: video), audioAsset = AVURLAsset(url: audio)
        let videoTracks = try await videoAsset.loadTracks(withMediaType: .video)
        let audioTracks = try await audioAsset.loadTracks(withMediaType: .audio)
        guard let videoTrack = videoTracks.first, let audioTrack = audioTracks.first,
              let v = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let a = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw Failure.missingTrack }
        let range = CMTimeRange(start: .zero, duration: CMTime(seconds: 1, preferredTimescale: 600))
        try v.insertTimeRange(range, of: videoTrack, at: .zero)
        try a.insertTimeRange(range, of: audioTrack, at: .zero)
        let clip = folder.appendingPathComponent("clip.mp4")
        guard let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else { throw Failure.cannotExport }
        try await export.export(to: clip, as: .mp4)
        let text = folder.appendingPathComponent("note.txt")
        try Data("This is not media.".utf8).write(to: text)
        return .init(folder: folder, audio: audio, clip: clip, silent: silent, text: text)
    }

    private static func makeVideo(_ url: URL, width: Int, height: Int) async throws -> URL {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width, AVVideoHeightKey: height])
        let attributes: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: attributes)
        guard writer.canAdd(input) else { throw Failure.cannotWrite }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? Failure.cannotWrite }
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<30 {
            let deadline = Date(timeIntervalSinceNow: 5)
            while !input.isReadyForMoreMediaData {
                guard Date() < deadline, writer.status == .writing else { throw writer.error ?? Failure.cannotWrite }
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            guard let pool = adaptor.pixelBufferPool else { throw Failure.cannotWrite }
            var pixel: CVPixelBuffer?
            guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixel) == kCVReturnSuccess, let pixel else { throw Failure.cannotWrite }
            CVPixelBufferLockBaseAddress(pixel, [])
            if let bytes = CVPixelBufferGetBaseAddress(pixel) { memset(bytes, 0, CVPixelBufferGetBytesPerRow(pixel) * height) }
            CVPixelBufferUnlockBaseAddress(pixel, [])
            guard adaptor.append(pixel, withPresentationTime: CMTime(value: Int64(frame), timescale: 30)) else { throw writer.error ?? Failure.cannotWrite }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: 1, timescale: 1))
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? Failure.cannotWrite }
        return url
    }
    private enum Failure: Error { case cannotExport, missingTrack, cannotWrite }
}
