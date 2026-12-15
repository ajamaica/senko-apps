package com.usesenko.app.suggestions

import android.content.Context
import com.usesenko.app.R
import com.usesenko.app.ui.sessions.homeTasks
import java.time.Instant
import java.time.ZoneId
import java.time.format.TextStyle
import java.util.Locale

/** The words of a suggestion notification. */
object SuggestionCopy {
    /**
     * Sent to the model when the person taps the tomorrow brief. Names the day after [fireAt] (epoch
     * milliseconds) with its date, so a tap the next morning still asks about the right day. Not localized.
     */
    fun briefPrompt(fireAt: Long, zone: ZoneId): String {
        val day = Instant.ofEpochMilli(fireAt).atZone(zone).toLocalDate().plusDays(1)
        val weekday = day.dayOfWeek.getDisplayName(TextStyle.FULL, Locale.ENGLISH)
        return "Prepare a short brief of my calendar events for $weekday, $day: times, places, and anything I should get ready."
    }

    /** Title and body in [context]'s locale; null when the task the suggestion names no longer exists. */
    fun content(context: Context, s: PlannedSuggestion): Pair<String, String>? {
        val senko = context.getString(R.string.suggestion_title_senko)
        return when (s.kind) {
            SuggestionKind.TOMORROW_BRIEF -> {
                val count = s.eventCount ?: 0
                context.getString(R.string.suggestion_title_tomorrow) to
                    context.resources.getQuantityString(R.plurals.suggestion_brief_body, count, count)
            }
            SuggestionKind.MAKE_ROUTINE -> {
                val name = taskTitle(context, s.taskId) ?: return null
                senko to context.getString(R.string.suggestion_make_routine_body, name)
            }
            SuggestionKind.PICK_UP -> {
                val title = s.sessionTitle?.trim().orEmpty()
                title.ifEmpty { senko } to context.getString(R.string.suggestion_pick_up_body)
            }
            SuggestionKind.TRY_THIS -> {
                val name = taskTitle(context, s.taskId) ?: return null
                senko to context.getString(R.string.suggestion_try_this_body, name)
            }
        }
    }

    private fun taskTitle(context: Context, id: String?): String? =
        id?.let { wanted -> homeTasks.firstOrNull { it.id == wanted } }?.let { context.getString(it.title) }
}
