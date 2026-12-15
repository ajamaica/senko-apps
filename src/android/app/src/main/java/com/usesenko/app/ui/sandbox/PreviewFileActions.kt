package com.usesenko.app.ui.sandbox

import android.content.ClipData
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.os.CancellationSignal
import android.os.ParcelFileDescriptor
import android.print.*
import android.webkit.MimeTypeMap
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.core.content.FileProvider
import com.usesenko.app.R
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.io.OutputStream

internal class PreviewActions(
    val share: () -> Unit,
    val save: () -> Unit,
    val print: () -> Unit,
    val open: () -> Unit,
    /** "Open in Docs / Sheets / Slides", for a file [PreviewApp.of] names an editor for. */
    val openInApp: ((PreviewApp) -> Unit)? = null,
    /** Where the actions' results and failures show, as passing notes over the preview. */
    val notes: com.usesenko.app.ui.components.SenkoPassingNoteState? = null,
)

internal object PreviewTransfer {
    fun mime(file: File, fallback: String = "application/octet-stream"): String =
        MimeTypeMap.getSingleton().getMimeTypeFromExtension(file.extension.lowercase()) ?: fallback

    fun intent(context: Context, item: FileItem, share: Boolean): Intent {
        val uri = FileProvider.getUriForFile(context, context.packageName + ".fileprovider", item.file)
        return Intent(if (share) Intent.ACTION_SEND else Intent.ACTION_VIEW).apply {
            if (share) { type = mime(item.file, "*/*"); putExtra(Intent.EXTRA_STREAM, uri) }
            else setDataAndType(uri, mime(item.file))
            clipData = ClipData.newRawUri(item.name, uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
    }
    fun launch(context: Context, item: FileItem, share: Boolean) {
        val chooser = Intent.createChooser(intent(context, item, share), context.getString(
            if (share) R.string.file_share_chooser_title else R.string.filepreview_open_with))
        // "Open with" lists other apps. Senko's own Sheets entry refuses files from Senko's provider
        // (SheetsOpenActivity.isOwnProvider); the preview's "Open in Sheets" is the way in.
        if (!share) chooser.putExtra(Intent.EXTRA_EXCLUDE_COMPONENTS,
            arrayOf(ComponentName(context, com.usesenko.app.office.sheets.SheetsOpenActivity::class.java)))
        context.startActivity(chooser)
    }
    fun copy(file: File, output: OutputStream?) {
        requireNotNull(output) { "The selected location could not be opened." }.use { target ->
            file.inputStream().use { it.copyTo(target) }
        }
    }
    suspend fun save(context: Context, file: File, uri: Uri) = withContext(Dispatchers.IO) {
        copy(file, context.contentResolver.openOutputStream(uri))
    }
}

/** The print adapter owns its browser until the system finishes the job. */
internal class PreviewPrinter(private val context: Context,
    private val submit: (String, PrintDocumentAdapter) -> Unit = { title, adapter ->
        (context.getSystemService(Context.PRINT_SERVICE) as PrintManager).print(title, adapter, PrintAttributes.Builder().build()); Unit
    },
) {
    private val browsers = mutableSetOf<WebView>()
    fun close() { browsers.toList().forEach(::release) }
    private fun release(view: WebView) { if (browsers.remove(view)) view.destroy() }

    suspend fun print(item: FileItem, failed: (Exception) -> Unit) {
        val markup = if (item.isHtmlFile) null else withContext(Dispatchers.IO) {
            PreviewDocument.printMarkup(PreviewDocument.text(item.file).value)
        }
        val browser = WebView(context)
        browsers.add(browser)
        var dispatched = false
        browser.settings.javaScriptEnabled = false
        browser.settings.allowFileAccess = false
        browser.settings.allowContentAccess = false
        // An HTML file prints from its folder's virtual origin: its own images and styles, nothing else of the device's.
        val origin = if (item.isHtmlFile) item.file.absoluteFile.parentFile?.let { com.usesenko.app.ui.preview.ChatPageOrigin(it) } else null
        // The page is the guest's and this view is in the default profile: no third-party cookies, and it never moves.
        android.webkit.CookieManager.getInstance().setAcceptThirdPartyCookies(browser, false)
        browser.webViewClient = object : WebViewClient() {
            // A meta refresh or a link never takes the print view anywhere (the first load is not asked about).
            override fun shouldOverrideUrlLoading(view: WebView, request: android.webkit.WebResourceRequest): Boolean = true

            override fun shouldInterceptRequest(view: WebView, request: android.webkit.WebResourceRequest): android.webkit.WebResourceResponse? {
                val address = request.url
                if (com.usesenko.app.ui.preview.ChatPageOrigin.isBlockedScheme(address.scheme)) return com.usesenko.app.ui.preview.SenkoPageFiles.notFound()
                if (origin == null) return null
                val own = com.usesenko.app.ui.preview.ChatPageOrigin.isOwnAddress(address.scheme, address.host, address.port, origin.host)
                // Nothing but the page itself loads at the top level, whatever asked for it.
                if (request.isForMainFrame && !own) return com.usesenko.app.ui.preview.SenkoPageFiles.notFound()
                if (address.host != origin.host) return null
                return if (own) com.usesenko.app.ui.preview.ChatPageResponses.serve(origin, request) else com.usesenko.app.ui.preview.SenkoPageFiles.notFound()
            }
            override fun onPageFinished(view: WebView, url: String) {
                if (dispatched || view !in browsers) return
                dispatched = true
                try {
                    val title = context.getString(R.string.app_name) + " - " + item.name
                    val delegate = view.createPrintDocumentAdapter(title)
                    val adapter = object : PrintDocumentAdapter() {
                        override fun onStart() = delegate.onStart()
                        override fun onLayout(old: PrintAttributes?, new: PrintAttributes?, cancel: CancellationSignal?,
                            callback: LayoutResultCallback?, extras: Bundle?) = delegate.onLayout(old, new, cancel, callback, extras)
                        override fun onWrite(pages: Array<out PageRange>?, destination: ParcelFileDescriptor?,
                            cancel: CancellationSignal?, callback: WriteResultCallback?) = delegate.onWrite(pages, destination, cancel, callback)
                        override fun onFinish() { try { delegate.onFinish() } finally { release(view) } }
                    }
                    submit(title, adapter)
                } catch (error: Exception) { release(view); failed(error) }
            }
            @Suppress("DEPRECATION")
            override fun onReceivedError(view: WebView, code: Int, description: String, url: String) {
                release(view); failed(IllegalStateException(description))
            }
        }
        try {
            if (markup == null) browser.loadUrl(origin?.address(item.file.absoluteFile) ?: "about:blank")
            else browser.loadDataWithBaseURL(null, markup, "text/html", "UTF-8", null)
        } catch (error: Exception) { release(browser); throw error }
    }
}
