package com.usesenko.app.browser

import android.content.Context
import android.text.format.Formatter
import android.webkit.CookieManager
import android.webkit.URLUtil
import com.usesenko.app.R
import com.usesenko.app.i18n.LocaleWrap
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.nio.file.Files
import java.nio.file.LinkOption
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicLong

/** Owns transfer records independently of the currently selected WebView. */
internal class BrowserTransfers(
    private val context: Context,
    private val scope: CoroutineScope,
    private val session: () -> String?,
) {
    private val rows = MutableStateFlow<List<BrowserTabPool.DownloadEntry>>(emptyList())
    private val banner = MutableStateFlow<BrowserTabPool.DownloadUiState?>(null)
    val entries: StateFlow<List<BrowserTabPool.DownloadEntry>> = rows.asStateFlow()
    val active: StateFlow<BrowserTabPool.DownloadUiState?> = banner.asStateFlow()
    var notice: ((String) -> Unit)? = null
    private val nextId = AtomicLong(0)
    private val jobs = ConcurrentHashMap<Long, Job>()

    fun cancel(id: Long) { jobs[id]?.cancel() }
    fun markSeen() { rows.update { list -> list.map { if (it.state == BrowserTabPool.DownloadState.DOWNLOADING) it else it.copy(seen = true) } } }
    fun clearFinished() { rows.update { list -> list.filter { it.state == BrowserTabPool.DownloadState.DOWNLOADING } } }

    private fun target(name: String): File? {
        val id = session() ?: return null
        val directory = File(context.filesDir, "senko-sessions/$id/workspace").apply { mkdirs() }
        // Browser-provided filenames are labels, never relative filesystem paths.
        val leaf = name.replace('\\', '/').substringAfterLast('/')
        val first = File(directory, leaf)
        var candidate = first
        var suffix = 1
        while (candidate.exists() || (leaf.indexOf('\u0000') < 0 && Files.exists(candidate.toPath(), LinkOption.NOFOLLOW_LINKS))) {
            val base = leaf
            val stem = if (base.contains('.')) base.substringBeforeLast('.') else base
            val extension = (if (base.contains('.')) base.substringAfterLast('.') else "").let { if (it.isEmpty()) "" else ".$it" }
            candidate = File(directory, "$stem-${suffix++}$extension")
        }
        return candidate
    }

    private fun register(file: File, total: Long): Long {
        val id = nextId.incrementAndGet()
        val row = BrowserTabPool.DownloadEntry(id, file.name, file, 0, total, BrowserTabPool.DownloadState.DOWNLOADING, startedAt = System.currentTimeMillis())
        rows.update { listOf(row) + it }
        return id
    }
    private fun change(id: Long, transform: (BrowserTabPool.DownloadEntry) -> BrowserTabPool.DownloadEntry) {
        rows.update { list -> list.map { if (it.id == id) transform(it) else it } }
    }
    private fun completed(id: Long, file: File, bytes: Long) {
        change(id) { it.copy(bytesDone = bytes, state = BrowserTabPool.DownloadState.COMPLETED) }
        val size = Formatter.formatFileSize(context, bytes)
        notice?.invoke(LocaleWrap.localized(context).getString(R.string.browser_download_finished_notice, BrowserTabPool.middleTruncated(file.name), size))
    }
    private fun failed(id: Long, file: File, error: Exception) {
        val reason = if (error is CancellationException) "Cancelled" else error.message ?: "Unknown error"
        file.delete()
        change(id) { it.copy(state = BrowserTabPool.DownloadState.FAILED, failureReason = reason) }
        if (error !is CancellationException) notice?.invoke(LocaleWrap.localized(context).getString(R.string.browser_download_failed_notice, BrowserTabPool.middleTruncated(file.name), reason))
    }

    fun save(data: ByteArray, filename: String, mimeType: String?) {
        if (session() == null) return
        val leaf = filename.replace('\\', '/').substringAfterLast('/')
        val extension = if (!leaf.contains('.')) mimeType?.let { android.webkit.MimeTypeMap.getSingleton().getExtensionFromMimeType(it) } else null
        val name = if (!leaf.contains('.') && !extension.isNullOrEmpty()) "$leaf.$extension" else leaf
        val file = target(name) ?: return
        val id = register(file, data.size.toLong())
        jobs[id] = scope.launch(Dispatchers.IO) {
            try {
                ensureActive()
                file.writeBytes(data)
                completed(id, file, data.size.toLong())
            } catch (error: Exception) { failed(id, file, error) }
            finally { jobs.remove(id) }
        }
    }

    fun start(url: String, agent: String?, disposition: String?, mime: String?, length: Long) {
        if (session() == null) return
        val name = URLUtil.guessFileName(url, disposition, mime)
        val file = target(name) ?: return
        val id = register(file, length)
        notice?.invoke(LocaleWrap.localized(context).getString(R.string.browser_download_started_notice, BrowserTabPool.middleTruncated(file.name)))
        jobs[id] = scope.launch(Dispatchers.IO) {
            var connection: HttpURLConnection? = null
            try {
                val opened = DownloadHops.open(url, agent) { address -> CookieManager.getInstance().getCookie(address) }
                connection = opened
                var written = 0L
                opened.inputStream.use { input ->
                    val total = if (length > 0) length else opened.contentLengthLong
                    file.outputStream().use { output ->
                        val bytes = ByteArray(8192)
                        while (true) {
                            ensureActive()
                            val count = input.read(bytes)
                            if (count < 0) break
                            output.write(bytes, 0, count)
                            written += count
                            change(id) { it.copy(bytesDone = written, totalBytes = total) }
                            banner.value = BrowserTabPool.DownloadUiState(file.name, if (total > 0) written.toFloat() / total else -1f)
                        }
                    }
                }
                completed(id, file, written)
            } catch (error: Exception) { failed(id, file, error) }
            finally { connection?.disconnect(); banner.value = null; jobs.remove(id) }
        }
    }
}

/**
 * Opens a download, following redirects one hop at a time. Each hop asks [cookies] for the
 * address it is about to fetch, so a cookie goes only where the cookie store would send it for
 * that address: the first host's cookies never ride along to another host. Only http and https
 * targets are followed, never from https down to http (the file could be changed on the way, and
 * the http host's cookies would travel in the clear), and at most [limit] hops. A hop that fails
 * is disconnected before the error goes on.
 */
internal object DownloadHops {
    const val LIMIT = 10
    private val moves = setOf(301, 302, 303, 307, 308)
    private val web = setOf("http", "https")

    /** Whether a redirect from [from] to [to] is followed: a web address, and no step down from https. */
    fun follows(from: URL, to: URL): Boolean {
        val target = to.protocol.lowercase()
        if (target !in web) return false
        return !(from.protocol.equals("https", ignoreCase = true) && target == "http")
    }

    fun open(address: String, agent: String?, limit: Int = LIMIT, cookies: (String) -> String?): HttpURLConnection {
        var here = URL(address)
        if (here.protocol.lowercase() !in web) throw java.io.IOException("A ${here.protocol} address is not downloaded")
        var hops = 0
        while (true) {
            val link = here.openConnection() as HttpURLConnection
            val next: URL
            try {
                link.instanceFollowRedirects = false
                link.connectTimeout = 15_000
                link.readTimeout = 30_000
                agent?.let { link.setRequestProperty("User-Agent", it) }
                cookies(here.toString())?.takeIf { it.isNotBlank() }?.let { link.setRequestProperty("Cookie", it) }
                val status = link.responseCode
                val location = link.getHeaderField("Location")
                if (status !in moves || location == null) return link
                next = URL(here, location)
                if (++hops > limit) throw java.io.IOException("Too many redirects")
                if (!follows(here, next)) throw java.io.IOException("Redirect from ${here.protocol} to a ${next.protocol} address refused")
            } catch (error: Exception) {
                link.disconnect()
                throw error
            }
            link.disconnect()
            here = next
        }
    }
}
