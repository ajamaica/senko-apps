package com.usesenko.app.decks

import android.content.res.Resources
import androidx.compose.runtime.Composable
import androidx.compose.ui.platform.LocalContext
import com.usesenko.app.R

/**
 * The engine boundary's failure messages (DeckModel, DeckSession) in the app language, at display time (S4 Task 4 fix
 * round 2). The English list is src/shared/decks/ui/engine-messages.json `shown`; scripts/office/slides_strings.py
 * (section 8) keeps [ids] equal to it and requires every boundary message to be listed there. Unknown text (the
 * engine's own words, a system error) shows as it is. iOS twin: SlidesMessages.swift.
 */
internal object SlidesMessages {
    /** English as thrown → its string. */
    val ids: Map<String, Int> = mapOf(
        "Another presentation is open." to R.string.deck_msg_another_presentation_is_open,
        "Choose a shorter file name." to R.string.deck_msg_choose_a_shorter_file_name,
        "Could not complete this presentation edit." to R.string.deck_msg_could_not_complete_this_presentation_edi,
        "Could not create presentation storage." to R.string.deck_msg_could_not_create_presentation_storage,
        "Could not read the chosen file." to R.string.deck_msg_could_not_read_the_chosen_file,
        "Could not read the copied Slides objects." to R.string.deck_msg_could_not_read_the_copied_slides_objects,
        "Could not remove presentation file." to R.string.deck_msg_could_not_remove_presentation_file,
        "Could not save this presentation." to R.string.deck_msg_could_not_save_this_presentation,
        "Enter a presentation name." to R.string.deck_name_required,
        "Invalid presentation storage." to R.string.deck_msg_invalid_presentation_storage,
        "Open a presentation first." to R.string.deck_msg_open_a_presentation_first,
        "Presentation changed during this gesture." to R.string.deck_msg_presentation_changed_during_this_gesture,
        "Presentation changed. Choose the media file again." to R.string.deck_msg_presentation_changed_choose_the_media_fi,
        "Presentation changed. Refresh these slides before editing." to R.string.deck_msg_presentation_changed_refresh_these_slide,
        "Presentation changed. Reopen this tool." to R.string.deck_msg_presentation_changed_reopen_this_tool,
        "Presentation closed." to R.string.deck_msg_presentation_closed,
        "Presentation no longer exists." to R.string.deck_msg_presentation_no_longer_exists,
        "Presentation storage cannot contain symbolic links." to R.string.deck_msg_presentation_storage_cannot_contain_symb,
        "Presentations must be 128 MiB or smaller." to R.string.deck_msg_presentations_must_be_128_mib_or_smaller,
        "These slides changed. Reopen the text editor." to R.string.deck_msg_these_slides_changed_reopen_the_text_edi,
    )

    private const val STALE_PREFIX = "stale_revision: "

    /** [text] in [resources]' language when it is a known boundary message (a `stale_revision: ` prefix dropped), else [text]. */
    fun shown(text: String, resources: Resources): String = shown(text, resources::getString)

    /** [shown] with [string] reading a string resource (the JVM tests pass a map). */
    fun shown(text: String, string: (Int) -> String): String = ids[text.removePrefix(STALE_PREFIX)]?.let(string) ?: text
}

/** [text] as the Slides screens show a failure: a boundary message in the composition's language ([SlidesMessages.shown]). */
@Composable
internal fun slidesMessage(text: String): String = SlidesMessages.shown(text, LocalContext.current.resources)
