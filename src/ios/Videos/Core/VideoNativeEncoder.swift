import AVFoundation
import VideoToolbox
import Foundation

/// AVFoundation performs platform encoding; every picture and audio block
/// comes from the revision-checked FilmCraft timeline.
final class VideoNativeEncoder: @unchecked Sendable {
    private let writer: AVAssetWriter
    private let video: AVAssetWriterInput
    private let audio: AVAssetWriterInput
    private let pixels: AVAssetWriterInputPixelBufferAdaptor
    private let hdr: Bool
    private let width: Int
    private let height: Int
    private let sampleRate: Int32
    private var format: CMAudioFormatDescription?
    init(url: URL, width: Int, height: Int, sampleRate: Int32, hdr: Bool = false) throws {
        self.width = width; self.height = height; self.sampleRate = sampleRate; self.hdr = hdr
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        var settings: [String: Any] = [AVVideoCodecKey: hdr ? AVVideoCodecType.hevc : AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: max(1_000_000, width * height * 5), AVVideoProfileLevelKey: hdr ? kVTProfileLevel_HEVC_Main10_AutoLevel as String : AVVideoProfileLevelH264HighAutoLevel]]
        if hdr { settings[AVVideoColorPropertiesKey] = [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020, AVVideoTransferFunctionKey: AVVideoTransferFunction_SMPTE_ST_2084_PQ, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020] }
        guard writer.canApply(outputSettings: settings, forMediaType: .video) else { throw VideoSession.Failure(message: AppLocalized("The native video codec is unavailable.")) }
        video = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128000])
        video.expectsMediaDataInRealTime = false; audio.expectsMediaDataInRealTime = false
        pixels = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: hdr ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height, kCVPixelBufferIOSurfacePropertiesKey as String: [:]])
        guard writer.canAdd(video), writer.canAdd(audio) else { throw VideoSession.Failure(message: AppLocalized("The native codec cannot accept this sequence.")) }
        writer.add(video); writer.add(audio)
        var asbd = AudioStreamBasicDescription(mSampleRate: Double(sampleRate), mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 2, mBitsPerChannel: 16, mReserved: 0)
        guard CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format) == noErr else { throw VideoSession.Failure(message: AppLocalized("Could not configure native timeline audio.")) }
        guard writer.startWriting() else { throw writer.error ?? VideoSession.Failure(message: AppLocalized("The native encoder could not start.")) }
        writer.startSession(atSourceTime: .zero)
    }
    /// The audio input wants more samples (it never blocks the caller).
    var wantsAudio: Bool { !audioFinished && audio.isReadyForMoreMediaData }
    private var videoFinished = false, audioFinished = false
    /// Waits for `input`. AVAssetWriter interleaves its inputs, so it holds the video input back
    /// until the audio covers a window past the current picture: while video waits, `feed`
    /// appends the next audio block whenever the audio input asks for one (true: it appended one).
    private func ready(_ input: AVAssetWriterInput, transfer: VideoTransfer, feed: (() throws -> Bool)? = nil) throws {
        var deadline = Date().addingTimeInterval(10)
        while !input.isReadyForMoreMediaData {
            try transfer.check()
            guard writer.status == .writing else { throw writer.error ?? VideoSession.Failure(message: AppLocalized("Native encoding failed.")) }
            if let feed, input === video, wantsAudio, try feed() {
                deadline = Date().addingTimeInterval(10); continue
            }
            guard Date() < deadline else { throw VideoSession.Failure(message: AppLocalized("The native encoder stopped accepting frames.")) }
            Thread.sleep(forTimeInterval: 0.002)
        }
    }
    /// `feedAudio` appends the timeline's next audio block without waiting (`appendAudio`'s
    /// `wait: false`; true: it appended one); it runs while the video input waits for audio.
    func appendVideo(_ data: Data, time: CMTime, transfer: VideoTransfer, feedAudio: (() throws -> Bool)? = nil) throws {
        let bytesPerPixel = hdr ? 8 : 4
        guard data.count == 8 + width * height * bytesPerPixel else { throw VideoSession.Failure(message: AppLocalized("The renderer returned an incomplete picture.")) }
        try ready(video, transfer: transfer, feed: feedAudio)
        guard let pool = pixels.pixelBufferPool else { throw VideoSession.Failure(message: AppLocalized("The native codec has no pixel buffer pool.")) }
        var buffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer) == kCVReturnSuccess, let buffer else { throw VideoSession.Failure(message: AppLocalized("Could not allocate a native video frame.")) }
        CVPixelBufferLockBaseAddress(buffer, [])
        do {
            defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
            try data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
                if hdr {
                    guard CVPixelBufferGetPlaneCount(buffer) == 2,
                          let yBase = CVPixelBufferGetBaseAddressOfPlane(buffer, 0),
                          let uvBase = CVPixelBufferGetBaseAddressOfPlane(buffer, 1) else {
                        throw VideoSession.Failure(message: AppLocalized("The native codec cannot expose 10-bit picture planes."))
                    }
                    let yStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0), uvStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
                    func rgb(_ x: Int, _ y: Int) -> (Double, Double, Double) {
                        let at = 8 + (y * width + x) * 8
                        func component(_ channel: Int) -> Double {
                            let value = Double(Float16(bitPattern: UInt16(littleEndian: bytes.loadUnaligned(fromByteOffset: at + channel * 2, as: UInt16.self))))
                            return value.isFinite ? min(1, max(0, value)) : 0
                        }
                        return (component(0), component(1), component(2))
                    }
                    func put(_ base: UnsafeMutableRawPointer, _ offset: Int, _ value: Double) {
                        base.storeBytes(of: (UInt16(min(1023, max(0, Int(value.rounded())))) << 6).littleEndian, toByteOffset: offset, as: UInt16.self)
                    }
                    for y in 0..<height { for x in 0..<width {
                        let (r, g, b) = rgb(x, y)
                        put(yBase, y * yStride + x * 2, 64 + 876 * (0.2627 * r + 0.6780 * g + 0.0593 * b))
                        if x % 2 == 0 && y % 2 == 0 {
                            var red = 0.0, green = 0.0, blue = 0.0
                            for dy in 0...1 { for dx in 0...1 { let (r, g, b) = rgb(x + dx, y + dy); red += r / 4; green += g / 4; blue += b / 4 } }
                            let luma = 0.2627 * red + 0.6780 * green + 0.0593 * blue
                            put(uvBase, y / 2 * uvStride + x * 2, 512 + 896 * (blue - luma) / (2 * (1 - 0.0593)))
                            put(uvBase, y / 2 * uvStride + x * 2 + 2, 512 + 896 * (red - luma) / (2 * (1 - 0.2627)))
                        }
                    } }
                } else {
                    guard let target = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else {
                        throw VideoSession.Failure(message: AppLocalized("The native codec cannot expose a picture buffer."))
                    }
                    let stride = CVPixelBufferGetBytesPerRow(buffer)
                    for y in 0..<height { for x in 0..<width {
                        let source = 8 + (y * width + x) * 4, destination = y * stride + x * 4
                        target[destination] = bytes[source + 2]; target[destination + 1] = bytes[source + 1]
                        target[destination + 2] = bytes[source]; target[destination + 3] = bytes[source + 3]
                    } }
                }
            }
        }
        guard pixels.append(buffer, withPresentationTime: time) else { throw writer.error ?? VideoSession.Failure(message: AppLocalized("The native codec rejected a video frame.")) }
    }
    /// Appends a block of 16-bit stereo audio. With `wait` false it never waits for the audio
    /// input (it is called from `ready`'s wait for video): false when the input is not ready, and
    /// the block was not appended.
    @discardableResult
    func appendAudio(_ data: Data, start: Int64, frames: Int, transfer: VideoTransfer, wait: Bool = true) throws -> Bool {
        guard data.count == 8 + frames * 4 else { throw VideoSession.Failure(message: AppLocalized("The mixer returned an incomplete audio block.")) }
        if wait { try ready(audio, transfer: transfer) } else if !audio.isReadyForMoreMediaData { return false }
        var block: CMBlockBuffer?
        let size = frames * 4
        guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: size, blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0, dataLength: size, flags: 0, blockBufferOut: &block) == kCMBlockBufferNoErr, let block else { throw VideoSession.Failure(message: AppLocalized("Could not allocate native audio.")) }
        let copied = data.withUnsafeBytes { bytes in CMBlockBufferReplaceDataBytes(with: bytes.baseAddress!.advanced(by: 8), blockBuffer: block, offsetIntoDestination: 0, dataLength: size) }
        guard copied == kCMBlockBufferNoErr else { throw VideoSession.Failure(message: AppLocalized("Could not copy native audio.")) }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: sampleRate), presentationTimeStamp: CMTime(value: start, timescale: sampleRate), decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        var sampleSize = 4
        guard CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format, sampleCount: frames, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 1, sampleSizeArray: &sampleSize, sampleBufferOut: &sample) == noErr, let sample, audio.append(sample) else { throw writer.error ?? VideoSession.Failure(message: AppLocalized("The native codec rejected timeline audio.")) }
        return true
    }
    /// No more pictures: the audio input no longer waits for video.
    func finishVideo() { if !videoFinished { videoFinished = true; video.markAsFinished() } }
    func finishAudio() { if !audioFinished { audioFinished = true; audio.markAsFinished() } }
    func finish() async throws {
        finishVideo(); finishAudio()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? VideoSession.Failure(message: AppLocalized("Native encoding did not finish.")) }
    }
    func cancel() { writer.cancelWriting() }
}
