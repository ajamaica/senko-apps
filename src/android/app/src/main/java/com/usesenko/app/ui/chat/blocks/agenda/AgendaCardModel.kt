package com.usesenko.app.ui.chat.blocks.agenda

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.usesenko.app.ui.chat.blocks.checklist.ChecklistTicks
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import java.time.ZoneId

/**
 * Draft agenda card state (parity with iOS `AgendaCardModel`): "Added" only after `create` succeeds,
 * keeps the returned id for "Open in Calendar", ignores taps while a create is running or after it succeeded.
 * A failed run leaves the card a draft (the failure text lives in `RichCardActions.lastError`).
 */
class AgendaAddModel(added: Boolean = false, addedId: String? = null) {
    var added by mutableStateOf(added)
        private set
    var addedId by mutableStateOf(addedId)
        private set
    var adding by mutableStateOf(false)
        private set

    /** Runs `android-calendar create` with arguments built from the displayed [event]. True when this call added it. */
    suspend fun add(event: AgendaEvent, zone: ZoneId, run: suspend (String, List<String>) -> Pair<Int, String>?): Boolean {
        if (added || adding) return false
        adding = true
        try {
            val result = run(COMMAND, AgendaBlock.createArgs(event, zone)) ?: return false
            added = true
            addedId = AgendaBlock.createdEventId(result.second)
            return true
        } finally {
            adding = false
        }
    }

    companion object {
        const val COMMAND = "android-calendar"
    }
}

/**
 * Process-level owner of [AgendaAddModel]s and of the scope their `create` runs in. Both outlive the card's
 * composition: if the lazy list disposes the card (scroll, rotation) while the calendar insert is in flight,
 * the insert still completes into the same model, and the recreated card sees adding/added instead of Add again.
 * Bounded LRU by key. A finished add is also written to an [AgendaAddedStore] (keyed by body), and new models
 * start from it, so "Added ✓" survives process death and reopened chats.
 */
class AgendaAddModels(val scope: CoroutineScope, private val max: Int = 200) {
    private val models = object : LinkedHashMap<String, AgendaAddModel>(16, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, AgendaAddModel>) =
            size > max && !eldest.value.adding
    }

    @Synchronized
    fun model(key: String, body: String, store: AgendaAddedStore): AgendaAddModel = models.getOrPut(key) {
        val record = store.added(body)
        AgendaAddModel(added = record != null, addedId = record?.id)
    }

    /** Starts [AgendaAddModel.add] in the registry scope (not the caller's) and persists a success in [store]. */
    fun add(
        key: String, body: String, event: AgendaEvent, zone: ZoneId, store: AgendaAddedStore,
        run: suspend (String, List<String>) -> Pair<Int, String>?,
    ): Job {
        val model = model(key, body, store)
        return scope.launch { if (model.add(event, zone, run)) store.setAdded(body, model.addedId) }
    }

    companion object {
        /** `messageId` + SHA-256 of the block body. */
        fun key(messageId: String?, body: String): String = "${messageId.orEmpty()}:${ChecklistTicks.blockKey(body)}"
    }
}

object AgendaAddRegistry {
    val shared = AgendaAddModels(CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate))
}
