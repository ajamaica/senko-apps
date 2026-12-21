import AVFoundation
import CoreAudio
import Foundation

/// Canonical PCM16 WAV conversion. One converter owns the whole stream,
/// including the final drain, rather than restarting at each callback boundary.
enum NativeSpeechWAV {
    static func copy(_ source: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let result = AVAudioPCMBuffer(pcmFormat: source.format, frameCapacity: source.frameLength) else { return nil }
        result.frameLength = source.frameLength
        let input = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: source.audioBufferList))
        let output = UnsafeMutableAudioBufferListPointer(result.mutableAudioBufferList)
        guard input.count == output.count else { return nil }
        for index in input.indices {
            let count = Int(input[index].mDataByteSize)
            guard count <= Int(output[index].mDataByteSize), let from = input[index].mData, let to = output[index].mData else { return nil }
            to.copyMemory(from: from, byteCount: count)
        }
        return result
    }

    static func encode(_ buffers: [AVAudioPCMBuffer], cancelled: () -> Bool = { false }) throws -> Data {
        guard let first = buffers.first, !buffers.isEmpty else { throw VoiceProviderError.parseError(AppLocalized("Speech synthesis could not produce playable audio.")) }
        let inputFormat = first.format
        let rate = inputFormat.sampleRate.isFinite && inputFormat.sampleRate > 0 ? inputFormat.sampleRate : 22050
        let channels = max(inputFormat.channelCount, 1)
        guard buffers.allSatisfy({ $0.format == inputFormat }),
              let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: rate, channels: channels, interleaved: true),
              let converter = AVAudioConverter(from: inputFormat, to: format),
              let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096) else {
            throw VoiceProviderError.parseError(AppLocalized("Speech synthesis could not produce playable audio."))
        }
        var next = 0
        var pcm = Data()
        while true {
            if cancelled() { throw CancellationError() }
            output.frameLength = 0
            var error: NSError?
            let previousInput = next
            let status = converter.convert(to: output, error: &error) { _, state in
                guard next < buffers.count else { state.pointee = .endOfStream; return nil }
                let buffer = buffers[next]
                next += 1
                state.pointee = .haveData
                return buffer
            }
            if status == .error { throw VoiceProviderError.parseError(error?.localizedDescription ?? AppLocalized("Speech synthesis could not produce playable audio.")) }
            for buffer in UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: output.audioBufferList)) {
                if let bytes = buffer.mData, buffer.mDataByteSize > 0 { pcm.append(bytes.assumingMemoryBound(to: UInt8.self), count: Int(buffer.mDataByteSize)) }
            }
            if status == .endOfStream { break }
            if output.frameLength == 0 && next == previousInput {
                throw VoiceProviderError.parseError(AppLocalized("Speech synthesis could not produce playable audio."))
            }
        }
        guard !pcm.isEmpty else { throw VoiceProviderError.parseError(AppLocalized("Speech synthesis could not produce playable audio.")) }
        return try wave(samples: pcm, rate: rate, channels: channels)
    }

    private static func wave(samples: Data, rate: Double, channels: AVAudioChannelCount) throws -> Data {
        guard rate >= 1, rate <= Double(UInt32.max), channels <= UInt32(UInt16.max / 2),
              samples.count <= Int(UInt32.max) - 36 else { throw VoiceProviderError.parseError(AppLocalized("Speech synthesis could not produce playable audio.")) }
        let sampleRate = UInt32(rate)
        let block = UInt32(channels) * 2
        guard sampleRate <= UInt32.max / block else { throw VoiceProviderError.parseError(AppLocalized("Speech synthesis could not produce playable audio.")) }
        var result = Data()
        func word(_ value: UInt32, count: Int) { for byte in 0..<count { result.append(UInt8(truncatingIfNeeded: value >> (byte * 8))) } }
        func tag(_ value: String) { result.append(contentsOf: value.utf8) }
        tag("RIFF"); word(UInt32(samples.count) + 36, count: 4); tag("WAVEfmt ")
        word(16, count: 4); word(1, count: 2); word(channels, count: 2)
        word(sampleRate, count: 4); word(sampleRate * block, count: 4); word(block, count: 2); word(16, count: 2)
        tag("data"); word(UInt32(samples.count), count: 4); result.append(samples)
        return result
    }
}

final class NativeSynthesisOperation: @unchecked Sendable {
    let completion = NativeSpeechOperation<Data>()
    private let lock = NSLock()
    private var closed = false
    private var buffers: [AVAudioPCMBuffer] = []

    func receive(_ buffer: AVAudioBuffer) {
        guard let pcm = buffer as? AVAudioPCMBuffer else { return }
        lock.lock()
        guard !closed, !completion.isFinished else { lock.unlock(); return }
        if pcm.frameLength > 0 {
            guard let owned = NativeSpeechWAV.copy(pcm) else {
                closed = true
                buffers.removeAll()
                lock.unlock()
                completion.finish(.failure(VoiceProviderError.parseError(AppLocalized("Speech synthesis could not produce playable audio."))))
                return
            }
            buffers.append(owned)
            lock.unlock()
            return
        }
        closed = true
        let input = buffers
        buffers.removeAll()
        lock.unlock()
        DispatchQueue.global(qos: .userInitiated).async { [completion] in
            do { completion.finish(.success(try NativeSpeechWAV.encode(input, cancelled: { completion.isFinished }))) }
            catch { completion.finish(.failure(error)) }
        }
    }

    func cancel() {
        lock.lock()
        closed = true
        buffers.removeAll()
        lock.unlock()
        completion.finish(.failure(CancellationError()))
    }
}
