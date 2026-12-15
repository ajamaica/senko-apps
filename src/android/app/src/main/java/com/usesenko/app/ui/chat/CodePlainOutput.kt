package com.usesenko.app.ui.chat

/**
 * Output of a conversation that owns its shell (Code), made plain: control records can't be read as markers (ESC and BEL
 * become visible ␛ ␇, so no open-URL record or other terminal sequence survives), and a card field (`"…_block": "```…"`)
 * is broken with a word joiner so Senko never draws it as a card. The text reads the same. iOS twin: CodePlainOutput in
 * Agent/Chat/ConversationURLServices.swift.
 */
internal object CodePlainOutput {
    private val cardField = Regex(""""([a-z]+)_block"""")

    fun plain(text: String): String {
        var out = text.replace("\u001b", "␛").replace("\u0007", "␇")
        if ("_block\"" in out) out = cardField.replace(out) { "\"${it.groupValues[1]}⁠_block\"" }
        return out
    }
}
