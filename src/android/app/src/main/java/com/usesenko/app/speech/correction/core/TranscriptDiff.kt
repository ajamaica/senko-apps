package com.usesenko.app.speech.correction

object VoiceCorrectionDiff {
    data class Pair(val from: String, val to: String)

    fun charChangeRatio(from: String, to: String): Double {
        val width = maxOf(from.length, to.length)
        return if (width == 0) 0.0 else PinyinNormalizer.levenshtein(from, to).toDouble() / width
    }

    fun tokenPairs(from: String, to: String, tokenize: (String) -> List<String>): List<Pair> {
        var scanned = 0
        val words = runCatching { tokenize(from) }.getOrDefault(emptyList()).mapNotNull { token ->
            if (token.isEmpty()) return@mapNotNull null
            val begin = from.indexOf(token, scanned)
            if (begin < 0) return@mapNotNull null
            scanned = begin + token.length
            begin until scanned
        }
        val result = mutableListOf<Pair>()
        var oldOffset = 0
        var newOffset = 0
        for (operation in LcsDiff.diff(from.map(Char::toString), to.map(Char::toString))) {
            when (operation) {
                is LcsDiff.Op.Equal -> { oldOffset += operation.items.size; newOffset += operation.items.size }
                is LcsDiff.Op.Insert -> newOffset += operation.items.size
                is LcsDiff.Op.Delete -> oldOffset += operation.items.size
                is LcsDiff.Op.Replace -> {
                    val oldEnd = oldOffset + operation.old.size
                    val newEnd = newOffset + operation.new.size
                    val expandedStart = words.firstOrNull { oldOffset in it }?.first ?: oldOffset
                    val expandedEnd = words.firstOrNull { oldEnd - 1 in it }?.let { it.last + 1 } ?: oldEnd
                    val replacementStart = (newOffset - (oldOffset - expandedStart)).coerceAtLeast(0)
                    val replacementEnd = (newEnd + (expandedEnd - oldEnd)).coerceAtMost(to.length)
                    val before = from.substring(expandedStart, expandedEnd)
                    val after = to.substring(replacementStart, replacementEnd)
                    if (before.isNotEmpty() && after.isNotEmpty() && before != after &&
                        maxOf(before.length, after.length).toDouble() / minOf(before.length, after.length) <= VoiceCorrectionConfig.MAX_LENGTH_RATIO)
                        result.add(Pair(before, after))
                    oldOffset = oldEnd
                    newOffset = newEnd
                }
            }
        }
        return result
    }

}

/** LCS anchors unchanged runs; edits between anchors become one replacement span. */
object LcsDiff {
    sealed interface Op {
        data class Equal(val items: List<String>) : Op
        data class Replace(val old: List<String>, val new: List<String>) : Op
        data class Insert(val items: List<String>) : Op
        data class Delete(val items: List<String>) : Op
    }

    fun diff(before: List<String>, after: List<String>): List<Op> {
        val rows = before.size
        val columns = after.size
        // common[i][j]: longest common subsequence of before[i..] and after[j..].
        val common = Array(rows + 1) { IntArray(columns + 1) }
        for (i in rows - 1 downTo 0) for (j in columns - 1 downTo 0) {
            common[i][j] = if (before[i] == after[j]) common[i + 1][j + 1] + 1
                else maxOf(common[i + 1][j], common[i][j + 1])
        }
        fun matches(i: Int, j: Int) = i < rows && j < columns && before[i] == after[j]

        val ops = mutableListOf<Op>()
        var i = 0
        var j = 0
        while (i < rows || j < columns) {
            if (matches(i, j)) {
                val same = mutableListOf<String>()
                while (matches(i, j)) { same += before[i]; i++; j++ }
                ops += Op.Equal(same)
                continue
            }
            val removed = mutableListOf<String>()
            val inserted = mutableListOf<String>()
            while ((i < rows || j < columns) && !matches(i, j)) {
                // Ties go to removal.
                if (i < rows && (j >= columns || common[i + 1][j] >= common[i][j + 1])) { removed += before[i]; i++ }
                else { inserted += after[j]; j++ }
            }
            ops += when {
                removed.isEmpty() -> Op.Insert(inserted)
                inserted.isEmpty() -> Op.Delete(removed)
                else -> Op.Replace(removed, inserted)
            }
        }
        return ops
    }
}
