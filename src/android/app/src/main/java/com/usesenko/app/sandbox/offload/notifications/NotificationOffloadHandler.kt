package com.usesenko.app.sandbox.offload

import android.Manifest
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Settings
import android.service.notification.StatusBarNotification
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.usesenko.app.R
import com.usesenko.app.notification.NotificationChannels
import com.usesenko.app.offload.NotificationActions
import com.usesenko.app.offload.OffloadPermissionManager
import com.usesenko.app.offload.ScheduledNotificationReceiver
import com.usesenko.app.offload.ScheduledNotificationStore
import com.usesenko.app.offload.SenkoNotificationListenerService
import com.usesenko.app.sandbox.NativeOffloadHandler
import com.usesenko.app.sandbox.NativeOffloadRequest
import com.usesenko.app.sandbox.NativeOffloadResult
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

private const val MAX_REPLY_CHARS = 2000

/** Which android-notification forms read other apps' notifications, under the Notifications permission row. */
internal object NotificationReads {
    const val PERMISSION = "notification"
    /**
     * [raw]: the arguments after the command name. `list` (also the default) returns every app's titles and bodies;
     * `reply`, `act` and `dismiss` look a notification up by its key, which tells whether it is there.
     */
    fun reads(raw: List<String>): Boolean {
        val args = OffloadArgs(raw, OffloadOutput.OUTPUT_FLAGS)
        if (args.hasFlag("help", "h")) return false
        return (args.positional.firstOrNull() ?: "list") in setOf("list", "reply", "act", "dismiss")
    }
}

class NotificationOffloadHandler(private val context: Context) : NativeOffloadHandler {
    private val store = ScheduledNotificationStore(context)
    init { NotificationChannels.ensure(context, NotificationChannels.agentNotifications) }

    override fun handle(request: NativeOffloadRequest): NativeOffloadResult {
        val args = OffloadArgs(request.argv.drop(1), OffloadOutput.OUTPUT_FLAGS)
        val result = try {
            if (args.hasFlag("help", "h")) NativeOffloadResult(0, NOTIFICATION_HELP)
            else when (val command = args.positional.firstOrNull() ?: "list") {
                "send", "schedule" -> schedule(args)
                "list" -> OffloadGate.enforce(NotificationReads.PERMISSION, "android-notification", args, request) ?: list(args)
                "pending" -> { store.sweepExpired(); val rows = store.loadAll(); ok(JSONObject().put("count", rows.length()).put("notifications", rows)) }
                "clear" -> { NotificationManagerCompat.from(context).cancelAll(); NativeOffloadResult(0, "All notifications cleared.\n") }
                "cancel" -> cancel(args)
                "settings" -> settings()
                // Gated before any lookup: whether a key exists would tell which apps have notifications up.
                "reply", "act", "dismiss" -> OffloadGate.enforce(NotificationReads.PERMISSION, "android-notification", args, request) ?: interact(command, args)
                else -> NativeOffloadResult(2, "android-notification: unknown subcommand '$command'\n$NOTIFICATION_HELP")
            }
        } catch (failure: Exception) { error("notification_failed", failure.message.orEmpty(), 1) }
        return NativeOffloadResult(result.exitCode, OffloadOutput.formatBody(result.output.trimEnd('\n'), args) + "\n")
    }

    private fun schedule(args: OffloadArgs): NativeOffloadResult {
        val title = args.get("title") ?: return usage("send: --title is required")
        val body = args.get("body").orEmpty()
        postingPermission()?.let { return it }
        val now = System.currentTimeMillis()
        val delay = args.get("after")
        val at = args.get("at")
        val whenToFire = when {
            delay != null || args.hasFlag("after") -> {
                val seconds = delay?.toIntOrNull() ?: return usage(": --after must be a positive integer number of seconds")
                if (seconds <= 0) return usage(": --after must be positive")
                try { Math.addExact(now, seconds.toLong() * 1000) } catch (_: ArithmeticException) { return usage(": trigger time is out of range") }
            }
            at != null -> NotificationTime.parse(at) ?: return usage(": invalid --at '$at' (use ISO 8601)")
            else -> null
        }
        if (whenToFire != null && whenToFire <= now) return usage(": trigger time is in the past")
        val id = UUID.randomUUID().toString()
        val code = id.hashCode() and Int.MAX_VALUE
        if (whenToFire == null) {
            val notification = NotificationCompat.Builder(context, ScheduledNotificationReceiver.CHANNEL_ID)
                .setSmallIcon(R.mipmap.ic_launcher).setContentTitle(title).setContentText(body).setAutoCancel(true)
                .setContentIntent(ScheduledNotificationReceiver.contentIntentFor(context, code)).build()
            try { NotificationManagerCompat.from(context).notify(code, notification) }
            catch (failure: SecurityException) { return error("notification_denied", "Notification post denied: ${failure.message}", 77) }
            if (SenkoNotificationListenerService.isEnabled(context)) SenkoNotificationListenerService.awaitPosted(context.packageName, code)
        } else {
            val manager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
            val intent = Intent(context, ScheduledNotificationReceiver::class.java)
                .putExtra(ScheduledNotificationReceiver.EXTRA_ID, id)
                .putExtra(ScheduledNotificationReceiver.EXTRA_TITLE, title)
                .putExtra(ScheduledNotificationReceiver.EXTRA_BODY, body)
            val pending = PendingIntent.getBroadcast(context, code, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            try {
                if (Build.VERSION.SDK_INT >= 23) manager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, whenToFire, pending)
                else manager.setExact(AlarmManager.RTC_WAKEUP, whenToFire, pending)
            } catch (failure: SecurityException) {
                return error("exact_alarm_denied", "Exact alarms blocked. On Android 14+ grant 'Alarms & reminders' in Settings; on Xiaomi/Huawei/Oppo/OnePlus/Vivo also enable autostart and disable battery optimization. Underlying: ${failure.message}", 77)
            }
            try {
                store.add(JSONObject().put("id", id).put("request_code", code).put("title", title).put("body", body)
                    .put("trigger_at_ms", whenToFire).put("trigger_at", NotificationTime.format(whenToFire)))
            } catch (failure: Exception) {
                runCatching { manager.cancel(pending) }
                runCatching { pending.cancel() }
                throw failure
            }
        }
        return ok(JSONObject().put("id", id).put("title", title).put("body", body)
            .put("scheduled", whenToFire?.let(NotificationTime::format) ?: "immediate").apply {
                if (whenToFire == null && (OsCompat.isXiaomi || OsCompat.isHuawei)) put("oem_hint", "On ${OsCompat.oemLabel()}, banner notifications may be disabled by default — the user can enable them in Settings → Notifications for Senko.")
            })
    }

    private fun cancel(args: OffloadArgs): NativeOffloadResult {
        if (args.hasFlag("all")) {
            val entries = store.loadAll()
            for (index in 0 until entries.length()) cancelPending(entries.getJSONObject(index))
            store.clear()
            NotificationManagerCompat.from(context).cancelAll()
            return ok(JSONObject().put("cancelled", "all").put("pending_cleared", entries.length()))
        }
        val id = args.get("id") ?: return usage("cancel: --id <id> or --all is required")
        val entry = store.get(id)
        if (entry != null) { cancelPending(entry); store.remove(id) }
        NotificationManagerCompat.from(context).cancel(id.hashCode() and Int.MAX_VALUE)
        return ok(JSONObject().put("cancelled", id).put("was_pending", entry != null))
    }

    private fun cancelPending(entry: JSONObject) {
        val id = entry.optString("id")
        val code = entry.optInt("request_code", id.hashCode() and Int.MAX_VALUE)
        val pending = PendingIntent.getBroadcast(context, code, Intent(context, ScheduledNotificationReceiver::class.java).putExtra(ScheduledNotificationReceiver.EXTRA_ID, id),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        (context.getSystemService(Context.ALARM_SERVICE) as AlarmManager).cancel(pending)
        pending.cancel()
    }

    private fun list(args: OffloadArgs): NativeOffloadResult {
        listenerPermission()?.let { return it }
        val active = SenkoNotificationListenerService.getActiveNotifications() ?: return disconnected()
        val limit = (args.getInt("max") ?: 50).coerceAtLeast(1)
        val selected = active.sortedByDescending { it.postTime }.take(limit)
        return ok(JSONObject().put("count", selected.size).put("total_active", active.size)
            .put("notifications", JSONArray(selected.map { notificationJson(it) })))
    }

    private fun notificationJson(item: StatusBarNotification): JSONObject {
        val extras = item.notification.extras
        val result = JSONObject().put("key", item.key).put("package", item.packageName).put("app", appName(item))
            .put("title", extras.getCharSequence(Notification.EXTRA_TITLE)?.toString().orEmpty())
            .put("body", (extras.getCharSequence(Notification.EXTRA_TEXT) ?: extras.getCharSequence(Notification.EXTRA_BIG_TEXT))?.toString().orEmpty())
            .put("post_time", item.postTime)
        extras.getCharSequence(Notification.EXTRA_SUB_TEXT)?.toString()?.takeIf { it.isNotEmpty() }?.let { result.put("subtitle", it) }
        if (item.isOngoing) result.put("ongoing", true)
        val actions = NotificationActions.of(item.notification)
        if (actions.isNotEmpty()) result.put("actions", JSONArray(actions.mapIndexed { index, action ->
            val info = NotificationActions.info(action)
            JSONObject().put("index", index).put("title", info.title).put("reply", info.acceptsText)
        }))
        return result
    }

    private fun appName(item: StatusBarNotification): String = runCatching {
        context.packageManager.getApplicationLabel(context.packageManager.getApplicationInfo(item.packageName, 0)).toString()
    }.getOrDefault(item.packageName)

    private fun interact(command: String, args: OffloadArgs): NativeOffloadResult {
        val text = if (command == "reply") args.get("text")?.trim()?.takeIf { it.isNotEmpty() }
            ?: return usage("reply: --text is required") else null
        if (text != null && text.length > MAX_REPLY_CHARS) return usage("reply: --text is over $MAX_REPLY_CHARS characters")
        val requested = args.getInt("action")
        if (command == "reply" && args.get("action") != null && requested == null) return usage("reply: --action must be a number")
        if (command == "act" && requested == null) return usage("act: --action <index from list> is required")
        val key = args.get("key") ?: return usage(": --key <key from list> is required")
        listenerPermission()?.let { return it }
        val item = SenkoNotificationListenerService.findActive(key) ?: return error("notification_gone", "That notification is no longer active. Run list again.", 1)
        if (item.packageName == context.packageName) return error("own_notification", "Senko's own notifications can't be acted on.", 2)
        val actions = NotificationActions.of(item.notification)
        val index = when (command) {
            "reply" -> NotificationActions.replyIndex(actions.map(NotificationActions::info), requested)
                ?: return error("no_reply_action", "This notification doesn't accept a typed reply.", 2)
            "act" -> requested!!.takeIf { it in actions.indices }
                ?: return error("no_such_action", "This notification has no action $requested.", 2)
            else -> null
        }
        if (command == "act" && !actions[index!!].remoteInputs.isNullOrEmpty()) return error("needs_input", "This action needs input. If it takes text, use reply.", 2)
        if (command == "dismiss" && !item.isClearable) return error("not_clearable", "This notification can't be dismissed.", 2)
        val app = appName(item)
        val actionTitle = index?.let { NotificationActions.info(actions[it]).title }.orEmpty()
        val confirmation = OffloadPermissionManager.ActionConfirmation(
            title = context.getString(when(command) { "reply" -> R.string.notif_confirm_reply; "act" -> R.string.notif_confirm_action; else -> R.string.notif_confirm_dismiss }),
            app = app, subject = item.notification.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString().orEmpty(),
            detail = if (command == "reply") text!! else actionTitle,
        )
        if (!runBlocking { OffloadPermissionManager.confirm(confirmation) }) return error("not_confirmed", "The user didn't approve this, or wasn't there to. Nothing was done.", 77)
        // The approval covered what the user saw. Any repost since then voids it, even one with
        // the same labels, because the app may have swapped what the button does.
        val changed = { error("notification_changed", "The notification changed before this ran. Nothing was done.", 1) }
        val current = SenkoNotificationListenerService.findActive(key)?.takeIf { it.postTime == item.postTime } ?: return changed()
        if (command == "dismiss") {
            if (!SenkoNotificationListenerService.dismiss(key)) return disconnected()
            return ok(JSONObject().put("status", "dismissed").put("app", app))
        }
        val action = NotificationActions.of(current.notification).getOrNull(index!!) ?: return changed()
        try { NotificationActions.send(context, action, text) }
        catch (_: PendingIntent.CanceledException) { return error("action_expired", "The app no longer accepts this action. Nothing was done.", 1) }
        return ok(JSONObject().put("status", "handed_to_app").put("app", app).put("action", actionTitle)
            .put("note", "The app received this. Android can't confirm what the app did with it."))
    }

    private fun settings(): NativeOffloadResult {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val importance = if (Build.VERSION.SDK_INT >= 26) manager.getNotificationChannel(ScheduledNotificationReceiver.CHANNEL_ID)?.importance else null
        val channelEnabled = importance == null || importance != NotificationManager.IMPORTANCE_NONE
        val allowed = NotificationManagerCompat.from(context).areNotificationsEnabled()
        val canPost = allowed
        val exact = Build.VERSION.SDK_INT < 31 || (context.getSystemService(Context.ALARM_SERVICE) as AlarmManager).canScheduleExactAlarms()
        return ok(JSONObject().put("authorization_status", if(canPost) "authorized" else "denied")
            .put("can_post", canPost).put("listener_access", SenkoNotificationListenerService.isEnabled(context))
            .apply {
                if (Build.VERSION.SDK_INT >= 26) {
                    put("channel_id", ScheduledNotificationReceiver.CHANNEL_ID); put("channel_enabled", channelEnabled)
                    put("channel_importance", importance ?: JSONObject.NULL)
                }
                if (Build.VERSION.SDK_INT >= 31) put("schedule_exact_allowed", exact)
            }
            .put("alert_enabled", canPost && channelEnabled).put("sound_enabled", canPost && channelEnabled)
            .put("badge_enabled", canPost && channelEnabled).put("lock_screen_enabled", canPost && channelEnabled)
            .put("notification_center_enabled", canPost && channelEnabled).put("critical_alert_enabled", false))
    }

    private fun postingPermission(): NativeOffloadResult? {
        if (Build.VERSION.SDK_INT < 33 || ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) return null
        val permission = Manifest.permission.POST_NOTIFICATIONS
        val answer = runBlocking {
            val initial = OffloadPermissionManager.requestAndroidPermission(listOf(permission))
            if (initial != OffloadPermissionManager.AndroidPermissionResult.DENIED) initial
            else if (OffloadPermissionManager.pollForPermissionGrant({ ContextCompat.checkSelfPermission(context, permission) == PackageManager.PERMISSION_GRANTED })) OffloadPermissionManager.AndroidPermissionResult.GRANTED
            else OffloadPermissionManager.requestSettingsGate(OffloadPermissionManager.SettingsGateRequest(
                id = permission, title = context.getString(R.string.notif_permission_off_title), message = context.getString(R.string.notif_permission_off_message),
                settingsAction = Settings.ACTION_APPLICATION_DETAILS_SETTINGS, requiresPackageUri = true, positiveLabel = context.getString(R.string.mic_permission_open_settings),
            )) { ContextCompat.checkSelfPermission(context, permission) == PackageManager.PERMISSION_GRANTED }
        }
        return when(answer) {
            OffloadPermissionManager.AndroidPermissionResult.GRANTED -> null
            OffloadPermissionManager.AndroidPermissionResult.DENIED -> error("permission_denied", "The user declined the notification permission.", 77)
            OffloadPermissionManager.AndroidPermissionResult.TIMEOUT -> error("timeout", "Timed out waiting for the user to respond to the notification permission prompt.", 77)
        }
    }

    private fun listenerPermission(): NativeOffloadResult? {
        if (SenkoNotificationListenerService.isEnabled(context)) return null
        val answer = runBlocking { OffloadPermissionManager.requestSettingsGate(OffloadPermissionManager.SettingsGateRequest(
            id = "notification_access", title = context.getString(R.string.notif_access_needed_title), message = context.getString(R.string.notif_access_needed_message),
            settingsAction = SenkoNotificationListenerService.SETTINGS_ACTION, requiresPackageUri = false, positiveLabel = context.getString(R.string.mic_permission_open_settings),
        )) { SenkoNotificationListenerService.isEnabled(context) } }
        return when(answer) {
            OffloadPermissionManager.AndroidPermissionResult.GRANTED -> null
            OffloadPermissionManager.AndroidPermissionResult.DENIED -> error("notification_access_not_granted", "The user declined to grant Notification access.", 77)
            OffloadPermissionManager.AndroidPermissionResult.TIMEOUT -> error("timeout", "Timed out waiting for the user to enable Notification access.", 77)
        }
    }

    private fun disconnected() = error("listener_not_connected", "Notification listener is authorized but not yet connected. Please try again in a moment.", 77)
    private fun ok(value: JSONObject) = NativeOffloadResult(0, value.toString(2))
    private fun error(code: String, message: String, status: Int) = NativeOffloadResult(status, JSONObject().put("error", code).put("message", message).toString())
    private fun usage(message: String) = NativeOffloadResult(2, "android-notification" + (if(message.startsWith(":")) message else " $message") + "\n")
}
