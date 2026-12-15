package com.usesenko.app.speech.correction

import android.content.Context
import android.util.Log
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.provider.ProviderFactory
import kotlin.math.ceil

data class CorrectionOutcome(val correctedText: String, val modelGroupUsed: String, val durationMs: Int)

sealed class CorrectionError(message: String) : Exception(message) {
    object NoModelAvailable : CorrectionError("no correction model configured")
    object EmptyResponse : CorrectionError("model returned nothing usable")
}

interface CorrectionStrategy {
    val strategyIdentifier: String
    suspend fun correct(transcript: String, candidates: List<CorrectionCandidate>, context: ConversationContext, locale: String): CorrectionOutcome
}

class LlmCorrectionStrategy(private val context: Context, private val repository: ProviderRepository) : CorrectionStrategy {
    override val strategyIdentifier = "llm"

    override suspend fun correct(transcript: String, candidates: List<CorrectionCandidate>, context: ConversationContext, locale: String): CorrectionOutcome {
        val started = System.currentTimeMillis()
        val preferred = repository.resolveTitleSubEntry()
        val selected = if (preferred != null) preferred to "sub" else {
            val group = repository.defaultPrimaryGroupId?.let(repository::group)
            val entry = group?.let(repository::availableMemberEntries)?.firstOrNull()
                ?: throw CorrectionError.NoModelAvailable
            entry to "primary"
        }
        val instance = repository.instance(selected.first.providerInstanceId) ?: throw CorrectionError.NoModelAvailable
        val apiKey = repository.usableApiKey(instance) ?: throw CorrectionError.NoModelAvailable
        val model = selected.first.model
        val provider = ProviderFactory.create(instance, apiKey, model, this.context)
        Log.i("VoiceCorrection", "Correction request: provider=${instance.providerType}, instance=${instance.id}, model=${model.id}, group=${selected.second}")
        val response = provider.sendMessage(
            messages = listOf(LLMMessage(LLMMessage.Role.USER, buildPrompt(transcript, candidates, context))),
            systemPrompt = SYSTEM_PROMPT,
            maxTokens = correctionMaxTokens(transcript.length, model.maxOutputTokens),
            thinkingLevel = ThinkingLevel.OFF,
        )
        val corrected = cleanResponse(response.text)
        if (corrected.isEmpty()) throw CorrectionError.EmptyResponse
        return CorrectionOutcome(corrected, selected.second,
            (System.currentTimeMillis() - started).coerceIn(0, Int.MAX_VALUE.toLong()).toInt())
    }

    companion object {
        const val SYSTEM_PROMPT = "You fix speech-recognition errors in transcribed text. Output ONLY the corrected text, with no explanation, no quotes, and no preamble. If the text needs no correction, output it unchanged."
        const val MIN_OUTPUT_TOKENS = 4096

        fun correctionMaxTokens(transcriptChars: Int, modelCap: Int?): Int {
            val requested = maxOf(MIN_OUTPUT_TOKENS, ceil(transcriptChars.toDouble() * 1.2).toInt())
            return if (modelCap != null && modelCap > 0) minOf(requested, modelCap) else requested
        }

        fun buildPrompt(transcript: String, candidates: List<CorrectionCandidate>, context: ConversationContext): String {
            val blocks = mutableListOf<String>()
            val vocabulary = boundedItems(candidates.filter { it.sourceIdentifier == "typed_vocabulary" }.map { it.term }.distinct(), "、", CorrectionContextBudget.VOCAB_BLOCK)
            if (vocabulary.isNotEmpty()) blocks.add("以下是该用户的常用词汇（来自历史文字输入，仅供参考）：\n${vocabulary.joinToString("、")}")
            val confusions = boundedItems(candidates.filter { it.sourceIdentifier == "confusion_dictionary" }.map { it.evidence }.distinct(), "\n", CorrectionContextBudget.CONFUSION_BLOCK)
            if (confusions.isNotEmpty()) blocks.add("以下是该用户过去的语音识别纠错记录（原文→修正，按可信度排序）：\n${confusions.joinToString("\n")}")
            context.rareTermsDigest?.takeIf(String::isNotEmpty)?.let {
                blocks.add("以下是近期对话中出现的少见词/专有名词（语音识别容易听错，供参考）：\n${it.take(CorrectionContextBudget.RARE_DIGEST)}")
            }
            if (context.recentExcerpts.isNotEmpty()) {
                blocks.add("以下是当前对话的最近上下文（供理解语境使用，不是需要处理的内容）：\n${context.recentExcerpts.joinToString("\n")}")
            }
            blocks.add("请结合以上参考信息和对话上下文，判断并修正下面这段语音转录文本中可能的同音字/识别错误。如果转录内容本身已经正确、或者是无法用参考信息判断的正常表达，请不要修改。只输出修正后的文本，不要输出任何解释。")
            blocks.add("原文：$transcript")
            return blocks.joinToString("\n\n")
        }

        private fun boundedItems(values: List<String>, separator: String, limit: Int): List<String> {
            val selected = mutableListOf<String>()
            var length = 0
            for (value in values) {
                val cost = value.length + if (selected.isEmpty()) 0 else separator.length
                if (length + cost > limit) break
                selected.add(value)
                length += cost
            }
            return selected
        }

        fun cleanResponse(raw: String): String {
            var text = raw.trim()
            if (text.startsWith("```")) {
                text = text.lines().dropWhile { it.trimStart().startsWith("```") }.takeWhile { !it.trimStart().startsWith("```") }.joinToString("\n").trim()
            }
            for (prefix in listOf("修正后的文本：", "修正后：", "修正：", "Corrected:", "Output:")) {
                if (text.startsWith(prefix)) text = text.removePrefix(prefix).trim()
            }
            val quotePairs = listOf('"' to '"', '“' to '”', '「' to '」', '\'' to '\'')
            for ((opening, closing) in quotePairs) {
                if (text.length >= 2 && text.first() == opening && text.last() == closing) {
                    text = text.substring(1, text.length - 1)
                }
            }
            return text.trim()
        }
    }
}
