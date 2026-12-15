package com.usesenko.app.provider.thinking

/** Rule identity and matching are independent of the request wire policy. */
data class ThinkingRule(
    val kind: Kind,
    val scope: Scope,
    val wireFormat: ThinkingWireFormat?,
    val reasoningEcho: ReasoningEchoPolicy? = null,
    val label: String,
    val id: String = "",
) {
    val isEditable: Boolean get() = kind == Kind.CUSTOM
    val stableId: String get() = id.takeIf { it.isNotEmpty() } ?: when (scope) {
        Scope.AllModels -> "builtin:$label:allModels:*"
        is Scope.ModelPattern -> "builtin:$label:modelPattern:${scope.pattern}"
    }

    enum class Kind { CUSTOM, OFFICIAL_VENDOR, PROVIDER_TYPE_DEFAULT }

    sealed interface Scope {
        data object AllModels : Scope
        data class ModelPattern(val pattern: String) : Scope

        fun matches(modelId: String): Boolean = when (this) {
            AllModels -> true
            // Model scopes treat dots and hyphens alike; direct glob remains literal.
            is ModelPattern -> glob(pattern.lowercase().replace('.', '-'), modelId.lowercase().replace('.', '-'))
        }

        companion object {
            /** Only '*' is special. All other characters match literally. */
            fun glob(pattern: String, input: String): Boolean {
                var patternIndex = 0
                var inputIndex = 0
                var starIndex = -1
                var starEnd = 0
                while (inputIndex < input.length) {
                    when {
                        patternIndex < pattern.length && pattern[patternIndex] == '*' -> {
                            starIndex = patternIndex++
                            starEnd = inputIndex
                        }
                        patternIndex < pattern.length && pattern[patternIndex] == input[inputIndex] -> {
                            patternIndex++
                            inputIndex++
                        }
                        starIndex >= 0 -> {
                            patternIndex = starIndex + 1
                            inputIndex = ++starEnd
                        }
                        else -> return false
                    }
                }
                while (patternIndex < pattern.length && pattern[patternIndex] == '*') patternIndex++
                return patternIndex == pattern.length
            }
        }
    }
}

data class ReasoningEchoPolicy(val fieldName: String, val timing: Timing) {
    enum class Timing { EVERY_TURN, AFTER_TOOL_USE_ONLY, NEVER }
}
