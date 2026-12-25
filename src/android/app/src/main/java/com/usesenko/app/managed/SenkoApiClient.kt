package com.usesenko.app.managed

import android.content.Context
import android.net.Uri
import androidx.browser.customtabs.CustomTabsIntent
import com.google.android.play.core.integrity.IntegrityManagerFactory
import com.google.android.play.core.integrity.IntegrityTokenRequest
import com.usesenko.app.BuildConfig
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.channels.trySendBlocking
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.Json
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.suspendCancellableCoroutine
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.FormBody
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.asRequestBody
import okhttp3.RequestBody.Companion.toRequestBody
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64
import java.util.concurrent.TimeUnit

internal const val MANAGED_REPLY_LOST = "The reply from Senko tools was lost, so the outcome of this call is unknown. It may have run and been charged: do not repeat it or use another offering for the same work unless the user agrees. list_runs shows it only if Senko saved it, so an empty list does not rule out a charge."

class SenkoApiException(val status: Int, val code: String, detail: String? = null) : Exception(detail ?: when {
    code == "account_pending" -> "Your account is waiting for access. Please try again once your invitation is approved."
    code == "account_disabled" -> "This account does not have access. Please contact support."
    code == "output_limit_exceeded" -> "The response size exceeds this model's limit. Please update the managed model configuration."
    code == "context_too_large" -> "This chat needs more space. Open the chat menu and choose Compact messages, then try again."
    code == "invalid_request" -> "Senko could not accept this request. Please try a new chat."
    status == 401 -> "Device access has expired or was removed. Open Settings and retry setup."
    code == "subscription_required" -> "An active Senko subscription is required."
    code == "quota_exceeded" -> "Your remaining Senko allowance cannot cover this request. Check usage in Settings → AI connection. The allowance resets at midnight UTC."
    code == "service_quota_exceeded" -> "Senko's shared daily capacity cannot cover this request. It resets at midnight UTC."
    code == "too_many_requests" -> "Senko is still processing your other requests. Wait for them to finish, then try again."
    status == 429 -> "Your usage limit has been reached. Please try again later."
    status > 0 -> "Senko could not complete the request. Please try again. (HTTP $status)"
    else -> "Senko could not complete the request. Please try again."
})

/**
 * The failure as the chat loop sees it. A context rejection keeps its code in the text: the loop answers
 * `context_too_large` with a compaction (`LLMError.isContextTooLarge`), and the friendly sentence alone hid
 * the code, so a managed chat fell back to other models and then showed the error instead of compacting.
 */
fun SenkoApiException.asProviderError(): com.usesenko.app.data.model.LLMError.ProviderError {
    val text = message.orEmpty()
    return com.usesenko.app.data.model.LLMError.ProviderError(if (code == "context_too_large" && !text.contains(code)) "[$code] $text" else text)
}

/** A dedicated client avoids provider credentials, shell bridges, and diagnostic body logging. */
class SenkoApiClient private constructor(context: Context) {
    private val appContext = context.applicationContext
    val baseUrl = BuildConfig.SENKO_API_BASE_URL.trimEnd('/')
    private val diagnosticFile = java.io.File(context.cacheDir, "senko-account.json")
    private val store = SenkoSessionStore(context)
    private val mutex = Mutex()
    /** For calls that outlive their caller; the client lives as long as the process. */
    private val detached = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val guestPreferences = context.getSharedPreferences("senko-guest-setup", Context.MODE_PRIVATE)
    private val capabilityPreferences = context.getSharedPreferences("senko-capabilities", Context.MODE_PRIVATE)
    private val typeSafeMutex = Mutex()
    @Volatile private var typeSafeKey: Pair<String, Long>? = null
    @Volatile private var session = store.load()?.let { saved ->
        saved.forBackend(baseUrl)?.let { it.copy(accountKey = it.accountKey ?: newAccountKey()) }?.also { migrated ->
            if (migrated != saved) runCatching { store.save(migrated) }
        }
    }
    private val json = Json { ignoreUnknownKeys = true }
    private val http = OkHttpClient.Builder().followRedirects(false).followSslRedirects(false)
        .connectTimeout(20, TimeUnit.SECONDS).readTimeout(30, TimeUnit.SECONDS)
        .callTimeout(45, TimeUnit.SECONDS).build()
    // Senko waits up to a minute each for a tool's price lookup and its run.
    private val toolsHttp = http.newBuilder().retryOnConnectionFailure(false)
        .readTimeout(130, TimeUnit.SECONDS).callTimeout(140, TimeUnit.SECONDS).build()
    private val mediaHttp = OkHttpClient.Builder().followRedirects(false).followSslRedirects(false)
        .retryOnConnectionFailure(false).connectTimeout(20, TimeUnit.SECONDS)
        .readTimeout(600, TimeUnit.SECONDS).callTimeout(620, TimeUnit.SECONDS).build()

    private suspend fun media(path: String, body: org.json.JSONObject): ByteArray {
        require(path in setOf("images/generations", "images/edits", "audio/speech"))
        check(configured)
        val token = validAccessToken()
        val request = Request.Builder().url("$baseUrl/v1/$path")
            .header("Authorization", "Bearer $token")
            .header("Idempotency-Key", java.util.UUID.randomUUID().toString())
            .post(body.toString().toRequestBody("application/json".toMediaType())).build()
        return suspendCancellableCoroutine { continuation ->
            val call = mediaHttp.newCall(request)
            continuation.invokeOnCancellation { call.cancel() }
            call.enqueue(object : okhttp3.Callback {
                override fun onFailure(call: okhttp3.Call, e: java.io.IOException) {
                    if (continuation.isActive) continuation.resumeWithException(e)
                }
                override fun onResponse(call: okhttp3.Call, response: okhttp3.Response) {
                    try {
                        response.use {
                            if (!it.isSuccessful) {
                                val errorBody = it.body?.string().orEmpty()
                                val error = runCatching { org.json.JSONObject(errorBody).getJSONObject("error") }.getOrNull()
                                val code = error?.optString("code")?.takeIf { value -> value.isNotBlank() } ?: "media_request_failed"
                                val message = error?.takeIf { value -> value.optString("type") == "senko_error" }
                                    ?.optString("message")?.takeIf { value -> value.isNotBlank() }
                                SenkoAllowanceNotice.report(it.code, code)
                                throw SenkoApiException(it.code, code, message?.let { value -> "[$code] $value" })
                            }
                            val data = it.body?.bytes() ?: throw SenkoApiException(502, "empty_audio")
                            if (continuation.isActive) continuation.resume(data)
                        }
                    } catch (e: Exception) { if (continuation.isActive) continuation.resumeWithException(e) }
                }
            })
        }
    }
    val signedIn: Boolean get() = session != null
    val webToolsAvailable: Boolean get() = signedIn && capabilityPreferences.getBoolean("web_tools", false)
    val connectedAppsAvailable: Boolean get() = signedIn && capabilityPreferences.getBoolean("connected_apps", false)
    val configured: Boolean get() = runCatching {
        java.net.URI(baseUrl).let { it.scheme == "https" && !it.host.isNullOrBlank() && it.userInfo == null && it.query == null && it.fragment == null }
    }.getOrDefault(false)

    private suspend fun execute(request: Request, client: OkHttpClient = http): String = withContext(Dispatchers.IO) {
        client.newCall(request).execute().use { response ->
            val body = response.body?.string().orEmpty()
            if (!response.isSuccessful) {
                val code = runCatching { org.json.JSONObject(body).getJSONObject("error").getString("code") }.getOrDefault("request_failed")
                SenkoAllowanceNotice.report(response.code, code)
                throw SenkoApiException(response.code, code)
            }
            body
        }
    }
    suspend fun authConfig(): SenkoAuthConfig {
        if (!configured) return SenkoAuthConfig()
        return json.decodeFromString(execute(Request.Builder().url("$baseUrl/v1/auth/config").build()))
    }
    suspend fun validAccessToken(): String = mutex.withLock {
        val current = session ?: throw SenkoApiException(401, "sign_in_required")
        val expiring = current.expiresAt <= System.currentTimeMillis() + 60_000
        if (!expiring && !needsAttestationUpgrade(current)) return@withLock current.accessToken
        if (current.mode == "guest") {
            val attest = current.attested != true
            if (attest) guestPreferences.edit().putLong(ATTESTATION_ATTEMPT_KEY, System.currentTimeMillis()).apply()
            try {
                withContext(NonCancellable) {
                    val tokens = guestTokenRequest("auth/guest/refresh", current.accessToken, attest)
                    saveGuestTokens(tokens, current.attested, current.accountKey ?: newAccountKey())
                }
                return@withLock session!!.accessToken
            } catch (e: SenkoApiException) {
                if (e.status in listOf(400, 401, 403)) clearSession()
                throw e
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                // An attestation upgrade is best effort while the current token is valid.
                if (!expiring) return@withLock current.accessToken
                throw e
            }
        }
        val refresh = current.refreshToken ?: run { clearSession(); throw SenkoApiException(401, "sign_in_required") }
        try {
            val tokens = tokenRequest(current.tokenEndpoint, FormBody.Builder()
                .add("grant_type", "refresh_token").add("refresh_token", refresh).add("client_id", current.clientId).build())
            saveTokens(tokens, current.tokenEndpoint, current.clientId, refresh, current.accountKey ?: newAccountKey())
            session!!.accessToken
        } catch (e: SenkoApiException) {
            if (e.status in listOf(400, 401)) clearSession()
            throw e
        }
    }
    private suspend fun authenticated(path: String): String {
        check(configured)
        val token = validAccessToken()
        try {
            return execute(Request.Builder().url("$baseUrl/v1/$path").header("Authorization", "Bearer $token").build())
        } catch (e: SenkoApiException) {
            if (e.status == 401) mutex.withLock { if (session?.accessToken == token) clearSession() }
            throw e
        }
    }
    @kotlinx.serialization.Serializable
    data class ChatConnection(
        val id: String, val status: String, val name: String, val summary: String,
        val category: String? = null, val keywords: String = "", val featured: Boolean = true,
    ) {
        companion object {
            private val separator = Regex("[^\\p{L}\\p{N}]+")
            private fun words(text: String) = text.lowercase().split(separator).filter(String::isNotEmpty)

            fun matching(services: List<ChatConnection>, search: String, filter: String = "all"): List<ChatConnection> {
                val terms = words(search)
                if (terms.isEmpty()) {
                    return services.filter {
                        when (filter) {
                            "popular" -> it.featured || it.status != "available"
                            "linked" -> it.status != "available"
                            "all" -> true
                            else -> it.category == filter
                        }
                    }.sortedBy { it.status == "available" }
                }
                val query = terms.joinToString("")
                return services.mapNotNull { service ->
                    val name = words(service.name).joinToString("")
                    val text = listOfNotNull(service.name, service.keywords, service.category, service.summary)
                        .joinToString(" ").lowercase()
                    val rank = when {
                        name == query -> 0
                        name.startsWith(query) -> 1
                        name.contains(query) -> 2
                        query in words(service.keywords) -> 3
                        terms.all { text.contains(it) } -> 4
                        else -> return@mapNotNull null
                    }
                    rank to service
                }.sortedBy { it.first }.map { it.second }
            }
        }
    }

    @kotlinx.serialization.Serializable
    data class ChatDirectory(
        val services: List<ChatConnection> = emptyList(), val used: Int? = null, val limit: Int? = null,
    ) {
        val atLimit: Boolean get() = used != null && limit != null && used >= limit
    }

    /** Kept in memory so the Integrations screen opens with the last list while a new one loads. */
    val chatDirectory = ChatDirectoryStore(::chatConnections, ::updateChatConnection)

    suspend fun chatConnections(): ChatDirectory {
        if (!configured || !signedIn) return ChatDirectory()
        return try {
            val directory = json.decodeFromString<ChatDirectory>(authenticated("integrations"))
            directory.copy(services = directory.services.filter {
                validIntegrationId(it.id) && it.name.isNotBlank() && it.summary.isNotBlank()
            })
        } catch (error: SenkoApiException) {
            if (error.status == 404) ChatDirectory() else throw error
        }
    }

    suspend fun updateChatConnection(service: String, connect: Boolean): Uri? {
        require(configured && validIntegrationId(service))
        val action = if (connect) "connect" else "disconnect"
        val request = Request.Builder().url("$baseUrl/v1/integrations/$service/$action")
            .header("Authorization", "Bearer ${validAccessToken()}")
            .post(ByteArray(0).toRequestBody(null)).build()
        val reply = org.json.JSONObject(execute(request, toolsHttp))
        if (!connect) {
            check(reply.getBoolean("removed"))
            return null
        }
        val url = reply.getString("url")
        check(validChatConnectLink(url))
        return Uri.parse(url)
    }

    suspend fun managedMCP(body: String): String {
        require(body.toByteArray().size <= 16000)
        val started = System.nanoTime()
        val request = Request.Builder().url("$baseUrl/v1/mcp")
            .header("Authorization", "Bearer ${validAccessToken()}")
            .header("Idempotency-Key", java.util.UUID.randomUUID().toString())
            .post(body.toRequestBody("application/json".toMediaType())).build()
        // The sandbox bridge waits 280 s. The call always gets its full 140 s, so when
        // a slow token refresh leaves less than that, stop before anything is sent.
        check(System.nanoTime() - started <= TimeUnit.SECONDS.toNanos(130)) { "Senko took too long to connect. Nothing was sent; try again." }
        val sending = java.util.concurrent.atomic.AtomicBoolean()
        val client = toolsHttp.newBuilder().eventListener(object : okhttp3.EventListener() {
            override fun requestHeadersStart(call: okhttp3.Call) { sending.set(true) }
        }).build()
        return try {
            execute(request, client)
        } catch (lost: java.io.IOException) {
            // Once sending began, Senko may have received the call: a paid run could
            // have started. A connection that never got that far sent nothing.
            if (!sending.get()) throw lost
            val message = runCatching { org.json.JSONObject(body) }.getOrNull()
            val tool = message?.takeIf { it.optString("method") == "tools/call" }?.optJSONObject("params")?.optString("name")
            // Lookups such as run_status cannot start a paid run.
            if (message == null || tool !in setOf("run", "web_search", "web_read")) throw lost
            val content = org.json.JSONArray().put(org.json.JSONObject().put("type", "text").put("text", MANAGED_REPLY_LOST))
            org.json.JSONObject().put("jsonrpc", "2.0").put("id", message.opt("id"))
                .put("result", org.json.JSONObject().put("content", content).put("isError", true)).toString()
        }
    }
    /**
     * One `/v1/apps` call for `senko-publish`, or one webhook call. Unlike [execute] it hands back the status and body of
     * a refusal, because the agent is shown the backend's own message. Null when there is no reply
     * to show: no account on this device, offline, or timed out.
     */
    internal suspend fun publishCall(call: com.usesenko.app.publish.PublishCall): com.usesenko.app.publish.PublishReply? {
        if (!configured) return null
        val token = try { validAccessToken() } catch (e: CancellationException) { throw e } catch (_: Exception) { return null }
        return send(call, token)
    }
    private suspend fun send(call: com.usesenko.app.publish.PublishCall, token: String): com.usesenko.app.publish.PublishReply? {
        val body = if (!call.hasBody) null else object : okhttp3.RequestBody() {
            override fun contentType() = "application/json".toMediaType()
            override fun contentLength() = call.contentLength()
            override fun writeTo(sink: okio.BufferedSink) = call.writeTo(sink.outputStream())
        }
        val request = Request.Builder().url(baseUrl + call.path).header("Authorization", "Bearer $token")
            .method(call.method, body ?: if (call.method == "POST") ByteArray(0).toRequestBody(null) else null).build()
        // A deploy uploads up to 27 MB and then waits for the publisher, so it gets its own limits.
        val client = publishClient(http, call.method, call.timeoutSeconds)
        return suspendCancellableCoroutine { continuation ->
            val running = client.newCall(request)
            continuation.invokeOnCancellation { running.cancel() }
            running.enqueue(object : okhttp3.Callback {
                override fun onFailure(call: okhttp3.Call, e: java.io.IOException) {
                    if (continuation.isActive) continuation.resume(null)
                }
                override fun onResponse(call: okhttp3.Call, response: okhttp3.Response) {
                    val reply = try {
                        response.use { com.usesenko.app.publish.PublishReply(it.code, it.body?.string().orEmpty()) }
                    } catch (_: java.io.IOException) { null }
                    if (continuation.isActive) continuation.resume(reply)
                }
            })
        }
    }
    /**
     * One group chat call (`/v1/chats…`). A refusal comes back with its status and body, because the person is shown
     * what the server said. Null when there is no reply: no Senko session on this device, offline, or timed out.
     */
    internal suspend fun peopleChatCall(method: String, path: String, body: org.json.JSONObject?): com.usesenko.app.peoplechat.PeopleChatReply? {
        if (!configured) return null
        val token = try { validAccessToken() } catch (e: CancellationException) { throw e } catch (_: Exception) { return null }
        // OkHttp wants a body for these methods even when the server reads none.
        val sent = (body?.toString() ?: if (method in setOf("POST", "PUT", "PATCH")) "{}" else null)?.toRequestBody("application/json".toMediaType())
        val request = Request.Builder().url(baseUrl + path).header("Authorization", "Bearer $token").method(method, sent).build()
        return suspendCancellableCoroutine { continuation ->
            val running = http.newCall(request)
            continuation.invokeOnCancellation { running.cancel() }
            running.enqueue(object : okhttp3.Callback {
                override fun onFailure(call: okhttp3.Call, e: java.io.IOException) {
                    if (continuation.isActive) continuation.resume(null)
                }
                override fun onResponse(call: okhttp3.Call, response: okhttp3.Response) {
                    val reply = try {
                        response.use { com.usesenko.app.peoplechat.PeopleChatReply(it.code, it.body?.string().orEmpty()) }
                    } catch (_: java.io.IOException) { null }
                    if (continuation.isActive) continuation.resume(reply)
                }
            })
        }
    }
    /** A file can be 10 MB on a slow link: its own limits, and never sent twice by the client itself. */
    private val peopleChatFiles by lazy {
        http.newBuilder().retryOnConnectionFailure(false).writeTimeout(120, TimeUnit.SECONDS).readTimeout(120, TimeUnit.SECONDS)
            .callTimeout(180, TimeUnit.SECONDS).build()
    }
    /** Uploads a file for a group chat message to carry. Null as in [peopleChatCall]. */
    internal suspend fun peopleChatUpload(path: String, mime: String, file: java.io.File): com.usesenko.app.peoplechat.PeopleChatReply? {
        val type = runCatching { mime.toMediaType() }.getOrNull() ?: "application/octet-stream".toMediaType()
        return peopleChatFile(path, "POST", file.asRequestBody(type), null)
    }
    /** Reads a group chat file into [into]. A refusal comes back with its body and writes nothing. */
    internal suspend fun peopleChatDownload(path: String, into: java.io.File): com.usesenko.app.peoplechat.PeopleChatReply? =
        peopleChatFile(path, "GET", null, into)

    private suspend fun peopleChatFile(path: String, method: String, body: okhttp3.RequestBody?, into: java.io.File?): com.usesenko.app.peoplechat.PeopleChatReply? {
        if (!configured) return null
        val token = try { validAccessToken() } catch (e: CancellationException) { throw e } catch (_: Exception) { return null }
        val request = Request.Builder().url(baseUrl + path).header("Authorization", "Bearer $token").method(method, body).build()
        return suspendCancellableCoroutine { continuation ->
            val running = peopleChatFiles.newCall(request)
            continuation.invokeOnCancellation { running.cancel() }
            running.enqueue(object : okhttp3.Callback {
                override fun onFailure(call: okhttp3.Call, e: java.io.IOException) {
                    if (continuation.isActive) continuation.resume(null)
                }
                override fun onResponse(call: okhttp3.Call, response: okhttp3.Response) {
                    val reply = try {
                        response.use {
                            if (into == null || !it.isSuccessful) com.usesenko.app.peoplechat.PeopleChatReply(it.code, it.body?.string().orEmpty())
                            else {
                                // Whole or not at all: a half-written file would be shown as the picture.
                                val part = java.io.File(into.parentFile, into.name + ".part")
                                into.parentFile?.mkdirs()
                                it.body?.byteStream()?.use { bytes -> part.outputStream().use(bytes::copyTo) }
                                if (!part.renameTo(into)) throw java.io.IOException("not kept")
                                com.usesenko.app.peoplechat.PeopleChatReply(it.code, "")
                            }
                        }
                    } catch (_: java.io.IOException) { null }
                    if (continuation.isActive) continuation.resume(reply)
                }
            })
        }
    }
    /** The group chats' live stream stays open for as long as it is collected: no limit on the whole call. */
    private val peopleChatStream by lazy { http.newBuilder().readTimeout(60, TimeUnit.SECONDS).callTimeout(0, TimeUnit.SECONDS).build() }
    /**
     * The lines of the group chats' live stream (`/v1/chats/stream`), until the server closes it or the collector
     * stops. Fails with [com.usesenko.app.peoplechat.PeopleChatException]: the server's refusal, or `unavailable`.
     */
    internal fun peopleChatLines(path: String): kotlinx.coroutines.flow.Flow<String> = kotlinx.coroutines.flow.callbackFlow {
        val unavailable = com.usesenko.app.peoplechat.PeopleChatException.unavailable()
        if (!configured) throw unavailable
        val token = try { validAccessToken() } catch (e: CancellationException) { throw e } catch (_: Exception) { throw unavailable }
        val running = peopleChatStream.newCall(
            Request.Builder().url(baseUrl + path).header("Authorization", "Bearer $token").header("Accept", "text/event-stream").build(),
        )
        val reader = launch(Dispatchers.IO) {
            try {
                running.execute().use { response ->
                    if (!response.isSuccessful) {
                        throw com.usesenko.app.peoplechat.PeopleChatBackend.refusal(
                            com.usesenko.app.peoplechat.PeopleChatReply(response.code, response.body?.string().orEmpty()),
                        )
                    }
                    val source = response.body?.source() ?: return@use
                    while (true) {
                        val line = source.readUtf8Line() ?: break
                        if (trySendBlocking(line).isFailure) break
                    }
                }
                close()
            } catch (refusal: com.usesenko.app.peoplechat.PeopleChatException) {
                close(refusal)
            } catch (_: java.io.IOException) {
                close(unavailable)
            }
        }
        awaitClose { running.cancel(); reader.cancel() }
    }
    /**
     * TypeSafe SDK settings for a sandbox command in a Senko chat. The key is a
     * backend-minted, TypeSafe-only token: the session bearer never enters the shell.
     * Failures return no variables so ordinary commands are never blocked.
     */
    suspend fun typeSafeEnvironment(): Map<String, String> {
        if (!configured || !signedIn || !capabilityPreferences.getBoolean("typesafe", false)) return emptyMap()
        val key = runCatching {
            typeSafeMutex.withLock {
                typeSafeKey?.takeIf { it.second > System.currentTimeMillis() + 3_600_000 }?.first
                    ?: withTimeout(15_000) {
                        val body = execute(Request.Builder().url("$baseUrl/v1/typesafe/token")
                            .header("Authorization", "Bearer ${validAccessToken()}")
                            .post(ByteArray(0).toRequestBody(null)).build())
                        val response = org.json.JSONObject(body)
                        val expires = java.time.Instant.parse(response.getString("expires_at")).toEpochMilli()
                        response.getString("api_key").also { typeSafeKey = it to expires }
                    }
            }
        }.getOrElse { if (it is CancellationException) throw it else null } ?: return emptyMap()
        return mapOf("TYPESAFE_BASE_URL" to "$baseUrl/v1/typesafe", "TYPESAFE_API_KEY" to key)
    }
    suspend fun me(): SenkoAccount = json.decodeFromString(authenticated("me"))
    suspend fun bootstrap(): SenkoBootstrap = json.decodeFromString<SenkoBootstrap>(authenticated("bootstrap")).also {
        require(it.schemaVersion == 1 && it.models.any { model -> model.id == it.defaultModel }) { "Unsupported Senko configuration" }
        val webTools = it.capabilities["web_search"] == true || it.capabilities["web_read"] == true
        val typeSafe = it.capabilities["typesafe"] == true
        capabilityPreferences.edit().putBoolean("typesafe", typeSafe)
            .putBoolean("web_tools", webTools)
            .putBoolean("connected_apps", it.capabilities["connected_apps"] == true).apply()
        if (!typeSafe) typeSafeKey = null
        // Like senko-web below: an app-managed skill, hidden from skill lists, Senko chats only.
        (appContext as? com.usesenko.app.SenkoApp)?.skillRepositoryOrNull?.let { skills ->
            if (typeSafe) skills.installSenkoManagedSkill("integrations/typesafe-ai/SKILL.md")
            else skills.removeSenkoManagedSkill("typesafe-ai")
        }
        val managedToolsNote = if (webTools) "Paid data and media included with Senko: places, prices, travel, social, news, people and company data, video and music. Use discover, inspect, run. Only in chats using Senko."
            else "Read connected apps on request in Senko chats."
        val mcp = com.usesenko.app.data.repository.MCPRepository(appContext)
        if (webTools || it.capabilities["connected_apps"] == true) {
            val managedId = com.usesenko.app.data.repository.MCPRepository.MANAGED_ID
            val current = mcp.servers.value.firstOrNull { server -> server.id == managedId }
            // Anything else under the managed id (written by the guest or a backup) is replaced by the app's own.
            if (current == null || !current.isSenkoManaged) {
                mcp.add(com.usesenko.app.data.repository.MCPRepository.MCPServerConfig(
                    id = managedId, note = managedToolsNote,
                    command = com.usesenko.app.data.repository.MCPRepository.MANAGED_COMMAND,
                    args = listOf(com.usesenko.app.data.repository.MCPRepository.MANAGED_SCRIPT)))
            } else if (current.note != managedToolsNote || !current.enabled) {
                mcp.update(current.copy(note = managedToolsNote, enabled = true))
            }
        } else if (mcp.servers.value.any { server -> server.id == "senko-web" }) mcp.delete("senko-web")
    }
    /**
     * Sends a content report ([com.usesenko.app.ui.report.ContentReports]). Works without an account:
     * the token goes along only when one is already held, and a stale one is fine.
     */
    suspend fun report(body: String) {
        val token = if (session != null) runCatching { validAccessToken() }.getOrNull() else null
        val request = Request.Builder().url("$baseUrl/v1/reports")
            .apply { if (token != null) header("Authorization", "Bearer $token") }
            .post(body.toRequestBody("application/json".toMediaType())).build()
        execute(request)
    }
    suspend fun mascotEvents(): SenkoMascotSchedule =
        json.decodeFromString(execute(Request.Builder().url("$baseUrl/v1/mascot/events").build()))
    /** Null for anything but a complete response within [maxBytes]. */
    suspend fun mascotImage(name: String, maxBytes: Long): ByteArray? = suspendCancellableCoroutine { continuation ->
        val call = http.newCall(Request.Builder().url("$baseUrl/site/mascot/$name").build())
        continuation.invokeOnCancellation { call.cancel() }
        call.enqueue(object : okhttp3.Callback {
            override fun onFailure(call: okhttp3.Call, e: java.io.IOException) {
                if (continuation.isActive) continuation.resumeWithException(e)
            }
            override fun onResponse(call: okhttp3.Call, response: okhttp3.Response) {
                try {
                    response.use {
                        val source = it.body?.source()
                        val data = if (!it.isSuccessful || source == null || source.request(maxBytes + 1)) null
                            else source.readByteArray()
                        if (continuation.isActive) continuation.resume(data)
                    }
                } catch (e: Exception) { if (continuation.isActive) continuation.resumeWithException(e) }
            }
        })
    }
    suspend fun pricingCatalog(): SenkoPricingCatalog = json.decodeFromString(execute(Request.Builder().url("$baseUrl/v1/billing/catalog").build()))
    suspend fun billingAccount(): SenkoBillingAccount {
        val body = authenticated("billing/account")
        val account = json.decodeFromString<SenkoBillingAccount>(body)
        // Debug diagnostics contain account metadata only, never session credentials.
        if (BuildConfig.DEBUG) withContext(Dispatchers.IO) { diagnosticFile.writeText(body) }
        return account
    }
    suspend fun googleProducts(): SenkoGoogleProducts = json.decodeFromString(execute(Request.Builder().url("$baseUrl/v1/billing/products/google").build()))
    /** [productId] identifies a one-time refill; subscriptions omit it. */
    suspend fun restorePurchase(proof: String, productId: String? = null): SenkoBillingAccount {
        val body = org.json.JSONObject().put("store", "google").put("proof", proof)
            .apply { if (productId != null) put("product_id", productId) }.toString()
        val request = Request.Builder().url("$baseUrl/v1/billing/restore")
            .header("Authorization", "Bearer ${validAccessToken()}")
            .post(body.toRequestBody("application/json".toMediaType())).build()
        return json.decodeFromString(execute(request))
    }
    suspend fun usage(): SenkoUsage = json.decodeFromString(authenticated("usage"))
    suspend fun mapsGet(path: String): String = authenticated(path)
    private suspend fun tokenRequest(endpoint: String, body: FormBody): SenkoTokens =
        json.decodeFromString<SenkoTokens>(execute(Request.Builder().url(endpoint).post(body).build())).also {
            require(it.tokenType.equals("Bearer", true) && it.accessToken.isNotBlank() && it.expiresIn in 1..31_536_000)
        }
    private fun saveTokens(
        tokens: SenkoTokens, endpoint: String, clientId: String, oldRefresh: String? = null,
        accountKey: String = newAccountKey(),
    ) {
        val next = StoredSenkoSession(tokens.accessToken, tokens.refreshToken ?: oldRefresh,
            System.currentTimeMillis() + tokens.expiresIn * 1000, endpoint, clientId, baseUrl, accountKey = accountKey)
        store.save(next)
        session = next
    }
    private fun clearSession() {
        mediaHttp.dispatcher.cancelAll(); store.clear(); session = null; typeSafeKey = null
        capabilityPreferences.edit().remove("connected_apps").remove("web_tools").apply()
        // What Home kept of the account's published apps goes with the account.
        com.usesenko.app.publish.PublishedAppsHomeStore.sessionEnded(appContext)
        com.usesenko.app.peoplechat.PeopleChatStore.sessionEnded()
        chatDirectory.reset()
    }
    /**
     * Stops webhook pushes to this device without making sign-out wait: no refresh or attestation, and
     * the call runs in a scope of its own, so leaving the screen does not cancel it.
     */
    private fun forgetPushDevice() {
        val current = session
        val removal = com.usesenko.app.webhooks.takeDeviceRemoval(
            com.usesenko.app.webhooks.WebhookOpenedStore(appContext),
            current?.accessToken,
            current != null && current.expiresAt > System.currentTimeMillis() + 60_000,
        ) ?: return
        detached.launch {
            // Best effort: nothing thrown here may take the app down.
            runCatching {
                com.usesenko.app.webhooks.WebhookBackend { method, path, fields ->
                    send(com.usesenko.app.publish.PublishCall(method, path, fields, timeoutSeconds = 5), removal.accessToken)
                }.removeDevice(removal.pushToken)
            }
        }
    }
    /** Which session this is, for caches that must not carry over to another account. Null when signed out. */
    internal val accountKey: String? get() = session?.accountKey

    /** Tells the server where to push for the session just made, without making sign-in wait. */
    private fun registerPushDevice() {
        detached.launch { com.usesenko.app.webhooks.push.PushSetup.sync(appContext) }
    }
    suspend fun signOut() {
        forgetPushDevice()
        endSession()
    }
    private suspend fun endSession() = mutex.withLock {
        val current = session
        if (current?.mode == "guest") {
            try {
                execute(Request.Builder().url("$baseUrl/v1/auth/guest")
                    .header("Authorization", "Bearer ${current.accessToken}").delete().build())
            } catch (e: SenkoApiException) {
                if (e.status != 401) throw e
            }
        }
        clearSession()
    }

    /** First attempt is automatic; retries after failure/revocation require a user action. */
    suspend fun ensureGuestSession(manualRetry: Boolean = false) = mutex.withLock {
        if (session != null) return@withLock
        if (!manualRetry && guestPreferences.getBoolean("attempted", false)) {
            throw SenkoApiException(401, "setup_retry_required")
        }
        check(authConfig().let { it.enabled && it.mode == "guest" }) { "Device access is unavailable." }
        check(guestPreferences.edit().putBoolean("attempted", true).commit())
        withContext(NonCancellable) { saveGuestTokens(guestTokenRequest("auth/guest", attest = true)) }
        registerPushDevice()
    }

    /**
     * Guests created by older versions attest once via refresh, so the backend can later
     * require Play Integrity without losing their account. Retried at most daily.
     */
    private fun needsAttestationUpgrade(current: StoredSenkoSession): Boolean =
        current.mode == "guest" && current.attested != true &&
            System.currentTimeMillis() - guestPreferences.getLong(ATTESTATION_ATTEMPT_KEY, 0) > 86_400_000

    /**
     * Play Integrity proof bound to a one-time server challenge, as a JSON body. Older
     * backends and devices without Play services return null; the backend decides
     * whether an unattested device is still allowed.
     */
    private suspend fun deviceAttestation(): String? = try {
        val challenge = withContext(Dispatchers.IO) {
            http.newCall(Request.Builder().url("$baseUrl/v1/auth/guest/challenge")
                .post(ByteArray(0).toRequestBody()).build()).execute().use { response ->
                if (response.isSuccessful) org.json.JSONObject(response.body?.string().orEmpty()) else null
            }
        }
        if (challenge == null || !challenge.optBoolean("enabled")) null else {
            val nonce = challenge.getString("challenge")
            val request = IntegrityTokenRequest.builder().setNonce(nonce)
            BuildConfig.PLAY_INTEGRITY_CLOUD_PROJECT_NUMBER.toLongOrNull()?.let { request.setCloudProjectNumber(it) }
            val token = withTimeoutOrNull(20_000) {
                suspendCancellableCoroutine<String> { continuation ->
                    IntegrityManagerFactory.create(appContext).requestIntegrityToken(request.build())
                        .addOnSuccessListener { if (continuation.isActive) continuation.resume(it.token()) }
                        .addOnFailureListener { if (continuation.isActive) continuation.resumeWithException(it) }
                }
            }
            token?.let {
                org.json.JSONObject().put("attestation", org.json.JSONObject()
                    .put("platform", "android").put("challenge", nonce).put("token", it)).toString()
            }
        }
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        null
    }

    private suspend fun guestTokenRequest(path: String, bearer: String? = null, attest: Boolean = false): SenkoTokens {
        val proof = if (attest) deviceAttestation() else null
        val body = proof?.toRequestBody("application/json".toMediaType()) ?: ByteArray(0).toRequestBody()
        val request = Request.Builder().url("$baseUrl/v1/$path").post(body)
        bearer?.let { request.header("Authorization", "Bearer $it") }
        return json.decodeFromString<SenkoTokens>(execute(request.build())).also {
            require(it.tokenType.equals("bearer", true) && it.accessToken.isNotBlank() && it.expiresIn in 1..31_536_000)
        }
    }

    private fun saveGuestTokens(
        tokens: SenkoTokens, previouslyAttested: Boolean? = null, accountKey: String = newAccountKey(),
    ) {
        val next = StoredSenkoSession(tokens.accessToken, null, System.currentTimeMillis() + tokens.expiresIn * 1000,
            "$baseUrl/v1/auth/guest/refresh", "", baseUrl, mode = "guest", attested = tokens.attested ?: previouslyAttested,
            accountKey = accountKey)
        store.save(next)
        session = next
    }

    suspend fun signIn(context: Context) {
        val config = authConfig()
        require(config.isUsable() && config.mode == "oidc") { "Senko sign-in is not available yet." }
        val verifier = randomValue()
        val state = randomValue()
        val challenge = Base64.getUrlEncoder().withoutPadding().encodeToString(MessageDigest.getInstance("SHA-256").digest(verifier.toByteArray(Charsets.US_ASCII)))
        val callback = CompletableDeferred<Uri>()
        check(SenkoAuthCallback.pending == null) { "Sign-in is already in progress." }
        SenkoAuthCallback.pending = callback
        try {
            val authorization = Uri.parse(config.authorizationEndpoint).buildUpon()
                .appendQueryParameter("response_type", "code").appendQueryParameter("client_id", config.clientIds.getValue("android"))
                .appendQueryParameter("redirect_uri", REDIRECT_URI).appendQueryParameter("scope", config.scopes.joinToString(" "))
                .appendQueryParameter("state", state).appendQueryParameter("code_challenge", challenge)
                .appendQueryParameter("code_challenge_method", "S256").build()
            withContext(Dispatchers.Main) { CustomTabsIntent.Builder().build().launchUrl(context, authorization) }
            val result = withTimeout(180_000) { callback.await() }
            require(result.getQueryParameter("state") == state) { "Sign-in could not be verified. Please try again." }
            val code = result.getQueryParameter("code") ?: error("Sign-in was cancelled. Please try again.")
            mutex.withLock {
                val tokens = tokenRequest(config.tokenEndpoint!!, FormBody.Builder().add("grant_type", "authorization_code")
                    .add("code", code).add("client_id", config.clientIds.getValue("android"))
                    .add("redirect_uri", REDIRECT_URI).add("code_verifier", verifier).build())
                // The session being replaced takes its pushes with it.
                if (session != null) forgetPushDevice()
                saveTokens(tokens, config.tokenEndpoint, config.clientIds.getValue("android"))
                // A signed-in account takes the place of whatever session was there before.
                com.usesenko.app.publish.PublishedAppsHomeStore.sessionEnded(appContext)
                com.usesenko.app.peoplechat.PeopleChatStore.sessionEnded()
                chatDirectory.reset()
            }
            registerPushDevice()
        } finally { if (SenkoAuthCallback.pending === callback) SenkoAuthCallback.pending = null }
    }
    companion object {
        suspend fun mediaRequest(path: String, body: org.json.JSONObject): ByteArray =
            (instance ?: throw SenkoApiException(401, "sign_in_required")).media(path, body)
        const val INSTANCE_ID = "senko-managed"
        private const val ATTESTATION_ATTEMPT_KEY = "attestation_attempt"
        const val REDIRECT_URI = "senko://auth/callback"
        @Volatile private var instance: SenkoApiClient? = null
        fun get(context: Context): SenkoApiClient = instance ?: synchronized(this) {
            instance ?: SenkoApiClient(context.applicationContext).also { instance = it }
        }
        private fun newAccountKey(): String = java.util.UUID.randomUUID().toString()
        private fun randomValue(): String = Base64.getUrlEncoder().withoutPadding()
            .encodeToString(ByteArray(32).also { SecureRandom().nextBytes(it) })
    }
}
/** A read is safe to send again over a dead pooled connection; a write might run twice. */
internal fun publishClient(http: OkHttpClient, method: String, timeoutSeconds: Long): OkHttpClient =
    http.newBuilder().retryOnConnectionFailure(method == "GET")
        .writeTimeout(timeoutSeconds, TimeUnit.SECONDS).readTimeout(timeoutSeconds, TimeUnit.SECONDS)
        .callTimeout(timeoutSeconds, TimeUnit.SECONDS).build()

internal object SenkoAuthCallback { var pending: CompletableDeferred<Uri>? = null }


private val integrationId = Regex("[a-z][a-z0-9_]{0,63}")
internal fun validIntegrationId(id: String) = integrationId.matches(id)

internal fun validChatConnectLink(text: String): Boolean {
    if (!text.startsWith("https://connect.composio.dev/")) return false
    val uri = runCatching { java.net.URI(text) }.getOrNull() ?: return false
    return uri.host == "connect.composio.dev" && uri.rawPath.length > 1
}
