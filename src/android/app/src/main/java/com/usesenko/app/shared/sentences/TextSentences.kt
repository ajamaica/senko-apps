package com.usesenko.app.shared

/** Sentence partitioning for context mining, including a final unterminated span. */
object SentenceSplitter {
    val TERMINATORS: Set<Char> = setOf('.', '!', ';', '?', '…', '。', '！', '；', '？')
    fun isTerminator(c: Char): Boolean = c in TERMINATORS
    fun split(text: String): List<String> = buildList {
        var begin = 0
        text.forEachIndexed { index, character ->
            if (isTerminator(character)) {
                text.substring(begin,index+1).trim().takeIf(String::isNotEmpty)?.let(::add)
                begin=index+1
            }
        }
        text.substring(begin).trim().takeIf(String::isNotEmpty)?.let(::add)
    }
}
