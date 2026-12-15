import Foundation

enum WaveformSamples {
    static func barCount(width: CGFloat) -> Int {
        guard width.isFinite, width > 0 else { return 1 }
        return max(1, Int(width * 0.8 / 6))
    }

    static func height(at bar: Int, count: Int, levels: [Float]) -> CGFloat {
        guard !levels.isEmpty, count > 0 else { return 4 }
        let position = min(levels.count - 1, max(0, bar) * levels.count / count)
        let sample = levels[position]
        let amplitude = sample.isFinite ? min(1, max(0, sample)) : 0
        return 4 + CGFloat(amplitude) * 28
    }
}
