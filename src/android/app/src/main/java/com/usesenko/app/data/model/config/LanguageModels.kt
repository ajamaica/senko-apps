package com.usesenko.app.data.model

import kotlinx.serialization.Serializable

@Serializable
data class LLMModel(
    val id: String,
    val displayName: String,
    val provider: String,
    val contextWindow: Int? = null,
    val maxOutputTokens: Int? = null,
    val supportsReasoning: Boolean? = null,
    val interleavedReasoningField: String? = null,
    val reasoningEffortValues: List<String>? = null,
    val declaresNoEffortTiers: Boolean? = null,
    val inputModalities: List<String>? = null,
    val outputModalities: List<String>? = null,
) {
    val isTextOutput: Boolean get() = outputModalities.isNullOrEmpty() || outputModalities.any { it.normalizeModalityName() == "text" }
    val contextWindowTokens: Int get() {
        contextWindow?.takeIf { it > 0 }?.let { return it }
        val key = id.lowercase()
        return when {
            "claude" in key -> if ("claude-2" in key || "claude-3" in key || "haiku" in key) 200_000 else 1_000_000
            "gemini" in key -> if ("gemini-1.0" in key) 32_000 else 1_000_000
            "gpt-4o" in key || "gpt-4-turbo" in key -> 128_000
            "gpt-4" in key -> 8_000
            "gpt-3.5" in key -> 16_000
            "gpt-5" in key -> 400_000
            "o3" in key || "o4" in key || "codex" in key -> 200_000
            "grok" in key -> if ("grok-2" in key || "grok-3" in key) 131_072 else 256_000
            else -> 128_000
        }
    }

    fun capabilityPromptFragment(): String? {
        val inputs = inputModalities.normalizeModalities().orEmpty()
        val formats = linkedMapOf("image" to "images", "pdf" to "PDFs", "audio" to "audio", "video" to "video")
        val supported = formats.filterKeys { it in inputs }.values
        val unsupported = formats.filterKeys { it !in inputs }.values
        if (unsupported.isEmpty()) return null
        val positive = if (supported.isEmpty()) "" else "You can natively process ${supported.joinToString(", ")}. "
        return positive + "You cannot natively process ${unsupported.joinToString(", ")} — for those formats, call shell_execute with ffmpeg or similar tools to extract text/metadata first."
    }

    companion object {
        val grokCodeFast1 = LLMModel(id = "grok-code-fast-1", displayName = "Grok Code Fast 1", provider = "xAI", supportsReasoning = true)
        val claudeOpus48 = LLMModel(id = "claude-opus-4-8", displayName = "Claude Opus 4.8", provider = "Anthropic", contextWindow = 1000000, maxOutputTokens = 128000, supportsReasoning = true)
        val o3 = LLMModel(id = "o3", displayName = "o3", provider = "OpenAI", supportsReasoning = true)
        val claudeOpus46 = LLMModel(id = "claude-opus-4-6", displayName = "Claude Opus 4.6", provider = "Anthropic", contextWindow = 1000000, maxOutputTokens = 128000, supportsReasoning = true)
        val gpt53Codex = LLMModel(id = "gpt-5.3-codex", displayName = "GPT-5.3 Codex", provider = "OpenAI", supportsReasoning = true)
        val gpt51CodexMax = LLMModel(id = "gpt-5.1-codex-max", displayName = "GPT-5.1 Codex Max", provider = "OpenAI", supportsReasoning = true)
        val gemini25Flash = LLMModel(id = "gemini-2.5-flash", displayName = "Gemini 2.5 Flash", provider = "Google")
        val grok4FastNonReasoning = LLMModel(id = "grok-4-fast-non-reasoning", displayName = "Grok 4 Fast (Non-Reasoning)", provider = "xAI")
        val orGpt4o = LLMModel(id = "openai/gpt-4o", displayName = "GPT-4o", provider = "OpenRouter")
        val orLlamaMaverick = LLMModel(id = "meta-llama/llama-4-maverick", displayName = "Llama 4 Maverick", provider = "OpenRouter")
        val gpt4o = LLMModel(id = "gpt-4o", displayName = "GPT-4o", provider = "OpenAI")
        val claudeSonnet5 = LLMModel(id = "claude-sonnet-5", displayName = "Claude Sonnet 5", provider = "Anthropic", contextWindow = 1000000, maxOutputTokens = 64000, supportsReasoning = true)
        val claudeHaiku45 = LLMModel(id = "claude-haiku-4-5", displayName = "Claude Haiku 4.5", provider = "Anthropic", contextWindow = 200000, maxOutputTokens = 64000, supportsReasoning = true)
        val kimiK3 = LLMModel(id = "kimi-k3", displayName = "Kimi K3", provider = "Kimi")
        val o4Mini = LLMModel(id = "o4-mini", displayName = "o4 Mini", provider = "OpenAI", supportsReasoning = true)
        val orClaudeSonnet4 = LLMModel(id = "anthropic/claude-sonnet-4", displayName = "Claude Sonnet 4", provider = "OpenRouter")
        val orGemini25Flash = LLMModel(id = "google/gemini-2.5-flash", displayName = "Gemini 2.5 Flash", provider = "OpenRouter")
        val grok3Mini = LLMModel(id = "grok-3-mini", displayName = "Grok 3 Mini", provider = "xAI", supportsReasoning = true)
        val gemini3Pro = LLMModel(id = "gemini-3-pro-preview", displayName = "Gemini 3 Pro (Preview)", provider = "Google")
        val claudeFable5 = LLMModel(id = "claude-fable-5", displayName = "Claude Fable 5", provider = "Anthropic", contextWindow = 1000000, maxOutputTokens = 128000, supportsReasoning = true)
        val gemini25Pro = LLMModel(id = "gemini-2.5-pro", displayName = "Gemini 2.5 Pro", provider = "Google")
        val gpt52Codex = LLMModel(id = "gpt-5.2-codex", displayName = "GPT-5.2 Codex", provider = "OpenAI", supportsReasoning = true)
        val kimiK2 = LLMModel(id = "kimi-k2", displayName = "Kimi K2", provider = "Kimi")
        val codexMini = LLMModel(id = "codex-mini-latest", displayName = "Codex Mini", provider = "OpenAI", supportsReasoning = true)
        val gemini25FlashLite = LLMModel(id = "gemini-2.5-flash-lite", displayName = "Gemini 2.5 Flash Lite", provider = "Google")
        val grokBuild01 = LLMModel(id = "grok-build-0.1", displayName = "Grok Build 0.1", provider = "xAI")
        val gpt55 = LLMModel(id = "gpt-5.5", displayName = "GPT-5.5", provider = "OpenAI", supportsReasoning = true)
        val grok420MultiAgent = LLMModel(id = "grok-4.20-multi-agent-0309", displayName = "Grok 4.20 Multi-Agent", provider = "xAI", supportsReasoning = true)
        val grok43 = LLMModel(id = "grok-4.3", displayName = "Grok 4.3", provider = "xAI", supportsReasoning = true)
        val gemini3Flash = LLMModel(id = "gemini-3-flash-preview", displayName = "Gemini 3 Flash (Preview)", provider = "Google")
        val grok45 = LLMModel(id = "grok-4.5", displayName = "Grok 4.5", provider = "xAI", supportsReasoning = true)
        val grok46 = LLMModel(id = "grok-4.6", displayName = "Grok 4.6", provider = "xAI", supportsReasoning = true)
        val grok420NonReasoning = LLMModel(id = "grok-4.20-0309-non-reasoning", displayName = "Grok 4.20", provider = "xAI")
        val gpt4oMini = LLMModel(id = "gpt-4o-mini", displayName = "GPT-4o Mini", provider = "OpenAI")
        val gpt52 = LLMModel(id = "gpt-5.2", displayName = "GPT-5.2", provider = "OpenAI", supportsReasoning = true)
        val claudeSonnet46 = LLMModel(id = "claude-sonnet-4-6", displayName = "Claude Sonnet 4.6", provider = "Anthropic", contextWindow = 1000000, maxOutputTokens = 64000, supportsReasoning = true)
        val grok420Reasoning = LLMModel(id = "grok-4.20-0309-reasoning", displayName = "Grok 4.20 Reasoning", provider = "xAI", supportsReasoning = true)
        val grok4Fast = LLMModel(id = "grok-4-fast", displayName = "Grok 4 Fast", provider = "xAI", supportsReasoning = true)
        val grokComposer25Fast = LLMModel(id = "grok-composer-2.5-fast", displayName = "Grok Composer 2.5 Fast", provider = "xAI")
        val grok3MiniFast = LLMModel(id = "grok-3-mini-fast", displayName = "Grok 3 Mini Fast", provider = "xAI", supportsReasoning = true)
        val allOpenAI = listOf(gpt55, gpt53Codex, gpt52Codex, gpt51CodexMax, gpt52, gpt4o, gpt4oMini, o3, o4Mini, codexMini)
        val allModels = listOf(claudeFable5, claudeOpus48, claudeOpus46, claudeSonnet5, claudeSonnet46, claudeHaiku45, gemini3Pro, gemini3Flash, gemini25Pro, gemini25Flash, gemini25FlashLite, gpt55, gpt53Codex, gpt52Codex, gpt51CodexMax, gpt52, gpt4o, gpt4oMini, o3, o4Mini, codexMini, orClaudeSonnet4, orGemini25Flash, orGpt4o, orLlamaMaverick, grok46, grok45, grok43, grok420Reasoning, grok420NonReasoning, grok420MultiAgent, grokBuild01, grok3Mini, grok3MiniFast, grokComposer25Fast, grok4Fast, grok4FastNonReasoning, grokCodeFast1, kimiK3, kimiK2)
        val allAnthropic = listOf(claudeFable5, claudeOpus48, claudeOpus46, claudeSonnet5, claudeSonnet46, claudeHaiku45)
        val allGemini = listOf(gemini3Pro, gemini3Flash, gemini25Pro, gemini25Flash, gemini25FlashLite)
        val allKimi = listOf(kimiK3, kimiK2)
        val allOpenRouter = listOf(orClaudeSonnet4, orGemini25Flash, orGpt4o, orLlamaMaverick)
        val allXAI = listOf(grok46, grok45, grok43, grok420Reasoning, grok420NonReasoning, grok420MultiAgent, grokBuild01, grok3Mini, grok3MiniFast, grokComposer25Fast, grok4Fast, grok4FastNonReasoning, grokCodeFast1)

        fun modelDisplayName(fromId: String): String = fromId.split('/').joinToString(" / ") { segment ->
            segment.split('-').joinToString("-") { word ->
                when (word.lowercase()) {
                    "gpt" -> "GPT"
                    "ai", "api", "llm", "glm", "vl", "moe", "fp16", "bf16", "int8", "int4", "oss", "sft", "rl", "dpo", "gguf" -> word.uppercase()
                    "openai" -> "OpenAI"
                    "chatgpt" -> "ChatGPT"
                    "deepseek" -> "DeepSeek"
                    "qwen" -> "Qwen"
                    "llama" -> "Llama"
                    "mistral" -> "Mistral"
                    "mixtral" -> "Mixtral"
                    "gemma" -> "Gemma"
                    "phi" -> "Phi"
                    "yi" -> "Yi"
                    else -> word.replaceFirstChar { if (it.isLowerCase()) it.titlecase() else it.toString() }
                }
            }
        }
    }
}

fun String.normalizeModalityName(): String = lowercase().removeSuffix("_input").removeSuffix("_output")
fun List<String>?.normalizeModalities(): List<String>? = this?.map { it.normalizeModalityName() }?.distinct()?.takeIf { it.isNotEmpty() }
