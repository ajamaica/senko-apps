package com.usesenko.app.provider.openai

/** Separates a single leading think block while retaining incomplete delimiters. */
internal class ThinkPrefixStreamParser {
    data class Output(val visible: String, val thinking: String)

    private enum class Mode { PREFIX, THINKING, VISIBLE }
    private var mode = Mode.PREFIX
    private var pending = ""

    fun feed(text: String): Output {
        pending += text
        if (mode == Mode.VISIBLE) return visible()
        if (mode == Mode.PREFIX) {
            val candidate = pending.trimStart()
            if (candidate.length < OPEN.length && OPEN.startsWith(candidate)) return Output("", "")
            if (!candidate.startsWith(OPEN)) {
                mode = Mode.VISIBLE
                return visible()
            }
            pending = candidate.drop(OPEN.length)
            mode = Mode.THINKING
        }
        val close = pending.indexOf(CLOSE)
        if (close >= 0) {
            val thought = pending.take(close)
            pending = pending.drop(close + CLOSE.length).trimStart()
            mode = Mode.VISIBLE
            return Output(visible().visible, thought)
        }
        val retained = (1 until CLOSE.length).lastOrNull { pending.endsWith(CLOSE.take(it)) } ?: 0
        val thought = pending.dropLast(retained)
        pending = pending.takeLast(retained)
        return Output("", thought)
    }

    // Flushes a partial tag without resetting the current classification.
    fun finishTurn(): Output {
        val result = when (mode) {
            Mode.THINKING -> Output("", pending)
            Mode.PREFIX -> Output(pending, "")
            Mode.VISIBLE -> Output("", "")
        }
        pending = ""
        return result
    }

    fun resolveAtToolBoundary(): Output {
        if (mode == Mode.PREFIX && pending.isNotEmpty() && pending.isBlank()) {
            mode = Mode.VISIBLE
            return Output(pending, "").also { pending = "" }
        }
        return Output("", "")
    }

    private fun visible(): Output {
        // Hold trailing whitespace until more visible text; finishTurn discards it.
        val ready = pending.trimEnd()
        pending = pending.drop(ready.length)
        return Output(ready, "")
    }

    private companion object {
        const val OPEN = "<think>"
        const val CLOSE = "</think>"
    }
}
