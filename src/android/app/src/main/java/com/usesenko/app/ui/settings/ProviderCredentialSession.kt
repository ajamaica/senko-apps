package com.usesenko.app.ui.settings

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch

/** Screen-owned OAuth operation; vendor services retain ownership of persistence. */
internal class ProviderCredentialSession(
    private val scope: CoroutineScope,
    initialToken: String,
    private val login: suspend (showDeviceCode: (String, String) -> Unit) -> String?,
    private val logout: () -> Unit,
) {
    data class DeviceCode(val code: String, val url: String)
    data class State(val token: String, val busy: Boolean = false, val error: String? = null, val deviceCode: DeviceCode? = null)
    private val mutable = MutableStateFlow(State(initialToken))
    val state = mutable.asStateFlow()
    private var work: Job? = null
    private var generation = 0

    fun signIn() {
        if (mutable.value.busy) return
        val attempt = ++generation
        mutable.value = mutable.value.copy(busy = true, error = null)
        work = scope.launch {
            try {
                val token = login { code, url ->
                    if (generation == attempt && mutable.value.busy) {
                        mutable.value = mutable.value.copy(deviceCode = DeviceCode(code, url))
                    }
                }
                currentCoroutineContext().ensureActive()
                if (generation == attempt && token != null) mutable.value = State(token, busy = true)
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                if (generation == attempt) mutable.value = mutable.value.copy(error = error.message)
            } finally {
                if (generation == attempt) mutable.value = mutable.value.copy(busy = false, deviceCode = null)
            }
        }
    }

    fun cancel() {
        generation++
        work?.cancel()
        work = null
        mutable.value = mutable.value.copy(busy = false, deviceCode = null)
    }

    fun signOut() {
        cancel()
        logout()
        mutable.value = State("")
    }
}
