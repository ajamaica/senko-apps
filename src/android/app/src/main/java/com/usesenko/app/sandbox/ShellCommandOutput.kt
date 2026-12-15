package com.usesenko.app.sandbox

/** Incremental shell marker protocol. Transport chunk boundaries have no meaning. */
internal class ShellCommandOutput(
    marker: String,
    private val maximum: Int = 1_000_000,
    private val onText: ((String) -> Unit)? = null,
) {
    private val prefix = "__SENKO_DONE_${marker}_EXIT_"
    private val pending = StringBuilder()
    private val captured = StringBuilder()
    private var truncated = false
    private var exit: Int? = null

    init { require(maximum >= 0) }

    @Synchronized fun append(text: String): Int? {
        if (exit != null) return exit
        pending.append(text)
        while (pending.isNotEmpty()) {
            val start = pending.indexOf(prefix)
            if (start < 0) {
                var keep = minOf(pending.length, prefix.length - 1)
                while (keep > 0 && !pending.endsWith(prefix.substring(0, keep))) keep--
                emitPrefix(pending.length - keep)
                return null
            }
            emitPrefix(start)
            val suffix = pending.substring(prefix.length)
            val end = suffix.indexOf("__")
            if (end >= 0) {
                val digits = suffix.substring(0, end)
                val code = digits.takeIf { it.length in 1..3 && it.all(Char::isDigit) }?.toIntOrNull()
                if (code != null && code in 0..255) {
                    pending.clear()
                    exit = code
                    return code
                }
            } else if (suffix.length <= 4 && suffix.all { it.isDigit() || it == '_' }) {
                return null
            }
            // A marker-shaped string in ordinary output must remain visible.
            emitPrefix(1)
        }
        return null
    }

    @Synchronized fun output(endOfStream: Boolean = false): String {
        if (endOfStream && exit == null) emitPrefix(pending.length)
        return captured.toString() + if (truncated) "\n[Output truncated]\n" else ""
    }

    private fun emitPrefix(count: Int) {
        if (count == 0) return
        val keep = minOf(count, maximum - captured.length)
        if (keep > 0) {
            val text = pending.substring(0, keep)
            captured.append(text)
            runCatching { onText?.invoke(text) }
        }
        if (keep < count) truncated = true
        pending.delete(0, count)
    }
}
