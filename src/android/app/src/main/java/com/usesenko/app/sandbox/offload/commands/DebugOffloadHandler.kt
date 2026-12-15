package com.usesenko.app.sandbox.offload

import android.content.Context
import com.usesenko.app.sandbox.NativeOffloadHandler
import com.usesenko.app.sandbox.NativeOffloadRequest
import com.usesenko.app.sandbox.NativeOffloadResult
import org.json.JSONArray
import org.json.JSONObject
import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.net.InetSocketAddress
import java.net.Socket
import java.net.SocketTimeoutException
import java.net.ConnectException

class DebugOffloadHandler(context: Context) : NativeOffloadHandler {
    override fun handle(request: NativeOffloadRequest): NativeOffloadResult {
        val args = OffloadArgs(request.argv.drop(1), OffloadOutput.OUTPUT_FLAGS + setOf("help", "h", "recursive", "base64"))
        val verb = args.positional.firstOrNull()
        fun result(code: Int, output: String) = NativeOffloadResult(code, OffloadOutput.formatBody(output.removeSuffix("\n"), args) + "\n")
        if (args.hasFlag("help", "h")) return result(0, CommandHelp.debug)
        if (verb == null) return result(2, CommandHelp.debug)
        fun invalid(reason: String) = result(2, "senko-debug $verb: $reason\n")
        val positionals = args.positional.drop(1)
        val params = JSONObject()
        val method = when (verb) {
            "discover" -> "rpc.discover"
            "appInfo" -> "debug.appInfo"
            "screenshot" -> { args.getDouble("scale")?.let { params.put("scale", it) }; "debug.screenshot" }
            "ls" -> {
                positionals.firstOrNull()?.let { params.put("path", it) }
                if (args.hasFlag("recursive")) params.put("recursive", true)
                args.getInt("maxDepth")?.let { params.put("maxDepth", it) }
                "debug.ls"
            }
            "read" -> {
                params.put("path", positionals.firstOrNull() ?: return invalid("missing <path>"))
                args.getInt("offset")?.let { params.put("offset", it) }
                args.getInt("limit")?.let { params.put("limit", it) }
                if (args.hasFlag("base64")) params.put("base64", true)
                "debug.readFile"
            }
            "write" -> {
                params.put("path", positionals.firstOrNull() ?: return invalid("missing <path>"))
                params.put("content", args.get("content") ?: return invalid("missing --content <text>"))
                args.get("encoding")?.let { params.put("encoding", it) }
                "debug.writeFile"
            }
            "exec" -> {
                if (positionals.isEmpty()) return invalid("missing <command...>")
                params.put("command", positionals.joinToString(" "))
                "debug.shellExecute"
            }
            "shizuku", "model-use" -> {
                params.put("args", JSONArray(positionals))
                if (verb == "shizuku") "debug.shizuku.exec" else "debug.modelUse.exec"
            }
            "call" -> {
                val name = positionals.firstOrNull() ?: return invalid("missing <method>")
                val raw = args.get("params")
                if (!raw.isNullOrEmpty()) {
                    val supplied = try { JSONObject(raw) } catch (_: Exception) { return invalid("--params must be a JSON object") }
                    supplied.keys().forEach { key -> params.put(key, supplied.get(key)) }
                }
                name
            }
            else -> return invalid("unknown subcommand '$verb' (try `senko-debug --help`)")
        }
        return try {
            val body = JSONObject().put("jsonrpc", "2.0").put("id", 1).put("method", method).put("params", params).toString()
            val response = exchange(body)
            val failed = runCatching { JSONObject(response).has("error") }.getOrDefault(false)
            result(if (failed) 1 else 0, response + "\n")
        } catch (_: SocketTimeoutException) {
            result(1, JSONObject().put("error", "debug_server_timeout").put("message", "Debug server did not respond within 30s.").toString() + "\n")
        } catch (_: ConnectException) {
            result(1, JSONObject().put("error", "debug_server_unreachable")
                .put("message", "Debug server not running on 127.0.0.1:5321. Is this a debug build?").toString() + "\n")
        } catch (error: Exception) {
            result(1, JSONObject().put("error", "internal").put("message", error.message ?: "").toString() + "\n")
        }
    }

    private fun exchange(body: String): String = Socket().use { socket ->
        socket.connect(InetSocketAddress("127.0.0.1", 5321), 30000)
        socket.soTimeout = 30000
        val bytes = body.toByteArray(Charsets.UTF_8)
        val headers = "POST / HTTP/1.1\r\nHost: 127.0.0.1:5321\r\nContent-Type: application/json\r\nContent-Length: ${bytes.size}\r\nConnection: close\r\n\r\n"
        socket.getOutputStream().apply { write(headers.toByteArray(Charsets.UTF_8)); write(bytes); flush() }
        val input = BufferedInputStream(socket.getInputStream())
        val headerBytes = ByteArrayOutputStream()
        var window = 0
        while (true) {
            val byte = input.read()
            if (byte < 0) throw IOException("debug server closed connection before headers complete")
            headerBytes.write(byte)
            window = (window shl 8) or byte
            if (window == 0x0d0a0d0a) break
        }
        val size = headerBytes.toString("UTF-8").split("\r\n")
            .firstOrNull { it.substringBefore(':').equals("Content-Length", true) }
            ?.substringAfter(':')?.trim()?.toIntOrNull()?.takeIf { it >= 0 }
        val output = ByteArrayOutputStream()
        val chunk = ByteArray(8192)
        var remaining = size
        while (remaining == null || remaining > 0) {
            val read = input.read(chunk, 0, remaining?.coerceAtMost(chunk.size) ?: chunk.size)
            if (read < 0) {
                if (remaining != null && remaining > 0) throw IOException("debug server closed connection at ${output.size()} / $size bytes")
                break
            }
            output.write(chunk, 0, read)
            remaining = remaining?.minus(read)
        }
        output.toString("UTF-8")
    }
}
