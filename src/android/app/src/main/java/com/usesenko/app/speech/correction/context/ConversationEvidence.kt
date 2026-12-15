package com.usesenko.app.speech.correction

import com.usesenko.app.shared.SentenceSplitter
import kotlin.math.roundToInt

object RareContentScorer {
    const val DIGEST_THRESHOLD = 40
    const val STRONG_THRESHOLD = 60
    fun isCjk(c: Char): Boolean = c in '\u4E00'..'\u9FFF'
    fun score(term: String, rank: (String) -> Int?): Int {
        val word = term.trim()
        if (word.isEmpty() || word.length > 24 || rank(word) != null) return 0
        val latin = word.filter { it in 'a'..'z' || it in 'A'..'Z' }
        val hanzi = word.filter(::isCjk)
        if (latin.isNotEmpty()) {
            if (hanzi.isNotEmpty() || word.any { it in '0'..'9' } || word.any { it in "-_./" } ||
                latin.drop(1).any { it in 'A'..'Z' } || (latin.length >= 2 && latin.all { it in 'A'..'Z' })) return 90
            return 20
        }
        if (hanzi.isEmpty()) return 0
        val rare = hanzi.count { it !in contextCommonHanzi }
        if (hanzi.length == 1) return if (rare == 1) 75 else 0
        return 40 + (50.0 * rare / hanzi.length).roundToInt()
    }
}

data class ConversationContext(val rareTermsDigest: String? = null, val recentExcerpts: List<String> = emptyList()) {
    val isEmpty: Boolean get() = rareTermsDigest.isNullOrEmpty() && recentExcerpts.isEmpty()
    companion object { val EMPTY = ConversationContext() }
}

data class CorrectionSourceMessage(val role: Role, val text: String) {
    enum class Role(val label: String) { USER("用户"), ASSISTANT("AI") }
}

object CorrectionContextBuilder {
    private data class Term(val display: String, var score: Int, var count: Int)
    private data class Sentence(val text: String, val strength: Int)
    private data class Message(val role: CorrectionSourceMessage.Role, val age: Int, val sentences: List<Sentence>)

    fun build(messages: List<CorrectionSourceMessage>, segment: (String) -> List<String>, rank: (String) -> Int?): ConversationContext {
        if (messages.isEmpty()) return ConversationContext.EMPTY
        val terms = hashMapOf<String, Term>()
        val scanned = messages.takeLast(CorrectionContextBudget.MAX_MESSAGES_SCANNED).asReversed().mapIndexedNotNull { age, message ->
            val text = message.text.trim().take(CorrectionContextBudget.PER_MESSAGE_SCAN_CAP)
            if (text.isEmpty()) return@mapIndexedNotNull null
            val sentences = SentenceSplitter.split(text).map { sentence ->
                var strength = 0
                runCatching { segment(sentence) }.getOrDefault(emptyList()).forEach { raw ->
                    val term = raw.trim()
                    val score = RareContentScorer.score(term, rank)
                    if (score >= RareContentScorer.DIGEST_THRESHOLD) {
                        val key = term.lowercase()
                        val prior = terms[key]
                        if (prior == null) terms[key] = Term(term,score,1)
                        else { prior.score=maxOf(prior.score,score);prior.count++ }
                    }
                    if (score >= RareContentScorer.STRONG_THRESHOLD) strength=maxOf(strength,score)
                }
                Sentence(sentence,strength)
            }
            Message(message.role,age,sentences)
        }
        val digest = mutableListOf<String>()
        var digestRemaining = CorrectionContextBudget.RARE_DIGEST
        terms.values.sortedWith(compareByDescending<Term> { it.score }.thenByDescending { it.count }.thenByDescending { it.display.length }).forEach { term ->
            val cost = term.display.length + if (digest.isEmpty()) 0 else 1
            if (cost <= digestRemaining) { digest.add(term.display);digestRemaining-=cost }
        }
        var remaining = CorrectionContextBudget.MESSAGE_EXCERPTS
        val excerpts = mutableListOf<String>()
        for (message in scanned) {
            if (remaining <= 80) break
            val grounding = message.age < 2
            val limit = minOf(remaining, if (grounding) CorrectionContextBudget.GROUNDING_EXCERPT else CorrectionContextBudget.PER_MESSAGE_EXCERPT)
            val picked = StringBuilder()
            for (sentence in message.sentences) {
                if (!grounding && sentence.strength < RareContentScorer.STRONG_THRESHOLD) continue
                if (picked.length + sentence.text.length > limit) {
                    if (picked.isEmpty()) picked.append(sentence.text.take((limit - 1).coerceAtLeast(0))).append('…')
                    break
                }
                picked.append(sentence.text)
            }
            if (picked.isEmpty()) continue
            val age = if (message.age == 0) "最新" else "前第${message.age+1}条"
            val line = "【${message.role.label}·$age】$picked"
            if (line.length > remaining) continue
            excerpts.add(line)
            remaining-=line.length
        }
        return ConversationContext(digest.joinToString("、").takeIf(String::isNotEmpty),excerpts.asReversed())
    }
}
