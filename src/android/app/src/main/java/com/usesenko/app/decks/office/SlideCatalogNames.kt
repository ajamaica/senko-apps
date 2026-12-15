package com.usesenko.app.decks.office

import android.content.res.Resources
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext

/**
 * The catalog's words in the app language (spec §6; S4 rulings 3–8). Table: src/shared/decks/ui/command-names.json;
 * `python3 scripts/office/slides_strings.py catalog` generates strings_deck_catalog.xml and [SlideCatalogNameIds] (never
 * edit them). Keys are the English names and `option:<token>`. A name the table doesn't know shows its English; a token,
 * its spelled-out words. Words the model reads stay English (SlidesAsk). iOS twin: SlideCatalogNames.swift.
 */
fun interface SlideCatalogWords {
    /** [key]'s word in the app language, or null when the table doesn't have it. */
    fun lookup(key: String): String?

    /** [english] in the app language, or [english] itself. */
    fun word(english: String): String = if (english.isEmpty()) english else lookup(english) ?: english

    /**
     * [english] where it means something else than the same word elsewhere (the "Cut" transition is not the clipboard's
     * Cut): the table's context key "[english] ([context])" first, else [word]. iOS twin: SlideCatalogNames.word(_:context:).
     */
    fun word(english: String, context: String): String = lookup("$english ($context)") ?: word(english)

    /** A choice option's words for its engine token ("sng" → "Single"), or the token spelled out. */
    fun option(token: String): String = lookup("option:$token") ?: spelled(token)

    companion object {
        /** No table: every name as the catalog has it (the pure functions' default, the JVM tests). */
        val ENGLISH = SlideCatalogWords { null }

        /** The generated table in [resources]' language. */
        fun of(resources: Resources) = SlideCatalogWords { key -> SlideCatalogNameIds.ids[key]?.let(resources::getString) }

        /** "bentConnector3" → "Bent Connector3": a token's own words, the same on iOS (SlideCatalogNames.spelled). */
        fun spelled(token: String): String = token.replace(Regex("([a-z])([A-Z])"), "$1 $2")
            .split(' ').filter { it.isNotEmpty() }.joinToString(" ") { part -> part.replaceFirstChar { it.uppercaseChar() } }
    }
}

/** The table in the composition's language; a new configuration (the app language changed) gives new words. */
@Composable
fun rememberSlideCatalogWords(): SlideCatalogWords {
    val resources = LocalContext.current.resources
    val configuration = LocalConfiguration.current
    return remember(resources, configuration) { SlideCatalogWords.of(resources) }
}
