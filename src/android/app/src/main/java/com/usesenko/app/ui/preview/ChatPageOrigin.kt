package com.usesenko.app.ui.preview

import com.usesenko.app.sandbox.GuestFolderFiles
import java.io.ByteArrayOutputStream
import java.io.File
import java.security.MessageDigest

/**
 * The virtual origin a local page in a preview is served from, instead of `file://`. A page the
 * guest wrote is guest-controlled script; on a `file://` origin with file access it could read any
 * file the app can (chat databases, other chats, settings) and post it anywhere. Here the page
 * lives at `https://<hash>.senko.invalid/<name>`, one host per folder (so folders do not share
 * storage), and that host serves only the page's own folder tree: a regular file below [root],
 * reached through real folders, opened without following a link ([GuestFolderFiles]). `file:` and
 * `content:` loads are refused outright ([isBlockedScheme]).
 *
 * The host is the hash of the folder's canonical path, so the chat preview and the file browser
 * give one folder one origin. Each folder keeping its own storage also keeps chats' storage
 * apart (pages once shared the single `file://` origin's; that data is not carried over).
 *
 * Pure Kotlin, no Android types, so the mapping is tested on the JVM.
 */
internal class ChatPageOrigin(root: File) {
    val root: File = root.absoluteFile.toPath().normalize().toFile()
    /** [root] resolved once, when the origin is made: requests are opened from here, never by resolving the path again. */
    private val anchor: File? = runCatching { this.root.canonicalFile }.getOrNull()
    val host: String = MessageDigest.getInstance("SHA-256")
        .digest((runCatching { this.root.canonicalPath }.getOrNull() ?: this.root.path).toByteArray(Charsets.UTF_8))
        .take(12).joinToString("") { "%02x".format(it) } + HOST_SUFFIX

    /**
     * The file a request path on this host names (`/css/site.css`, decoded), or null. A folder
     * (the empty path, `/`, `/docs/` or `/docs`) serves its `index.html`.
     */
    fun resolve(path: String): File? {
        val trimmed = path.removePrefix("/").removeSuffix("/")
        val parts = if (trimmed.isEmpty()) emptyList() else trimmed.split('/')
        if (parts.any { it.isEmpty() || it == "." || it == ".." || '\\' in it || it.any(Char::isISOControl) }) return null
        val file = parts.fold(root) { at, name -> File(at, name) }
        if (parts.isNotEmpty() && GuestFolderFiles.isPlainFile(root, file)) return file
        // A folder reached through real folders, and not itself a link: its index page.
        val folder = parts.isEmpty() || java.nio.file.Files.isDirectory(file.toPath(), java.nio.file.LinkOption.NOFOLLOW_LINKS)
        if (!folder) return null
        return File(file, INDEX).takeIf { GuestFolderFiles.isPlainFile(root, it) }
    }

    /** An opened file and its size. */
    class Opened(val input: java.io.InputStream, val length: Long)

    /**
     * [file] opened without following a link, with the size of what was opened (read from the
     * open descriptor, so a name swapped after the open cannot change it). [afterOpen] runs
     * between the open and the size, for tests.
     */
    fun open(file: File, afterOpen: () -> Unit = {}): Opened? {
        val channel = GuestFolderFiles.openChannel(root, file, anchor ?: return null) ?: return null
        return try {
            afterOpen()
            Opened(java.nio.channels.Channels.newInputStream(channel), channel.size())
        } catch (error: java.io.IOException) {
            channel.close()
            null
        }
    }

    /** [file]'s address on this host, or null when it is not below [root]. */
    fun address(file: File): String? {
        val relative = file.absoluteFile.toPath().normalize()
        val base = root.toPath().normalize()
        if (relative == base || !relative.startsWith(base)) return null
        return "https://$host/" + base.relativize(relative).joinToString("/") { encode(it.toString()) }
    }

    /**
     * The `file://` address (spelled as `Uri.fromFile` spells it) of the file an address on this
     * host serves, or null when it serves none: outside the folder, a link, missing. Checked each
     * time it is asked, since the folder can change after a page was shown.
     */
    fun fileUrl(address: String): String? = file(address)?.let { "file://" + encode(it.path, keepSlash = true) }

    /** The file an address on this host serves right now ([resolve]), or null. */
    fun file(address: String): File? {
        val prefix = "https://$host/"
        if (!address.startsWith(prefix)) return null
        return resolve("/" + decode(address.removePrefix(prefix).substringBefore('?').substringBefore('#')))
    }

    fun owns(address: String?): Boolean = address != null && address.startsWith("https://$host/")

    companion object {
        const val HOST_SUFFIX = ".senko.invalid"
        const val INDEX = "index.html"

        /**
         * Whether a request is to the folder's exact origin: `https`, the folder's host as is, and no port (Chromium
         * drops the default one). The same host on another port or scheme is another origin: never served, never
         * the folder's page.
         */
        fun isOwnAddress(scheme: String?, host: String?, port: Int, ownHost: String): Boolean =
            scheme == "https" && host == ownHost && port == -1

        /** The origin of a local page address (`file:///…/page.html`), or null for any other address. */
        fun forPage(url: String): ChatPageOrigin? {
            if (!url.startsWith("file://", ignoreCase = true)) return null
            val file = pageFile(url) ?: return null
            return file.parentFile?.let(::ChatPageOrigin)
        }

        /** The file a `file://` page address names. */
        fun pageFile(url: String): File? {
            if (!url.startsWith("file://", ignoreCase = true)) return null
            val path = decode(url.substring("file://".length).substringBefore('?').substringBefore('#'))
            return if (path.startsWith("/")) File(path) else null
        }

        /**
         * Whether a request to the folder origin is served: the page itself (a top-level load),
         * or the page's own requests while it is the top-level page; never a remote page's after
         * the preview navigated away.
         */
        fun serves(mainFrame: Boolean, topIsLocal: Boolean): Boolean = mainFrame || topIsLocal

        private val types = mapOf(
            "html" to "text/html", "htm" to "text/html", "xhtml" to "application/xhtml+xml",
            "js" to "text/javascript", "mjs" to "text/javascript", "cjs" to "text/javascript", "css" to "text/css",
            "json" to "application/json", "map" to "application/json", "wasm" to "application/wasm",
            "svg" to "image/svg+xml", "webmanifest" to "application/manifest+json", "xml" to "application/xml",
            "txt" to "text/plain", "md" to "text/markdown", "csv" to "text/csv",
            "png" to "image/png", "jpg" to "image/jpeg", "jpeg" to "image/jpeg", "gif" to "image/gif", "webp" to "image/webp",
            "avif" to "image/avif", "ico" to "image/x-icon", "bmp" to "image/bmp",
            "woff" to "font/woff", "woff2" to "font/woff2", "ttf" to "font/ttf", "otf" to "font/otf",
            "mp3" to "audio/mpeg", "wav" to "audio/wav", "ogg" to "audio/ogg", "oga" to "audio/ogg", "opus" to "audio/ogg",
            "m4a" to "audio/mp4", "aac" to "audio/aac", "flac" to "audio/flac",
            "mp4" to "video/mp4", "m4v" to "video/mp4", "webm" to "video/webm", "ogv" to "video/ogg", "mov" to "video/quicktime",
            "pdf" to "application/pdf",
        )
        private val textTypes = setOf("application/json", "application/javascript", "application/xml", "application/xhtml+xml",
            "image/svg+xml", "application/manifest+json")

        /** The content type a file is served with, from a fixed table; null when the table does not know it. */
        fun contentType(name: String): String? = types[name.substringAfterLast('.', "").lowercase()]

        /** UTF-8 for text types; none for anything else, which is bytes. */
        fun encoding(type: String): String? =
            if (type.startsWith("text/") || type in textTypes || type.endsWith("+json") || type.endsWith("+xml")) "UTF-8" else null

        /**
         * The bytes a `Range` header asks for, of a file of [length] bytes: one `bytes=` range
         * (`a-b`, `a-`, `-n`), cut to the file. Null for no header or one this does not serve
         * (another unit, several ranges), which gets the whole file; empty when it asks for
         * nothing inside the file (416).
         */
        fun range(header: String?, length: Long): LongRange? {
            val spec = header?.trim()?.takeIf { it.startsWith("bytes=", ignoreCase = true) }?.substring(6)?.trim() ?: return null
            if (',' in spec) return null
            val (first, last) = spec.split('-', limit = 2).takeIf { it.size == 2 }?.map(String::trim) ?: return null
            if (first.isEmpty()) {
                val count = last.toLongOrNull() ?: return null
                if (count <= 0) return LongRange.EMPTY
                return maxOf(0, length - count)..(length - 1)
            }
            val start = first.toLongOrNull() ?: return null
            val end = if (last.isEmpty()) length - 1 else (last.toLongOrNull() ?: return null).coerceAtMost(length - 1)
            return if (start >= length || start > end) LongRange.EMPTY else start..end
        }

        fun isBlockedScheme(scheme: String?): Boolean = scheme.equals("file", ignoreCase = true) || scheme.equals("content", ignoreCase = true)

        private const val UNRESERVED = "_-!.~'()*"

        /** Percent-encoding as Android's `Uri.encode` does it (UTF-8, upper-case hex). */
        fun encode(text: String, keepSlash: Boolean = false): String = buildString {
            for (byte in text.toByteArray(Charsets.UTF_8)) {
                val character = (byte.toInt() and 0xff).toChar()
                if (character.code < 0x80 && (character.isLetterOrDigit() || character in UNRESERVED || (keepSlash && character == '/'))) append(character)
                else append('%').append("%02X".format(byte.toInt() and 0xff))
            }
        }

        fun decode(text: String): String {
            val bytes = ByteArrayOutputStream()
            var index = 0
            while (index < text.length) {
                val high = if (text[index] == '%' && index + 2 < text.length) text[index + 1].digitToIntOrNull(16) else null
                val low = if (high != null) text[index + 2].digitToIntOrNull(16) else null
                if (high != null && low != null) { bytes.write(high * 16 + low); index += 3 }
                else { bytes.write(text[index].toString().toByteArray(Charsets.UTF_8)); index++ }
            }
            return bytes.toString(Charsets.UTF_8.name())
        }
    }
}
