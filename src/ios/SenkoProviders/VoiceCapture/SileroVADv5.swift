import Accelerate
import Foundation

/// Pure-Swift + Accelerate implementation of Silero VAD v5 (16 kHz, MIT license).
/// Replaces the 21 MB RealTimeCutVAD / ONNX Runtime dependency with the exact
/// same 309k-parameter neural network (~482 KB compressed fp16 weights).
struct SileroVADWeights: Sendable {
    static let expectedFloatCount = 309_633

    let stftBasis: [Float]  // [258, 256]
    let enc0W: [Float]      // [128, 129 * 3]
    let enc0B: [Float]      // [128]
    let enc1W: [Float]      // [64, 128 * 3]
    let enc1B: [Float]      // [64]
    let enc2W: [Float]      // [64, 64 * 3]
    let enc2B: [Float]      // [64]
    let enc3W: [Float]      // [128, 64 * 3]
    let enc3B: [Float]      // [128]
    let rnnWih: [Float]     // [512, 128]
    let rnnWhh: [Float]     // [512, 128]
    let rnnBias: [Float]    // [512] = bias_ih + bias_hh
    let decW: [Float]       // [128]
    let decB: Float

    private static let lock = NSLock()
    private nonisolated(unsafe) static var cached: SileroVADWeights?

    static func loadBundled() -> SileroVADWeights? {
        lock.lock()
        defer { lock.unlock() }
        if let cached { return cached }
        guard let url = Bundle.main.url(forResource: "silero_vad_v5_16k.bin", withExtension: "xz"),
              let compressed = try? Data(contentsOf: url),
              let raw = try? (compressed as NSData).decompressed(using: .lzma) as Data,
              let loaded = SileroVADWeights(data: raw) else {
            return nil
        }
        cached = loaded
        return loaded
    }

    init?(data: Data) {
        let headerBytes = 8
        let expectedBytes = headerBytes + Self.expectedFloatCount * MemoryLayout<UInt16>.size
        guard data.count == expectedBytes,
              data[0] == 0x53, data[1] == 0x56, data[2] == 0x35, data[3] == 0x46 else { // "SV5F"
            return nil
        }
        let version = data.subdata(in: 4..<8).withUnsafeBytes { $0.load(as: UInt32.self).littleEndian }
        guard version == 1 else { return nil }

        var floats = [Float](repeating: 0, count: Self.expectedFloatCount)
        data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            let src = base.advanced(by: headerBytes).assumingMemoryBound(to: UInt16.self)
            for i in 0..<Self.expectedFloatCount {
                floats[i] = Float(Float16(bitPattern: UInt16(littleEndian: src[i])))
            }
        }

        var cursor = 0
        func take(_ count: Int) -> [Float] {
            defer { cursor += count }
            return Array(floats[cursor..<(cursor + count)])
        }

        stftBasis = take(258 * 256)
        enc0W = take(128 * 129 * 3)
        enc0B = take(128)
        enc1W = take(64 * 128 * 3)
        enc1B = take(64)
        enc2W = take(64 * 64 * 3)
        enc2B = take(64)
        enc3W = take(128 * 64 * 3)
        enc3B = take(128)
        rnnWih = take(512 * 128)
        rnnWhh = take(512 * 128)
        let bih = take(512)
        let bhh = take(512)
        var combinedBias = [Float](repeating: 0, count: 512)
        vDSP_vadd(bih, 1, bhh, 1, &combinedBias, 1, 512)
        rnnBias = combinedBias
        decW = take(128)
        decB = take(1)[0]
    }
}

/// Stateful per-stream Silero VAD v5 16 kHz evaluator (512 samples / 32 ms per step).
final class SileroVADv5Engine {
    static let frameSamples = 512
    private static let contextSamples = 64

    private let w: SileroVADWeights
    private var context = [Float](repeating: 0, count: contextSamples)
    private var h = [Float](repeating: 0, count: 128)
    private var c = [Float](repeating: 0, count: 128)

    // Reusable scratch buffers (zero heap allocations per 32 ms frame).
    private var padded = [Float](repeating: 0, count: 640)
    private var stftCols = [Float](repeating: 0, count: 256 * 4)
    private var stftOut = [Float](repeating: 0, count: 258 * 4)
    private var mag = [Float](repeating: 0, count: 129 * 4)
    private var colBuf = [Float](repeating: 0, count: 129 * 3 * 4)
    private var y0 = [Float](repeating: 0, count: 128 * 4)
    private var y1 = [Float](repeating: 0, count: 64 * 2)
    private var y2 = [Float](repeating: 0, count: 64)
    private var y3 = [Float](repeating: 0, count: 128)
    private var gatesIH = [Float](repeating: 0, count: 512)
    private var gatesHH = [Float](repeating: 0, count: 512)
    private var gates = [Float](repeating: 0, count: 512)
    private var hRelu = [Float](repeating: 0, count: 128)

    init?(weights: SileroVADWeights? = SileroVADWeights.loadBundled()) {
        guard let weights else { return nil }
        self.w = weights
    }

    func reset() {
        for i in 0..<context.count { context[i] = 0 }
        for i in 0..<h.count { h[i] = 0; c[i] = 0 }
    }

    /// Evaluates one 512-sample 16 kHz mono float32 frame and returns speech probability in [0, 1].
    func process(frame: UnsafeBufferPointer<Float>) -> Float {
        precondition(frame.count == Self.frameSamples)

        // 1. Prepend 64-sample context + 512 new samples, then reflect-pad 64 samples on the right.
        for i in 0..<64 { padded[i] = context[i] }
        for i in 0..<512 { padded[64 + i] = frame[i] }
        for i in 0..<64 { context[i] = frame[448 + i] }
        for i in 0..<64 { padded[576 + i] = padded[574 - i] }

        // 2. STFT: 4 overlapping 256-sample frames (hop 128) -> [256, 4] column-major in row-major layout.
        for t in 0..<4 {
            let base = t * 128
            for k in 0..<256 {
                stftCols[k * 4 + t] = padded[base + k]
            }
        }
        vDSP_mmul(w.stftBasis, 1, stftCols, 1, &stftOut, 1, 258, 4, 256)

        // Magnitude: sqrt(re^2 + im^2) for 129 bins x 4 frames.
        for idx in 0..<(129 * 4) {
            let re = stftOut[idx]
            let im = stftOut[idx + 129 * 4]
            mag[idx] = sqrtf(re * re + im * im)
        }

        // 3. Encoder Conv1d stack (all kernel=3, pad=1, ReLU).
        conv1dReLU(input: mag, cin: 129, tin: 4, weight: w.enc0W, bias: w.enc0B, cout: 128, stride: 1, output: &y0)
        conv1dReLU(input: y0, cin: 128, tin: 4, weight: w.enc1W, bias: w.enc1B, cout: 64, stride: 2, output: &y1)
        conv1dReLU(input: y1, cin: 64, tin: 2, weight: w.enc2W, bias: w.enc2B, cout: 64, stride: 2, output: &y2)
        conv1dReLU(input: y2, cin: 64, tin: 1, weight: w.enc3W, bias: w.enc3B, cout: 128, stride: 1, output: &y3)

        // 4. Single-step LSTM (hidden = 128, PyTorch gate order: i, f, g, o).
        vDSP_mmul(w.rnnWih, 1, y3, 1, &gatesIH, 1, 512, 1, 128)
        vDSP_mmul(w.rnnWhh, 1, h, 1, &gatesHH, 1, 512, 1, 128)
        vDSP_vadd(gatesIH, 1, gatesHH, 1, &gates, 1, 512)
        vDSP_vadd(gates, 1, w.rnnBias, 1, &gates, 1, 512)

        for k in 0..<128 {
            let ig = 1.0 / (1.0 + expf(-gates[k]))
            let fg = 1.0 / (1.0 + expf(-gates[128 + k]))
            let gg = tanhf(gates[256 + k])
            let og = 1.0 / (1.0 + expf(-gates[384 + k]))
            let ck = fg * c[k] + ig * gg
            c[k] = ck
            let hk = og * tanhf(ck)
            h[k] = hk
            hRelu[k] = hk > 0 ? hk : 0
        }

        // 5. Decoder: ReLU(h) -> 1x1 Conv -> Sigmoid.
        var dot: Float = 0
        vDSP_dotpr(w.decW, 1, hRelu, 1, &dot, 128)
        return 1.0 / (1.0 + expf(-(dot + w.decB)))
    }

    private func conv1dReLU(
        input: [Float], cin: Int, tin: Int,
        weight: [Float], bias: [Float], cout: Int,
        stride: Int, output: inout [Float]
    ) {
        let tout = (tin + 2 - 3) / stride + 1
        let kRows = cin * 3
        // Build im2col matrix [cin * 3, tout] matching weight layout [cout, cin * 3].
        for ic in 0..<cin {
            let xBase = ic * tin
            let rowBase = ic * 3
            for t in 0..<tout {
                let t0 = t * stride - 1
                colBuf[(rowBase + 0) * tout + t] = (t0 >= 0 && t0 < tin) ? input[xBase + t0] : 0
                let t1 = t0 + 1
                colBuf[(rowBase + 1) * tout + t] = (t1 >= 0 && t1 < tin) ? input[xBase + t1] : 0
                let t2 = t0 + 2
                colBuf[(rowBase + 2) * tout + t] = (t2 >= 0 && t2 < tin) ? input[xBase + t2] : 0
            }
        }
        vDSP_mmul(weight, 1, colBuf, 1, &output, 1, vDSP_Length(cout), vDSP_Length(tout), vDSP_Length(kRows))
        for oc in 0..<cout {
            let b = bias[oc]
            let oBase = oc * tout
            for t in 0..<tout {
                let v = output[oBase + t] + b
                output[oBase + t] = v > 0 ? v : 0
            }
        }
    }
}

/// Drop-in replacement for RealTimeCutVADLibrary's VADWrapper: resamples incoming
/// hardware audio to 16 kHz, evaluates Silero VAD v5 on 512-sample frames, and
/// drives the start/end sliding-window speech state machine.
final class SileroVADProcessor {
    enum Event {
        case start
        case end(Data)
        case update(Data)
    }

    private let engine: SileroVADv5Engine
    private let inputSampleRate: Double
    private let startProbability: Float
    private let endProbability: Float
    private let startTrueRatio: Float
    private let endFalseRatio: Float
    private let startFrameCount: Int
    private let endFrameCount: Int
    private let onEvent: (Event) -> Void

    private var resamplePhase: Double = 0
    private var previousSample: Float = 0
    private var hasPreviousSample = false
    private var decimateSum: Float = 0
    private var decimateCount: Int = 0
    private var pending16k: [Float] = []
    private var pendingReadIndex = 0

    private var speaking = false
    private var startWindow: [Bool] = []
    private var startWindowIndex = 0
    private var startWindowFilled = 0
    private var startTrueCount = 0

    private var endWindow: [Bool] = []
    private var endWindowIndex = 0
    private var endWindowFilled = 0
    private var endFalseCount = 0

    private var activeSegment16k: [Float] = []

    init?(
        sampleRate: Double,
        startProbability: Float,
        endProbability: Float,
        voiceStartTrueRatio: Float,
        voiceEndFalseRatio: Float,
        voiceStartFrameCount: Int32,
        voiceEndFrameCount: Int32,
        onEvent: @escaping (Event) -> Void
    ) {
        guard let engine = SileroVADv5Engine() else { return nil }
        self.engine = engine
        self.inputSampleRate = sampleRate > 0 ? sampleRate : 16_000
        self.startProbability = startProbability
        self.endProbability = endProbability
        self.startTrueRatio = voiceStartTrueRatio
        self.endFalseRatio = voiceEndFalseRatio
        self.startFrameCount = max(1, Int(voiceStartFrameCount))
        self.endFrameCount = max(1, Int(voiceEndFrameCount))
        self.onEvent = onEvent
        self.startWindow = [Bool](repeating: false, count: self.startFrameCount)
        self.endWindow = [Bool](repeating: false, count: self.endFrameCount)
        self.pending16k.reserveCapacity(2048)
    }

    func process(samples: [Float]) {
        guard !samples.isEmpty else { return }
        appendResampledTo16k(samples)

        let frameSize = SileroVADv5Engine.frameSamples
        while pending16k.count - pendingReadIndex >= frameSize {
            let start = pendingReadIndex
            let prob: Float = pending16k.withUnsafeBufferPointer { buf in
                let slice = UnsafeBufferPointer(rebasing: buf[start..<(start + frameSize)])
                return engine.process(frame: slice)
            }
            handleFrame(start: start, length: frameSize, probability: prob)
            pendingReadIndex += frameSize
        }

        if pendingReadIndex > 0 {
            if pendingReadIndex == pending16k.count {
                pending16k.removeAll(keepingCapacity: true)
                pendingReadIndex = 0
            } else if pendingReadIndex >= 4096 {
                pending16k.removeFirst(pendingReadIndex)
                pendingReadIndex = 0
            }
        }
    }

    private func handleFrame(start: Int, length: Int, probability: Float) {
        if !speaking {
            let isVoice = probability >= startProbability
            if startWindowFilled < startFrameCount {
                startWindow[startWindowIndex] = isVoice
                if isVoice { startTrueCount += 1 }
                startWindowFilled += 1
            } else {
                if startWindow[startWindowIndex] { startTrueCount -= 1 }
                startWindow[startWindowIndex] = isVoice
                if isVoice { startTrueCount += 1 }
            }
            startWindowIndex = (startWindowIndex + 1) % startFrameCount

            if startWindowFilled == startFrameCount,
               Float(startTrueCount) / Float(startFrameCount) >= startTrueRatio {
                speaking = true
                resetEndWindow()
                activeSegment16k.removeAll(keepingCapacity: true)
                activeSegment16k.append(contentsOf: pending16k[start..<(start + length)])
                onEvent(.start)
            }
        } else {
            activeSegment16k.append(contentsOf: pending16k[start..<(start + length)])
            let frameData = pending16k[start..<(start + length)].withUnsafeBytes { Data($0) }
            onEvent(.update(frameData))

            let isSilence = probability < endProbability
            if endWindowFilled < endFrameCount {
                endWindow[endWindowIndex] = isSilence
                if isSilence { endFalseCount += 1 }
                endWindowFilled += 1
            } else {
                if endWindow[endWindowIndex] { endFalseCount -= 1 }
                endWindow[endWindowIndex] = isSilence
                if isSilence { endFalseCount += 1 }
            }
            endWindowIndex = (endWindowIndex + 1) % endFrameCount

            if endWindowFilled == endFrameCount,
               Float(endFalseCount) / Float(endFrameCount) >= endFalseRatio {
                speaking = false
                resetStartWindow()
                let wav = CapturePCM.wav(activeSegment16k, rate: 16_000)
                activeSegment16k.removeAll(keepingCapacity: true)
                onEvent(.end(wav))
            }
        }
    }

    private func resetStartWindow() {
        for i in 0..<startWindow.count { startWindow[i] = false }
        startWindowIndex = 0
        startWindowFilled = 0
        startTrueCount = 0
    }

    private func resetEndWindow() {
        for i in 0..<endWindow.count { endWindow[i] = false }
        endWindowIndex = 0
        endWindowFilled = 0
        endFalseCount = 0
    }

    private func appendResampledTo16k(_ samples: [Float]) {
        let rate = Int(inputSampleRate.rounded())
        if rate == 16_000 {
            pending16k.append(contentsOf: samples)
            return
        }
        if rate == 48_000 {
            // Fast 3:1 boxcar decimation for the standard 48 kHz iOS microphone rate.
            for s in samples {
                decimateSum += s
                decimateCount += 1
                if decimateCount == 3 {
                    pending16k.append(decimateSum * (1.0 / 3.0))
                    decimateSum = 0
                    decimateCount = 0
                }
            }
            return
        }
        // General linear resampler for 8 kHz, 24 kHz, 44.1 kHz, etc.
        let step = inputSampleRate / 16_000.0
        for s in samples {
            if !hasPreviousSample {
                previousSample = s
                hasPreviousSample = true
                continue
            }
            while resamplePhase < 1.0 {
                let t = Float(resamplePhase)
                pending16k.append(previousSample + (s - previousSample) * t)
                resamplePhase += step
            }
            resamplePhase -= 1.0
            previousSample = s
        }
    }
}
