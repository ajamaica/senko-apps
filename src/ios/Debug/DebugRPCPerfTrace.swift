#if DEBUG
import Foundation

enum DebugRPCPerfTrace {
    static func start(params: [String: Any]) -> [String: Any] {
        PerfTrace.start(thresholdMs: params["thresholdMs"] as? Double,
                        throttleWindow: params["throttleWindow"] as? Double)
        return status().merging(["ok": true]) { _, new in new }
    }
    static func stop() -> [String: Any] {
        PerfTrace.stop()
        return ["ok": true, "isEnabled": PerfTrace.isEnabled]
    }
    static func status() -> [String: Any] {
        ["isEnabled": PerfTrace.isEnabled, "thresholdMs": PerfTrace.thresholdMs,
         "throttleWindow": PerfTrace.throttleWindow]
    }
    static func flush() -> [String: Any] {
        PerfTrace.flushAll()
        return ["ok": true]
    }
}
#endif
