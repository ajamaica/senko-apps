import Foundation

/// Canonical 44-byte header PCM WAV, as the capture engine writes it.
enum VoiceWavSegments {
    private static let headerSize = 44

    static func duration(_ wav: Data) -> Double {
        guard wav.count > headerSize else { return 0 }
        let byteRate = wav.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: 28, as: UInt32.self)) }
        guard byteRate > 0 else { return 0 }
        return Double(wav.count - headerSize) / Double(byteRate)
    }

    /// Nil when no segment holds audio. One segment comes back as it is. Otherwise the first header over every body.
    static func merge(_ segments: [Data]) -> Data? {
        let usable = segments.filter { $0.count > headerSize }
        guard let first = usable.first else { return nil }
        guard usable.count > 1 else { return first }
        var merged = Data(first.prefix(headerSize))
        for segment in usable { merged.append(segment.dropFirst(headerSize)) }
        write(sizeField(merged.count - 8), at: 4, in: &merged)
        write(sizeField(merged.count - headerSize), at: 40, in: &merged)
        return merged
    }

    /// WAV sizes are 32 bits; a longer recording saturates rather than wrapping or trapping.
    static func sizeField(_ size: Int) -> UInt32 { UInt32(clamping: size) }

    private static func write(_ value: UInt32, at offset: Int, in data: inout Data) {
        withUnsafeBytes(of: value.littleEndian) { bytes in
            data.replaceSubrange(data.startIndex + offset ..< data.startIndex + offset + 4, with: bytes)
        }
    }

    /// 20 levels from 32-bit float samples, for the waveform. Empty input is a flat line.
    static func waveformLevels(_ pcm: Data) -> [Float] {
        let barCount = 20
        let sampleCount = pcm.count / MemoryLayout<Float>.size
        guard sampleCount > 0 else { return Array(repeating: 0.1, count: barCount) }
        var samples = [Float](repeating: 0, count: sampleCount)
        _ = samples.withUnsafeMutableBytes { pcm.copyBytes(to: $0) }
        let chunk = max(1, sampleCount / barCount)
        return (0..<barCount).map { bar in
            let start = bar * chunk
            guard start < sampleCount else { return 0.05 }
            let window = samples[start ..< min(start + chunk, sampleCount)]
            let meanSquare = window.reduce(Float(0)) { $0 + $1 * $1 } / Float(window.count)
            guard meanSquare.isFinite else { return 0.04 }
            return min(1, max(0.04, min(1, meanSquare.squareRoot() * 14).squareRoot() * 0.95))
        }
    }
}
