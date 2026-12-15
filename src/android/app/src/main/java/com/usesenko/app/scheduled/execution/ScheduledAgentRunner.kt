package com.usesenko.app.scheduled

import android.app.PendingIntent
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.core.app.NotificationCompat
import com.usesenko.app.R
import com.usesenko.app.SenkoApp
import com.usesenko.app.data.MemoryGlobalPrefs
import com.usesenko.app.debug.HeadlessChatRunner
import com.usesenko.app.i18n.LocaleWrap
import com.usesenko.app.service.AgentForegroundService
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject

/** Owns execution after the alarm receiver releases its broadcast lease. */
object ScheduledAgentRunner {
    private val background = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    suspend fun run(context: Context, task: ScheduledTask, waitForCompletion: Boolean = true): String? {
        val app = context.applicationContext as? SenkoApp ?: return null
        if (!app.subsystemsReady()) return null
        val localized = LocaleWrap.wrap(context)
        val title = task.label.takeUnless { it.isBlank() } ?: localized.getString(R.string.sched_default_task_label)
        AgentForegroundService.startService(context, 1, localized.getString(R.string.tool_status_scheduled, title))
        val session = withContext(Dispatchers.IO) { chooseSession(app, context, task, title) } ?: return null
        if (waitForCompletion) complete(context, localized, task, title, session)
        else background.launch { complete(context, localized, task, title, session) }
        return session
    }

    private suspend fun chooseSession(app: SenkoApp, context: Context, task: ScheduledTask, title: String): String? {
        task.targetMode.sessionIdOrNull?.let { return app.chatRepository.getSession(it)?.id }
        val providers = app.providerRepository
        val binding = task.modelBinding ?: if (task.modelId == null) {
            providers.defaultPrimaryGroupId?.let { "{\"type\":\"group\",\"groupId\":${JSONObject.quote(it)}}" }
        } else null
        val selection = binding?.let { runCatching { JSONObject(it) }.getOrNull() }
        val selectedModel = task.modelId ?: when (selection?.optString("type")) {
            "entry" -> providers.config.value.modelEntries.firstOrNull { it.id == selection.optString("entryId") }?.model?.id
            "group" -> selection.optString("groupId", null)?.let { providers.group(it) }?.let { providers.availableMemberEntries(it).firstOrNull()?.model?.id }
            else -> null
        } ?: providers.allVisibleEntries().firstOrNull()?.baseModel?.id ?: return null
        val created = app.chatRepository.createSession(selectedModel, title, MemoryGlobalPrefs.isGlobalEnabled(context))
        app.chatRepository.dao.updateSource(created.id, "scheduled")
        if (binding != null) app.chatRepository.updateSessionBinding(created.id, binding, selectedModel)
        return created.id
    }

    private suspend fun complete(context: Context, localized: Context, task: ScheduledTask, title: String, session: String) {
        var succeeded = true
        val preview = try {
            val result = when (val target = task.targetMode) {
                is ScheduledTargetMode.RerunMessage -> HeadlessChatRunner.retry(context, session, target.messageId, wait = true, timeoutMs = 600_000)
                else -> HeadlessChatRunner.prompt(context, session, task.prompt, wait = true, timeoutMs = 600_000)
            }
            // A run that fails or times out returns a status instead of throwing.
            succeeded = result.status != "Error" && result.status != "Timeout"
            result.responseText?.takeUnless { it.isBlank() }?.take(200) ?: localized.getString(R.string.sched_no_response)
        } catch (failure: Exception) {
            succeeded = false
            localized.getString(R.string.sched_error_fallback, failure.message.orEmpty())
        }
        ScheduledTaskManager(context).markFired(task.id, session, preview, succeeded)
        val identity = task.id.hashCode() and Int.MAX_VALUE
        val target = Intent(Intent.ACTION_VIEW, Uri.parse("senko://session/$session")).setPackage(context.packageName)
        val open = PendingIntent.getActivity(context, identity, target, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val notification = NotificationCompat.Builder(context, ScheduledTaskManager.CHANNEL_ID)
            .setSmallIcon(android.R.drawable.ic_menu_recent_history)
            .setContentTitle(localized.getString(R.string.sched_notification_title, title))
            .setContentText(preview).setStyle(NotificationCompat.BigTextStyle().bigText(preview))
            .setContentIntent(open).setAutoCancel(true).setPriority(NotificationCompat.PRIORITY_DEFAULT).build()
        context.getSystemService(NotificationManager::class.java)?.notify(identity, notification)
    }
}
