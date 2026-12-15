package com.usesenko.app.debug

import android.app.Activity
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.system.Os
import android.util.Base64
import android.view.MotionEvent
import android.view.PixelCopy
import com.usesenko.app.BuildConfig
import com.usesenko.app.SenkoApp
import com.usesenko.app.config.ConfigBridge
import com.usesenko.app.offload.OffloadPermissionManager
import com.usesenko.app.terminal.SenkoOpenUrlBroker
import com.usesenko.app.terminal.SenkoUrlMarker
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.sandbox.ExecutionCoordinator
import com.usesenko.app.sandbox.NativeOffloadRequest
import com.usesenko.app.sandbox.SandboxKernel
import com.usesenko.app.sandbox.offload.ModelUseOffloadHandler
import com.usesenko.app.sandbox.offload.SessionsOffloadHandler
import com.usesenko.app.sandbox.offload.ShizukuOffloadHandler
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.RandomAccessFile
import java.lang.ref.WeakReference
import java.net.HttpURLConnection
import java.net.InetAddress
import java.net.ProxySelector
import java.net.URI
import java.net.URL
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.coroutines.resume

/** JSON-RPC adapter, reconstructed from public APIs and native wire observations. */
class DebugRPCHandler(private val context: Context) {
    companion object {
        var currentActivity: WeakReference<Activity>? = null
    }

    suspend fun handle(text: String): String {
        val request = try { JSONObject(text) } catch (_: Exception) { return errorJSON(-32700, "Parse error") }
        val id = request.opt("id") ?: JSONObject.NULL
        return try {
            if (request.optString("jsonrpc") != "2.0") throw RPCException(-32600, "Invalid Request: missing jsonrpc 2.0")
            val method = request.optString("method", "")
            if (method.isEmpty()) throw RPCException(-32600, "Invalid Request: missing method")
            val result = dispatch(method, request.optJSONObject("params") ?: JSONObject())
            envelope(id).put("result", result ?: JSONObject.NULL).toString()
        } catch (failure: RPCException) {
            rejected(id, failure.code, failure.message)
        } catch (failure: Exception) {
            rejected(id, -32000, failure.message ?: "Unknown error")
        }
    }

    fun errorJSON(code: Int, message: String): String = rejected(JSONObject.NULL, code, message)

    private fun envelope(id: Any): JSONObject = JSONObject().put("jsonrpc", "2.0").put("id", id).put("_meta",
        JSONObject().put("app", "SenkoApp").put("version", BuildConfig.VERSION_NAME)
            .put("build", BuildConfig.VERSION_CODE).put("device", "${Build.MANUFACTURER} ${Build.MODEL}")
            .put("platform", "android"))

    private fun rejected(id: Any, code: Int, message: String): String = envelope(id)
        .put("error", JSONObject().put("code", code).put("message", message)).toString()

    private fun required(params: JSONObject, key: String): String = params.optString(key, "").also {
        if (it.isEmpty()) throw RPCException(-32602, "Invalid params: '$key' is required")
    }

    private fun active(message: String = "No active Activity"): Activity = currentActivity?.get()
        ?: throw RPCException(-32000, message)

    private suspend fun dispatch(method: String, p: JSONObject): Any? = when (method) {
        "rpc.discover" -> DebugMethodRegistry.discover()
        "provider.types" -> ProviderDebugMethods.types()
        "provider.instances.list" -> ProviderDebugMethods.instancesList(context, p)
        "provider.models.list" -> ProviderDebugMethods.modelsList(context, p)
        "provider.export" -> ProviderDebugMethods.export(context, p)
        "provider.import" -> ProviderDebugMethods.import(context, p)
        "provider.groups.list" -> ProviderDebugMethods.groupsList(context, p)
        "provider.quickTest" -> ProviderDebugMethods.quickTest(context, p)
        "provider.instances.create" -> ProviderMutationMethods.instancesCreate(context, p)
        "provider.instances.update" -> ProviderMutationMethods.instancesUpdate(context, p)
        "provider.instances.delete" -> ProviderMutationMethods.instancesDelete(context, p)
        "provider.instances.test" -> ProviderMutationMethods.instancesTest(context, p)
        "provider.models.add" -> ProviderMutationMethods.modelsAdd(context, p)
        "provider.models.update" -> ProviderMutationMethods.modelsUpdate(context, p)
        "provider.models.delete" -> ProviderMutationMethods.modelsDelete(context, p)
        "provider.models.refresh" -> ProviderMutationMethods.modelsRefresh(context, p)
        "provider.models.setAgentLoop" -> ProviderMutationMethods.modelsSetAgentLoop(context, p)
        "provider.groups.create" -> ProviderMutationMethods.groupsCreate(context, p)
        "provider.groups.update" -> ProviderMutationMethods.groupsUpdate(context, p)
        "provider.groups.delete" -> ProviderMutationMethods.groupsDelete(context, p)
        "provider.groups.setDefault" -> ProviderMutationMethods.groupsSetDefault(context, p)
        "provider.groups.setAgentLoop" -> ProviderMutationMethods.groupsSetAgentLoop(context, p)
        "chat.sessions.list" -> ChatDebugMethods.sessionsList(context, p)
        "chat.sessions.get" -> ChatDebugMethods.sessionsGet(context, p)
        "chat.messages.list" -> ChatDebugMethods.messagesList(context, p)
        "chat.sessions.usage" -> ChatDebugMethods.sessionsUsage(context, p)
        "chat.models.list" -> ChatDebugMethods.modelsList(context, p)
        "chat.uiPrompt" -> ChatMutationMethods.uiPrompt(context, p)
        "chat.prompt" -> ChatMutationMethods.prompt(context, p)
        "chat.retry" -> ChatMutationMethods.retry(context, p)
        "chat.rerunFromToolBlock" -> ChatMutationMethods.rerunFromToolBlock(context, p)
        "chat.session.status" -> ChatMutationMethods.status(context, p)
        "chat.session.cancel" -> ChatMutationMethods.cancel(context, p)
        "chat.session.selectModel" -> ChatMutationMethods.selectModel(context, p)
        "chat.compact.before" -> ChatMutationMethods.compactBefore(context, p)
        "chat.compact.markers.list" -> ChatMutationMethods.compactMarkersList(context, p)
        "chat.compact.revert" -> ChatMutationMethods.compactRevert(context, p)
        "chat.session.delete" -> ChatMutationMethods.delete(context, p)
        "debug.browser.listTabs" -> BrowserDebugMethods.listTabs(context)
        "debug.browser.pageInfo" -> BrowserDebugMethods.pageInfo(context, p)
        "debug.browser.executeJS" -> BrowserDebugMethods.executeJS(context, p)
        "debug.browser.getReadable" -> BrowserDebugMethods.getReadable(context, p)
        "debug.browser.getText" -> BrowserDebugMethods.getText(context, p)
        "debug.browser.screenshot" -> BrowserDebugMethods.screenshot(context, p)
        "debug.cloudSync" -> JSONObject().put("enabled", false).put("status", "unsupported")
            .put("reason", "Android build does not include iCloud sync").put("devices", JSONArray()).put("deviceCount", 0)
        "debug.viewTree" -> DebugInspectorMethods.viewTree(active(), p.optInt("maxDepth", 50).coerceAtLeast(1)).getJSONObject(0)
        "debug.search" -> { val keyword = required(p, "keyword"); DebugInspectorMethods.search(active(), keyword, p.optString("scope", "all")) }
        "debug.inspect" -> {
            val address = required(p, "address")
            DebugInspectorMethods.inspect(active(), address)
                ?: JSONObject().put("error", "Node not found at address $address (call viewTree/search first)")
        }
        "debug.highlight" -> {
            val address = required(p, "address")
            JSONObject().put("ok", DebugInspectorMethods.highlight(active(), address, p.optString("color", "red"), p.optDouble("duration", 2.0)))
        }
        "debug.screenshot" -> pngResult(livePng(active("No active Activity for screenshot"), p.optDouble("scale", 1.0).toFloat()))
        "debug.screenshot.capture" -> DebugScreenshotRing.summary(DebugScreenshotRing.capture(active(), p.optString("label", ""), p.optDouble("scale", 0.5).toFloat().coerceIn(0.05f, 1f)))
        "debug.screenshot.list" -> DebugScreenshotRing.listJson()
        "debug.screenshot.get" -> {
            val id = if (p.isNull("id")) null else p.optInt("id")
            val entry = DebugScreenshotRing.get(id) ?: throw RPCException(-32602,
                if (id == null) "Screenshot not found (buffer empty)" else "Screenshot not found for id=$id")
            DebugScreenshotRing.summary(entry).put("base64", Base64.encodeToString(entry.pngBytes, Base64.NO_WRAP)).put("encoding", "png")
        }
        "debug.screenshot.clear" -> JSONObject().put("cleared", DebugScreenshotRing.clearAll())
        "debug.tap", "debug.scroll" -> { refuseWhileASheetWaits(); gesture(method, p) }
        "debug.inputText" -> {
            refuseWhileASheetWaits()
            val text = required(p, "text"); active()
            withContext(Dispatchers.IO) { android.app.Instrumentation().sendStringSync(text) }
            JSONObject().put("ok", true).put("length", text.length)
        }
        "debug.setClipboard" -> {
            val text = required(p, "text")
            withContext(Dispatchers.Main) {
                val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                clipboard.setPrimaryClip(ClipData.newPlainText(p.optString("label", "senko-debug"), text))
                JSONObject().put("ok", true).put("length", text.length)
                    .put("clipboardLength", clipboard.primaryClip?.getItemAt(0)?.coerceToText(context)?.length ?: 0)
            }
        }
        "debug.appInfo" -> applicationInfo()
        "debug.logs.list" -> JSONObject().put("totalSize", AppLogger.totalSize()).put("files", JSONArray().apply {
            AppLogger.listLogFiles().forEach { file -> put(JSONObject().put("name", file.name).put("size", file.length()).put("modified", file.lastModified())) }
        })
        "debug.logs.read" -> logSlice(p)
        "debug.logs.setEnabled" -> {
            if (!p.has("enabled")) throw RPCException(-32602, "Missing 'enabled' param")
            val enabled = p.optBoolean("enabled", false); AppLogger.setEnabled(context, enabled); JSONObject().put("enabled", enabled)
        }
        "debug.llmRequests" -> requestHistory(p)
        "debug.llmRequests.clear" -> { LLMRequestLog.clear(); JSONObject().put("cleared", true) }
        "debug.agentTrace" -> {
            val rows = LLMRequestLog.toJSON().getJSONArray("requests")
            if (p.optBoolean("last", false) && rows.length() > 0) rows.getJSONObject(rows.length() - 1) else JSONObject().put("traces", rows)
        }
        "debug.readFile" -> readBytes(p)
        "debug.writeFile" -> writeBytes(p)
        "debug.ls" -> directoryEntries(p)
        "debug.rawLs" -> hostEntries(p)
        "debug.permissions.list" -> {
            val tools = OffloadPermissionManager.toolRegistry.map { tool ->
                JSONObject().put("toolName", tool.toolName).put("displayName", tool.displayName)
                    .put("category", tool.category.name).put("defaultLevel", tool.defaultLevel.name)
                    .put("currentLevel", OffloadPermissionManager.getLevel(tool.toolName).name)
                    .put("showInSettings", tool.showInSettings)
            }
            JSONObject().put("tools", JSONArray(tools)).put("count", tools.size)
        }
        "debug.crash.list" -> crashListing(p)
        "debug.crash.read" -> crashContents(p)
        "debug.fetch" -> networkProbe(p)
        "debug.shellExecute" -> {
            val command = p.optString("command", "")
            if (command.isEmpty()) throw RPCException(-32602, "Missing 'command' param")
            val session = p.optString("session", "debug-rpc")
            val result = ExecutionCoordinator.execute(session, command, p.optLong("timeout", 60) * 1000) { line ->
                SenkoUrlMarker.extract(line).second.forEach { SenkoOpenUrlBroker.offer(it) }
            }
            JSONObject().put("output", result.output).put("exit_code", result.exitCode).put("session", session)
        }
        "debug.shizuku.exec", "debug.modelUse.exec", "debug.sessions.exec" -> nativeCommand(method, p)
        "debug.senkoConfig.exec" -> configuration(p)
        else -> throw RPCException(-32601, "Method not found: $method. Call 'rpc.discover' to list available methods.")
    }

    private fun applicationInfo(): JSONObject {
        fun size(path: File): Long = if (path.isDirectory) path.listFiles()?.sumOf { size(it) } ?: 0 else path.length()
        return JSONObject().put("platform", "android").put("sdkVersion", Build.VERSION.SDK_INT)
            .put("device", "${Build.MANUFACTURER} ${Build.MODEL}").put("androidVersion", Build.VERSION.RELEASE)
            .put("runtimeBooted", SandboxKernel.isBooted).put("filesDir", context.filesDir.absolutePath)
            .put("logFiles", AppLogger.listLogFiles().size).put("totalLogSize", AppLogger.totalSize())
            .put("diskUsage", JSONObject().put("filesDir", size(context.filesDir))
                .put("sessions", size(File(context.filesDir, "senko-sessions"))).put("global", size(File(context.filesDir, "senko-global"))))
    }

    private fun logSlice(p: JSONObject): JSONObject {
        val name = required(p, "name"); filename(name)
        val text = AppLogger.readLog(name) ?: throw RPCException(-32602, "Log file not found: $name")
        val offset = p.optInt("offset", 0).coerceAtMost(text.length)
        val end = (offset + p.optInt("limit", 524288)).coerceAtMost(text.length)
        val content = text.substring(offset, end)
        return JSONObject().put("name", name).put("size", text.length).put("content", content).put("bytesRead", content.length)
            .apply { if (end < text.length) put("truncated", true) }
    }

    private fun filename(name: String) {
        if (name.contains('/') || name.contains("..")) throw RPCException(-32602, "Invalid params: 'name' must be a filename")
    }

    private fun requestHistory(p: JSONObject): JSONObject {
        val last = p.optInt("last", 0).takeIf { it > 0 }
        if (!p.optBoolean("formatted", false)) return LLMRequestLog.toJSON(last)
        val entries = if (last == null) LLMRequestLog.getAll() else LLMRequestLog.getLast(last)
        val clock = SimpleDateFormat("HH:mm:ss", Locale.US)
        val text = buildString {
            entries.forEachIndexed { index, entry ->
                append("// --- #${index + 1} ${entry.provider} ${clock.format(Date(entry.timestamp))} ${entry.durationMs}ms HTTP ${entry.responseStatusCode}")
                entry.usage?.let { append(" | in:${it.optInt("input_tokens")} out:${it.optInt("output_tokens")}") }
                append(" ---\n// ${entry.requestMethod} ${entry.requestURL}\n${entry.requestBody}\n")
                append("// --- Response (${entry.responseBody.length} chars) ---\n${entry.responseBody}\n\n")
            }
        }
        return JSONObject().put("count", entries.size).put("text", text)
    }

    private fun readBytes(p: JSONObject): JSONObject {
        val path = required(p, "path")
        val file = SandboxKernel.resolveHostPath(path) ?: throw RPCException(-32602, "Cannot resolve path: $path")
        val offset = p.optLong("offset", 0); val limit = p.optInt("limit", 524288)
        if (offset < 0 || limit < 0) throw RPCException(-32602, "Invalid params: offset and limit must be non-negative")
        val total = file.length()
        val bytes = RandomAccessFile(file, "r").use { input ->
            input.seek(offset)
            ByteArray(minOf(limit.toLong(), (total - offset).coerceAtLeast(0)).toInt()).also { input.readFully(it) }
        }
        val binary = p.optBoolean("base64", false) || bytes.any {
            val value = it.toInt() and 0xFF
            value !in 0x09..0x0D && value !in 0x20..0x7E && value <= 0x7F
        }
        return JSONObject().put("size", total).put("content", if (binary) Base64.encodeToString(bytes, Base64.NO_WRAP) else bytes.toString(Charsets.UTF_8))
            .put("encoding", if (binary) "base64" else "utf8").put("bytesRead", bytes.size)
            .apply { if (offset + bytes.size < total) put("truncated", true) }
    }

    private fun writeBytes(p: JSONObject): JSONObject {
        val path = required(p, "path")
        if (!p.has("content")) throw RPCException(-32602, "Invalid params: 'content' is required")
        val content = p.optString("content"); val encoding = p.optString("encoding", "utf8").lowercase().ifEmpty { "utf8" }
        val bytes = when (encoding) {
            "utf8" -> content.toByteArray(Charsets.UTF_8)
            "base64" -> try {
                Base64.decode(content, Base64.DEFAULT)
            } catch (failure: IllegalArgumentException) {
                throw RPCException(-32602, "Invalid base64 content: ${failure.message}")
            }
            else -> throw RPCException(-32602, "Invalid encoding: '$encoding' (must be utf8 or base64)")
        }
        return SandboxKernel.withSessionFiles(context, p.optString("sessionId", "").takeIf { it.isNotEmpty() }, true) { files ->
            files.mkdir(path.substringBeforeLast('/').ifEmpty { "/" })
            val host = files.path(path, true)
            if (host.exists() && !p.optBoolean("overwrite", true)) throw RPCException(-32000, "File exists and overwrite=false: $path")
            host.parentFile?.mkdirs(); host.writeBytes(bytes)
            p.optString("mode", "0644").toIntOrNull(8)?.let { runCatching { Os.chmod(host.absolutePath, it) } }
            files.commit()
            JSONObject().put("ok", true).put("path", path).put("hostPath", host.absolutePath).put("size", bytes.size)
        }
    }

    /** The guest shell can reach this server too, so it must not be a way to press Publish. */
    private fun refuseWhileASheetWaits() {
        if (com.usesenko.app.publish.PublishSheetPending.active) {
            throw RPCException(-32000, "A publish sheet is waiting for the person's answer; taps and typing are off until they answer it.")
        }
    }

    private fun directoryEntries(p: JSONObject): JSONArray = SandboxKernel.withSessionFiles(context, p.optString("sessionId", "").takeIf { it.isNotEmpty() }, false) { files ->
        val recursive = p.optBoolean("recursive", false); val maxDepth = p.optInt("maxDepth", 3).coerceIn(0, 64)
        var remaining = 16_384
        fun walk(path: String, depth: Int): JSONArray {
            val result = JSONArray()
            if (remaining == 0) return result
            for (info in files.list(path)) {
                if (remaining == 0) break
                remaining--
                result.put(JSONObject().put("name", File(info.path).name).put("path", info.path)
                    .put("type", if (info.isDirectory) "directory" else "file").put("size", info.size)
                    .put("modified", info.modifiedSeconds * 1000 + info.modifiedNanos / 1_000_000)
                    .apply { if (info.isDirectory && recursive && depth < maxDepth) put("children", walk(info.path, depth + 1)) })
            }
            return result
        }
        walk(p.optString("path", "/"), 0)
    }

    private fun hostEntries(p: JSONObject): JSONObject {
        val root = File(context.filesDir, p.optString("path", "senko-sessions"))
        if (!root.exists()) throw RPCException(-32602, "Not found: ${root.absolutePath}")
        if (!root.isDirectory) throw RPCException(-32602, "Not a directory: ${root.absolutePath}")
        val recursive = p.optBoolean("recursive", true)
        val maxDepth = p.optInt("maxDepth", 4)
        fun walk(directory: File, depth: Int): JSONArray = JSONArray().apply {
            directory.listFiles().orEmpty().sortedBy { it.name }.forEach { file ->
                put(JSONObject().put("name", file.name)
                    .put("type", if (file.isDirectory) "directory" else "file")
                    .put("size", file.length()).put("modified", file.lastModified())
                    .apply {
                        if (recursive) put("path", file.absolutePath)
                        if (recursive && file.isDirectory && depth < maxDepth) put("children", walk(file, depth + 1))
                    })
            }
        }
        return JSONObject().put("root", root.absolutePath).put("entries", walk(root, 0))
    }

    private suspend fun gesture(method: String, p: JSONObject): JSONObject {
        val x = p.optDouble("x", -1.0); val y = p.optDouble("y", -1.0)
        if (x < 0 || y < 0) throw RPCException(-32602, "Invalid params: 'x' and 'y' are required")
        val dx = p.optDouble("deltaX", 0.0); val dy = p.optDouble("deltaY", 0.0)
        val scroll = method == "debug.scroll"
        if (scroll && dx == 0.0 && dy == 0.0) throw RPCException(-32602, "At least one of deltaX/deltaY must be non-zero")
        val activity = active()
        withContext(Dispatchers.Main) {
            val start = SystemClock.uptimeMillis()
            fun event(action: Int, fraction: Double, elapsed: Long) {
                MotionEvent.obtain(start, start + elapsed, action, (x + dx * fraction).toFloat(), (y + dy * fraction).toFloat(), 0).also {
                    try { activity.dispatchTouchEvent(it) } finally { it.recycle() }
                }
            }
            event(MotionEvent.ACTION_DOWN, 0.0, 0)
            if (scroll) for (i in 1..10) event(MotionEvent.ACTION_MOVE, i / 10.0, i * 20L)
            event(MotionEvent.ACTION_UP, if (scroll) 1.0 else 0.0, if (scroll) 220 else 50)
        }
        fun point(a: Double, b: Double) = JSONObject().put("x", a).put("y", b)
        return JSONObject().put("ok", true).apply {
            if (scroll) put("start", point(x, y)).put("delta", point(dx, dy)) else put("point", point(x, y))
        }
    }

    private fun pngResult(bytes: ByteArray): JSONObject = JSONObject().put("base64", Base64.encodeToString(bytes, Base64.NO_WRAP))
        .put("size", bytes.size).put("encoding", "png")

    private suspend fun livePng(activity: Activity, scale: Float): ByteArray = withContext(Dispatchers.Main) {
        val view = activity.window.decorView.rootView
        val bitmap = Bitmap.createBitmap((view.width * scale).toInt().coerceAtLeast(1), (view.height * scale).toInt().coerceAtLeast(1), Bitmap.Config.ARGB_8888)
        val pending = AtomicBoolean(false); val released = AtomicBoolean(false)
        fun release() { if (released.compareAndSet(false, true)) bitmap.recycle() }
        try {
            val copied = suspendCancellableCoroutine<Boolean> { continuation ->
                pending.set(true)
                try {
                    PixelCopy.request(activity.window, bitmap, { status ->
                        pending.set(false)
                        if (continuation.isActive) continuation.resume(status == PixelCopy.SUCCESS) else release()
                    }, Handler(Looper.getMainLooper()))
                } catch (_: IllegalArgumentException) {
                    pending.set(false); if (continuation.isActive) continuation.resume(false) else release()
                }
            }
            if (!copied) { val canvas = Canvas(bitmap); canvas.scale(scale, scale); view.draw(canvas) }
            withContext(Dispatchers.Default) { ByteArrayOutputStream().use { stream -> bitmap.compress(Bitmap.CompressFormat.PNG, 100, stream); stream.toByteArray() } }
        } finally { if (!pending.get()) release() }
    }

    private suspend fun networkProbe(p: JSONObject): JSONObject = withContext(Dispatchers.IO) {
        val url = p.optString("url", "")
        if (url.isEmpty()) throw RPCException(-32602, "Missing 'url' param")
        val result = JSONObject()
        try { result.put("dns", InetAddress.getAllByName(URI(url).host).joinToString(", ") { it.hostAddress ?: "" }) }
        catch (failure: Exception) { result.put("dns_error", "${failure.javaClass.simpleName}: ${failure.message}") }
        var connection: HttpURLConnection? = null
        try {
            connection = URL(url).openConnection() as HttpURLConnection
            connection.connectTimeout = 15000; connection.readTimeout = 15000
            result.put("httpurlconn_status", connection.responseCode)
        } catch (failure: Exception) { result.put("httpurlconn_error", "${failure.javaClass.simpleName}: ${failure.message}") }
        finally { connection?.disconnect() }
        try {
            val client = OkHttpClient.Builder().connectTimeout(15, TimeUnit.SECONDS).readTimeout(15, TimeUnit.SECONDS).build()
            client.newCall(Request.Builder().url(url).build()).execute().use { result.put("okhttp_status", it.code) }
        } catch (failure: Exception) { result.put("okhttp_error", "${failure.javaClass.simpleName}: ${failure.message}") }
        try { result.put("proxies", ProxySelector.getDefault().select(URI(url)).joinToString(", ")) }
        catch (failure: Exception) { result.put("proxy_error", failure.message) }
        result
    }

    private suspend fun nativeCommand(method: String, p: JSONObject): JSONObject = withContext(Dispatchers.IO) {
        val args = if (p.has("args")) {
            val array = p.optJSONArray("args") ?: throw RPCException(-32602, "args must be an array of strings")
            (0 until array.length()).map { array.optString(it) }
        } else if (p.has("command")) p.optString("command").trim().split(Regex("\\s+")).filter { it.isNotEmpty() }
        else throw RPCException(-32602, "Missing 'args' (array) or 'command' (string)")
        val forwarded = args.toMutableList()
        val inputPath = if (method == "debug.modelUse.exec" && p.has("input")) "/tmp/.debug-modeluse-input-${System.currentTimeMillis()}.json" else null
        if (inputPath != null) {
            SandboxKernel.withSessionFiles(context, null, true) { files ->
                files.path(inputPath, true).writeText(p.optString("input"))
                files.commit()
            }
            forwarded.add("--input"); forwarded.add(inputPath)
        }
        val app = context.applicationContext as SenkoApp
        val executable = when (method) {
            "debug.shizuku.exec" -> "android-shizuku-cli"
            "debug.sessions.exec" -> "senko-sessions-cli"
            else -> "senko-model-use"
        }
        val request = NativeOffloadRequest(0, listOf(executable) + forwarded, emptyMap(), "/", null, null, null)
        val result = when (method) {
            "debug.shizuku.exec" -> ShizukuOffloadHandler(context).handle(request)
            "debug.sessions.exec" -> SessionsOffloadHandler(app.chatRepository).handle(request)
            else -> ModelUseOffloadHandler(context, app.providerRepository).handle(request)
        }
        JSONObject().put("exitCode", result.exitCode).put("output", result.output).put("argv", JSONArray(forwarded))
    }

    private suspend fun configuration(p: JSONObject): JSONObject {
        val names = "set, get, topics, topic-help, audit-list"
        val action = p.optString("subcommand", "")
        if (action.isEmpty()) throw RPCException(-32602, "Missing 'subcommand' — one of: $names")
        fun missing(key: String): Nothing = throw RPCException(-32602, "Missing '$key' for subcommand=$action")
        return when (action) {
            "topics" -> JSONObject().put("ok", true).put("topics", ConfigBridge.allTopics())
            "topic-help" -> {
                val topic = p.optString("topic", ""); if (topic.isEmpty()) missing("topic")
                val topics = ConfigBridge.allTopics()
                if ((0 until topics.length()).none { topics.optString(it) == topic }) throw RPCException(-32602, "Unknown topic '$topic' — call subcommand=topics")
                val fields = ConfigBridge.fieldsForTopic(topic)
                JSONObject().put("ok", true).put("topic", topic).put("empty", fields.length() == 0).put("fields", fields)
            }
            "get" -> {
                val path = p.optString("path", ""); if (path.isEmpty()) missing("path")
                ConfigBridge.readField(path, p.optString("filter", ""), p.optInt("page", 0), p.optInt("pageSize", 0))
            }
            "audit-list" -> ConfigBridge.auditList(p.optInt("limit", 100).coerceIn(1, 1000), p.optString("scope", "").takeIf { it.isNotEmpty() })
            "set" -> {
                val items = p.optJSONArray("items") ?: JSONArray().apply {
                    val path = p.optString("path", "")
                    if (path.isEmpty()) throw RPCException(-32602, "Missing 'path' (or 'items') for subcommand=set")
                    if (!p.has("value_json")) missing("value_json")
                    put(JSONObject().put("path", path).put("value_json", p.optString("value_json")))
                }
                if (items.length() == 0) throw RPCException(-32602, "'items' must not be empty for subcommand=set")
                for (i in 0 until items.length()) {
                    val item = items.optJSONObject(i) ?: throw RPCException(-32602, "items[$i] must be an object")
                    if (item.optString("path", "").isEmpty()) throw RPCException(-32602, "Missing 'path' in items[$i]")
                    if (!item.has("value_json")) throw RPCException(-32602, "Missing 'value_json' in items[$i]")
                }
                ConfigBridge.performWriteBatch(items, "debug.senkoConfig.exec", "agent", null, p.optBoolean("skipConfirmation", true))
            }
            else -> throw RPCException(-32602, "Unknown subcommand '$action' — one of: $names")
        }
    }

    private fun crashFiles(): List<File> = File(context.filesDir, "logs").listFiles().orEmpty()
        .filter { it.isFile && (it.name.startsWith("crash-") || it.name.startsWith("native-crash-")) }
        .sortedByDescending { it.lastModified() }

    private fun crashListing(p: JSONObject): JSONObject {
        val files = crashFiles(); val selected = files.take(p.optInt("limit", 20).coerceIn(1, 200))
        return JSONObject().put("count", files.size).put("returned", selected.size).put("crashes", JSONArray().apply {
            selected.forEach { file ->
                val lines = file.readLines()
                val start = lines.indexOfFirst { it == "--- Stack Trace ---" }
                val stack = if (start < 0) lines else lines.drop(start + 1)
                val headline = stack.firstOrNull { it.isNotBlank() }?.trim().orEmpty()
                val frame = stack.firstOrNull { it.trim().startsWith("at com.usesenko.") }?.trim()?.removePrefix("at ")
                val summary = if (frame == null) headline else "$headline  |  $frame"
                put(JSONObject().put("name", file.name).put("size", file.length()).put("modified", file.lastModified())
                    .put("native", file.name.startsWith("native-")).put("summary", summary))
            }
        })
    }

    private fun crashContents(p: JSONObject): JSONObject {
        val files = crashFiles()
        if (files.isEmpty()) throw RPCException(-32000, "No crash reports on device")
        val name = p.optString("name", "")
        if (name.isNotEmpty()) filename(name)
        val file = if (name.isEmpty()) files.first() else files.firstOrNull { it.name == name }
            ?: throw RPCException(-32602, "Crash report not found: $name")
        val stackOnly = p.optBoolean("stackOnly", true)
        val original = file.readText()
        val boundary = original.indexOf("\n--- Logcat")
        val text = if (stackOnly && boundary >= 0) original.substring(0, boundary).trimEnd() else original
        val limit = p.optInt("limit", 262144)
        return JSONObject().put("name", file.name).put("modified", file.lastModified()).put("native", file.name.startsWith("native-"))
            .put("fileSize", file.length()).put("stackOnly", stackOnly).put("content", text.take(limit))
            .apply { if (text.length > limit) put("truncated", true) }
    }
}

// PUBLIC EXCEPTION ABI
class RPCException(val code: Int, override val message: String) : Exception(message)
