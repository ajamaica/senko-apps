import AVFoundation
import Foundation

/// Each clip remains a complete encoded file. Only compatible PCM WAV payloads
/// may be joined; compressed responses must never have their headers stripped.
struct PlaybackAudio {
    let clips: [Data]
    let durations: [TimeInterval]
    var duration: TimeInterval { durations.reduce(0, +) }

    init(_ clips: [Data]) {
        if clips.count > 1, let joined = PlaybackWAV.join(clips) { self.clips = [joined] }
        else { self.clips = clips }
        durations = self.clips.map { clip in
            let seconds = PlaybackWAV(clip)?.duration ?? (try? AVAudioPlayer(data: clip).duration) ?? 0
            return seconds.isFinite ? max(0, seconds) : 0
        }
    }
}

struct PlaybackWAV {
    let format: Data
    let samples: Data
    let duration: Double

    init?(_ data: Data) {
        let bytes = [UInt8](data)
        func number(_ offset: Int, _ count: Int) -> UInt32 {
            (0..<count).reduce(0) { $0 | UInt32(bytes[offset + $1]) << ($1 * 8) }
        }
        func tag(_ offset: Int) -> String { String(decoding: bytes[offset..<offset + 4], as: UTF8.self) }
        guard bytes.count >= 12, tag(0) == "RIFF", tag(8) == "WAVE" else { return nil }
        let limit = Int(number(4, 4)) + 8
        guard limit <= bytes.count, limit >= 12 else { return nil }
        var cursor = 12, format: Data?, samples: Data?
        while cursor + 8 <= limit {
            let length = Int(number(cursor + 4, 4)), start = cursor + 8
            guard length <= limit - start else { return nil }
            switch tag(cursor) {
            case "fmt ": format = Data(bytes[start..<start + length])
            case "data": samples = Data(bytes[start..<start + length])
            default: break
            }
            cursor = start + length + length % 2
        }
        guard cursor <= limit, let format, format.count >= 16, let samples else { return nil }
        let f = [UInt8](format)
        let encoding = Int(f[0]) | Int(f[1]) << 8
        let block = Int(f[12]) | Int(f[13]) << 8
        let byteRate = (0..<4).reduce(UInt32(0)) { $0 | UInt32(f[8 + $1]) << ($1 * 8) }
        let channels = Int(f[2]) | Int(f[3]) << 8
        let bits = Int(f[14]) | Int(f[15]) << 8
        let sampleRate = (0..<4).reduce(UInt32(0)) { $0 | UInt32(f[4 + $1]) << ($1 * 8) }
        guard encoding == 1, channels > 0, bits > 0, bits % 8 == 0,
              block == channels * (bits / 8), sampleRate > 0,
              UInt64(byteRate) == UInt64(sampleRate) * UInt64(block),
              !samples.isEmpty, samples.count % block == 0 else { return nil }
        self.format = format; self.samples = samples
        duration = Double(samples.count) / Double(byteRate)
    }
    static func join(_ clips: [Data]) -> Data? {
        let waves = clips.compactMap(PlaybackWAV.init)
        guard waves.count == clips.count, let first = waves.first,
              waves.allSatisfy({ $0.format == first.format }) else { return nil }
        let count = waves.reduce(0) { $0 + $1.samples.count }
        let fmtSize = first.format.count, fmtPad = fmtSize % 2, samplePad = count % 2
        let size = 4 + 8 + fmtSize + fmtPad + 8 + count + samplePad
        guard size <= Int(UInt32.max) else { return nil }
        var result = Data("RIFF".utf8)
        func append(_ value: Int) { var little = UInt32(value).littleEndian; withUnsafeBytes(of: &little) { result.append(contentsOf: $0) } }
        append(size); result.append(Data("WAVEfmt ".utf8)); append(fmtSize); result.append(first.format)
        if fmtPad != 0 { result.append(0) }
        result.append(Data("data".utf8)); append(count)
        for wave in waves { result.append(wave.samples) }
        if samplePad != 0 { result.append(0) }
        return result
    }
}

struct PlaybackWindow {
    private var audioPerCharacter = 0.18
    private var synthesisPerCharacter = 0.05
    private var latency = 0.6
    mutating func observe(characters: Int, audio: Double, elapsed: Double) {
        guard characters > 0, audio.isFinite, elapsed.isFinite, audio > 0.05, elapsed > 0.01 else { return }
        let count = Double(characters)
        audioPerCharacter += 0.3 * (audio / count - audioPerCharacter)
        synthesisPerCharacter += 0.3 * (elapsed / count - synthesisPerCharacter)
        latency += 0.3 * (max(0, elapsed - synthesisPerCharacter * count) - latency)
    }
    func minimum(buffered: Double) -> Int {
        let estimate = 0.8 * (latency / max(0.02, audioPerCharacter - synthesisPerCharacter)
            + max(0, buffered) / max(0.01, audioPerCharacter))
        guard estimate.isFinite else { return 220 }
        return Int(min(220, max(8, estimate.rounded())))
    }
}
