package com.usesenko.app.suggestions

import android.Manifest
import android.app.AlarmManager
import android.app.PendingIntent
import android.content.ContentUris
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.provider.CalendarContract
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.usesenko.app.SenkoApp
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.scheduled.ScheduledTaskStore
import com.usesenko.app.security.AppLock
import com.usesenko.app.ui.sessions.homeTasks
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

/**
 * Gathers what the device knows, asks the planner what to suggest, and arms one inexact alarm per
 * answer. Nothing here can show a permission prompt. Call [replan] off the main thread.
 */
object SuggestionScheduler {
    private const val TAG = "SuggestionScheduler"
    const val ACTION_FIRE = "com.usesenko.app.SUGGESTION_FIRE"
    const val EXTRA_SUGGESTION = "suggestion_json"
    private const val DAY_MS = 86_400_000L

    fun requestCode(s: PlannedSuggestion): Int = (s.kind.raw + s.fireAt).hashCode() and Int.MAX_VALUE

    /** Rebuilds the pending suggestions from the current state of the device. */
    fun replan(context: Context) {
        val app = context.applicationContext
        val settings = SuggestionSettings(app)
        // The slow reads (calendar provider, chat database, task stores) run with no lock held.
        val notificationsOn = NotificationManagerCompat.from(app).areNotificationsEnabled()
        val now = System.currentTimeMillis()
        val gathered = if (settings.enabled && notificationsOn) gatherInputs(app, now) else null
        // Only SharedPreferences and AlarmManager calls happen under the lock.
        synchronized(SuggestionSettings.lock) {
            settings.planned.forEach { cancelAlarm(app, it) }
            settings.planned = emptyList()
            // Re-read the switches: they may have changed while the inputs were gathered.
            val enabled = settings.enabledKinds
            if (gathered == null || enabled.isEmpty()) return
            val history = SuggestionPlanner.settle(settings.history, now)
            settings.history = history
            // Copy resolves only while the named task still exists (in-memory list, no I/O).
            val planned = SuggestionPlanner.plan(gathered.copy(enabled = enabled), history)
                .filter { it.kind != SuggestionKind.MAKE_ROUTINE || homeTasks.any { task -> task.id == it.taskId } }
            settings.planned = planned.filter { arm(app, it) }
        }
    }

    /** Cancels the pending suggestions of one kind, or all of them. */
    fun cancel(context: Context, kind: SuggestionKind?) {
        val app = context.applicationContext
        val settings = SuggestionSettings(app)
        synchronized(SuggestionSettings.lock) {
            val (gone, kept) = settings.planned.partition { kind == null || it.kind == kind }
            gone.forEach { cancelAlarm(app, it) }
            settings.planned = kept
        }
    }

    /** Re-arms the stored plan after a reboot, without planning again. */
    fun rescheduleAll(context: Context) {
        val app = context.applicationContext
        val settings = SuggestionSettings(app)
        synchronized(SuggestionSettings.lock) {
            if (!settings.enabled) return
            // One already past is dropped rather than fired late, outside the delivery window.
            settings.planned = SuggestionBootPlan.upcoming(settings.planned, System.currentTimeMillis()).filter { arm(app, it) }
        }
    }

    private fun pending(context: Context, s: PlannedSuggestion): PendingIntent = PendingIntent.getBroadcast(
        context, requestCode(s),
        Intent(context, SuggestionAlarmReceiver::class.java).setAction(ACTION_FIRE)
            .putExtra(EXTRA_SUGGESTION, s.toJson().toString()),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    private fun cancelAlarm(context: Context, s: PlannedSuggestion) {
        val intent = pending(context, s)
        (context.getSystemService(Context.ALARM_SERVICE) as AlarmManager).cancel(intent)
        intent.cancel()
    }

    private fun arm(context: Context, s: PlannedSuggestion): Boolean {
        val manager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        return runCatching {
            manager.setWindow(AlarmManager.RTC_WAKEUP, s.fireAt, SuggestionAlarmTiming.WINDOW_MS, pending(context, s))
        }
            .onFailure { AppLogger.warning(TAG, "Unable to arm ${s.kind.raw}: ${it.message}") }
            .isSuccess
    }

    // MARK: Inputs

    private fun granted(context: Context, permission: String): Boolean =
        ContextCompat.checkSelfPermission(context, permission) == PackageManager.PERMISSION_GRANTED

    /** Records a repeated manual ask from a completed chat so "Offer routines" sees regular chats too. */
    fun recordRoutineUseFromSession(context: Context, sessionId: String) {
        val app = context.applicationContext
        val repository = (app as? SenkoApp)?.chatRepositoryOrNull ?: return
        runCatching {
            runBlocking {
                val session = repository.dao.getSession(sessionId) ?: return@runBlocking
                if (session.source != null) return@runBlocking
                val rows = repository.loadMessages(sessionId).sortedBy { it.sortOrder }
                val userRows = rows.filter { it.role == "user" }
                if (userRows.size != 1) return@runBlocking
                val prompt = textOf(userRows.first().partsJson) ?: return@runBlocking
                val taskId = SuggestionTaskFacts.inferredRoutineTaskId(prompt) ?: return@runBlocking
                synchronized(SuggestionSettings.lock) {
                    TaskUseLog(app.getSharedPreferences(SuggestionSettings.FILE, Context.MODE_PRIVATE)).recordFromChat(taskId)
                }
            }
        }.onFailure { AppLogger.warning(TAG, "Routine inference failed: ${it.message}") }
    }

    /** Everything the planner reads from the device. [SuggestionInputs.enabled] is a placeholder; the caller sets it under the lock. */
    private fun gatherInputs(context: Context, now: Long): SuggestionInputs {
        val zone = ZoneId.systemDefault()
        val log = TaskUseLog(context.getSharedPreferences(SuggestionSettings.FILE, Context.MODE_PRIVATE))
        val uses = log.uses(now - 14 * DAY_MS)
        // First task wins an id clash, as in a lookup by id.
        val taskPrompts = homeTasks.reversed().associate { it.id to it.prompt }
        val scheduledPrompts = runCatching { ScheduledTaskStore(context).all().map { it.prompt }.toSet() }.getOrDefault(emptySet())
        val hasAccess = { access: TaskAccess -> accessGranted(context, access) }
        val routines = SuggestionCandidates.routines(uses, taskPrompts, scheduledPrompts, hasAccess)
        return SuggestionInputs(
            now = now, zone = zone, enabled = emptySet(),
            eventCounts = eventCounts(context, now, zone),
            taskUses = uses, routineCandidates = routines,
            followUps = followUps(context, now),
        )
    }

    private fun accessGranted(context: Context, access: TaskAccess): Boolean = when (access) {
        TaskAccess.NONE -> true
        TaskAccess.CALENDAR -> granted(context, Manifest.permission.READ_CALENDAR)
        TaskAccess.LOCATION -> granted(context, Manifest.permission.ACCESS_COARSE_LOCATION) ||
            granted(context, Manifest.permission.ACCESS_FINE_LOCATION)
        TaskAccess.CONTACTS -> granted(context, Manifest.permission.READ_CONTACTS)
        TaskAccess.HOMEKIT -> false
    }

    /**
     * Events per local day for the days the planner looks at; null without calendar access or when the read
     * fails. One ranged query on the provider's Instances table, which expands recurring events.
     */
    private fun eventCounts(context: Context, now: Long, zone: ZoneId): Map<LocalDate, Int>? {
        if (!granted(context, Manifest.permission.READ_CALENDAR)) return null
        val today = Instant.ofEpochMilli(now).atZone(zone).toLocalDate()
        fun startOf(offset: Int): Long = today.plusDays(offset.toLong()).atStartOfDay(zone).toInstant().toEpochMilli()
        // A day of slack on each side, so all-day rows (UTC midnights) at the edges are found in any zone.
        val uri = CalendarContract.Instances.CONTENT_URI.buildUpon().also {
            ContentUris.appendId(it, startOf(1) - DAY_MS)
            ContentUris.appendId(it, startOf(SuggestionPlanner.HORIZON_DAYS + 1) + DAY_MS)
        }.build()
        val columns = arrayOf(CalendarContract.Instances.BEGIN, CalendarContract.Instances.END, CalendarContract.Instances.ALL_DAY)
        val instances = runCatching {
            val cursor = context.contentResolver.query(uri, columns, null, null, null) ?: error("No calendar provider")
            cursor.use {
                buildList {
                    while (it.moveToNext()) add(SuggestionEventCounts.Instance(it.getLong(0), it.getLong(1), it.getInt(2) == 1))
                }
            }
        }.onFailure { AppLogger.warning(TAG, "Calendar read failed: ${it.message}") }.getOrNull() ?: return null
        return SuggestionEventCounts.perDay(instances, today, SuggestionPlanner.HORIZON_DAYS, zone)
    }

    /** The daily log [name], or "" when it is gone or the store is not ready. */
    private fun noteLog(context: Context, name: String): String =
        runCatching { (context.applicationContext as? SenkoApp)?.memoryRepository?.readFile(name) }.getOrNull().orEmpty()

    /**
     * The follow-ups that still hold. One whose note was removed or edited, whose chat is gone, or whose time is long
     * past is forgotten for good. With the app lock on, none is shown: its words come from a chat.
     */
    private fun followUps(context: Context, now: Long): List<SuggestionFollowUp> {
        val store = SuggestionSettings(context).followUps
        val waiting = store.all
        if (waiting.isEmpty() || AppLock.isEnabled(context)) return emptyList()
        val repository = (context.applicationContext as? SenkoApp)?.chatRepositoryOrNull ?: return emptyList()
        val chats = runCatching { runBlocking { repository.dao.listSessions().map { it.id }.toSet() } }
            .onFailure { AppLogger.warning(TAG, "Chat list read failed: ${it.message}") }.getOrNull()
        // No chats at all reads as storage that is not ready, not as every chat deleted.
        if (chats.isNullOrEmpty()) return emptyList()
        val valid = SuggestionFollowUpRule.valid(
            waiting.filter { now - it.fireAt < 2 * DAY_MS },
            noteExists = { SuggestionFollowUpRule.logHolds(noteLog(context, it.noteFile), it.note) },
            chatExists = { it in chats },
        )
        // One saved meanwhile is kept: only what was checked is dropped.
        val dropped = waiting.toSet() - valid.toSet()
        if (dropped.isNotEmpty()) synchronized(SuggestionSettings.lock) { store.all = store.all.filter { it !in dropped } }
        return valid
    }

    /** The last look before a notification is shown: a follow-up whose note went away since planning stays silent. */
    fun stillHolds(context: Context, s: PlannedSuggestion): Boolean {
        if (s.kind != SuggestionKind.FOLLOW_UP) return true
        if (AppLock.isEnabled(context)) return false
        val settings = SuggestionSettings(context)
        if (s.taskId in settings.history.declinedTopics) return false
        val kept = settings.followUps.all.firstOrNull { it.topic == s.taskId && it.text == s.text } ?: return false
        return SuggestionFollowUpRule.logHolds(noteLog(context, kept.noteFile), kept.note)
    }

    private fun textOf(partsJson: String): String? = runCatching {
        val parts = JSONArray(partsJson)
        (0 until parts.length()).mapNotNull { index ->
            parts.optJSONObject(index)?.takeIf { it.optString("type") == "text" }?.optString("value")
        }.joinToString(" ").ifEmpty { null }
    }.getOrNull()
}
