import Darwin
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

@main struct VideoNativeCodecProbe {
    static func main() async throws {
        setbuf(stdout, nil)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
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
        CGImageDestinationAddImage(destination, image, nil); checkTrue(CGImageDestinationFinalize(destination))
        var wav = Data()
        func u16(_ value: UInt16) { var little = value.littleEndian; withUnsafeBytes(of: &little) { wav.append(contentsOf: $0) } }
        func u32(_ value: UInt32) { var little = value.littleEndian; withUnsafeBytes(of: &little) { wav.append(contentsOf: $0) } }
        wav.append(contentsOf: "RIFF".utf8); u32(32036); wav.append(contentsOf: "WAVEfmt ".utf8); u32(16); u16(1); u16(1); u32(16000); u32(32000); u16(2); u16(16); wav.append(contentsOf: "data".utf8); u32(32000)
        for sample in 0..<16000 { u16(UInt16(bitPattern: Int16(sin(Double(sample) * 2 * .pi * 440 / 16000) * 12000))) }
        try wav.write(to: root.appendingPathComponent("assets/tone.wav"))
        func importFile(_ name: String) throws -> VideoJSON { try JSONDecoder().decode(VideoJSON.self, from: session.call(7, VideoJSON.object(["name": .string(name)]).data()).bytes)["output"]["items"].array[0] }
        let picture = try importFile("picture.png"), sound = try importFile("tone.wav")
        _ = try edit("timeline.place", ["item": picture, "track": .string("V1"), "audio": .bool(false), "duration": .integer(254016000000)])
        _ = try edit("timeline.place", ["item": sound, "track": .string("A1"), "video": .bool(false)])
        try session.close()
        let worker = VideosWorker()
        _ = try await worker.open(VideoProject(id: UUID(), title: "Codec fixture", modified: Date(), root: root, duration: 1, thumbnail: root.appendingPathComponent("thumbnail.png")))
        let output = try await worker.nativeExport(transfer: VideoTransfer(), gpu: false, playback: false)
        try await worker.close()
        let asset = AVURLAsset(url: output)
        let tracks = try await asset.load(.tracks)
        let video = tracks.first { $0.mediaType == .video }!, audio = tracks.first { $0.mediaType == .audio }!
        let duration = try await asset.load(.duration)
        checkEqual(duration.seconds, 1, accuracy: 0.05)
        let reader = try AVAssetReader(asset: asset)
        let pixels = AVAssetReaderTrackOutput(track: video, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        let samples = AVAssetReaderTrackOutput(track: audio, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsNonInterleaved: false])
        reader.add(pixels); reader.add(samples); checkTrue(reader.startReading())
        var count = 0
        while let sample = pixels.copyNextSampleBuffer() {
            checkEqual(CMSampleBufferGetPresentationTimeStamp(sample).seconds, Double(count) / 24, accuracy: 0.0001)
            if count == 0 {
                let buffer = CMSampleBufferGetImageBuffer(sample)!
                CVPixelBufferLockBaseAddress(buffer, .readOnly); defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
                let data = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self), stride = CVPixelBufferGetBytesPerRow(buffer)
                let top = stride * 24 + 80 * 4, bottom = stride * 72 + 80 * 4
                print("Decoded BGRA top:", Array(UnsafeBufferPointer(start: data.advanced(by: top), count: 4)), "bottom:", Array(UnsafeBufferPointer(start: data.advanced(by: bottom), count: 4)))
                checkGreater(data[top + 2], 220); checkLess(data[top], 35)
                checkGreater(data[bottom], 220); checkLess(data[bottom + 2], 35)
            }
            count += 1
        }
        checkEqual(count, 24)
        var peak: Int32 = 0, audioFrames = 0
        while let sample = samples.copyNextSampleBuffer() {
            audioFrames += CMSampleBufferGetNumSamples(sample)
            let block = CMSampleBufferGetDataBuffer(sample)!, length = CMBlockBufferGetDataLength(block)
            var data = [Int16](repeating: 0, count: length / 2)
            let status = data.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: $0.baseAddress!) }
            checkEqual(status, noErr)
            for value in data { peak = max(peak, abs(Int32(value))) }
        }
        checkGreater(peak, 500); checkGreater(audioFrames, 47000); checkLess(audioFrames, 50000)
        checkEqual(reader.status, .completed)
        _ = try await worker.open(VideoProject(id: UUID(), title: "Codec fixture", modified: Date(), root: root, duration: 1, thumbnail: png))
        let filesBefore = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("exports").path)
        let cancelled = try VideoTransfer(); cancelled.cancel()
        do { _ = try await worker.nativeExport(transfer: cancelled, gpu: false, playback: false); fail("Expected cancellation") }
        catch is CancellationError {}
        let filesAfter = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("exports").path)
        checkEqual(Set(filesBefore), Set(filesAfter))
        try await worker.close()
        print("Native codec: decoded orientation, 24 frame timestamps, audible PCM, duration and cancellation cleanup passed.")
    }
}

private func checkTrue(_ value: Bool) { precondition(value) }
private func checkEqual<T: Equatable>(_ lhs: T, _ rhs: T) { precondition(lhs == rhs, "Expected \(rhs), got \(lhs)") }
private func checkEqual(_ lhs: Double, _ rhs: Double, accuracy: Double) { precondition(abs(lhs - rhs) <= accuracy, "Expected \(rhs), got \(lhs)") }
private func checkGreater<T: Comparable>(_ lhs: T, _ rhs: T) { precondition(lhs > rhs, "Expected \(lhs) > \(rhs)") }
private func checkLess<T: Comparable>(_ lhs: T, _ rhs: T) { precondition(lhs < rhs, "Expected \(lhs) < \(rhs)") }
private func fail(_ message: String) { preconditionFailure(message) }
