package com.usesenko.app.ui.preview

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.webkit.MimeTypeMap
import android.webkit.ValueCallback
import android.webkit.WebChromeClient
import android.webkit.WebResourceResponse
import androidx.activity.ComponentActivity
import androidx.activity.result.contract.ActivityResultContracts
import com.usesenko.app.sandbox.SandboxKernel
import java.io.ByteArrayInputStream

/**
 * `senko://<folder>/<file>` for a local page: the agent is told its pages may name chat files this way.
 * Only the chat's workspace and attachments and the shared folder are served; memory, skills and other
 * chats are not.
 */
object SenkoPageFiles {
    private val folders = setOf("workspace", "attachments", "shared")

    /** Null when [address] is not a senko:// address, so the caller can try its other sources. */
    fun response(context: Context, sessionId: String?, address: Uri): WebResourceResponse? {
        if (!address.scheme.equals("senko", ignoreCase = true)) return null
        val guest = guestPath(address.host, address.path) ?: return notFound()
        // No fallback through the guest file system: a link in the workspace must not reach memory or another chat.
        val shared = guest.startsWith("/var/senko/shared/")
        val file = runCatching {
            SandboxKernel.resolveHostFileWithoutLinks(if (shared) null else sessionId, guest, context)
        }.getOrNull()
        if (file == null || !file.isFile) return notFound()
        val type = MimeTypeMap.getSingleton().getMimeTypeFromExtension(file.extension.lowercase()) ?: "application/octet-stream"
        return runCatching { WebResourceResponse(type, "UTF-8", file.inputStream()) }.getOrElse { notFound() }
    }

    /** The guest path an address names, or null when it leaves the served folders. */
    internal fun guestPath(folder: String?, path: String?): String? {
        if (folder !in folders) return null
        val parts = path.orEmpty().split('/').filter { it.isNotEmpty() }
        if (parts.isEmpty() || parts.any { it == "." || it == ".." || it.contains('\\') || it.any(Char::isISOControl) }) return null
        return "/var/senko/$folder/" + parts.joinToString("/")
    }

    internal fun notFound() =
        WebResourceResponse("text/plain", "UTF-8", 404, "Not Found", emptyMap(), ByteArrayInputStream(ByteArray(0)))
}

/**
 * Opens the system file picker for a page's `<input type="file">`. The chat preview's WebView is built
 * on the application context and has no activity to receive a result, so this small see-through
 * activity asks on its behalf.
 */
class WebFilePickerActivity : ComponentActivity() {
    /** Each screen answers only the request it was opened for, so two pages never get each other's files. */
    private val requestId get() = intent.getStringExtra(EXTRA_REQUEST).orEmpty()

    private val picker = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        answer(requestId, WebChromeClient.FileChooserParams.parseResult(result.resultCode, result.data))
        finish()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Recreated after the picker opened: its result still arrives above.
        if (savedInstanceState != null) return
        val chooser = synchronized(requests) { requests[requestId]?.chooser }
        if (chooser == null) { finish(); return }
        try {
            picker.launch(chooser)
        } catch (_: ActivityNotFoundException) {
            answer(requestId, null)
            finish()
        }
    }

    override fun onDestroy() {
        // Closed without a result (swiped away, or restored after the page was gone).
        if (isFinishing) answer(requestId, null)
        super.onDestroy()
    }

    companion object {
        private const val EXTRA_REQUEST = "request"

        private class Request(val chooser: Intent, val callback: ValueCallback<Array<Uri>>)
        private val requests = HashMap<String, Request>()

        /** Always answers [callback] once; a page whose chooser is never answered cannot open another. */
        fun pick(context: Context, params: WebChromeClient.FileChooserParams, callback: ValueCallback<Array<Uri>>) {
            val id = java.util.UUID.randomUUID().toString()
            synchronized(requests) { requests[id] = Request(params.createIntent(), callback) }
            val start = Intent(context, WebFilePickerActivity::class.java).putExtra(EXTRA_REQUEST, id)
            if (context !is Activity) start.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            try {
                context.startActivity(start)
            } catch (_: RuntimeException) {
                answer(id, null)
            }
        }

        private fun answer(id: String, files: Array<Uri>?) {
            synchronized(requests) { requests.remove(id) }?.callback?.onReceiveValue(files)
        }
    }
}
