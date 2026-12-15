package com.usesenko.app.ui.chat.core

/**
 * Everything the composer's "/" menu remembers between keystrokes.
 *
 * [savedOriginal] is non-null only while the menu was opened with the "/"
 * button over existing text: the composer then shows `/ <original>` and the
 * original is held here so that every exit path can hand it back unchanged
 * (iOS `savedInputBeforeSlash`). A null value means the user typed the slash
 * themselves and the whole composer text is the query.
 */
internal data class SlashMenuState(
    val visible: Boolean = false,
    val filter: String = "",
    val highlighted: Int = NO_HIGHLIGHT,
    val savedOriginal: String? = null,
) {
    companion object {
        const val NO_HIGHLIGHT = -1
    }
}

/**
 * Result of a transition that also rewrites the composer.
 *
 * @property composer the text the composer must now show.
 * @property caret one-shot caret the composer applies on its next update, or
 *   null to leave the composer's default (end of text).
 */
internal data class SlashMenuStep(
    val state: SlashMenuState,
    val composer: String,
    val caret: Int? = null,
)

/**
 * Pure transitions of the slash menu. The ViewModel feeds in its current
 * flows, applies the returned state, and owns nothing else.
 */
internal object SlashMenuMachine {

    /** Typed queries this long (or longer) are treated as prose, not a command. */
    const val MAX_TYPED_QUERY = 30

    private const val FULL_WIDTH_SLASH = '／'

    /** True when [text] opens with an ASCII or full-width (CJK IME) slash. */
    fun leadsWithSlash(text: String): Boolean =
        text.firstOrNull().let { it == '/' || it == FULL_WIDTH_SLASH }

    /** Recompute the menu after the composer text changed to [text]. */
    fun onTextChanged(state: SlashMenuState, text: String): SlashMenuState {
        val lead = leadsWithSlash(text)
        if (state.savedOriginal != null) {
            // The composer reads `/<filter> <original>`; only the first token is
            // the query. Losing the slash means the user is editing directly, so
            // the saved text is forgotten rather than restored.
            if (!lead) return state.copy(visible = false, highlighted = SlashMenuState.NO_HIGHLIGHT, savedOriginal = null)
            val query = text.substring(1).takeWhile { !it.isWhitespace() }
            return state.copy(visible = true, filter = query, highlighted = SlashMenuState.NO_HIGHLIGHT)
        }
        val looksLikeCommand = lead && '\n' !in text && text.length < MAX_TYPED_QUERY
        return if (looksLikeCommand) {
            state.copy(visible = true, filter = text.substring(1), highlighted = SlashMenuState.NO_HIGHLIGHT)
        } else {
            state.copy(visible = false, highlighted = SlashMenuState.NO_HIGHLIGHT)
        }
    }

    /** The "/" button was tapped while the composer held [composer]. */
    fun openFromButton(state: SlashMenuState, composer: String): SlashMenuStep {
        if (leadsWithSlash(composer)) {
            // Already a hand-typed command: behave exactly like typing it.
            val typed = onTextChanged(state.copy(savedOriginal = null), composer)
            return SlashMenuStep(typed, composer)
        }
        val opened = state.copy(visible = true, filter = "", highlighted = SlashMenuState.NO_HIGHLIGHT)
        if (composer.isBlank()) {
            return SlashMenuStep(opened.copy(savedOriginal = null), "/")
        }
        // Over content: show `/ <original>` with the caret in the filter slot.
        return SlashMenuStep(opened.copy(savedOriginal = composer), "/ $composer", caret = 1)
    }

    /** The menu was dismissed without choosing anything. */
    fun dismiss(state: SlashMenuState, composer: String): SlashMenuStep {
        val closed = state.copy(visible = false, highlighted = SlashMenuState.NO_HIGHLIGHT, savedOriginal = null)
        val original = state.savedOriginal
        if (original != null) return SlashMenuStep(closed, original, caret = original.length)
        return SlashMenuStep(closed, if (leadsWithSlash(composer)) "" else composer)
    }

    /**
     * The composer was sent. Nothing is restored: the text just left as a
     * message, so the saved original must not come back into the empty field.
     */
    fun endForSend(state: SlashMenuState): SlashMenuState =
        state.copy(visible = false, filter = "", highlighted = SlashMenuState.NO_HIGHLIGHT, savedOriginal = null)
}
