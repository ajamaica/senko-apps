package com.usesenko.app.terminal

import com.usesenko.app.sandbox.GuestFolderFiles
import com.usesenko.app.ui.chat.ChatLinkResolver
import java.io.File
import java.util.Locale

/**
 * The host's check of a `senko-open` record (`docs/cleanroom/shared/senko-open.md`). Its payload
 * is text a guest process printed, so any process in the guest, or text the agent was led to
 * pass along, chooses it. The chat shell tool, the terminal and the debug runner hand every
 * payload to [SenkoOpenUrlBroker.offer], which asks [check] first:
 *
 * - no control character (C0, DEL, C1); nothing `trim()` removes at either end; no white space or
 *   separator inside but U+0020, and that only in a `senko://` file record; at most [MAX_BYTES]
 *   bytes of UTF-8;
 * - `http`, `https` or `about` (any case): a web page, opened in the app's preview; an `http(s)` address only when
 *   every parser reads the same host from it ([RecordWebOpen.webHost]: no backslash, user-info or `%` in the host);
 * - `senko://` naming a chat resource: the first component one of [RESOURCES], never empty, and
 *   no `.` or `..` component, plain or percent-encoded as deeply as the app's own decoder reads
 *   ([ChatLinkResolver.senkoPathCandidates], twice), nor an encoded control character. App links
 *   (settings, terminal, alarms, voice, actions, sessions) are not opened from a guest record.
 *
 * A resource is then opened only as a plain file reached through real folders from its root (the
 * chat's own folder, a shared folder, or a connected folder's root): [locate], with
 * [GuestFolderFiles]' no-follow checks. It opens by that real path, so a page or document that
 * needs the files around it, or an editor, gets them; no copy is made.
 */
object SenkoOpenRecord {
    const val MAX_BYTES = 8192

    /** The first components of the chat resources a record may name. */
    val RESOURCES = setOf("workspace", "attachments", "offloads", "browser", "skills", "memory", "shared", "mounts")

    enum class Refusal { CONTROL, WHITESPACE, TOO_LONG, SCHEME, NOT_A_RESOURCE, EMPTY_COMPONENT, DOT_COMPONENT, HOST }

    sealed interface Verdict {
        data class Web(val url: String) : Verdict
        /** [url] spelled `senko://…`; [path] is what follows it, up to any `?`. */
        data class Resource(val url: String, val path: String) : Verdict
        /** [problem]: for [Refusal.HOST], what was wrong with the host. */
        data class Refused(val why: Refusal, val problem: RecordWebOpen.HostProblem? = null) : Verdict
    }

    /**
     * Whether a file record opens in the chat on screen: only when that chat's own shell printed
     * it. A file is resolved against a chat's folders, so another chat's record would open the
     * wrong chat's file, or its own in the wrong context; the app has no way to open another
     * chat's file in place, so such a record is dropped.
     */
    fun opensHere(recordChat: String?, onScreen: String?): Boolean = recordChat != null && recordChat == onScreen

    /**
     * A line for the command's output when a record of it was refused for its host, so the agent knows nothing
     * opened (the record itself is one-way); null when none was. It never repeats the address.
     */
    fun refusalLine(refusals: List<Verdict.Refused?>): String? {
        val problem = refusals.firstOrNull { it?.why == Refusal.HOST }?.let { it.problem ?: RecordWebOpen.HostProblem.OTHER } ?: return null
        return "senko-open: not opened: " + when (problem) {
            RecordWebOpen.HostProblem.NON_ASCII -> "the host must be plain ASCII letters, digits, '-' and '.'; give a name in another script in punycode (xn--...)"
            RecordWebOpen.HostProblem.USER_NAME -> "the address must not contain a user name or password before the host"
            RecordWebOpen.HostProblem.ESCAPE -> "the address must not contain '%' or a backslash in its host part"
            RecordWebOpen.HostProblem.PORT -> "the port must be a number from 0 to 65535"
            RecordWebOpen.HostProblem.NUMBER -> "a numeric host must be written as four dotted decimal numbers (like 127.0.0.1)"
            RecordWebOpen.HostProblem.OTHER -> "the address's host could not be read the same way everywhere"
        }
    }

    private fun isControl(character: Char): Boolean = character.code < 0x20 || character.code in 0x7f..0x9f

    fun check(payload: String): Verdict {
        if (payload.any(::isControl)) return Verdict.Refused(Refusal.CONTROL)
        // Nothing trim() would drop at either end, and no white space or separator inside but the
        // plain space a file name may hold (the guest script hands paths over unencoded). A web
        // address with a raw space is refused below.
        if (payload != payload.trim()) return Verdict.Refused(Refusal.WHITESPACE)
        if (payload.any { it != ' ' && (it.isWhitespace() || Character.isSpaceChar(it)) }) return Verdict.Refused(Refusal.WHITESPACE)
        if (payload.toByteArray(Charsets.UTF_8).size > MAX_BYTES) return Verdict.Refused(Refusal.TOO_LONG)
        val colon = payload.indexOf(':')
        val scheme = if (colon > 0) payload.substring(0, colon) else ""
        if (scheme.isEmpty() || !scheme.first().isLetter() || !scheme.all { it.isLetterOrDigit() || it in "+.-" }) {
            return Verdict.Refused(Refusal.SCHEME)
        }
        return when (scheme.lowercase(Locale.ROOT)) {
            "about" -> if (' ' in payload) Verdict.Refused(Refusal.WHITESPACE) else Verdict.Web(payload)
            // The host the chip shows must be the host the WebView loads ([RecordWebOpen.webHost]).
            "http", "https" -> when {
                ' ' in payload -> Verdict.Refused(Refusal.WHITESPACE)
                RecordWebOpen.hostProblem(payload) != null -> Verdict.Refused(Refusal.HOST, RecordWebOpen.hostProblem(payload))
                else -> Verdict.Web(payload)
            }
            "senko" -> resource(payload.substring(colon + 1))
            else -> Verdict.Refused(Refusal.SCHEME)
        }
    }

    private fun resource(afterScheme: String): Verdict {
        if (!afterScheme.startsWith("//")) return Verdict.Refused(Refusal.NOT_A_RESOURCE)
        val rest = afterScheme.substring(2)
        val path = rest.substringBefore('?')
        val first = path.substringBefore('/')
        if (first.isEmpty()) return Verdict.Refused(Refusal.EMPTY_COMPONENT)
        if (first !in RESOURCES) return Verdict.Refused(Refusal.NOT_A_RESOURCE)
        for (spelling in listOf(path) + ChatLinkResolver.senkoPathCandidates(path)) {
            if (spelling.any(::isControl)) return Verdict.Refused(Refusal.CONTROL)
            if (spelling.split('/').any { it == "." || it == ".." }) return Verdict.Refused(Refusal.DOT_COMPONENT)
        }
        return Verdict.Resource("senko://$rest", path)
    }

    /**
     * The plain file a checked resource [path] names, or null. [root] maps the decoded components
     * to the host folder they start in and how many of them name it (`workspace` 1, `mounts/<name>`
     * 2), or null for none. Each decoding the app's resolver tries is walked in turn; the first that
     * names anything ends the search, as in the resolver. A symbolic link at the file or at any
     * folder below the root, a folder, or a missing file give null.
     */
    fun locate(path: String, root: (List<String>) -> Pair<File, Int>?): File? {
        for (candidate in ChatLinkResolver.senkoPathCandidates(path)) {
            val parts = candidate.split('/').filter { it.isNotEmpty() }
            if (parts.any { it == "." || it == ".." || it.any(::isControl) }) return null
            val (base, used) = root(parts) ?: continue
            if (parts.size <= used) return null
            val file = parts.drop(used).fold(base.absoluteFile) { at, name -> File(at, name) }
            if (GuestFolderFiles.isPlainFile(base.absoluteFile, file)) return file
            if (GuestFolderFiles.isPresent(file)) return null
        }
        return null
    }
}
