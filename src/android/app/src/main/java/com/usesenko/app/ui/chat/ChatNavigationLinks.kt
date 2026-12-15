package com.usesenko.app.ui.chat

import android.content.Context
import android.content.Intent
import android.net.Uri
import com.usesenko.app.deeplink.DeepLinkAction
import com.usesenko.app.deeplink.DeepLinkHandler
import com.usesenko.app.data.LegacyStorageMigration
import com.usesenko.app.sandbox.ConnectedFolders
import com.usesenko.app.sandbox.GuestPaths
import com.usesenko.app.sandbox.SandboxKernel
import com.usesenko.app.terminal.SenkoOpenRecord
import com.usesenko.app.ui.sandbox.FileItem
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.file.Files
import java.util.Locale
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

sealed class ChatLinkAction {
    data class DeepLink(val action: DeepLinkAction) : ChatLinkAction()
    data class SandboxFile(val item: FileItem) : ChatLinkAction()
    data class ExternalApp(val url: String) : ChatLinkAction()
    data class Web(val url: String) : ChatLinkAction()
}

/**
 * The one gate where a chat hands a link to the app. A Code project's conversation acts only on a plain web link
 * ([isPlainWeb]: an absolute http or https URL with a host); every other link is inert, whatever it looks like: the
 * app's own schemes (`senko:`, `intent:`, `android-app:`), `content:` and `file:`, scheme-less paths (which would open a
 * project file in the HTML preview), relative and fragment links, `javascript:`, `data:`, `blob:`, `about:`, unknown or
 * malformed schemes. Its text came from the agent, so such a link routes nowhere, opens no screen or preview, pre-fills
 * no form and starts no draft. Decided by the conversation's stored kind before anything is dispatched, failing closed
 * ([isCodeConversation]), also after a relaunch and with Code's flag off. Other chats are unchanged. iOS twin:
 * ChatLinkEntry.
 */
object ChatLinkGate {
    private val hostCharacter = Regex("[\\p{L}\\p{N}._~-]+")

    /**
     * An absolute `http://` or `https://` URL (scheme in any case) with a host, and no whitespace, control character or
     * backslash anywhere in it.
     */
    fun isPlainWeb(url: String): Boolean {
        if (url.any { it.isWhitespace() || it.isISOControl() || it == '\\' || it.code == 0x7F }) return false
        val rest = when {
            url.startsWith("https://", ignoreCase = true) -> url.substring(8)
            url.startsWith("http://", ignoreCase = true) -> url.substring(7)
            else -> return false
        }
        val authority = rest.takeWhile { it != '/' && it != '?' && it != '#' }
        val hostPort = authority.substringAfterLast('@')
        val host = if (hostPort.startsWith("[")) {
            hostPort.substringBefore(']', "").removePrefix("[").takeIf { it.isNotEmpty() && it.all { c -> c.isLetterOrDigit() || c == ':' || c == '.' } }
        } else {
            hostPort.substringBefore(':').takeIf { it.isNotEmpty() && hostCharacter.matches(it) }
        }
        return host != null
    }

    /** Routes [url] now when it is a plain web link; anything else in [scope], once the conversation is known not to be Code. */
    fun hand(url: String, scope: CoroutineScope, isCodeConversation: suspend () -> Boolean, route: (String) -> Unit): Job? {
        if (isPlainWeb(url)) {
            route(url)
            return null
        }
        return scope.launch { if (!isCodeConversation()) route(url) }
    }
}

object ChatLinkResolver {
    private val sessionScopes = setOf("workspace", "attachments", "offloads", "browser")
    private val sessionIdentifier = Regex("[A-Za-z0-9_-]+")

    fun sessionHtmlUrl(file: File, sessionId: String?, context: Context): String? {
        if (sessionId == null || !sessionIdentifier.matches(sessionId)) return null
        return runCatching {
            val owner = File(context.filesDir, "senko-sessions/$sessionId").canonicalFile.toPath()
            val target = file.canonicalFile.toPath()
            if (target == owner || !target.startsWith(owner)) return null
            val segments = owner.relativize(target).map { it.toString() }
            if (segments.firstOrNull() !in sessionScopes) return null
            "senko://" + segments.joinToString("/") { Uri.encode(it) }
        }.getOrNull()
    }

    fun resolve(rawUrl: String, sessionId: String? = null, context: Context? = null): ChatLinkAction {
        val address = rawUrl.trim()
        if (address.isEmpty()) return ChatLinkAction.Web(rawUrl)
        val uri = Uri.parse(address)
        val appAction = DeepLinkHandler.parse(uri)
        if (appAction != DeepLinkAction.Unknown) return ChatLinkAction.DeepLink(appAction)

        if (uri.scheme.equals("file", ignoreCase = true)) {
            uri.path?.let { path ->
                previewAction(File(LegacyStorageMigration.normalizeHostPath(path)))?.let { return it }
            }
        }

        val candidates = when {
            address.startsWith("senko://") -> address.removePrefix("senko://").substringBefore('?').let {
                senkoPathCandidates(it).map { path -> if (path.startsWith("/")) path else "/var/senko/$path" }
            }
            // A bare guest path is already a filename: percent and question marks are literal.
            address.startsWith("/") -> listOf(address)
            else -> emptyList()
        }
        for (candidate in candidates) {
            val file = if (sessionId != null && context != null) {
                SandboxKernel.resolveSessionHostPath(sessionId, candidate, context)
            } else {
                SandboxKernel.resolveHostPath(candidate)
            }
            if (file?.exists() == true) {
                previewAction(file)?.let { return it }
                // An existing directory wins lookup too; do not open a different decoded file.
                break
            }
        }
        return when (uri.scheme?.lowercase(Locale.ROOT)) {
            null, "http", "https", "about", "file" -> ChatLinkAction.Web(address)
            else -> ChatLinkAction.ExternalApp(address)
        }
    }

    /**
     * The file a guest's `senko://` record names, walked without following a link from the
     * chat's own folder, a shared folder or a connected folder's root ([SenkoOpenRecord.locate]),
     * or null. [url] has passed [SenkoOpenRecord.check].
     */
    fun guestRecordFile(url: String, sessionId: String?, context: Context): File? {
        val resource = SenkoOpenRecord.check(url) as? SenkoOpenRecord.Verdict.Resource ?: return null
        val session = sessionId?.takeIf(sessionIdentifier::matches)
        return SenkoOpenRecord.locate(resource.path) { parts ->
            val first = parts.firstOrNull()
            when {
                first == null -> null
                first in sessionScopes -> session?.let { File(context.filesDir, "senko-sessions/$it/$first") to 1 }
                first == "mounts" -> parts.getOrNull(1)
                    ?.let { name -> SandboxKernel.bindMounts["${ConnectedFolders.PREFIX}$name"] }?.let { File(it) to 2 }
                first in SenkoOpenRecord.RESOURCES -> SandboxKernel.bindMounts["${GuestPaths.ROOT}/$first"]?.let { File(it) to 1 }
                else -> null
            }
        }
    }

    /**
     * What a guest's `senko://` record opens: the very file [guestRecordFile] walked to, as a
     * [ChatLinkAction.SandboxFile] for the preview branch. It never goes back through [resolve],
     * whose legacy path rewrite and link-following file check could open another file.
     */
    fun guestRecordAction(url: String, sessionId: String?, context: Context): ChatLinkAction.SandboxFile? =
        guestRecordFile(url, sessionId, context)?.let(::previewAction)

    private fun previewAction(file: File): ChatLinkAction.SandboxFile? {
        if (!file.isFile) return null
        return ChatLinkAction.SandboxFile(FileItem(
            file = file, name = file.name, isDirectory = false,
            isSymlink = Files.isSymbolicLink(file.toPath()), size = file.length(), modifiedMs = file.lastModified(),
        ))
    }

    /** Decode at most twice; the first existing candidate wins, including literal percent names. */
    internal fun senkoPathCandidates(strippedPath: String): List<String> {
        val first = decodePathEscapes(strippedPath)
        val second = decodePathEscapes(first)
        return if (first == second) listOf(first) else listOf(first, second)
    }

    // URL path decoding is not form decoding: '+' and malformed percent escapes remain literal.
    private fun decodePathEscapes(path: String): String = buildString {
        var offset = 0
        while (offset < path.length) {
            val bytes = ByteArrayOutputStream()
            while (offset + 2 < path.length && path[offset] == '%') {
                val high = path[offset + 1].digitToIntOrNull(16) ?: break
                val low = path[offset + 2].digitToIntOrNull(16) ?: break
                bytes.write(high * 16 + low)
                offset += 3
            }
            if (bytes.size() > 0) append(bytes.toByteArray().toString(Charsets.UTF_8))
            else append(path[offset++])
        }
    }

    fun dispatchDeepLink(context: Context, originalUrl: String) {
        try {
            context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(originalUrl.trim()))
                .setPackage(context.packageName).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        } catch (_: Exception) {
            // A missing or unavailable activity must not crash the chat tap handler.
        }
    }
}
