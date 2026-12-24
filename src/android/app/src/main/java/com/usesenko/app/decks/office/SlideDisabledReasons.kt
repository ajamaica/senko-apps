package com.usesenko.app.decks.office

import android.content.res.Resources
import androidx.compose.runtime.Composable
import androidx.compose.ui.platform.LocalContext
import com.usesenko.app.R

/**
 * Why a command is off (`disabled_reason` in the commands list, English) in the app language: the reasons the editors
 * know by heart. Any other reason shows as the engine wrote it. iOS twin: SlideDisabledReasons.swift.
 */
internal object SlideDisabledReasons {
    /** English as the engine gives it → its string. */
    val ids: Map<String, Int> = mapOf(
        "Open one of the master's layouts to add a placeholder." to R.string.deck_reason_master_placeholder,
        "Design ideas need a slide with a title and a picture or some text." to R.string.deck_reason_design_ideas,
        "Add a guide first." to R.string.deck_reason_guide_first,
        "Select a SmartArt graphic." to R.string.deck_reason_select_smartart,
    )

    /** [reason] with [string] reading a string resource (the JVM tests pass a map). */
    fun shown(reason: String, string: (Int) -> String): String = ids[reason]?.let(string) ?: reason

    fun shown(reason: String, resources: Resources): String = shown(reason, resources::getString)

    /** [command]'s reason in a commands list, or "" when it is enabled or gives none. */
    fun of(command: String, commands: org.json.JSONArray): String =
        (0 until commands.length()).firstNotNullOfOrNull { i ->
            commands.optJSONObject(i)?.takeIf { it.opt("id") as? String == command }?.opt("disabled_reason") as? String
        }.orEmpty()
}

/** [reason] as a Slides screen shows it. */
@Composable
internal fun slidesDisabledReason(reason: String): String = SlideDisabledReasons.shown(reason, LocalContext.current.resources)
