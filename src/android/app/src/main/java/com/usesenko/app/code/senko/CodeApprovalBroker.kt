package com.usesenko.app.code.senko

import androidx.annotation.MainThread
import com.usesenko.app.code.core.CodeRisk
import kotlin.coroutines.resume
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.serialization.Serializable

/**
 * Something Senko asks the person before doing it, bound to the tool call that wants it (Task 8's card shows it on that
 * tool row). Serializable: the card store keeps it. [detail] is what it is about, as the model sent it: the command line, or
 * the project-relative path. iOS twin: CodeApprovalRequest.
 */
@Serializable
data class CodeApprovalRequest(
    val toolUseId: String,
    val kind: Kind,
    val detail: String,
    /**
     * The card key the host made for this call (CodeCardStore.mint): the request belongs to that call alone, even when
     * the provider reuses [toolUseId] in a later turn. Its card is kept under it.
     */
    val cardId: String? = null,
) {
    @Serializable
    sealed interface Kind {
        /** A shell command and what the classifier found in it (never empty; `unparsed` when it couldn't tell). */
        @Serializable
        data class Shell(val risks: List<CodeRisk>) : Kind

        @Serializable
        data class DeleteFile(val path: String) : Kind

        /** A build machine, asked once per project (Phase 4 uses it). */
        @Serializable
        data class BuildMachine(val id: String, val label: String) : Kind
    }
}

/** The approval timeout's clock: a sleep (tests pass one they release by hand). */
fun interface CodeApprovalClock {
    suspend fun sleep(millis: Long)

    companion object {
        val SYSTEM = CodeApprovalClock { delay(it) }
    }
}

/**
 * The approvals of one project's chat, one at a time, in the order they were asked. An answer is Allow or Deny; the
 * 10-minute timeout, a Stop (the waiting tool call cancelled), the chat detaching (the panel closing, the app going to
 * the background), the project closing and the message ending all deny. An answer is bound to the request it was shown
 * for. Nothing is remembered: every request asks (the build-machine grant is kept by [CodeAgentTools], not here). The
 * gate guards against mistakes and plausible risky commands; it is not a sandbox (project commands run project code
 * without asking). Main thread. iOS twin: Code/Senko/CodeApprovalBroker.swift.
 */
@MainThread
class CodeApprovalBroker(
    private val clock: CodeApprovalClock = CodeApprovalClock.SYSTEM,
    /** Where the timeout and a Stop's answer run; the main thread's unless given (made on first use). */
    scope: CoroutineScope? = null,
) {
    private val scope: CoroutineScope by lazy { scope ?: CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate) }

    private class Waiter(val id: Int, val request: CodeApprovalRequest, val answer: (Boolean) -> Unit)

    private val waiters = ArrayList<Waiter>()
    private var timer: Job? = null
    private var nextId = 0

    private val _current = MutableStateFlow<CodeApprovalRequest?>(null)
    /** The request on screen (its tool row's approval card, and the workspace's banner), null when nothing waits. */
    val current: StateFlow<CodeApprovalRequest?> = _current

    /** Which request [current] is: an answer from the screen passes it back, so a tap meant for an earlier one never lands on this one. */
    @Volatile var shownId: Int? = null
        private set

    /** Requests waiting behind [current]. */
    val queued: List<CodeApprovalRequest> get() = waiters.drop(1).map { it.request }

    /** Tests: every request made, in order. */
    val askedForTests = ArrayList<CodeApprovalRequest>()

    /** Waits for the person's answer to [request]: true for Allow. False for Deny, the timeout, a cancelled call and [denyAll]. */
    suspend fun request(request: CodeApprovalRequest): Boolean {
        askedForTests += request
        val id = ++nextId
        return suspendCancellableCoroutine { continuation ->
            var done = false
            val waiter = Waiter(id, request) { allowed ->
                if (!done) {
                    done = true
                    if (continuation.isActive) continuation.resume(allowed)
                }
            }
            waiters += waiter
            if (waiters.size == 1) show()
            // A Stop (the call's coroutine cancelled) is a no; the cancelled call returns nothing either way.
            continuation.invokeOnCancellation { scope.launch { resolve(id, allowed = false) } }
        }
    }

    /** The person's answer to the request on screen for [toolUseId]. Ignored when that isn't the one shown. */
    fun answer(toolUseId: String, allow: Boolean, shownId: Int? = null) {
        val first = waiters.firstOrNull() ?: return
        if (first.request.toolUseId != toolUseId) return
        // A provider that reuses tool ids (`call_0` in every message): the bar's own request, not just its id.
        if (shownId != null && shownId != first.id) return
        resolve(first.id, allow)
    }

    /**
     * The person's answer to [request], as its card showed it: ignored unless it is the one waiting now (the whole request,
     * its card key included), so a card of an earlier request, or a second tap, does nothing.
     */
    fun answer(request: CodeApprovalRequest, allow: Boolean) {
        val first = waiters.firstOrNull() ?: return
        if (first.request != request) return
        resolve(first.id, allow)
    }

    /** Denies everything waiting: the project closed, the chat let go, the message ended. */
    fun denyAll() {
        timer?.cancel()
        timer = null
        val all = waiters.toList()
        waiters.clear()
        _current.value = null
        shownId = null
        all.forEach { it.answer(false) }
    }

    private fun resolve(id: Int, allowed: Boolean) {
        val index = waiters.indexOfFirst { it.id == id }.takeIf { it >= 0 } ?: return
        val waiter = waiters.removeAt(index)
        if (index == 0) {
            timer?.cancel()
            timer = null
            _current.value = null
            shownId = null
            if (waiters.isNotEmpty()) show()
        }
        waiter.answer(allowed)
    }

    /** Shows the first waiting request and starts its timeout, from now. */
    private fun show() {
        val first = waiters.firstOrNull() ?: return
        shownId = first.id
        _current.value = first.request
        val id = first.id
        timer = scope.launch {
            clock.sleep(TIMEOUT_MILLIS)
            resolve(id, allowed = false)
        }
    }

    companion object {
        /** How long a request waits for an answer before it is denied. */
        const val TIMEOUT_MILLIS = 600_000L
    }
}
