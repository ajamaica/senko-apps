package com.usesenko.app.provider

import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.ModelEntry
import com.usesenko.app.data.model.ThinkingLevel

/** Model-family limits used when the provider supplies no effort menu. */
object ThinkingLevelCatalog {
    fun declaredMaxLevel(modelId: String): ThinkingLevel? {
        val id = modelId.lowercase()
        return when {
            listOf("gpt-5.6-sol", "gpt-5.6-terra", "gpt-5.6-luna").any(id::startsWith) -> ThinkingLevel.MAX
            id.startsWith("gpt-5.5") -> ThinkingLevel.XHIGH
            "mimo" in id || "agnes" in id || "seed-" in id -> ThinkingLevel.HIGH
            id.replace('.', '-').startsWith("claude-opus-4") -> ThinkingLevel.MAX
            else -> null
        }
    }
}

val LLMModel.selectableThinkingLevels: List<ThinkingLevel>
    get() = reasoningEffortValues.orEmpty().mapNotNull { effort ->
        when (effort.lowercase()) {
            "low" -> ThinkingLevel.LOW
            "medium" -> ThinkingLevel.MEDIUM
            "high" -> ThinkingLevel.HIGH
            "xhigh" -> ThinkingLevel.XHIGH
            "max" -> ThinkingLevel.MAX
            else -> null
        }
    }.distinct().sortedBy { it.rank }

val LLMModel.catalogMaxThinkingLevel: ThinkingLevel
    get() = if (supportsReasoning == false) ThinkingLevel.OFF else
        selectableThinkingLevels.lastOrNull()
            ?: ThinkingLevelCatalog.declaredMaxLevel(id)
            ?: ThinkingLevel.XHIGH

val ModelEntry.effectiveMaxThinkingLevel: ThinkingLevel
    get() = overrides.maxThinkingLevel ?: model.catalogMaxThinkingLevel
