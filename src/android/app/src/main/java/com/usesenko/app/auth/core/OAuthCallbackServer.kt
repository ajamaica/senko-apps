package com.usesenko.app.auth

import android.util.Log
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.URLDecoder
import java.util.concurrent.ConcurrentHashMap

internal fun oauthCallbackParams(requestTarget: String): Map<String, String> {
    val query = requestTarget.substringBefore('#').substringAfter('?', "")
    if (query.isEmpty()) return emptyMap()
    return query.split('&').filter { it.isNotEmpty() }.associate { parameter ->
        URLDecoder.decode(parameter.substringBefore('='), "UTF-8") to
            URLDecoder.decode(parameter.substringAfter('=', ""), "UTF-8")
    }
}

/** One loopback listener per login; cancellation also closes accepted idle clients. */
class OAuthCallbackServer(
    private val port: Int,
    private val fallbackPorts: List<Int> = emptyList(),
    private val onCode: (code: String, state: String?) -> Unit,
) {
    @Volatile var boundPort: Int = port
        private set
    @Volatile var onExternalCancel: (() -> Unit)? = null
    private class Run {
        val ready = kotlinx.coroutines.CompletableDeferred<Int>()
        @Volatile var cancelled = false
        @Volatile var listener: ServerSocket? = null
        val clients = ConcurrentHashMap.newKeySet<Socket>()
    }
    private val lock = Any()
    private var active: Run? = null

    fun start() {
        val run = synchronized(lock) {
            if (active != null) return
            Run().also { active = it }
        }
        Thread({ listen(run) }, "OAuthCallbackServer").apply { isDaemon = true; start() }
    }
    @JvmSynthetic
    internal suspend fun awaitBoundPort(): Int {
        val run = synchronized(lock) { active } ?: throw java.io.IOException("OAuth callback listener did not start")
        return run.ready.await()
    }
    private fun listen(run: Run) {
        try {
            var listener: ServerSocket? = null
            for (candidate in listOf(port) + fallbackPorts) {
                if (run.cancelled) return
                try {
                    listener = ServerSocket(candidate, 50, InetAddress.getByName("127.0.0.1"))
                    synchronized(lock) {
                        if (run.cancelled) { listener.close(); return }
                        run.listener = listener
                        boundPort = listener.localPort
                        run.ready.complete(boundPort)
                    }
                    break
                } catch (_: java.net.BindException) { Log.w(TAG, "Port $candidate in use, trying next...") }
            }
            if (listener == null) { Log.e(TAG, "All ports unavailable: ${listOf(port) + fallbackPorts}"); return }
            Log.d(TAG, "Listening on port $boundPort")
            while (!run.cancelled) {
                val client = try { listener.accept() } catch (error: Exception) { if (run.cancelled) break else throw error }
                synchronized(lock) {
                    if (run.cancelled) { client.close(); return }
                    run.clients += client
                }
                try { client.use { handle(it) } }
                catch (error: Exception) { if (!run.cancelled) Log.w(TAG, "Error handling connection: ${error.javaClass.simpleName}") }
                finally { run.clients -= client }
            }
        } catch (error: Exception) { if (!run.cancelled) Log.e(TAG, "Server error", error) }
        finally {
            if (!run.ready.isCompleted) run.ready.completeExceptionally(java.io.IOException("OAuth callback listener did not start"))
            run.listener?.let { runCatching { it.close() } }
            synchronized(lock) { if (active === run) active = null }
        }
    }
    private fun handle(client: Socket) {
        client.soTimeout = 15_000
        val reader = client.getInputStream().bufferedReader()
        val line = reader.readLine() ?: return
        Log.d(TAG, "Request: ${line.substringBefore('?')}")
        if (line.startsWith("OPTIONS")) {
            // Some sign-in pages preflight the callback; without an answer the browser never redirects.
            var origin: String? = null
            while (true) {
                val header = reader.readLine()?.takeIf { it.isNotEmpty() } ?: break
                if (header.lowercase().startsWith("origin:")) origin = header.substringAfter(":").trim()
            }
            val allowed = origin?.takeIf { it in setOf("https://auth.x.ai", "https://accounts.x.ai") } ?: "null"
            val preflight = "HTTP/1.1 204 No Content\r\nAccess-Control-Allow-Origin: $allowed\r\n" +
                "Access-Control-Allow-Methods: GET, OPTIONS\r\nAccess-Control-Allow-Headers: *\r\n" +
                "Access-Control-Max-Age: 600\r\nConnection: close\r\n\r\n"
            client.getOutputStream().apply { write(preflight.toByteArray(Charsets.US_ASCII)); flush() }
            return
        }
        val target = line.split(' ').getOrNull(1) ?: return
        val parameters = oauthCallbackParams(target)
        val html = "<html><body><h1>Authorization complete</h1><p>You can close this tab.</p><script>window.close()</script></body></html>"
        val body = html.toByteArray(Charsets.UTF_8)
        val header = "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: ${body.size}\r\nConnection: close\r\n\r\n"
        client.getOutputStream().apply { write(header.toByteArray(Charsets.US_ASCII)); write(body); flush() }
        parameters["code"]?.let { onCode(it, parameters["state"]) }
    }
    fun stop() {
        val (run, callback) = synchronized(lock) {
            val run = active
            run?.cancelled = true
            run?.ready?.cancel()
            active = null
            val callback = onExternalCancel
            onExternalCancel = null
            run to callback
        }
        run?.listener?.let { runCatching { it.close() } }
        run?.clients?.forEach { runCatching { it.close() } }
        callback?.invoke()
    }
    companion object { private const val TAG = "OAuthCallbackServer" }
}
