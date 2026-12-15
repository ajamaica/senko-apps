import Foundation

enum ThinkingRuleResolver {
    static func builtInRules(for ctx: ThinkingResolveContext) -> [ThinkingRule] {
        var rules: [ThinkingRule] = []
        func add(_ label: String, pattern: String? = nil, format: ThinkingWireFormat, echo: ReasoningEchoPolicy? = nil, kind: ThinkingRule.Kind = .officialVendor) {
            rules.append(ThinkingRule(kind: kind, scope: pattern.map(ThinkingRule.Scope.modelPattern) ?? .allModels,
                                      wireFormat: format, reasoningEcho: echo, label: label))
        }
        if ctx.isMistral { add("mistral-official", format: .omitEverything, echo: .init(fieldName: "reasoning_content", timing: .never)) }
        if ctx.isOpenRouter { add("openrouter", format: .reasoningEffortNested(offValue: nil)) }
        for pattern in ["o1*", "o3*", "o4*", "gpt-5*", "gpt-4*"] {
            add("openai-native", pattern: pattern, format: .reasoningEffort(offValue: ctx.offEffort))
        }
        add(ctx.isDashScope ? "qwen-dashscope" : "qwen-root-only", pattern: "*qwen*", format: ctx.isDashScope ? .qwenDual : .qwenRootOnly)
        if ctx.usesUnifiedReasoningEffort { add("unified-gateway(ark|azure|venice)", format: .reasoningEffort(offValue: ctx.offEffort)) }
        add("deepseek-v4-official", pattern: "*deepseek-v4*", format: .deepSeekSibling,
            echo: .init(fieldName: "reasoning_content", timing: .afterToolUseOnly))
        add("openai-compatible-default", format: .reasoningEffort(offValue: ctx.offEffort), kind: .providerTypeDefault)
        return rules
    }
    @discardableResult
    static func apply(to body: inout [String: Any], ctx: ThinkingResolveContext) -> ThinkingResolveTrace {
        let rule = (ctx.userRules + builtInRules(for: ctx)).first { $0.scope.matches(ctx.modelId) }!
        let format = rule.wireFormat ?? .reasoningEffort(offValue: ctx.offEffort)
        let priorKeys = Set(body.keys)
        let emission = ThinkingEmission.decide(format, context: ctx)
        emission.apply(to: &body)
        return ThinkingResolveTrace(matchedRuleLabel: rule.label, matchedRuleKind: rule.kind,
            formatSource: rule.wireFormat == nil ? "providerTypeDefault" : "rule", wireFormat: format,
            emittedKeys: Set(body.keys).subtracting(priorKeys).sorted(),
            clampedFrom: emission.requested, clampedTo: emission.resolved, gateEvents: emission.gates)
    }
    static func geminiThinkingConfig(modelId: String, level: ThinkingLevel) -> [String: Any] {
        ThinkingNativePolicy.gemini(modelId: modelId, level: level)
    }
    static func anthropicThinkingShape(modelId: String, supportsReasoning: Bool?, level: ThinkingLevel, maxTokens: Int) -> [String: Any] {
        ThinkingNativePolicy.anthropic(modelId: modelId, supportsReasoning: supportsReasoning, level: level, maxTokens: maxTokens)
    }
    @MainActor
    static func builtInRulesForDisplay(instanceId: String) -> [ThinkingRule] {
        let store = ProviderConfigStore.shared
        guard let instance = store.instance(for: instanceId) else { return [] }
        let base = instance.effectiveCustomBaseURL?.lowercased() ?? ""
        let context = ThinkingResolveContext(
            modelId: "", level: .off, maxTokens: 0,
            isOpenRouter: base.contains("openrouter.ai"),
            usesUnifiedReasoningEffort: ["volces", "ark.", "api.venice.ai"].contains(where: base.contains),
            isMistral: base.contains("mistral.ai"),
            isDashScope: base.contains("dashscope"))
        let modelIds = store.entries(for: instanceId).map(\.baseModel.id)
        return builtInRules(for: context).filter { rule in
            if case .allModels = rule.scope { return true }
            return modelIds.isEmpty || modelIds.contains(where: rule.scope.matches)
        }
    }
}
