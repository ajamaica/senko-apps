import Foundation

/// A request-independent decision: ordered writes, clamp information, and gate evidence.
/// Applying it preserves existing fields unless an operation explicitly replaces them.
struct ThinkingEmission {
    private enum Write {
        case root(String, Any)
        case path(String, Any)
    }
    private var writes: [Write] = []
    private(set) var requested: String?
    private(set) var resolved: String?
    private(set) var gates: [ThinkingGateEvent] = []

    static func decide(_ format: ThinkingWireFormat, context c: ThinkingResolveContext) -> Self {
        var result = Self()
        let id = c.modelId.lowercased()
        let strict = id.contains("mimo") || id.contains("agnes")
        let declared = Set((c.declaredEffortValues ?? []).map { $0.lowercased() })
        let missingOff = c.effortDeclarationIsAuthoritative && !declared.isEmpty
            && declared.isDisjoint(with: ["none", "off", "minimal", "disabled"])
        let off = strict || missingOff ? nil : c.offEffort
        if !c.level.isEnabled, c.offEffort != nil {
            if strict { result.gate("strict-effort-enum", .modelFamily, "suppressOffTier") }
            if missingOff { result.gate("off-tier-not-declared", .catalogAuthoritative, "suppressOffTier") }
        }

        switch format {
        case .omitEverything:
            break
        case .reasoningEffortNested:
            if c.level.isEnabled {
                let value = OpenAIAgentProvider.wireEffort(for: c.level)
                result.write("reasoning", ["effort": value])
                result.effort(value)
            }
        case .reasoningEffort:
            result.rootEffort(c, id: id, off: off)
        case .deepSeekSibling:
            result.write("thinking", ["type": c.level.isEnabled ? "enabled" : "disabled"])
            if c.level.isEnabled { result.clampedEffort(c) }
        case .qwenDual:
            let budget = qwenBudget(c)
            result.write("enable_thinking", c.level.isEnabled)
            if budget > 0 { result.write("thinking_budget", budget) }
            result.write("extra_body", ["enable_thinking": c.level.isEnabled,
                                        "thinking_budget": budget > 0 ? budget : NSNull()] as [String: Any])
        case .qwenRootOnly:
            result.write("enable_thinking", c.level.isEnabled)
        case .booleanToggle(let path), .extraBodyToggle(let path):
            result.writes.append(.path(path, c.level.isEnabled))
        case .customPath(let path, let values, let offValue):
            if let value = c.level.isEnabled ? (values[c.level] ?? values[.high]) : offValue {
                result.writes.append(.path(path, value))
                result.effort(value)
            }
        case .anthropicThinking, .geminiBudget, .geminiThinkingLevel:
            assertionFailure("ThinkingWireFormat \(format) is not emitted on the OpenAI path in Phase 1")
        }
        return result
    }

    func apply(to body: inout [String: Any]) {
        for write in writes {
            switch write {
            case .root(let key, let value): body[key] = value
            case .path(let path, let value): Self.insert(value, path: path, body: &body)
            }
        }
    }

    private mutating func rootEffort(_ c: ThinkingResolveContext, id: String, off: String?) {
        // Native OpenAI IDs use the provider's tier mapping, without a catalog clamp.
        if ["o1", "o3", "o4", "gpt-5", "gpt-4"].contains(where: id.hasPrefix) {
            let model = LLMModel(id: c.modelId, displayName: c.modelId, provider: "resolver",
                                 supportsReasoning: c.supportsReasoning,
                                 reasoningEffortValues: c.declaredEffortValues)
            let enabled = OpenAIAgentProvider.reasoningEffort(for: model, level: c.level)
            let disabled = !c.level.isEnabled && c.supportsReasoning == true ? off : nil
            if let value = enabled ?? disabled { write("reasoning_effort", value); effort(value) }
            return
        }

        let declaresEffort = !(c.declaredEffortValues?.isEmpty ?? true)
        if !c.usesUnifiedReasoningEffort && !declaresEffort {
            if ["deepseek", "glm", "kimi", "minimax"].contains(where: id.contains) {
                gate("self-reasoning-family", .modelFamily, "emitNothing")
                return
            }
            if c.isXAI && c.declaresNoEffortTiers {
                gate("xai-no-effort-tiers", .endpointIdentity, "emitNothing")
                return
            }
        }
        if c.supportsReasoning == false {
            gate("non-reasoning-model", .modelCapability, "emitNothing")
            return
        }
        if c.level.isEnabled {
            clampedEffort(c)
        } else if let off {
            // Off is never clamped upward. Keep the original case-sensitive membership
            // check distinct from the normalized authoritative gate in decide().
            if c.declaredEffortValues?.contains(off) ?? true {
                write("reasoning_effort", off)
                effort(off)
            } else if c.offEffort != nil {
                gate("off-tier-not-in-declared-set", .catalogHeuristic, "suppressOffTier")
            }
        }
    }

    private mutating func clampedEffort(_ c: ThinkingResolveContext) {
        let wanted = OpenAIAgentProvider.wireEffort(for: c.level)
        let value = OpenAIAgentProvider.clampEffort(wanted, to: c.declaredEffortValues)
        write("reasoning_effort", value)
        requested = wanted
        resolved = value
    }
    private mutating func write(_ key: String, _ value: Any) { writes.append(.root(key, value)) }
    private mutating func effort(_ value: String) { requested = value; resolved = value }
    private mutating func gate(_ id: String, _ evidence: ThinkingEvidence, _ verdict: String) {
        gates.append(ThinkingGateEvent(id: id, evidence: evidence, verdict: verdict))
    }

    private static func qwenBudget(_ c: ThinkingResolveContext) -> Int {
        let budgets: [ThinkingLevel: Int] = [.off: 0, .low: 4096, .medium: 16384, .high: 32768,
                                            .xhigh: 65536, .max: 65536, .ultra: 65536]
        let wanted = budgets[c.level]!
        guard wanted > 0, c.maxTokens > 0 else { return wanted }
        guard c.maxTokens > 1 else { return 0 }
        return min(wanted, max(1, c.maxTokens - max(2048, c.maxTokens / 8)))
    }

    /// Rebuild ancestors from the leaf upward. No recursive calls or repeated suffix
    /// arrays, including for user-authored paths with many components.
    private static func insert(_ value: Any, path: String, body: inout [String: Any]) {
        let keys = path.split(separator: ".").map(String.init)
        guard let leaf = keys.last else { return }
        var parents: [(key: String, object: [String: Any])] = []
        var object = body
        for key in keys.dropLast() {
            parents.append((key, object))
            object = object[key] as? [String: Any] ?? [:]
        }
        object[leaf] = value
        for parent in parents.reversed() {
            var ancestor = parent.object
            ancestor[parent.key] = object
            object = ancestor
        }
        body = object
    }
}
