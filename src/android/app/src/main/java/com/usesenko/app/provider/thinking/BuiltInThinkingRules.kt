package com.usesenko.app.provider.thinking

/** One ordered registry serves both the rules UI and request resolution. */
internal object BuiltInThinkingRules {
    private data class Candidate(
        val rule: ThinkingRule,
        val enabled: (ThinkingResolveContext) -> Boolean = { true },
        val contextualOffValue: Boolean = false,
    ) {
        fun bind(context: ThinkingResolveContext): ThinkingRule =
            if (contextualOffValue) rule.copy(wireFormat = ThinkingWireFormat.ReasoningEffort(context.offEffort))
            else rule
    }

    private fun vendor(
        label: String,
        format: ThinkingWireFormat,
        pattern: String? = null,
        echo: ReasoningEchoPolicy? = null,
    ) = ThinkingRule(
        ThinkingRule.Kind.OFFICIAL_VENDOR,
        pattern?.let { ThinkingRule.Scope.ModelPattern(it) } ?: ThinkingRule.Scope.AllModels,
        format, echo, label,
    )

    // Native OpenAI and Qwen scopes precede unified gateways. In particular, a
    // GPT-5 model on DashScope and a Qwen model on Venice keep their native shapes.
    private val candidates = listOf(
        Candidate(vendor("mistral-official", ThinkingWireFormat.OmitEverything,
            echo = ReasoningEchoPolicy("reasoning_content", ReasoningEchoPolicy.Timing.NEVER)),
            ThinkingResolveContext::isMistral),
        Candidate(vendor("openrouter", ThinkingWireFormat.ReasoningEffortNested(null)),
            ThinkingResolveContext::isOpenRouter),
        Candidate(vendor("openai-native", ThinkingWireFormat.ReasoningEffort(null), "o*"), contextualOffValue = true),
        Candidate(vendor("openai-native", ThinkingWireFormat.ReasoningEffort(null), "gpt-5*"), contextualOffValue = true),
        Candidate(vendor("qwen-dashscope", ThinkingWireFormat.QwenDual), ThinkingResolveContext::isDashScope),
        Candidate(vendor("qwen-dashscope", ThinkingWireFormat.QwenDual, "*qwen*")),
        Candidate(vendor("unified-gateway(ark|azure|venice)", ThinkingWireFormat.ReasoningEffort(null)),
            ThinkingResolveContext::usesUnifiedReasoningEffort, contextualOffValue = true),
        Candidate(vendor("deepseek-v4-official", ThinkingWireFormat.DeepSeekSibling, "*deepseek-v4*",
            ReasoningEchoPolicy("reasoning_content", ReasoningEchoPolicy.Timing.AFTER_TOOL_USE_ONLY))),
        Candidate(ThinkingRule(
            ThinkingRule.Kind.PROVIDER_TYPE_DEFAULT, ThinkingRule.Scope.AllModels,
            ThinkingWireFormat.ReasoningEffort(null), label = "openai-compatible-default",
        ), contextualOffValue = true),
    )

    fun list(context: ThinkingResolveContext): List<ThinkingRule> =
        candidates.filter { it.enabled(context) }.map { it.bind(context) }

    fun first(context: ThinkingResolveContext): ThinkingRule =
        candidates.first { it.enabled(context) && it.rule.scope.matches(context.modelId) }.bind(context)
}
