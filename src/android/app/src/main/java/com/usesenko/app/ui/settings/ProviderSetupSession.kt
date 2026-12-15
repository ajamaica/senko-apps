package com.usesenko.app.ui.settings

import com.usesenko.app.data.model.ProviderInstance
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import java.util.UUID

/** Owns a unique pending credential ID until it is either claimed or retired. */
internal class ProviderSetupSession(scope: CoroutineScope, private val effects: Effects) {
    class Effects(
        val login: suspend (String, (String, String) -> Unit) -> String?,
        val discard: (String) -> Unit,
        val save: (ProviderSetupDraft.Save) -> Unit,
    )
    var pendingID = UUID.randomUUID().toString()
        private set
    private var claimedID: String? = null
    private var retired = false
    val credentials = ProviderCredentialSession(scope, "", login = { showCode ->
        val id = pendingID
        var delivered = false
        try {
            val token = effects.login(id, showCode)
            if (retired || id != pendingID) throw CancellationException()
            delivered = !token.isNullOrEmpty()
            token
        } finally {
            // A service may persist after its caller was cancelled. Retire only
            // this attempt's credentials again after that service returns.
            if ((!delivered || retired || id != pendingID) && id != claimedID) effects.discard(id)
        }
    }, logout = {})

    fun signIn() { if (!retired && claimedID == null) credentials.signIn() }

    fun cancelSignIn() {
        if (claimedID != null || retired) return
        credentials.cancel()
        val old = pendingID
        pendingID = UUID.randomUUID().toString()
        effects.discard(old)
    }

    fun canSave(draft: ProviderSetupDraft): Boolean = !retired && claimedID == null && !credentials.state.value.busy &&
        draft.prepare(pendingID, credentials.state.value.token.isNotEmpty()) != null

    fun save(draft: ProviderSetupDraft): ProviderInstance? {
        if (!canSave(draft)) return null
        val plan = draft.prepare(pendingID, credentials.state.value.token.isNotEmpty()) ?: return null
        claimedID = pendingID
        effects.save(plan)
        return plan.instance
    }

    fun dispose() {
        credentials.cancel()
        if (claimedID != null || retired) return
        retired = true
        effects.discard(pendingID)
    }
}
