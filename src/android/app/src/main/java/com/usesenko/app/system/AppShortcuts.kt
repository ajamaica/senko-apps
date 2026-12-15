package com.usesenko.app.system

import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.core.graphics.drawable.IconCompat
import com.usesenko.app.MainActivity
import com.usesenko.app.R
import com.usesenko.app.data.db.ChatDao
import com.usesenko.app.data.db.SessionTitle
import com.usesenko.app.security.AppLock
import com.usesenko.app.ui.sessions.pinnedHomeTasks
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.FlowPreview
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.debounce
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/**
 * Long-press launcher entries for recent chats and pinned tasks, next to the static
 * ones in res/xml/shortcuts.xml. Chats reopen; tasks stage a draft like the widget.
 */
object AppShortcuts {
    internal data class Entry(val id: String, val label: String, val uri: String, val rank: Int)

    internal const val MAX_CHATS = 3
    internal const val MAX_TASKS = 2
    private const val CHAT_PREFIX = "chat_"
    private const val STATIC_SHORTCUTS = 3
    private const val SYNC_DELAY_MS = 1_000L

    private val refreshes = MutableStateFlow(0)

    /** Rebuild after a change outside the chat list: Home pins, or the launcher icon. */
    fun refresh() = refreshes.update { it + 1 }

    /** Chats first, so they survive when [capacity] or the launcher's own limit runs short. */
    internal fun plan(chats: List<SessionTitle>, tasks: List<Pair<String, String>>, capacity: Int): List<Entry> {
        val chatEntries = chats.take(MAX_CHATS).map { Entry("$CHAT_PREFIX${it.id}", it.title.trim(), "senko://session/${Uri.encode(it.id)}", 0) }
        val taskEntries = tasks.take(MAX_TASKS).map { (id, label) -> Entry("task_$id", label, "senko://action/task?id=${Uri.encode(id)}", 0) }
        return (chatEntries + taskEntries).take(capacity.coerceAtLeast(0)).mapIndexed { index, entry -> entry.copy(rank = index) }
    }

    @OptIn(FlowPreview::class)
    fun start(context: Context, chats: ChatDao) {
        val app = context.applicationContext
        // Room re-emits on every message saved; ignore those. The delay also lets the
        // launcher drop shortcuts of a disabled icon alias before they are republished.
        val recent = chats.observeRecentTitles(MAX_CHATS).distinctUntilChanged()
        CoroutineScope(SupervisorJob() + Dispatchers.IO).launch {
            // Locked or not, the launcher sits outside the lock, so chat titles stay out of it.
            combine(recent, refreshes, AppLock.enabled) { titles, _, locks -> if (locks) emptyList() else titles }
                .debounce(SYNC_DELAY_MS).collectLatest { titles ->
                runCatching {
                    publish(app, titles)
                    disableDeletedChats(app, chats)
                }
            }
        }
    }

    private fun publish(context: Context, titles: List<SessionTitle>) {
        val tasks = pinnedHomeTasks(context).map { it.id to context.getString(it.title) }
        val capacity = ShortcutManagerCompat.getMaxShortcutCountPerActivity(context) - STATIC_SHORTCUTS
        val shortcuts = plan(titles, tasks, capacity).map { entry ->
            ShortcutInfoCompat.Builder(context, entry.id)
                .setShortLabel(entry.label)
                .setIcon(IconCompat.createWithResource(context, R.mipmap.ic_shortcut_new_chat))
                .setRank(entry.rank)
                .setIntent(
                    Intent(Intent.ACTION_VIEW, Uri.parse(entry.uri), context, MainActivity::class.java)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP),
                )
                .build()
        }
        ShortcutManagerCompat.setDynamicShortcuts(context, shortcuts)
    }

    /** A chat shortcut pinned to the home screen outlives the chat; grey it out once that's gone. */
    private suspend fun disableDeletedChats(context: Context, chats: ChatDao) {
        val deleted = ShortcutManagerCompat.getShortcuts(context, ShortcutManagerCompat.FLAG_MATCH_PINNED)
            .filter { it.isEnabled && it.id.startsWith(CHAT_PREFIX) }
            .map { it.id }
            .filter { chats.getSession(it.removePrefix(CHAT_PREFIX)) == null }
        if (deleted.isNotEmpty()) ShortcutManagerCompat.disableShortcuts(context, deleted, null)
    }
}
