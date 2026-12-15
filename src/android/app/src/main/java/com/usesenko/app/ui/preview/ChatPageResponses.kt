package com.usesenko.app.ui.preview

import android.webkit.MimeTypeMap
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import java.io.ByteArrayInputStream
import java.io.FilterInputStream
import java.io.InputStream

/**
 * The answers of a folder origin ([ChatPageOrigin]): the file a path resolves to (a folder's
 * `index.html`), opened without following a link, typed from the fixed table (then the
 * platform's), UTF-8 only for text, and a single `Range` answered with 206 so audio and video
 * can seek. Shared by the chat preview, the file browser's HTML preview and HTML printing.
 */
internal object ChatPageResponses {
    fun serve(origin: ChatPageOrigin, request: WebResourceRequest): WebResourceResponse =
        serve(origin, request.url.path.orEmpty(), request.requestHeaders.entries.firstOrNull { it.key.equals("Range", ignoreCase = true) }?.value)

    fun serve(origin: ChatPageOrigin, path: String, rangeHeader: String?): WebResourceResponse {
        val file = origin.resolve(path) ?: return SenkoPageFiles.notFound()
        val type = ChatPageOrigin.contentType(file.name)
            ?: MimeTypeMap.getSingleton().getMimeTypeFromExtension(file.extension.lowercase())
            ?: "application/octet-stream"
        val encoding = ChatPageOrigin.encoding(type)
        val opened = origin.open(file) ?: return SenkoPageFiles.notFound()
        val input = opened.input
        val length = opened.length
        val headers = linkedMapOf("Accept-Ranges" to "bytes", "Cache-Control" to "no-store")
        val range = ChatPageOrigin.range(rangeHeader, length)
        if (range == null) {
            headers["Content-Length"] = length.toString()
            return WebResourceResponse(type, encoding, 200, "OK", headers, input)
        }
        if (range.isEmpty()) {
            input.close()
            headers["Content-Range"] = "bytes */$length"
            return WebResourceResponse(type, encoding, 416, "Range Not Satisfiable", headers, ByteArrayInputStream(ByteArray(0)))
        }
        // WebView skips to the range's start itself when it reads an intercepted answer to a
        // ranged request (seen on the device: skipping here too moved the bytes), but it does not
        // stop at the range's end. So the stream starts at the file's start and ends at the range's.
        val count = range.last - range.first + 1
        headers["Content-Range"] = "bytes ${range.first}-${range.last}/$length"
        headers["Content-Length"] = count.toString()
        return WebResourceResponse(type, encoding, 206, "Partial Content", headers, Limited(input, range.last + 1))
    }

    /** [source] cut at [left] bytes. */
    private class Limited(source: InputStream, private var left: Long) : FilterInputStream(source) {
        override fun read(): Int = if (left <= 0) -1 else super.read().also { if (it >= 0) left-- }
        override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
            if (left <= 0) return -1
            val count = super.read(buffer, offset, minOf(length.toLong(), left).toInt())
            if (count > 0) left -= count
            return count
        }
        override fun skip(n: Long): Long = super.skip(minOf(n, left)).also { left -= it }
        override fun available(): Int = minOf(super.available().toLong(), left).toInt()
    }
}
