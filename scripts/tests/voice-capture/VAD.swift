import Foundation

public enum SL { case SAMPLERATE_8, SAMPLERATE_16, SAMPLERATE_24, SAMPLERATE_48 }
public enum SMVER { case v4, v5 }
public protocol VADDelegate: NSObjectProtocol {
    func voiceStarted()
    func voiceEnded(withWavData: Data!)
    func voiceDidContinue(withPCMFloat: Data!)
}
public final class VADWrapper: NSObject {
    public weak var delegate: VADDelegate?
    public static var latest: VADWrapper?
    public static var creationFails = false
    public static var onProcess: (() -> Void)?
    public var sampleRate = SL.SAMPLERATE_48
    public var endFrames: Int32 = 0
    public var startFrames: Int32 = 0
    public var thresholds: [Float] = []
    public var model: SMVER?
    private let lock = NSLock()
    private var samples: [Float] = []
    private var lastCount = 0
    public var lastBatchCount: Int { lock.lock(); defer { lock.unlock() }; return lastCount }
    public var processedSamples: Int { lock.lock(); defer { lock.unlock() }; return samples.count }
    public init?(_ fixture: Bool = true) {
        if Self.creationFails { return nil }
        super.init()
        Self.latest = self
    }
    public func setSileroModel(_ version: SMVER) { model = version }
    public func setSamplerate(_ value: SL) { sampleRate = value }
    public func setThresholdWithVadStartDetectionProbability(_ a: Float, vadEndDetectionProbability b: Float, voiceStartVadTrueRatio c: Float, voiceEndVadFalseRatio d: Float, voiceStartFrameCount e: Int32, voiceEndFrameCount f: Int32) { thresholds = [a, b, c, d]; startFrames = e; endFrames = f }
    public func processAudioData(withBuffer buffer: UnsafePointer<Float>!, count: UInt) { lock.lock(); lastCount = Int(count); samples.append(contentsOf: UnsafeBufferPointer(start: buffer, count: Int(count))); lock.unlock(); Self.onProcess?() }
}
