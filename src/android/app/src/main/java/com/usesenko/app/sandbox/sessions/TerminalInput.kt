package com.usesenko.app.sandbox.sessions

/** What the terminal types for text that does not come from the person's own keys. */
object TerminalInput {
    /** Longest prefill typed; a longer one is cut and ends in "…". */
    const val MAX_PREFILL_CHARS = 1024

    /** Longest command a `senko://open_terminal` link types, the "…" included (iOS's limit for links). */
    const val MAX_LINK_PREFILL_CHARS = 256

    /**
     * Characters that draw nothing although they are not white space (Hangul fillers, the braille blank, the
     * Mongolian vowel separator, invisible combining marks): typed as a space, so they cannot pad text out of view.
     */
    private val BLANK_DRAWING = setOf(0x115F, 0x1160, 0x3164, 0xFFA0, 0x2800, 0x180E, 0x034F, 0x17B4, 0x17B5)

    private fun isBlank(point: Int) = Character.isWhitespace(point) || Character.isSpaceChar(point) || point in BLANK_DRAWING

    /** Most combining marks one character keeps in a link's command: more could overprint its neighbours. */
    private const val MAX_MARKS = 2

    private fun isMark(type: Byte) = type == Character.NON_SPACING_MARK || type == Character.ENCLOSING_MARK || type == Character.COMBINING_SPACING_MARK

    /** Private-use, unassigned and lone surrogate code points, and variation selectors: most fonts draw nothing for them. */
    private fun isUndrawable(point: Int, type: Byte) = type == Character.PRIVATE_USE || type == Character.UNASSIGNED ||
        type == Character.SURROGATE || point in 0xFE00..0xFE0F || point in 0xE0100..0xE01EF

    private fun isBreak(type: Byte) = type == Character.CONTROL || type == Character.LINE_SEPARATOR || type == Character.PARAGRAPH_SEPARATOR

    /**
     * A command another part of the app puts at the prompt (the tool sheet's "Open in terminal", any other route):
     * typed, never entered. Each run of control characters, line separators and paragraph separators becomes one
     * space (a newline would press Enter, an escape could end a paste or drive the line editor); format characters
     * (bidi overrides, zero-width characters) are dropped and characters that draw nothing are typed as a space, so
     * what shows is what is typed; at most [MAX_PREFILL_CHARS] are kept. Null when nothing is left to type.
     */
    fun prefill(text: String?): String? {
        if (text == null) return null
        val typed = StringBuilder()
        var spaced = false
        var index = 0
        while (index < text.length) {
            val point = text.codePointAt(index)
            index += Character.charCount(point)
            val type = Character.getType(point).toByte()
            when {
                type == Character.FORMAT -> Unit
                isBreak(type) -> {
                    if (!spaced) typed.append(' ')
                    spaced = true
                }
                point in BLANK_DRAWING -> { typed.append(' '); spaced = false }
                else -> { typed.appendCodePoint(point); spaced = false }
            }
        }
        if (typed.isBlank()) return null
        return capped(typed, MAX_PREFILL_CHARS)
    }

    /**
     * A `senko://open_terminal` link's command, which any app or web page can send: typed, never entered, and
     * stricter than [prefill], as iOS does for links. It ends at the first control character, line separator or
     * paragraph separator (nothing after a line break reaches the prompt); format, private-use and unassigned
     * characters and variation selectors are dropped, and a character keeps at most two combining marks; each run
     * of white space or characters that draw nothing is one space, with none at either end; at most
     * [MAX_LINK_PREFILL_CHARS] are kept. Null when nothing is left.
     */
    fun linkPrefill(text: String?): String? {
        if (text == null) return null
        val typed = StringBuilder()
        var pendingSpace = false
        var marks = 0
        var index = 0
        while (index < text.length) {
            val point = text.codePointAt(index)
            index += Character.charCount(point)
            val type = Character.getType(point).toByte()
            when {
                isBreak(type) -> break
                type == Character.FORMAT || isUndrawable(point, type) -> Unit
                isBlank(point) -> pendingSpace = typed.isNotEmpty()
                isMark(type) -> if (marks < MAX_MARKS && typed.isNotEmpty() && !pendingSpace) { typed.appendCodePoint(point); marks++ }
                else -> {
                    if (pendingSpace) typed.append(' ')
                    pendingSpace = false
                    marks = 0
                    typed.appendCodePoint(point)
                }
            }
        }
        if (typed.isEmpty()) return null
        return capped(typed, MAX_LINK_PREFILL_CHARS - 1, total = MAX_LINK_PREFILL_CHARS)
    }

    /** [typed] when it fits in [total]; else its first [keep] characters (a pair never split) and "…". */
    private fun capped(typed: StringBuilder, keep: Int, total: Int = keep): String {
        if (typed.length <= total) return typed.toString()
        var cut = keep
        if (Character.isLowSurrogate(typed[cut]) && Character.isHighSurrogate(typed[cut - 1])) cut--
        return typed.substring(0, cut) + "…"
    }

    private val LINE_BREAKS = Regex("\r\n|[\r\n\u2028\u2029]")

    /** Control characters a paste never sends (C0 but tab and the line breaks, DEL, C1): the tty or the terminal would act on them. */
    private val PASTE_CONTROLS = Regex("[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f-\u009f]")

    /**
     * The bytes a paste sends; a paste never runs a line. When the shell asked for bracketed paste, the text goes
     * between its markers, so its line feeds stay text until the person presses Enter; every other control
     * character inside (escape, an 8-bit CSI, DEL, Ctrl-C) is dropped, so the paste cannot close the bracket itself
     * or reach the tty's signals. Without that request each line break becomes a space, as a prefill's, and the same
     * control characters are dropped.
     */
    fun paste(text: String, bracketed: Boolean): ByteArray {
        if (!bracketed) return text.replace(LINE_BREAKS, " ").replace(PASTE_CONTROLS, "").toByteArray(Charsets.UTF_8)
        val lines = text.replace("\r\n", "\n").replace("\n", "\r").replace(PASTE_CONTROLS, "")
        return ("\u001b[200~" + lines + "\u001b[201~").toByteArray(Charsets.UTF_8)
    }

    /**
     * The bytes for text a keyboard commits. More than one character holding a line break or any other control
     * character is a paste (a keyboard's clipboard chip, a multi-line commit): it goes through [paste], bracketed when
     * the shell asked for it, so no line of it runs and no control character leaves it. Ordinary typing (a word, one
     * character, the Enter key's single line break) is sent as it is.
     */
    fun committed(text: String, bracketed: Boolean): ByteArray {
        val pasted = text.codePointCount(0, text.length) > 1 && text.any { it in '\u0000'..'\u001f' || it in '\u007f'..'\u009f' || it == '\u2028' || it == '\u2029' }
        return if (pasted) paste(text, bracketed) else text.toByteArray(Charsets.UTF_8)
    }
}
