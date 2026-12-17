import Foundation

/// One window of the existing microphone stream at a time. Only the listening
/// illustration uses this signal. A pose says nothing about the speaker's mood.
struct VoiceDelivery {
    enum Pose: String { case steady = "VoiceListening", soft = "VoiceSoft", lively = "VoiceLively" }
    private(set) var pose = Pose.steady
    private var baseline: (db: Double, pitch: Double)?
    private var levels: [Double] = []
    private var pitches: [Double] = []
    private var candidate = Pose.steady
    private var consecutive = 0
    private var quiet = 0
    private var window: [Double] = []
    private var rate = 0.0
    private var offset = 0

    mutating func consume(_ pcm: Data, sampleRate: Double) {
        guard sampleRate.isFinite, (8000...192000).contains(sampleRate) else { return }
        if rate != sampleRate {
            self = VoiceDelivery()
            rate = sampleRate
        }
        let step = Int(sampleRate / 8000)
        let count = pcm.count / MemoryLayout<Float>.stride
        pcm.withUnsafeBytes { bytes in
            while offset < count {
                let value = bytes.loadUnaligned(fromByteOffset: offset * MemoryLayout<Float>.stride, as: Float.self)
                window.append(value.isFinite ? Double(value) : 0)
                offset += step
                if window.count >= Int(sampleRate / Double(step) * 0.05) {
                    measure(at: sampleRate / Double(step))
                    window.removeAll(keepingCapacity: true)
                }
            }
            offset -= count
        }
    }

    // Normalized autocorrelation. Prefer the first strong peak to its harmonics.
    private mutating func measure(at sampleRate: Double) {
        let power = window.reduce(0) { $0 + $1 * $1 } / Double(window.count)
        guard power > 0.0000004 else { silence(); return }
        let last = Int(sampleRate / 72)
        var previous = 0.0, best = 0.58, period = 0
        var rising = false
        for lag in Int(sampleRate / 440)...last {
            var pair = 0.0, energy = 0.0
            for i in 0..<(window.count - last) {
                let a = window[i], b = window[i + lag]
                pair += a * b
                energy += a * a + b * b
            }
            let match = 2 * pair / (energy + 1e-12)
            if rising && previous > match && previous > best {
                best = previous
                period = lag - 1
                if best > 0.83 { break }
            }
            rising = match > previous
            previous = match
        }
        guard period > 0 else { silence(); return }
        observe(db: 10 * log10(power), pitch: sampleRate / Double(period))
    }

    private mutating func silence() {
        quiet += 1
        if quiet >= 6 {
            consecutive = 0
            if baseline != nil { levels.removeAll(); pitches.removeAll() }
        }
        if quiet >= 20 { pose = .steady }
    }

    private mutating func observe(db: Double, pitch: Double) {
        quiet = 0
        levels.append(db)
        pitches.append(pitch)
        // Establish the speaker's range from voiced frames only, then use
        // rolling medians, hysteresis and sustained changes to avoid flicker.
        guard let baseline else {
            if levels.count >= 16 {
                self.baseline = (levels.sorted()[8], pitches.sorted()[8])
                levels.removeAll()
                pitches.removeAll()
            }
            return
        }
        if levels.count > 7 { levels.removeFirst(); pitches.removeFirst() }
        guard levels.count >= 4 else { return }
        let volume = levels.sorted()[levels.count / 2] - baseline.db
        let rise = 12 * log2(pitches.sorted()[pitches.count / 2] / baseline.pitch)
        let soft = volume < (pose == .soft ? -3 : -5)
        let strong = volume > (pose == .lively ? 3 : 5) || (volume >= -2 && rise > 4 && rise < 10)
        let next: Pose = soft ? .soft : strong ? .lively : .steady
        if next != candidate { candidate = next; consecutive = 0 }
        consecutive += 1
        if consecutive >= 6 { pose = next }
    }
}
