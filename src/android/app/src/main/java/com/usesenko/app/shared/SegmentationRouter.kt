package com.usesenko.app.shared

import android.content.Context
import androidx.compose.runtime.Stable

// Identity equality and no public state; classification must not initialize JNI.
@Stable
class TextSegmenter private constructor(context: Context) {
    private val chinese = JiebaEngine(context)

    fun segment(text: String): List<String> = when {
        text.isBlank() -> emptyList()
        isMajorityChinese(text) -> chinese.segment(text).ifEmpty { SystemSegmentEngine.segment(text) }
        else -> SystemSegmentEngine.segment(text)
    }

    fun segmentForSearch(text: String): List<String> = when {
        text.isBlank() -> emptyList()
        isMajorityChinese(text) -> chinese.segmentForSearch(text).ifEmpty { SystemSegmentEngine.segmentForSearch(text) }
        else -> SystemSegmentEngine.segmentForSearch(text)
    }

    fun posTag(text: String): List<Pair<String, String>> =
        if (text.isBlank() || !isMajorityChinese(text)) emptyList() else chinese.posTag(text)

    companion object {
        const val SAMPLE_WINDOW = 200
        const val CHINESE_THRESHOLD = 0.5
        const val KANA_RANGE_START = 0x3040
        const val KANA_RANGE_END = 0x30ff

        @Volatile private var shared: TextSegmenter? = null

        fun getInstance(context: Context): TextSegmenter = shared ?: synchronized(this) {
            shared ?: TextSegmenter(context.applicationContext).also { shared = it }
        }

        internal fun isMajorityChinese(text: String): Boolean {
            var meaningful = 0
            var han = 0
            for (index in 0 until minOf(text.length, SAMPLE_WINDOW)) {
                val unit = text[index]
                if (unit.code in KANA_RANGE_START..KANA_RANGE_END) return false
                if (unit.isWhitespace()) continue
                meaningful++
                if (unit in '\u4e00'..'\u9fff') han++
            }
            return meaningful > 0 && han.toDouble() / meaningful >= CHINESE_THRESHOLD
        }
    }
}
