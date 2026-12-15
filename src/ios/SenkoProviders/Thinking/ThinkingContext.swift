import Foundation

struct ThinkingResolveContext: Sendable {
    var modelId: String
    var supportsReasoning: Bool? = nil
    var declaredEffortValues: [String]? = nil
    var declaresNoEffortTiers = false
    var effortDeclarationIsAuthoritative = false
    var isXAI = false
    var level: ThinkingLevel
    var maxTokens: Int
    var isOpenRouter: Bool
    var usesUnifiedReasoningEffort: Bool
    var isMistral: Bool
    var isDashScope = false
    var offEffort: String? = nil
    var userRules: [ThinkingRule] = []
}

enum ThinkingEvidence: String, Sendable {
    case modelFamily, catalogAuthoritative, catalogHeuristic, endpointIdentity, modelCapability
}
struct ThinkingGateEvent: Equatable, Sendable {
    let id: String
    let evidence: ThinkingEvidence
    let verdict: String
    var logFragment: String { "\(id)/\(evidence.rawValue):\(verdict)" }
}
struct ThinkingResolveTrace: Sendable {
    var matchedRuleLabel: String
    var matchedRuleKind: ThinkingRule.Kind
    var formatSource: String
    var wireFormat: ThinkingWireFormat? = nil
    var emittedKeys: [String]
    var clampedFrom: String? = nil
    var clampedTo: String? = nil
    var gateEvents: [ThinkingGateEvent] = []
    var logLine: String {
        var parts = ["rule=\(matchedRuleLabel)", "kind=\(matchedRuleKind.rawValue)", "src=\(formatSource)"]
        if let clampedFrom, let clampedTo, clampedFrom != clampedTo { parts.append("clamp=\(clampedFrom)->\(clampedTo)") }
        parts.append("keys=[\(emittedKeys.sorted().joined(separator: " "))]")
        if !gateEvents.isEmpty { parts.append("gates=[\(gateEvents.map(\.logFragment).joined(separator: " "))]") }
        return parts.joined(separator: " ")
    }
}
