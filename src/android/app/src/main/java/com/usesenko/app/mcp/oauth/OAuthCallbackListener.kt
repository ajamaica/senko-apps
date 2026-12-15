package com.usesenko.app.mcp.oauth

import java.io.Closeable
import java.io.IOException
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.URLDecoder
import kotlin.concurrent.thread
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.suspendCancellableCoroutine

/** One owned loopback exchange; cancellation closes both accept and active reads. */
internal class OAuthCallbackListener(port: Int) : Closeable {
    private val guard = Any()
    private var closed = false
    private var connection: Socket? = null
    private val server = ServerSocket().apply {
        try { bind(InetSocketAddress(InetAddress.getByName("127.0.0.1"), port)) }
        catch (error: Exception) { close(); throw error }
    }

    suspend fun receive(): Map<String, List<String>> = suspendCancellableCoroutine { pending ->
        pending.invokeOnCancellation { close() }
        thread(name = "SenkoOAuthCallback", isDaemon = true) {
            try {
                val accepted = server.accept()
                synchronized(guard) {
                    if (closed) { accepted.close(); throw IOException("Callback closed") }
                    connection = accepted
                }
                accepted.soTimeout = 15_000
                val input = accepted.getInputStream()
                val header = StringBuilder()
                while (!header.endsWith("\r\n\r\n")) {
                    if (header.length >= 16_384) throw IOException("Callback headers too large")
                    val byte = input.read()
                    if (byte < 0) throw IOException("Incomplete callback")
                    header.append(byte.toChar())
                }
                val target = header.toString().substringBefore("\r\n").split(' ').getOrNull(1)
                    ?: throw IOException("Missing request target")
                val query = target.substringAfter('?', "").substringBefore('#')
                val values = linkedMapOf<String, MutableList<String>>()
                if (query.isNotEmpty()) query.split('&').forEach { part ->
                    val key = URLDecoder.decode(part.substringBefore('='), "UTF-8")
                    val value = URLDecoder.decode(part.substringAfter('=', ""), "UTF-8")
                    values.getOrPut(key) { mutableListOf() }.add(value)
                }
                val body = "<!doctype html><title>Senko</title><p>Return to Senko to continue.</p>".toByteArray(Charsets.UTF_8)
                val headers = "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: ${body.size}\r\nConnection: close\r\n\r\n"
                accepted.getOutputStream().apply { write(headers.toByteArray(Charsets.US_ASCII)); write(body); flush() }
                close()
                pending.resume(values)
            } catch (error: Exception) { close(); pending.resumeWithException(error) }
        }
    }

    override fun close() {
        synchronized(guard) {
            closed = true
            try { connection?.close() } catch (_: IOException) { }
            try { server.close() } catch (_: IOException) { }
        }
    }
}
