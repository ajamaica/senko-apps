package com.usesenko.app.auth

import android.content.Context
import android.net.Uri
import androidx.browser.customtabs.CustomTabsIntent
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.ProcessLifecycleOwner
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONObject

/** Shared transport and storage operations; each adapter owns its wire contract. */
internal object VendorOAuth {
    private val refreshLocks = ConcurrentHashMap<String, Mutex>()
    suspend fun <T> serialized(key: String, block: suspend () -> T): T =
        refreshLocks.getOrPut(key) { Mutex() }.withLock { block() }

    fun tokens(manager: OAuthManager): JSONObject? = manager.exportStoredTokensJson()?.let { runCatching { JSONObject(it) }.getOrNull() }
    private fun expiry(tokens: JSONObject) {
        val seconds = tokens.optLong("expires_in", 0)
        if (seconds > 0) tokens.put("expire_at", System.currentTimeMillis() + seconds * 1000)
    }
    fun save(manager: OAuthManager, tokens: JSONObject) {
        expiry(tokens)
        manager.importStoredTokensJson(tokens.toString())
    }
    fun form(parameters: Map<String, String>) = parameters.entries.joinToString("&") { "${Uri.encode(it.key)}=${Uri.encode(it.value)}" }
        .toRequestBody("application/x-www-form-urlencoded".toMediaType())
    fun json(body: JSONObject) = body.toString().toRequestBody("application/json".toMediaType())
    fun claims(token: String): JSONObject? = runCatching {
        JSONObject(String(java.util.Base64.getUrlDecoder().decode(token.split('.')[1]), Charsets.UTF_8))
    }.getOrNull()
    fun text(json: JSONObject, key: String): String? = json.optString(key, "").takeIf { it.isNotEmpty() }

    suspend fun callback(context: Context, port: Int, url: String, fallback: List<Int> = emptyList(), cancelMessage: String? = null): Pair<String, String?> =
        callback(context, port, { url }, fallback, cancelMessage)

    suspend fun callback(context: Context, port: Int, url: (Int) -> String, fallback: List<Int> = emptyList(), cancelMessage: String? = null, newTask: Boolean = false): Pair<String, String?> = withContext(Dispatchers.Main) {
        var server: OAuthCallbackServer? = null
        val stopped = AtomicBoolean(false)
        val lifecycleLock = Any()
        var observer: DefaultLifecycleObserver? = null
        var dismissal: Job? = null
        var opening: Job? = null
        val scope = CoroutineScope(coroutineContext)
        fun stop() { synchronized(lifecycleLock) { if (stopped.compareAndSet(false, true)) { server?.onExternalCancel = null; server?.stop() } } }
        try {
            suspendCancellableCoroutine { continuation ->
                val received = AtomicBoolean(false)
                val listener = OAuthCallbackServer(port, fallback) { code, state ->
                    if (received.compareAndSet(false, true) && continuation.isActive) continuation.resume(code to state)
                }
                server = listener
                if (cancelMessage != null) listener.onExternalCancel = { if (continuation.isActive) continuation.cancel(java.util.concurrent.CancellationException(cancelMessage)) }
                continuation.invokeOnCancellation { stop() }
                synchronized(lifecycleLock) {
                    if (!continuation.isActive || stopped.get()) return@suspendCancellableCoroutine
                    listener.start()
                }
                opening = scope.launch {
                    try {
                        val bound = listener.awaitBoundPort()
                        val browser = CustomTabsIntent.Builder().build()
                        if (newTask) browser.intent.addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)
                        browser.launchUrl(context, Uri.parse(url(bound)))
                        if (cancelMessage != null && continuation.isActive) {
                            observer = object : DefaultLifecycleObserver {
                                private var away = false
                                override fun onPause(owner: LifecycleOwner) { away = true; dismissal?.cancel() }
                                override fun onStop(owner: LifecycleOwner) { away = true; dismissal?.cancel() }
                                override fun onResume(owner: LifecycleOwner) {
                                    if (!away) return
                                    away = false
                                    dismissal = scope.launch {
                                        delay(1500)
                                        if (continuation.isActive) continuation.cancel(java.util.concurrent.CancellationException(cancelMessage))
                                    }
                                }
                            }
                            ProcessLifecycleOwner.get().lifecycle.addObserver(observer!!)
                        }
                    } catch (error: Throwable) { if (continuation.isActive) continuation.resumeWithException(error) }
                }
            }
        } finally {
            opening?.cancel()
            dismissal?.cancel()
            observer?.let { ProcessLifecycleOwner.get().lifecycle.removeObserver(it) }
            stop()
        }
    }

    enum class Refresh { SUCCESS, INVALID_GRANT, TRANSIENT, NO_TOKEN }
    suspend fun refresh(manager: OAuthManager, kind: String, instance: String): Refresh = serialized("$kind:$instance") {
        withContext(Dispatchers.IO) {
            val stored = tokens(manager) ?: return@withContext Refresh.NO_TOKEN
            val refresh = text(stored, "refresh_token") ?: return@withContext Refresh.NO_TOKEN
            try {
                val params = linkedMapOf("grant_type" to "refresh_token", "refresh_token" to refresh, "client_id" to manager.clientId)
                manager.clientSecret?.let { params["client_secret"] = it }
                val body = if (kind == "Claude") json(JSONObject().put("grant_type", "refresh_token").put("client_id", manager.clientId).put("refresh_token", refresh)) else form(params)
                OAuthManager.httpClient.newCall(Request.Builder().url(manager.tokenURL).post(body).build()).execute().use { response ->
                    // A refusal is read bounded: only its OAuth error code is looked at.
                    val raw = if (response.isSuccessful) response.body?.string().orEmpty() else com.usesenko.app.provider.FailureText.read(response)
                    val parsed = runCatching { JSONObject(raw) }.getOrNull()
                    if (!response.isSuccessful || (kind == "Kimi" && (parsed == null || text(parsed, "access_token") == null))) {
                        val errorText = if (kind == "Kimi") parsed?.optString("error").orEmpty() else raw
                        val revoked = errorText.contains("invalid_grant", ignoreCase = true) ||
                            (kind == "Claude" && raw.contains("refresh_token", ignoreCase = true)) || response.code in setOf(400, 401, 403)
                        if (revoked) {
                            if (kind == "Kimi" && !KimiDeviceFlow.shouldDeleteAfterInvalidGrant(refresh, tokens(manager)?.let { text(it, "refresh_token") })) Refresh.SUCCESS
                            else { manager.logout(); Refresh.INVALID_GRANT }
                        } else Refresh.TRANSIENT
                    } else {
                        val result = JSONObject(raw)
                        if (kind == "Kimi" && text(result, "access_token") == null) return@use Refresh.TRANSIENT
                        if (!result.has("refresh_token") || (kind == "Kimi" && text(result, "refresh_token") == null)) result.put("refresh_token", refresh)
                        if (kind == "Kimi") {
                            expiry(result)
                            result.put("device_id", text(stored, "device_id") ?: java.util.UUID.randomUUID().toString())
                            result.put("last_refresh", System.currentTimeMillis())
                        }
                        if (kind == "Kimi") manager.importStoredTokensJson(result.toString()) else save(manager, result)
                        Refresh.SUCCESS
                    }
                }
            } catch (_: Exception) { Refresh.TRANSIENT }
        }
    }
    suspend fun valid(manager: OAuthManager, refresh: suspend () -> Refresh, kimi: Boolean = false): String? {
        if (kimi) manager.loadManualBearerToken()?.takeIf { it.isNotEmpty() }?.let { return it }
        val tokens = tokens(manager) ?: return null
        val expiry = tokens.optLong("expire_at", 0)
        val now = System.currentTimeMillis()
        if (expiry <= 0 || expiry - now > 300_000) return text(tokens, "access_token")
        return when (refresh()) {
            Refresh.SUCCESS -> tokens(manager)?.let { text(it, "access_token") }
            Refresh.INVALID_GRANT -> null
            Refresh.NO_TOKEN -> if (kimi) text(tokens, "access_token") else null
            Refresh.TRANSIENT -> if (expiry > now) text(tokens, "access_token") else null
        }
    }
}
