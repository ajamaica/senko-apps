package com.usesenko.app.sandbox.offload

import android.app.ActivityManager
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.os.Build
import android.os.Process
import com.usesenko.app.sandbox.NativeOffloadHandler
import com.usesenko.app.sandbox.NativeOffloadRequest
import com.usesenko.app.sandbox.NativeOffloadResult
import org.json.JSONArray
import org.json.JSONObject

class ClipboardOffloadHandler(private val context: Context) : NativeOffloadHandler {
    override fun handle(request: NativeOffloadRequest): NativeOffloadResult {
        val args = OffloadArgs(request.argv.drop(1), OffloadOutput.OUTPUT_FLAGS)
        if (args.hasFlag("help", "h")) return NativeOffloadResult(0, CLIPBOARD_HELP)
        OffloadGate.enforce("clipboard", "android-clipboard", args, request)?.let { return it }
        fun error(kind: String, message: String) = NativeOffloadResult(1,
            OffloadOutput.formatBody(JSONObject().put("error", kind).put("message", message).toString(), args) + "\n")
        try {
            val manager = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
            val command = args.positional.firstOrNull() ?: "get"
            if (command !in setOf("get", "set", "clear", "status")) {
                return NativeOffloadResult(2, "android-clipboard: unknown subcommand '$command'\n$CLIPBOARD_HELP")
            }
            val text = args.get("text") ?: args.positional.drop(1).joinToString(" ")
            if (command == "set" && text.isEmpty()) return NativeOffloadResult(2,
                "android-clipboard set: missing <text> (use --text \"...\" or pass positional args)\n")
            val activity = context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
            val foreground = activity.runningAppProcesses?.any {
                it.pid == Process.myPid() && it.importance == ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND
            } == true
            if ((command == "clear" || Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) && !foreground) return error(
                "clipboard_requires_foreground",
                "Android 10+ blocks clipboard access when the app is not in the foreground. Ask the user to bring Senko to the foreground and retry.")
            val body = when (command) {
                "get" -> {
                    val clip = manager.primaryClip
                    if (clip == null || clip.itemCount == 0) return NativeOffloadResult(0, "")
                    clip.getItemAt(0).coerceToText(context).toString()
                }
                "set" -> {
                    manager.setPrimaryClip(ClipData.newPlainText(args.get("label") ?: "Senko", text))
                    "Copied ${text.length} characters to clipboard."
                }
                "clear" -> {
                    manager.setPrimaryClip(ClipData.newPlainText("", ""))
                    "Clipboard cleared."
                }
                else -> {
                    val clip = manager.primaryClip
                    val description = manager.primaryClipDescription
                    val mime = (0 until (description?.mimeTypeCount ?: 0)).map { description!!.getMimeType(it) }
                    val strings = mime.any { it.startsWith("text/") }
                    val images = mime.any { it.startsWith("image/") }
                    val urls = false // Android command reports URI clips through their MIME categories.
                    val types = buildList { if (strings) add("strings"); if (images) add("images"); if (urls) add("urls") }
                    JSONObject().put("item_count", clip?.itemCount ?: 0).put("types", JSONArray(types))
                        .put("has_content", (clip?.itemCount ?: 0) > 0).put("has_images", images)
                        .put("has_urls", urls).put("has_strings", strings).put("mime_types", JSONArray(mime)).toString()
                }
            }
            return NativeOffloadResult(0, OffloadOutput.formatBody(body, args) + "\n")
        } catch (failure: SecurityException) {
            return error("clipboard_denied", "Clipboard access was denied by the system. On MIUI/HyperOS the user may have revoked clipboard permission in the privacy panel.")
        } catch (failure: Exception) {
            return error("internal", failure.message ?: failure.toString())
        }
    }
}
