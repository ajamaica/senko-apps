package com.usesenko.app.suggestions

import android.content.Context
import com.usesenko.app.SenkoApp
import com.usesenko.app.deeplink.DeepLinkAction
import com.usesenko.app.ui.sessions.homeTasks
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.time.ZoneId

/** Follows a tap on a suggestion notification: records it, then decides where it leads. */
object SuggestionTap {
    private const val DAY_MS = 86_400_000L

    /**
     * Follows a link only when it matches a suggestion this app delivered in the last 48 hours and that was not
     * tapped yet; anything else (forged, replayed, already used, too old) is [SuggestionRoute.Home] and records nothing.
     * Otherwise marks the delivery tapped, then resolves against the tasks and chats that exist now.
     * Reads storage, so it runs off the main thread.
     */
    suspend fun resolve(context: Context, action: DeepLinkAction.Suggestion): SuggestionRoute = withContext(Dispatchers.IO) {
        val app = context.applicationContext
        val kind = SuggestionKind.fromRaw(action.kind) ?: return@withContext SuggestionRoute.Home
        if (!claim(app, kind, action)) return@withContext SuggestionRoute.Home
        val session = action.sessionId?.takeIf { sessionExists(app, it) }
        SuggestionRouter.route(
            action = action,
            task = { id -> homeTasks.firstOrNull { it.id == id } },
            sessionExists = { id -> id == session },
            usual = usual(app, action),
            label = { app.getString(it.title) },
        )
    }

    /** Marks the delivery tapped when it is open; false when no such delivery is waiting. */
    private fun claim(app: Context, kind: SuggestionKind, action: DeepLinkAction.Suggestion): Boolean {
        val settings = SuggestionSettings(app)
        return synchronized(SuggestionSettings.lock) {
            val history = settings.history
            if (!history.isOpenDelivery(kind, action.at, System.currentTimeMillis())) return@synchronized false
            settings.history = history.markTapped(
                kind, fireAt = action.at, key = SuggestionHistory.deliveryKey(kind, action.taskId, action.sessionId))
            // Trying a task counts as using it, so "try this" moves on to another one.
            if (kind == SuggestionKind.TRY_THIS && action.taskId != null) {
                TaskUseLog(app.getSharedPreferences(SuggestionSettings.FILE, Context.MODE_PRIVATE)).record(action.taskId)
            }
            true
        }
    }

    private suspend fun sessionExists(app: Context, id: String): Boolean {
        val repository = (app as? SenkoApp)?.chatRepositoryOrNull ?: return false
        return runCatching { repository.getSession(id) != null }.getOrDefault(false)
    }

    /** Median time of day of the task's uses in the last 14 days; only a routine offer needs it. */
    private fun usual(app: Context, action: DeepLinkAction.Suggestion): Pair<Int, Int>? {
        if (SuggestionKind.fromRaw(action.kind) != SuggestionKind.MAKE_ROUTINE) return null
        val taskId = action.taskId ?: return null
        val now = System.currentTimeMillis()
        val prefs = app.getSharedPreferences(SuggestionSettings.FILE, Context.MODE_PRIVATE)
        val uses = TaskUseLog(prefs).uses(since = now - 14 * DAY_MS)[taskId].orEmpty().filter { it <= now }
        val minutes = SuggestionPlanner.usualMinutes(uses, ZoneId.systemDefault()) ?: return null
        return minutes / 60 to minutes % 60
    }
}
