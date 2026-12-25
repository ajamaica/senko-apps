package com.usesenko.app.webhooks

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.getAndUpdate

/** Why an event did not run, waiting for the tasks screen to say so. */
object WebhookNotices {
    enum class Kind { OFFLINE, SIGNED_OUT, EXPIRED, TURNED_OFF, NEEDS_PROMPT }

    private val waiting = MutableStateFlow<Kind?>(null)
    val pending: StateFlow<Kind?> = waiting.asStateFlow()

    fun show(kind: Kind) { waiting.value = kind }

    fun take(): Kind? = waiting.getAndUpdate { null }
}
