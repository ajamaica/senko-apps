package com.usesenko.app.debug

import android.content.Context
import android.util.Log
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.io.OutputStreamWriter
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.SocketTimeoutException
import java.nio.ByteBuffer
import java.nio.charset.CodingErrorAction
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Locale
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ScheduledThreadPoolExecutor
import java.util.concurrent.Semaphore
import java.util.concurrent.ThreadFactory
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong

/** Debug HTTP transport. LAN access requires an explicit constructor opt-in. */
class DebugServer @JvmOverloads constructor(
    private val context: Context,
    private val port: Int = 5321,
    private val allowLAN: Boolean = false,
) {
    private val lifecycle = Any()
    private var current: Run? = null
    // These limits belong to the owner, so restarting cannot reset in-flight quotas.
    private val permits = Semaphore(MAX_CLIENTS)
    private val bodyBytes = AtomicLong(0)
    private val dispatcher = DebugRPCHandler(context)
    private val manual by lazy { asset("SKILL.md") }
    private val python by lazy { asset("examples/senko_rpc_android.py") }
    private val curl by lazy { asset("examples/curl.md") }

    fun start() {
        synchronized(lifecycle) {
            if (current != null) return
            require(port in 1..65535) { "Invalid debug server port" }
            val run = Run()
            current = run
            Thread({ listen(run) }, "SenkoDebugAccept").apply { isDaemon = true; start() }
        }
    }

    fun stop() {
        synchronized(lifecycle) {
            val previous = current
            current = null
            previous?.close()
        }
    }

    private inner class Run {
        val live = AtomicBoolean(true)
        @Volatile var listener: ServerSocket? = null
        val clients = ConcurrentHashMap.newKeySet<Client>()
        val workers = ThreadPoolExecutor(MAX_CLIENTS, MAX_CLIENTS, 30, TimeUnit.SECONDS,
            ArrayBlockingQueue<Runnable>(MAX_CLIENTS), daemonFactory("SenkoDebugClient")).apply {
            allowCoreThreadTimeOut(true)
        }
        val deadlines = ScheduledThreadPoolExecutor(1, daemonFactory("SenkoDebugWrite")).apply {
            removeOnCancelPolicy = true
        }
        fun close() {
            live.set(false)
            try { listener?.close() } catch (_: IOException) {}
            clients.forEach { it.cancel() }
            workers.shutdownNow()
            deadlines.shutdownNow()
        }
    }

    private fun listen(run: Run) {
        try {
            val token = loadToken()
            val socket = ServerSocket()
            synchronized(lifecycle) {
                if (current !== run || !run.live.get()) { socket.close(); return }
                run.listener = socket
                socket.reuseAddress = true
                socket.bind(InetSocketAddress(if (allowLAN) null else InetAddress.getByAddress(byteArrayOf(127, 0, 0, 1)), port))
            }
            while (run.live.get()) {
                val peer = try { socket.accept() } catch (_: IOException) {
                    if (!run.live.get() || socket.isClosed) break
                    // A temporary descriptor shortage must not retire the listener.
                    // Bound retries to avoid spinning while the shortage persists.
                    Thread.sleep(100)
                    continue
                }
                if (!run.live.get() || !permits.tryAcquire()) { peer.close(); continue }
                val client = Client(run, peer, token)
                run.clients.add(client)
                try { run.workers.execute(client) }
                catch (_: java.util.concurrent.RejectedExecutionException) { client.cancel() }
            }
        } catch (_: Exception) {
            if (run.live.get()) Log.e(TAG, "Debug listener could not run")
        } finally {
            run.close()
            synchronized(lifecycle) { if (current === run) current = null }
        }
    }

    private inner class Client(val run: Run, val socket: Socket, val token: String) : Runnable {
        // 0 queued, 1 executing, 2 released. Cancellation never releases a running
        // handler's slot early, even if it ignores coroutine interruption.
        private val state = AtomicInteger(0)
        private val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(30)
        private var reserved = 0L
        override fun run() {
            if (!state.compareAndSet(0, 1)) return
            try {
                if (run.live.get()) {
                    val response = respond()
                    if (response != null) send(response)
                }
            } catch (failure: HttpFailure) {
                try { send(error(failure.status, failure.code, failure.messageText)) } catch (_: Exception) {}
            } catch (_: SocketTimeoutException) {
                try { send(error("408 Request Timeout", -32600, "Request timed out")) } catch (_: Exception) {}
            } catch (_: IOException) {
                // A disconnected or canceled peer has no response channel.
            } catch (_: Exception) {
                try { send(error("500 Internal Server Error", -32603, "Internal error")) } catch (_: Exception) {}
            } finally {
                bodyBytes.addAndGet(-reserved)
                state.set(2)
                release()
            }
        }
        fun cancel() {
            try { socket.close() } catch (_: IOException) {}
            if (state.compareAndSet(0, 2)) release()
        }
        private fun release() {
            try { socket.close() } catch (_: IOException) {}
            run.clients.remove(this)
            permits.release()
        }
        private fun timeout() {
            val remaining = deadline - System.nanoTime()
            if (remaining <= 0) throw SocketTimeoutException()
            socket.soTimeout = TimeUnit.NANOSECONDS.toMillis(remaining).coerceAtLeast(1).toInt()
        }
        private fun respond(): Reply? {
            val input = socket.getInputStream().buffered()
            val buffer = ByteArrayOutputStream()
            var trailing = 0
            while (trailing != 0x0d0a0d0a) {
                timeout()
                val byte = input.read()
                if (byte == -1) {
                    if (buffer.size() == 0) return null
                    throw HttpFailure("400 Bad Request", -32700, "Parse error")
                }
                buffer.write(byte)
                if (buffer.size() > MAX_HEADER) throw HttpFailure("431 Request Header Fields Too Large", -32600, "Headers too large")
                trailing = (trailing shl 8) or byte
            }
            val lines = buffer.toString("ISO-8859-1").removeSuffix("\r\n\r\n").split("\r\n")
            val request = lines.first().split(' ')
            if (request.size != 3 || request[0].isEmpty() || !request[1].startsWith('/') ||
                request[2] !in listOf("HTTP/1.0", "HTTP/1.1")) throw HttpFailure("400 Bad Request", -32700, "Parse error")
            var length: Long? = null
            var provided: String? = null
            var accept = ""
            for (line in lines.drop(1)) {
                val colon = line.indexOf(':')
                if (colon <= 0 || !HEADER_NAME.matches(line.substring(0, colon)) ||
                    line.any { it.code < 32 && it != '\t' || it.code == 127 }) {
                    throw HttpFailure("400 Bad Request", -32700, "Parse error")
                }
                val value = line.substring(colon + 1).trim()
                when (line.substring(0, colon).lowercase(Locale.ROOT)) {
                    "content-length" -> {
                        if (length != null || !DIGITS.matches(value)) throw HttpFailure("400 Bad Request", -32700, "Invalid Content-Length")
                        length = value.toLongOrNull() ?: throw HttpFailure("400 Bad Request", -32700, "Invalid Content-Length")
                    }
                    "transfer-encoding" -> throw HttpFailure("400 Bad Request", -32700, "Transfer-Encoding is not supported")
                    "accept" -> accept = value.lowercase(Locale.ROOT)
                    "x-senko-token" -> provided = value
                    "authorization" -> if (value.startsWith("Bearer ", ignoreCase = true)) provided = value.substring(7).trim()
                }
            }
            if (request[0] == "OPTIONS") return Reply("204 No Content", "")
            if (!isAuthorized(socket.inetAddress.isLoopbackAddress, provided, token)) {
                return error("401 Unauthorized", -32000, "Unauthorized — send X-Senko-Token (see `adb shell run-as com.usesenko.app cat files/debug_server_token`)")
            }
            val path = request[1].substringBefore('?')
            val human = listOf("text/markdown", "text/plain", "text/html").any { accept.contains(it) }
            if (request[0] == "GET") {
                when (path) {
                    "/" -> return if (human) skill(true) else schema()
                    "/schema" -> return schema()
                    "/skill", "/skill/" -> return skill(human)
                    "/skill/examples/python", "/skill/examples/senko_rpc_android.py" -> return download(python, "examples/senko_rpc_android.py", "text/x-python; charset=utf-8")
                    "/skill/examples/curl", "/skill/examples/curl.md" -> return download(curl, "examples/curl.md", "text/markdown; charset=utf-8")
                }
            }
            if (request[0] != "POST") return error("405 Method Not Allowed", -32600, "Only POST accepted")
            val count = length ?: 0L
            if (count == 0L) return error("400 Bad Request", -32700, "Empty body")
            if (count > MAX_BODY) throw HttpFailure("413 Payload Too Large", -32600, "Body too large")
            while (true) {
                val used = bodyBytes.get()
                if (count > MAX_BODY - used) throw HttpFailure("503 Service Unavailable", -32000, "Request capacity exhausted")
                if (bodyBytes.compareAndSet(used, used + count)) { reserved = count; break }
            }
            val bytes = ByteArray(count.toInt())
            var offset = 0
            while (offset < bytes.size) {
                timeout()
                val read = input.read(bytes, offset, bytes.size - offset)
                if (read == -1) throw HttpFailure("400 Bad Request", -32700, "Incomplete body")
                offset += read
            }
            val text = try { utf8(bytes) } catch (_: java.nio.charset.CharacterCodingException) {
                throw HttpFailure("400 Bad Request", -32700, "Body is not UTF-8")
            }
            return Reply("200 OK", runBlocking { dispatcher.handle(text) })
        }
        private fun send(reply: Reply) {
            if (!run.live.get() || socket.isClosed) return
            val limit = run.deadlines.schedule({ try { socket.close() } catch (_: IOException) {} }, 30, TimeUnit.SECONDS)
            try {
                val output = socket.getOutputStream()
                if (reply.status.startsWith("204 ")) {
                    output.write(("HTTP/1.1 ${reply.status}\r\n" + CORS + "Access-Control-Max-Age: 86400\r\nConnection: close\r\n\r\n").toByteArray(Charsets.US_ASCII))
                } else {
                    val counter = ByteCounter()
                    writeText(counter, reply.body)
                    output.write(("HTTP/1.1 ${reply.status}\r\nContent-Type: ${reply.type}\r\nContent-Length: ${counter.count}\r\nConnection: close\r\n" + CORS + "\r\n").toByteArray(Charsets.US_ASCII))
                    writeText(output, reply.body)
                }
                output.flush()
            } finally { limit.cancel(false) }
        }
    }

    private fun error(status: String, code: Int, message: String) = Reply(status, dispatcher.errorJSON(code, message))
    private fun schema(): Reply {
        val version = try { context.packageManager.getPackageInfo(context.packageName, 0).versionName ?: "?" } catch (_: Exception) { "?" }
        // Retain the observed public schema field order independently of a
        // platform JSONObject implementation's map ordering.
        return Reply("200 OK", "{\"app\":\"SenkoApp\",\"platform\":\"android\",\"version\":" + JSONObject.quote(version) +
            ",\"rpc\":\"jsonrpc-2.0\",\"auth\":\"token-lan\",\"transport\":\"plaintext\",\"rpc_path\":\"/\",\"skill_path\":\"/skill\"}")
    }
    private fun skill(human: Boolean): Reply {
        val text = manual ?: return Reply("503 Service Unavailable", JSONObject().put("error", "skill assets not bundled in this build").toString())
        if (human) return Reply("200 OK", text, "text/markdown; charset=utf-8")
        return Reply("200 OK", JSONObject().put("skill", text)
            .put("clients", JSONObject().put("python", python ?: "").put("curl", curl ?: ""))
            .put("client_paths", JSONObject().put("python", "/skill/examples/python").put("curl", "/skill/examples/curl")).toString())
    }
    private fun download(text: String?, path: String, type: String) = if (text == null)
        Reply("503 Service Unavailable", JSONObject().put("error", "asset not bundled: $path").toString()) else Reply("200 OK", text, type)
    private fun asset(path: String): String? = try {
        context.assets.open("debug-skill/$path").use { utf8(readBounded(it, 8 * 1024 * 1024)) }
    } catch (_: IOException) { null }

    private fun loadToken(): String = synchronized(TOKEN_LOCK) {
        val directory = context.filesDir
        if (!directory.isDirectory && !directory.mkdirs()) throw IOException("Token directory unavailable")
        val file = File(directory, "debug_server_token")
        if (file.exists()) {
            val stored = file.inputStream().use { utf8(readBounded(it, 4096)) }.trim()
            if (stored.isNotEmpty()) return@synchronized stored
        }
        val bytes = ByteArray(24).also { SecureRandom().nextBytes(it) }
        val value = bytes.joinToString("") { "%02x".format(it.toInt() and 255) }
        val temporary = File.createTempFile(".debug-token-", ".tmp", directory)
        try {
            if (!temporary.setReadable(false, false) || !temporary.setWritable(false, false) ||
                !temporary.setReadable(true, true) || !temporary.setWritable(true, true)) throw IOException("Token permissions unavailable")
            FileOutputStream(temporary).use { it.write(value.toByteArray(Charsets.US_ASCII)); it.fd.sync() }
            if (!temporary.renameTo(file)) throw IOException("Token storage unavailable")
        } finally { temporary.delete() }
        value
    }

    private data class Reply(val status: String, val body: String, val type: String = "application/json")
    private class HttpFailure(val status: String, val code: Int, val messageText: String) : RuntimeException()
    private class ByteCounter : OutputStream() {
        var count = 0L
        override fun write(value: Int) { add(1) }
        override fun write(bytes: ByteArray, offset: Int, length: Int) { add(length) }
        private fun add(length: Int) {
            count += length
            if (count > MAX_BODY) throw HttpFailure("500 Internal Server Error", -32603, "Response too large")
        }
    }

    companion object {
        private const val TAG = "DebugServer"
        private const val MAX_CLIENTS = 16
        private const val MAX_HEADER = 16 * 1024
        private const val MAX_BODY = 64L * 1024 * 1024
        private val TOKEN_LOCK = Any()
        private val DIGITS = Regex("[0-9]+")
        private val HEADER_NAME = Regex("[!#$%&'*+.^_`|~0-9A-Za-z-]+")
        private const val CORS = "Access-Control-Allow-Origin: *\r\nAccess-Control-Allow-Methods: GET, POST, OPTIONS\r\nAccess-Control-Allow-Headers: Content-Type, X-Senko-Token, Authorization\r\n"
        fun isAuthorized(isLoopback: Boolean, providedToken: String?, expectedToken: String): Boolean =
            isLoopback || (expectedToken.isNotEmpty() && providedToken != null &&
                MessageDigest.isEqual(expectedToken.toByteArray(Charsets.UTF_8), providedToken.toByteArray(Charsets.UTF_8)))
        private fun daemonFactory(name: String) = ThreadFactory { task -> Thread(task, name).apply { isDaemon = true } }
        private fun utf8(bytes: ByteArray): String = Charsets.UTF_8.newDecoder()
            .onMalformedInput(CodingErrorAction.REPORT).onUnmappableCharacter(CodingErrorAction.REPORT).decode(ByteBuffer.wrap(bytes)).toString()
        private fun readBounded(input: InputStream, maximum: Int): ByteArray {
            val output = ByteArrayOutputStream()
            val buffer = ByteArray(8192)
            while (true) {
                val count = input.read(buffer)
                if (count == -1) return output.toByteArray()
                if (count > maximum - output.size()) throw IOException("File exceeds limit")
                output.write(buffer, 0, count)
            }
        }
        private fun writeText(output: OutputStream, text: String) {
            // Both counting and sending use the same encoder and bounded buffer.
            val writer = OutputStreamWriter(object : OutputStream() {
                override fun write(value: Int) { output.write(value) }
                override fun write(bytes: ByteArray, offset: Int, length: Int) { output.write(bytes, offset, length) }
                override fun flush() { output.flush() }
                override fun close() { flush() }
            }, Charsets.UTF_8)
            writer.use {
                val chars = CharArray(4096)
                var offset = 0
                while (offset < text.length) {
                    val count = minOf(chars.size, text.length - offset)
                    text.toCharArray(chars, 0, offset, offset + count)
                    writer.write(chars, 0, count)
                    offset += count
                }
            }
        }
    }
}
