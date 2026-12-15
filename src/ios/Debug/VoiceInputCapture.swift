#if DEBUG
import Foundation

final class CapturedVoiceInput {
    let id = UUID().uuidString
    let capturedAt = Date()
    let model: String?
    let language: String?
    let onDeviceRecognition: Bool?
    let byteCount: Int
    let sampleRate: Int
    let channels: Int
    let bitsPerSample: Int
    let durationSeconds: Double
    let vadSegmentCount: Int
    let vadEndReason: String?
    let vadRunningDuration: Double?
    let audioData: Data
    let sessionId: String?
    private let mutex = NSLock()
    private var completeAudio: Data?
    private var completeDuration: Double?
    private var wasTruncated = false

    private func locked<T>(_ operation: () -> T) -> T {
        mutex.lock(); defer { mutex.unlock() }
        return operation()
    }
    var fullSessionAudio: Data? {
        get { locked { completeAudio } }
        set { locked { completeAudio = newValue } }
    }
    var fullSessionDurationSeconds: Double? {
        get { locked { completeDuration } }
        set { locked { completeDuration = newValue } }
    }
    var fullSessionTruncated: Bool {
        get { locked { wasTruncated } }
        set { locked { wasTruncated = newValue } }
    }

    init(audioData: Data, model: String?, language: String?, onDeviceRecognition: Bool?,
         vadSegmentCount: Int, vadEndReason: String?, vadRunningDuration: Double?, sessionId: String? = nil) {
        self.audioData = audioData
        self.model = model
        self.language = language
        self.onDeviceRecognition = onDeviceRecognition
        self.vadSegmentCount = vadSegmentCount
        self.vadEndReason = vadEndReason
        self.vadRunningDuration = vadRunningDuration
        self.sessionId = sessionId
        byteCount = audioData.count
        let header = Self.parseWavHeader(audioData)
        sampleRate = header.sampleRate
        channels = header.channels
        bitsPerSample = header.bitsPerSample
        durationSeconds = header.durationSeconds
    }

    /// Preserve the capture protocol's fixed PCM-header projection, including
    /// its declared byte rate and actual payload length rather than chunk size.
    static func parseWavHeader(_ wav: Data) -> (sampleRate: Int, channels: Int, bitsPerSample: Int, durationSeconds: Double) {
        guard wav.count >= 44, wav.prefix(4).elementsEqual("RIFF".utf8) else { return (0, 0, 0, 0) }
        let header = Array(wav.prefix(44))
        func integer(_ offset: Int, _ length: Int) -> Int {
            (0..<length).reduce(0) { result, byte in result | (Int(header[offset + byte]) << (8 * byte)) }
        }
        let rate = integer(24, 4)
        let channelCount = integer(22, 2)
        let bits = integer(34, 2)
        let bytesPerSecond = integer(28, 4)
        let duration = bytesPerSecond > 0 ? Double(wav.count - 44) / Double(bytesPerSecond) : 0
        return (rate, channelCount, bits, duration)
    }

    func toDict(includeAudio: Bool) -> [String: Any] {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var value: [String: Any] = [
            "id": id, "capturedAt": formatter.string(from: capturedAt),
            "byteCount": byteCount, "durationSeconds": durationSeconds,
            "audioFormat": ["container": sampleRate > 0 ? "wav" : "unknown", "sampleRate": sampleRate,
                            "channels": channels, "bitsPerSample": bitsPerSample],
            "vad": ["segmentCount": vadSegmentCount, "endReason": vadEndReason as Any? ?? NSNull(),
                    "runningDurationSeconds": vadRunningDuration as Any? ?? NSNull()]
        ]
        value["model"] = model
        value["language"] = language
        value["onDeviceRecognition"] = onDeviceRecognition
        value["sessionId"] = sessionId
        if includeAudio { value["audioBase64"] = audioData.base64EncodedString() }
        let full = locked { (completeAudio, completeDuration, wasTruncated) }
        if let data = full.0 {
            var details: [String: Any] = ["byteCount": data.count, "truncated": full.2]
            details["durationSeconds"] = full.1
            if includeAudio { details["audioBase64"] = data.base64EncodedString() }
            value["fullSession"] = details
        }
        return value
    }
}

/// Five ASR inputs and two recently attached full-session payloads.
final class VoiceInputCapture: @unchecked Sendable {
    static let shared = VoiceInputCapture()
    private let mutex = NSLock()
    private var entries: [CapturedVoiceInput] = []
    private var session: String?
    private struct FullAudio {
        let id: String
        let data: Data
        let duration: Double
        let truncated: Bool
        func apply(to entry: CapturedVoiceInput) {
            entry.fullSessionAudio = data
            entry.fullSessionDurationSeconds = duration
            entry.fullSessionTruncated = truncated
        }
    }
    private var pending: [FullAudio] = []
    private init() {}
    private func locked<T>(_ operation: () -> T) -> T {
        mutex.lock(); defer { mutex.unlock() }
        return operation()
    }

    func beginSession(id: String) { locked { session = id } }

    func attachFullSessionAudio(sessionId: String, audioData: Data, durationSeconds: Double, truncated: Bool) {
        locked {
            let full = FullAudio(id: sessionId, data: audioData, duration: durationSeconds, truncated: truncated)
            pending.removeAll { $0.id == sessionId }
            if pending.count == 2 { pending.removeFirst() }
            pending.append(full)
            for entry in entries where entry.sessionId == sessionId { full.apply(to: entry) }
        }
    }

    func record(audioData: Data, model: String?, language: String?, onDeviceRecognition: Bool?,
                vadSegmentCount: Int, vadEndReason: String?, vadRunningDuration: Double?) {
        locked {
            let entry = CapturedVoiceInput(audioData: audioData, model: model, language: language,
                onDeviceRecognition: onDeviceRecognition, vadSegmentCount: vadSegmentCount,
                vadEndReason: vadEndReason, vadRunningDuration: vadRunningDuration, sessionId: session)
            if let full = pending.last(where: { $0.id == session }) { full.apply(to: entry) }
            if entries.count == 5 { entries.removeFirst() }
            entries.append(entry)
        }
    }

    func getAll(includeAudio: Bool) -> [[String: Any]] {
        locked { entries.map { $0.toDict(includeAudio: includeAudio) } }
    }

    func clear() {
        locked {
            entries.removeAll(keepingCapacity: true)
            pending.removeAll(keepingCapacity: true)
        }
    }
}
#endif
