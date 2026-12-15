package com.usesenko.app.service

import android.content.Context
import android.content.SharedPreferences
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

object SessionBadgeStore {
    enum class SessionBadgeState { PAUSED, ICLOUD_SYNCING }

    private data class Badges(val order: List<SessionBadgeState>, val stamps: Map<SessionBadgeState, Long>)
    private val sessions = linkedMapOf<String, Badges>()
    private val badgesFlow = MutableStateFlow<Map<String, List<SessionBadgeState>>>(emptyMap())
    private val revisionFlow = MutableStateFlow(0L)
    val byId: StateFlow<Map<String, List<SessionBadgeState>>> = badgesFlow.asStateFlow()
    val revision: StateFlow<Long> = revisionFlow.asStateFlow()
    private var preferences: SharedPreferences? = null
    private const val CURRENT = "badge_state_by_session_v2"
    private const val LEGACY = "badge_state_by_session"

    @Synchronized
    fun init(context: Context) {
        if (preferences != null) return
        val store = context.applicationContext.getSharedPreferences("session_badge_store", Context.MODE_PRIVATE)
        preferences = store
        val current = store.getString(CURRENT, null)
        val versionTwo = !current.isNullOrBlank()
        val encoded = if (versionTwo) current else store.getString(LEGACY, null)
        sessions.clear()
        encoded.orEmpty().split(';').forEach { entry ->
            val pair = entry.split('=')
            if (pair.size != 2 || pair[0].isBlank()) return@forEach
            val order = mutableListOf<SessionBadgeState>()
            val stamps = linkedMapOf<SessionBadgeState, Long>()
            for (token in pair[1].split(',')) {
                val parts = if (versionTwo) token.split(':') else listOf(token)
                if (parts.size > 2) continue
                val state = SessionBadgeState.entries.firstOrNull { it.name == parts[0] } ?: continue
                order.add(state)
                stamps[state] = if (versionTwo) parts.getOrNull(1)?.toLongOrNull() ?: 0L else 0L
            }
            if (order.isNotEmpty()) sessions[pair[0]] = Badges(order.toList(), stamps.toMap())
        }
        publish()
    }

    @Synchronized
    fun push(sessionId: String, state: SessionBadgeState, restamp: Boolean = true) {
        if (pushValue(sessionId, state, restamp)) persist()
        publish()
    }

    private fun pushValue(id: String, state: SessionBadgeState, restamp: Boolean): Boolean {
        val old = sessions[id] ?: Badges(emptyList(), emptyMap())
        val order = listOf(state) + old.order.filter { it != state }
        val stamp = restamp || state !in old.stamps
        val next = Badges(order, if (stamp) old.stamps + (state to System.currentTimeMillis()) else old.stamps)
        sessions[id] = next
        if (stamp) revisionFlow.value += 1
        return stamp || old.order != order
    }

    @Synchronized
    fun remove(sessionId: String, state: SessionBadgeState) {
        if (sessionId !in sessions) return
        removeValue(sessionId, state)
        persist()
        publish()
    }

    private fun removeValue(id: String, state: SessionBadgeState) {
        val old = sessions[id] ?: return
        if (state !in old.order) return
        val remaining = old.order.filter { it != state }
        if (remaining.isEmpty()) sessions.remove(id)
        else sessions[id] = Badges(remaining, old.stamps - state)
        revisionFlow.value += 1
    }

    @Synchronized
    fun clear(sessionId: String) {
        if (sessions.remove(sessionId) == null) return
        revisionFlow.value += 1
        persist()
        publish()
    }

    @Synchronized
    fun freshCornerBadgeSessionIds(windowMillis: Long): Set<String> {
        val now = System.currentTimeMillis()
        return sessions.filterValues { badges -> badges.order.any { state ->
            val stamp = badges.stamps[state] ?: 0
            stamp != 0L && now - stamp <= windowMillis
        } }.keys.toSet()
    }

    @Synchronized
    fun reconcileInterruptedSessions(interruptedIds: Set<String>) {
        sessions.keys.toList().filter { it !in interruptedIds }.forEach { removeValue(it, SessionBadgeState.PAUSED) }
        interruptedIds.filter { SessionBadgeState.PAUSED !in sessions[it]?.order.orEmpty() }.forEach { pushValue(it, SessionBadgeState.PAUSED, false) }
        persist()
        publish()
    }

    private fun publish() {
        badgesFlow.value = sessions.mapValues { it.value.order.toList() }
    }

    private fun persist() {
        val text = sessions.entries.joinToString(";") { (id, badges) ->
            id + "=" + badges.order.joinToString(",") { state -> "${state.name}:${badges.stamps[state] ?: 0}" }
        }
        preferences?.edit()?.putString(CURRENT, text)?.apply()
    }
}
