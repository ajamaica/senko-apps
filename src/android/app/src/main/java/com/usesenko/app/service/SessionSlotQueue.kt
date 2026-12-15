package com.usesenko.app.service

import kotlin.coroutines.resume
import kotlinx.coroutines.CancellableContinuation
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.suspendCancellableCoroutine

/** Five shared slots, with one holder per session and cancellable waiting requests. */
object SessionConcurrencyManager {
    const val MAX_CONCURRENT = 5

    private class Request(val id: String, val continuation: CancellableContinuation<Unit>)

    private val occupied = linkedMapOf<String, Request>()
    private val pending = mutableListOf<Request>()
    private val running = MutableStateFlow<Set<String>>(emptySet())
    private val waiting = MutableStateFlow<List<String>>(emptyList())

    val runningSessions: StateFlow<Set<String>> = running.asStateFlow()
    val suspendedSessions: StateFlow<List<String>> = waiting.asStateFlow()

    suspend fun acquireSlot(sessionId: String): Unit = suspendCancellableCoroutine { continuation ->
        val request = Request(sessionId, continuation)
        continuation.invokeOnCancellation { abandon(request) }
        synchronized(this) {
            if (continuation.isActive) {
                if (occupied.size < MAX_CONCURRENT && sessionId !in occupied) {
                    assign(request)
                } else {
                    pending.add(request)
                    announce()
                }
            }
        }
    }

    @Synchronized
    fun releaseSlot(sessionId: String) {
        if (occupied.remove(sessionId) == null) return
        announce()
        advance()
    }

    fun isSuspended(sessionId: String): Boolean = sessionId in waiting.value

    fun diagSnapshot(): String = synchronized(this) {
        "running=${occupied.size}/$MAX_CONCURRENT holders=${occupied.keys.joinToString(",")} " +
            "suspended=${pending.joinToString(",") { it.id }}"
    }

    @Synchronized
    private fun abandon(request: Request) {
        // A cancellation from an earlier request cannot release its successor's slot.
        if (occupied[request.id] === request) occupied.remove(request.id)
        pending.remove(request)
        announce()
        advance()
    }

    private fun advance() {
        while (occupied.size < MAX_CONCURRENT) {
            val next = pending.firstOrNull { it.id !in occupied && it.continuation.isActive } ?: return
            pending.remove(next)
            assign(next)
        }
    }

    private fun assign(request: Request) {
        occupied[request.id] = request
        announce()
        request.continuation.resume(Unit)
    }

    private fun announce() {
        running.value = occupied.keys.toSet()
        waiting.value = pending.map { it.id }
    }
}
