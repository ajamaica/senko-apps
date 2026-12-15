package com.usesenko.app.provider.thinking

import com.usesenko.app.data.model.ThinkingLevel

/**
 * A reasoning model asked for HIGH effort with a 4096-token budget on a plain OpenAI-compatible endpoint:
 * no gateway or vendor flags, no declared effort tiers and no "off" value.
 */
internal fun plainHighThinkingContext(modelId: String, instanceId: String? = null) = ThinkingResolveContext(
    modelId = modelId, instanceId = instanceId, supportsReasoning = true,
    declaredEffortValues = null, declaresNoEffortTiers = false, offEffort = null,
    level = ThinkingLevel.HIGH, maxTokens = 4096,
    isOpenRouter = false, usesUnifiedReasoningEffort = false, isMistral = false, isDashScope = false, isXAI = false,
)
