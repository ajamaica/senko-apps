import Foundation

/// DSP state is owned by the detector's serial inference queue.
struct CaptureGain {
    private(set) var gain: Float = 1
    private(set) var noise: Float = 0.003

    mutating func process(_ input: [Float], speaking: Bool) -> [Float] {
        guard !input.isEmpty else { return [] }
        let rms = Float(sqrt(input.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(input.count)))
        let target: Float
        if rms < noise * 2.5 {
            target = 1
            if !speaking { noise = min(0.02, max(0.0005, noise + (rms - noise) * (rms < noise ? 0.05 : 0.005))) }
        } else { target = min(6, max(1, 0.12 / max(rms, 0.0001))) }
        gain += (target - gain) * 0.3
        return gain > 1.01 ? input.map { tanh($0 * gain) } : input
    }
}

/// A rolling window drops whole chunks without shifting minutes of PCM per tap.
struct CaptureSampleWindow {
    private var chunks: [[Float]] = []
    private var head = 0
    private var offset = 0
    private(set) var count = 0

    mutating func append(_ samples: [Float], limit: Int) {
        guard !samples.isEmpty else { return }
        chunks.append(samples)
        count += samples.count
        var excess = max(0, count - max(0, limit))
        count -= excess
        while excess > 0 {
            let available = chunks[head].count - offset
            if available <= excess { excess -= available; chunks[head] = []; head += 1; offset = 0 }
            else { offset += excess; excess = 0 }
        }
        if head > 512 && head * 2 > chunks.count { chunks.removeFirst(head); head = 0 }
    }

    func suffix(_ requested: Int) -> [Float] {
        let wanted = min(count, max(0, requested))
        guard wanted > 0 else { return [] }
        var result = [Float](repeating: 0, count: wanted)
        var remaining = wanted
        for index in (head..<chunks.count).reversed() {
            let chunk = chunks[index]
            let available = chunk.count - (index == head ? offset : 0)
            let copied = min(available, remaining)
            result.replaceSubrange((remaining - copied)..<remaining, with: chunk.suffix(copied))
            remaining -= copied
            if remaining == 0 { break }
        }
        return result
    }

    mutating func take() -> [Float] { let result = suffix(count); self = Self(); return result }
}

struct CaptureSegments {
    var rate: Double = 48000
    var speaking = false
    var horizon = 0
    var segment: [Float] = []
    var raw = CaptureSampleWindow()

    mutating func append(_ samples: [Float], maximumSeconds: Double) -> [Float]? {
        raw.append(samples, limit: Int(rate * 300))
        if speaking {
            segment.append(contentsOf: samples)
            if Double(segment.count) >= rate * maximumSeconds { let result = segment; segment = []; return result }
        } else { horizon = min(raw.count, horizon + samples.count) }
        return nil
    }
    mutating func begin() {
        if segment.isEmpty { segment = raw.suffix(min(Int(rate * 1.5), horizon)) }
        speaking = true
    }
    mutating func end() -> [Float] {
        speaking = false
        let result = segment
        segment = []
        horizon = 0
        return result
    }
}

enum CapturePCM {
    static func bytes(_ samples: [Float]) -> Data { samples.withUnsafeBytes { Data($0) } }
    static func wav(_ samples: [Float], rate: Double) -> Data {
        guard rate.isFinite, rate >= 1, rate <= Double(UInt32.max / 2), samples.count <= (Int(UInt32.max) - 36) / 2 else { return Data() }
        let size = samples.count * 2
        var result = Data(capacity: 44 + size)
        func tag(_ text: String) { result.append(contentsOf: text.utf8) }
        func word(_ number: UInt32, _ length: Int) { for i in 0..<length { result.append(UInt8(truncatingIfNeeded: number >> (8 * i))) } }
        tag("RIFF"); word(UInt32(size + 36), 4); tag("WAVEfmt ")
        word(16, 4); word(1, 2); word(1, 2); word(UInt32(rate), 4); word(UInt32(rate) * 2, 4)
        word(2, 2); word(16, 2); tag("data"); word(UInt32(size), 4)
        for sample in samples {
            let value = sample.isFinite ? min(1, max(-1, sample)) : 0
            word(UInt32(UInt16(bitPattern: Int16(value * 32767))), 2)
        }
        return result
    }
}
