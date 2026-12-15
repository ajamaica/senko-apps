import Foundation
import CryptoKit

enum LoopLevel: Equatable {
    case none, warning, critical
}

struct LoopCheckResult: Equatable {
    let level: LoopLevel
    let message: String?
    let warningKey: String?

    static let pass = Self(level: .none, message: nil, warningKey: nil)
}

struct ToolLoopConfig {
    var historySize: Int
    var warningThreshold: Int
    var unknownToolThreshold: Int
    var criticalThreshold: Int
    var globalCircuitBreakerThreshold: Int

    init(historySize: Int = 30, warningThreshold: Int = 10,
         unknownToolThreshold: Int = 10, criticalThreshold: Int = 20,
         globalCircuitBreakerThreshold: Int = 30) {
        let warning = max(1, warningThreshold)
        let critical = max(warning + 1, criticalThreshold)
        let circuit = max(critical + 1, globalCircuitBreakerThreshold)
        self.warningThreshold = warning
        self.unknownToolThreshold = max(1, unknownToolThreshold)
        self.criticalThreshold = critical
        self.globalCircuitBreakerThreshold = circuit
        self.historySize = max(circuit, historySize)
    }
}

/// Decides whether the next call may execute; completed results can only warn.
final class ToolLoopDetector {
    private struct Completion {
        let tool: String
        let arguments: String
        let outcome: String
        let missingTool: String?
    }

    private static let logger = AppLogger(category: "ToolLoopDetector")
    private let limits: ToolLoopConfig
    private var completions = [Completion]()
    private var warnedBuckets = [String: Int]()

    init(config: ToolLoopConfig = ToolLoopConfig()) {
        limits = config
    }

    func reset() {
        completions.removeAll(keepingCapacity: true)
        warnedBuckets.removeAll(keepingCapacity: true)
    }

    func check(toolName: String, params: [String: Any]) -> LoopCheckResult {
        evaluate(tool: toolName, params: params, mayBlock: true)
    }

    @discardableResult
    func record(toolName: String, params: [String: Any], result: String?,
                errorMessage: String? = nil, toolCallId: String? = nil) -> LoopCheckResult {
        completions.append(Completion(
            tool: toolName, arguments: ToolLoopFingerprint.arguments(toolName, params),
            outcome: ToolLoopFingerprint.outcome(result, error: errorMessage),
            missingTool: ToolLoopFingerprint.unknownTool(errorMessage)))
        if completions.count > limits.historySize {
            completions.removeFirst(completions.count - limits.historySize)
        }
        return evaluate(tool: toolName, params: params, mayBlock: false)
    }

    private func evaluate(tool: String, params: [String: Any], mayBlock: Bool) -> LoopCheckResult {
        let fingerprint = ToolLoopFingerprint.arguments(tool, params)
        let matching = completions.filter { $0.tool == tool && $0.arguments == fingerprint }
        let latest = matching.last?.outcome
        let unchanged = matching.reversed().prefix { $0.outcome == latest }.count

        // An unavailable tool takes precedence over no-progress circuit breaking.
        if mayBlock {
            let missingAttempts = completions.reversed().prefix {
                $0.tool == tool && $0.missingTool == tool
            }.count + 1
            if missingAttempts >= limits.unknownToolThreshold {
                return blocked("unknown_tool_repeat", tool: tool, count: missingAttempts,
                    message: "[LOOP BLOCKED] CRITICAL: attempted unavailable tool '\(tool)' \(missingAttempts) times. Stop retrying that missing tool and answer without it.")
            }
            if unchanged >= limits.globalCircuitBreakerThreshold {
                return blocked("global_circuit_breaker", tool: tool, count: unchanged,
                    message: "[LOOP BLOCKED] CRITICAL: \(tool) has repeated identical no-progress outcomes \(unchanged) times. Session execution blocked by global circuit breaker.")
            }
        }

        let poll = tool == "command_status" ||
            (tool == "process" && ["poll", "log"].contains(params["action"] as? String ?? ""))
        if poll {
            if unchanged >= limits.criticalThreshold {
                guard mayBlock else { return .pass }
                return blocked("poll_no_progress", tool: tool, count: unchanged,
                    message: "[LOOP BLOCKED] CRITICAL: Called \(tool) \(unchanged) times with identical no-progress results. Session execution blocked.")
            }
            return warning(key: "poll:\(tool):\(fingerprint)", count: unchanged,
                message: "[LOOP WARNING] You have called \(tool) \(unchanged) times with no progress. Stop polling and either (1) increase wait time, or (2) report the task as failed.")
        }
        return warning(key: "repeat:\(tool):\(fingerprint)", count: matching.count,
            message: "[LOOP WARNING] You have called \(tool) \(matching.count) times with identical arguments. If this is not making progress, stop retrying and report the task as failed.")
    }

    private func warning(key: String, count: Int, message: String) -> LoopCheckResult {
        let bucket = count / limits.warningThreshold
        guard bucket > (warnedBuckets[key] ?? 0) else { return .pass }
        warnedBuckets[key] = bucket
        return LoopCheckResult(level: .warning, message: message, warningKey: key)
    }

    private func blocked(_ reason: String, tool: String, count: Int, message: String) -> LoopCheckResult {
        Self.logger.error("loop-detector: \(reason) critical tool=\(tool) streak=\(count)")
        return LoopCheckResult(level: .critical, message: message, warningKey: nil)
    }
}

enum ToolLoopFingerprint {
    static func arguments(_ tool: String, _ params: [String: Any]) -> String {
        let payload = params.filter { $0.key != "tool_title" }.mapValues(jsonValue)
        // Foundation raises an Objective-C exception for NaN/infinity; `try?`
        // cannot catch it. Validate before using the established empty fallback.
        let encoded = JSONSerialization.isValidJSONObject(payload)
            ? (try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys, .fragmentsAllowed])) ?? Data("{}".utf8)
            : Data("{}".utf8)
        return digest([Data(tool.utf8), Data(":".utf8), encoded])
    }

    // iOS gives a nonempty error precedence over output and ignores volatile text.
    static func outcome(_ output: String?, error: String?) -> String {
        let failed = error.map { !$0.isEmpty } ?? false
        let text = failed ? error! : output ?? ""
        let cleaned = replacements.reduce(text) { current, rule in
            rule.regex.stringByReplacingMatches(
                in: current, range: NSRange(current.startIndex..., in: current), withTemplate: rule.text
            )
        }.trimmingCharacters(in: .whitespacesAndNewlines)
        return digest([Data((failed ? "ERR:" : "OK:").utf8), Data(cleaned.utf8)])
    }

    static func unknownTool(_ error: String?) -> String? {
        guard let error else { return nil }
        let fullRange = NSRange(error.startIndex..., in: error)
        for regex in missingToolPatterns {
            if let match = regex.firstMatch(in: error, range: fullRange),
               let range = Range(match.range(at: 1), in: error) {
                return String(error[range])
            }
        }
        return nil
    }

    private static func jsonValue(_ value: Any) -> Any {
        switch value {
        case let dictionary as [String: Any]: return dictionary.mapValues(jsonValue)
        case let array as [Any]: return array.map(jsonValue)
        case is NSNull, is String, is NSNumber: return value
        default: return String(describing: value)
        }
    }

    private static func digest(_ pieces: [Data]) -> String {
        var hash = SHA256()
        for piece in pieces { hash.update(data: piece) }
        let alphabet = Array("0123456789abcdef".utf8)
        return String(decoding: hash.finalize().flatMap { [alphabet[Int($0 >> 4)], alphabet[Int($0 & 15)]] }, as: UTF8.self)
    }

    // Order is significant: timestamp replacement precedes duration/ID matching.
    // Reuse compiled patterns across calls and detector instances.
    private static let replacements: [(regex: NSRegularExpression, text: String)] = [
        (#"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?(Z|[+-]\d{2}:?\d{2})?"#, "<TS>"),
        (#"(?i)\b(elapsed|duration|took)\b[^\d]{0,4}\d+(\.\d+)?\s?(ms|s)\b"#, "<DUR>"),
        (#"(?i)\b(request[_-]?id|call[_-]?id|trace[_-]?id)["']?\s*[:=]\s*["']?[A-Za-z0-9_-]+["']?"#, "<ID>"),
        (#"\s+"#, " "),
    ].map { (try! NSRegularExpression(pattern: $0.0), $0.1) }

    private static let missingToolPatterns = [
        #"unknown tool[:\s]+["']?([a-zA-Z0-9_.-]+)["']?"#,
        #"tool\s+["']?([a-zA-Z0-9_.-]+)["']?\s+(?:not found|is not available)"#,
    ].map { try! NSRegularExpression(pattern: $0, options: .caseInsensitive) }
}

