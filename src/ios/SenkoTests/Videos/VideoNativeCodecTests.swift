import XCTest
import AVFoundation
import ImageIO
import UniformTypeIdentifiers
@testable import Senko

final class VideoNativeCodecTests: XCTestCase {
    func testNativeCodecPreservesPictureAudioTimingAndCleansCancellation() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try Self.makeFixture(root: root, seconds: 1)
        let png = root.appendingPathComponent("assets/picture.png")
        let worker = VideosWorker()
        _ = try await worker.open(VideoProject(id: UUID(), title: "Codec fixture", modified: Date(), root: root, duration: 1, thumbnail: root.appendingPathComponent("thumbnail.png")))
        let output = try await worker.nativeExport(transfer: VideoTransfer(), gpu: false)
        try await worker.close()
        let asset = AVURLAsset(url: output)
        let tracks = try await asset.load(.tracks)
        let video = tracks.first { $0.mediaType == .video }!, audio = tracks.first { $0.mediaType == .audio }!
        let duration = try await asset.load(.duration)
        XCTAssertEqual(duration.seconds, 1, accuracy: 0.05)
        let reader = try AVAssetReader(asset: asset)
        let pixels = AVAssetReaderTrackOutput(track: video, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        let samples = AVAssetReaderTrackOutput(track: audio, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsNonInterleaved: false])
        reader.add(pixels); reader.add(samples); XCTAssertTrue(reader.startReading())
        var count = 0
        while let sample = pixels.copyNextSampleBuffer() {
            XCTAssertEqual(CMSampleBufferGetPresentationTimeStamp(sample).seconds, Double(count) / 24, accuracy: 0.0001)
            if count == 0 {
                let buffer = CMSampleBufferGetImageBuffer(sample)!
                CVPixelBufferLockBaseAddress(buffer, .readOnly); defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
                let data = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self), stride = CVPixelBufferGetBytesPerRow(buffer)
                let top = stride * 24 + 80 * 4, bottom = stride * 72 + 80 * 4
                XCTAssertGreaterThan(data[top + 2], 220); XCTAssertLessThan(data[top], 35)
                XCTAssertGreaterThan(data[bottom], 220); XCTAssertLessThan(data[bottom + 2], 35)
            }
            count += 1
        }
        XCTAssertEqual(count, 24)
        var peak: Int32 = 0, audioFrames = 0
        while let sample = samples.copyNextSampleBuffer() {
            audioFrames += CMSampleBufferGetNumSamples(sample)
            let block = CMSampleBufferGetDataBuffer(sample)!, length = CMBlockBufferGetDataLength(block)
            var data = [Int16](repeating: 0, count: length / 2)
            let status = data.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: $0.baseAddress!) }
            XCTAssertEqual(status, noErr)
            for value in data { peak = max(peak, abs(Int32(value))) }
        }
        XCTAssertGreaterThan(peak, 500); XCTAssertGreaterThan(audioFrames, 47000); XCTAssertLessThan(audioFrames, 50000)
        XCTAssertEqual(reader.status, .completed)
        _ = try await worker.open(VideoProject(id: UUID(), title: "Codec fixture", modified: Date(), root: root, duration: 1, thumbnail: png))
        let filesBefore = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("exports").path)
        let cancelled = try VideoTransfer(); cancelled.cancel()
        do { _ = try await worker.nativeExport(transfer: cancelled, gpu: false); XCTFail("Expected cancellation") }
        catch is CancellationError {}
        let filesAfter = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("exports").path)
        XCTAssertEqual(Set(filesBefore), Set(filesAfter))
        try await worker.close()
    }

    /// Regression: sequences longer than ~1 s with audio stalled AVAssetWriter's video input. The
    /// whole duration of picture and sound must arrive, ending together.
    func testNativeExportWritesThreeSecondsOfPictureAndAudio() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try Self.makeFixture(root: root, seconds: 3)
        let worker = VideosWorker()
        _ = try await worker.open(VideoProject(id: UUID(), title: "Codec fixture", modified: Date(), root: root, duration: 3, thumbnail: root.appendingPathComponent("thumbnail.png")))
        let output = try await worker.nativeExport(transfer: VideoTransfer(), gpu: false)
        try await worker.close()
        let asset = AVURLAsset(url: output)
        let tracks = try await asset.load(.tracks)
        let video = try XCTUnwrap(tracks.first { $0.mediaType == .video }), audio = try XCTUnwrap(tracks.first { $0.mediaType == .audio })
        let duration = try await asset.load(.duration)
        XCTAssertEqual(duration.seconds, 3, accuracy: 0.05)
        let reader = try AVAssetReader(asset: asset)
        let pixels = AVAssetReaderTrackOutput(track: video, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        let samples = AVAssetReaderTrackOutput(track: audio, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsNonInterleaved: false])
        reader.add(pixels); reader.add(samples); XCTAssertTrue(reader.startReading())
        var count = 0, last: CMSampleBuffer?
        func assertColors(_ sample: CMSampleBuffer, _ label: String) {
            let buffer = CMSampleBufferGetImageBuffer(sample)!
            CVPixelBufferLockBaseAddress(buffer, .readOnly); defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            let data = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self), stride = CVPixelBufferGetBytesPerRow(buffer)
            let top = stride * 24 + 80 * 4, bottom = stride * 72 + 80 * 4
            XCTAssertGreaterThan(data[top + 2], 220, label); XCTAssertLessThan(data[top], 35, label)
            XCTAssertGreaterThan(data[bottom], 220, label); XCTAssertLessThan(data[bottom + 2], 35, label)
        }
        while let sample = pixels.copyNextSampleBuffer() {
            XCTAssertEqual(CMSampleBufferGetPresentationTimeStamp(sample).seconds, Double(count) / 24, accuracy: 0.0001)
            if count == 0 { assertColors(sample, "first frame") }
            last = sample; count += 1
        }
        XCTAssertEqual(count, 72)
        if let last { assertColors(last, "last frame") }
        var audioFrames = 0, audioEnd = 0.0, lateEnergy = 0
        var firstAudio: CMTime?
        while let sample = samples.copyNextSampleBuffer() {
            let n = CMSampleBufferGetNumSamples(sample)
            audioFrames += n
            let start = CMSampleBufferGetPresentationTimeStamp(sample)
            if firstAudio == nil { firstAudio = start }
            audioEnd = max(audioEnd, start.seconds + Double(n) / 48000)
            if start.seconds > 2.5 {
                let block = CMSampleBufferGetDataBuffer(sample)!, length = CMBlockBufferGetDataLength(block)
                var data = [Int16](repeating: 0, count: length / 2)
                _ = data.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: $0.baseAddress!) }
                lateEnergy = max(lateEnergy, data.map { abs(Int($0)) }.max() ?? 0)
            }
        }
        XCTAssertEqual(reader.status, .completed)
        // Exact timing: the sound starts with the picture and ends with it, within one AAC packet.
        XCTAssertEqual(try XCTUnwrap(firstAudio).seconds, 0, accuracy: 1 / 48000)
        XCTAssertEqual(audioFrames, 3 * 48000, accuracy: 1024)
        XCTAssertEqual(audioEnd, 3, accuracy: 1024 / 48000)
        XCTAssertGreaterThan(lateEnergy, 500, "the tone must still play in the last half second")
    }

    /// An empty sequence has nothing to encode: a clear message, no file left behind.
    func testNativeExportOfAnEmptySequenceSaysSo() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try VideoSession(root: root, create: VideoJSON.object(["name": .string("Empty"), "width": .integer(160), "height": .integer(96), "fps": .integer(24)]).data()).close()
        let worker = VideosWorker()
        _ = try await worker.open(VideoProject(id: UUID(), title: "Empty", modified: Date(), root: root, duration: 0, thumbnail: root.appendingPathComponent("thumbnail.png")))
        do { _ = try await worker.nativeExport(transfer: VideoTransfer(), gpu: false); XCTFail("Expected a failure") }
        catch let error as VideoSession.Failure { XCTAssertEqual(error.message, "The sequence is empty. Add a clip before exporting.") }
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("exports").path)) ?? [], [])
        try await worker.close()
    }

    /// A 160x96 24 fps project: a red-over-blue still on V1 for `seconds`, a 440 Hz 16 kHz tone of
    /// the same length on A1.
    static func makeFixture(root: URL, seconds: Int) throws {
        let session = try VideoSession(root: root, create: VideoJSON.object(["name": .string("Codec fixture"), "width": .integer(160), "height": .integer(96), "fps": .integer(24)]).data())
        func edit(_ id: String, _ params: [String: VideoJSON]) throws -> VideoJSON {
            try JSONDecoder().decode(VideoJSON.self, from: session.call(5, VideoJSON.object(["id": .string(id), "params": .object(params)]).data()).bytes)
        }
        var rgba = [UInt8](repeating: 255, count: 160 * 96 * 4)
        for y in 0..<96 { for x in 0..<160 {
            let index = (y * 160 + x) * 4
            rgba[index] = y < 48 ? 255 : 0; rgba[index + 1] = 0; rgba[index + 2] = y < 48 ? 0 : 255
        } }
        let provider = CGDataProvider(data: Data(rgba) as CFData)!
        let image = CGImage(width: 160, height: 96, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 640, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        let png = root.appendingPathComponent("assets/picture.png")
        let destination = CGImageDestinationCreateWithURL(png as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, nil); XCTAssertTrue(CGImageDestinationFinalize(destination))
        var wav = Data()
        let count = 16000 * seconds
        func u16(_ value: UInt16) { var little = value.littleEndian; withUnsafeBytes(of: &little) { wav.append(contentsOf: $0) } }
        func u32(_ value: UInt32) { var little = value.littleEndian; withUnsafeBytes(of: &little) { wav.append(contentsOf: $0) } }
        wav.append(contentsOf: "RIFF".utf8); u32(UInt32(36 + count * 2)); wav.append(contentsOf: "WAVEfmt ".utf8); u32(16); u16(1); u16(1); u32(16000); u32(32000); u16(2); u16(16); wav.append(contentsOf: "data".utf8); u32(UInt32(count * 2))
        for sample in 0..<count { u16(UInt16(bitPattern: Int16(sin(Double(sample) * 2 * .pi * 440 / 16000) * 12000))) }
        try wav.write(to: root.appendingPathComponent("assets/tone.wav"))
        func importFile(_ name: String) throws -> VideoJSON { try JSONDecoder().decode(VideoJSON.self, from: session.call(7, VideoJSON.object(["name": .string(name)]).data()).bytes)["output"]["items"].array[0] }
        let picture = try importFile("picture.png"), sound = try importFile("tone.wav")
        _ = try edit("timeline.place", ["item": picture, "track": .string("V1"), "audio": .bool(false), "duration": .integer(254016000000 * Int64(seconds))])
        _ = try edit("timeline.place", ["item": sound, "track": .string("A1"), "video": .bool(false)])
        try session.close()
    }
}
