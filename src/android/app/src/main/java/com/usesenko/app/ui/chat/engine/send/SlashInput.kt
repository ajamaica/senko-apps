package com.usesenko.app.ui.chat.engine.send

import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.ui.chat.SlashCommand

/** Rules behind the slash commands that need no view model. */
internal object SlashInput {

    private val SLASHES = charArrayOf('/', '／')

    /**
     * The command [typed] names: a slash (ASCII or full width) followed by
     * exactly one command's title, in any case. Null for anything else.
     */
    fun commandFor(typed: String, commands: List<SlashCommand>): SlashCommand? {
        val text = typed.trim()
        if (text.isEmpty() || text[0] !in SLASHES) return null
        val name = text.substring(1).lowercase()
        return commands.firstOrNull { it.title.lowercase() == name }
    }

    /** What a skill row puts in the composer before any saved text. */
    fun skillFill(title: String): String = "/$title "

    /** `/thinking`: thinking on goes off, off goes to medium. */
    fun toggled(current: ThinkingLevel): ThinkingLevel =
        if (current.isEnabled) ThinkingLevel.OFF else ThinkingLevel.MEDIUM

    /** [requested], no higher than [ceiling]. */
    fun capped(requested: ThinkingLevel, ceiling: ThinkingLevel): ThinkingLevel =
        if (requested.rank > ceiling.rank) ceiling else requested
}
