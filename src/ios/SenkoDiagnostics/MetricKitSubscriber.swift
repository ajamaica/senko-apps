import Foundation
import MetricKit

private let logger = AppLogger(category: "MetricKit")

/// Receives Apple's crash and hang diagnostics (delivered on the launch after
/// the event) and exit-count metrics.
final class MetricKitSubscriber: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    /// Called with each rendered crash diagnostic; returns true when the stack
    /// was merged into an existing report so no new file is needed.
    private let mergeCrash: (MetricKitReport.Rendered, DateInterval) -> Bool
    private let store: CrashReportStore

    init(store: CrashReportStore, mergeCrash: @escaping (MetricKitReport.Rendered, DateInterval) -> Bool) {
        self.store = store
        self.mergeCrash = mergeCrash
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for payload in payloads {
            let window = DateInterval(start: min(payload.timeStampBegin, payload.timeStampEnd),
                                      end: max(payload.timeStampBegin, payload.timeStampEnd))
            for crash in payload.crashDiagnostics ?? [] {
                guard let json = Self.json(crash.jsonRepresentation()) else { continue }
                let rendered = MetricKitReport.render(diagnosticJSON: json, kind: .crash, window: window)
                logger.error("[MetricKit] \(rendered.title)")
                if !mergeCrash(rendered, window) {
                    store.write(rendered.text, date: rendered.date)
                }
            }
            for hang in payload.hangDiagnostics ?? [] {
                guard let json = Self.json(hang.jsonRepresentation()) else { continue }
                let ms = Int(hang.hangDuration.converted(to: .milliseconds).value)
                let rendered = MetricKitReport.render(diagnosticJSON: json, kind: .hang(durationMs: ms), window: window)
                logger.warning("[MetricKit] \(rendered.title)")
                store.write(rendered.text, date: rendered.date)
            }
        }
    }

    func didReceive(_ payloads: [MXMetricPayload]) {
        for payload in payloads {
            guard let exits = payload.applicationExitMetrics else { continue }
            let fg = exits.foregroundExitData
            let bg = exits.backgroundExitData
            logger.info(
                "[MetricKit] exits \(RunContext.timestamp(payload.timeStampBegin))…\(RunContext.timestamp(payload.timeStampEnd)) "
                + "fg(normal=\(fg.cumulativeNormalAppExitCount) badAccess=\(fg.cumulativeBadAccessExitCount) "
                + "watchdog=\(fg.cumulativeAppWatchdogExitCount) abnormal=\(fg.cumulativeAbnormalExitCount) "
                + "memLimit=\(fg.cumulativeMemoryResourceLimitExitCount)) "
                + "bg(normal=\(bg.cumulativeNormalAppExitCount) memLimit=\(bg.cumulativeMemoryResourceLimitExitCount) "
                + "memPressure=\(bg.cumulativeMemoryPressureExitCount) watchdog=\(bg.cumulativeAppWatchdogExitCount) "
                + "taskTimeout=\(bg.cumulativeBackgroundTaskAssertionTimeoutExitCount) cpu=\(bg.cumulativeCPUResourceLimitExitCount))"
            )
        }
    }

    private static func json(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}
