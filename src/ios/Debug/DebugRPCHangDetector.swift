#if DEBUG
import Foundation

enum DebugRPCHangDetector {
    static func start(params: [String: Any]) -> [String: Any] {
        let value = (params["thresholdMs"] as? Double) ?? (params["thresholdMs"] as? Int).map(Double.init) ?? 100
        let started = HangDetector.start(withThresholdMs: value)
        return ["ok": started, "isRunning": HangDetector.isRunning, "thresholdMs": HangDetector.thresholdMs]
    }
    static func stop() -> [String: Any] {
        HangDetector.stop()
        return ["ok": true, "isRunning": HangDetector.isRunning]
    }
    static func dump(params: [String: Any]) -> [String: Any] {
        let last = UInt(max(0, params["last"] as? Int ?? 20))
        let events = HangDetector.dumpLast(last, clear: params["clear"] as? Bool ?? false)
        let rows: [[String: Any]] = events.map { event in
            ["timestamp": event.timestamp, "durationMs": event.durationMs,
             "runLoopActivity": event.runLoopActivity,
             "frames": event.frames.map { frame -> [String: Any] in
                var value: [String: Any] = ["address": String(format: "0x%llx", UInt64(frame.address)),
                                             "offset": String(format: "0x%llx", UInt64(frame.imageOffset))]
                if let image = frame.imageName { value["image"] = image }
                if let symbol = frame.symbol { value["symbol"] = symbol }
                return value
             }]
        }
        return ["count": rows.count, "events": rows, "isRunning": HangDetector.isRunning,
                "thresholdMs": HangDetector.thresholdMs]
    }
    static func clear() -> [String: Any] {
        HangDetector.clearEvents()
        return ["ok": true]
    }
}
#endif
