package com.usesenko.app.ui.preview

import android.os.Handler
import android.os.Looper
import com.usesenko.app.logging.AppLogger
import java.io.File
import java.security.MessageDigest

/**
 * The WebView profiles pages the guest wrote run in (a chat page preview: HTML served from a chat's folders by
 * [ChatPageOrigin], however it was opened: a file record, a tapped link, a pinned shortcut, the file browser). Never
 * the default profile, which holds the user's browser cookies. Each chat has its own, kept for that chat so a web
 * app's own storage survives between previews (as iOS keeps a web data store per chat). It is emptied and retired
 * when its chat is deleted ([onChatDeleted]: never used again, deleted now or at the next start, [ProfileBook]), and
 * only emptied, staying usable, when the user erases the browser's data ([deleteAll]). Pages opened outside any chat
 * share [SHARED]. Main thread only for everything that touches [ProfileStore].
 */
object PageProfiles {
    const val CHAT_PREFIX = "senko-chat-"
    const val SHARED = "senko-pages"
    /** A saved web app's own profile ([forApp]). */
    const val APP_PREFIX = "senko-app-"

    /** A saved web app's profile, keyed by its saved id (removed with the app, [onAppDeleted]). */
    fun forApp(appId: String): String = APP_PREFIX + hash(appId)

    private fun hash(text: String) = MessageDigest.getInstance("SHA-256").digest(text.toByteArray(Charsets.UTF_8)).take(16).joinToString("") { "%02x".format(it) }

    /** [sessionId]'s profile: a hash of the id, so any id makes a name Chromium accepts. */
    fun forChat(sessionId: String): String = CHAT_PREFIX + hash(sessionId)

    /**
     * The profile for a page served from [pageFolder]: the chat whose folder holds it (`<files>/senko-sessions/<id>/…`),
     * else the chat it is opened in ([sessionId]), else [SHARED].
     */
    fun nameFor(pageFolder: File, filesDir: File, sessionId: String?): String {
        // Both spellings of each path: on the device `/data/user/0/<app>` is a link to `/data/data/<app>`, and the Files
        // screen hands over resolved paths while the app's files folder is the other spelling.
        val owner = spellings(File(filesDir, "senko-sessions")).firstNotNullOfOrNull { sessions ->
            spellings(pageFolder).firstNotNullOfOrNull { folder ->
                if (folder.startsWith(sessions) && folder.nameCount > sessions.nameCount) folder.getName(sessions.nameCount).toString() else null
            }
        }
        return (owner ?: sessionId)?.let(::forChat) ?: SHARED
    }

    private fun spellings(file: File): List<java.nio.file.Path> =
        listOfNotNull(file.absoluteFile.toPath().normalize(), runCatching { file.canonicalFile.toPath() }.getOrNull()).distinct()

    /** Which folder's pages the shared profile ([SHARED]) last held. */
    class SharedFolders {
        private var last: String? = null

        /** Whether a page of [folder] needs [SHARED] emptied first: the first use, or another folder than last time. */
        @Synchronized fun needsEmptying(folder: String): Boolean = (last != folder).also { last = folder }
    }

    private val sharedFolders = SharedFolders()

    /**
     * The profile for a page of [pageFolder], made if missing ([ensure]); the shared one, for a page outside any chat, is
     * emptied when another folder's page opens in it, so such folders do not share storage. Null: the page does not load.
     */
    fun ensureFor(pageFolder: File, filesDir: File, sessionId: String?): String? {
        val name = nameFor(pageFolder, filesDir, sessionId)
        val ready = ensure(name) ?: return null
        if (name == SHARED) {
            val key = runCatching { pageFolder.canonicalPath }.getOrDefault(pageFolder.absolutePath)
            if (sharedFolders.needsEmptying(key)) runCatching { WebProfiles.book?.empty(name) }
        }
        return ready
    }

    fun isOurs(name: String): Boolean = name.startsWith(CHAT_PREFIX) || name.startsWith(APP_PREFIX) || name == SHARED

    /**
     * [name] made if missing; null when it cannot be, or when it was retired (a deleted chat's), so the page does not
     * load. Never the default profile.
     */
    fun ensure(name: String): String? = runCatching { WebProfiles.book?.use(name) }
        .onFailure { AppLogger.warning("PageProfiles", "page profile not made: ${it.javaClass.simpleName}") }.getOrNull()

    /**
     * The deleted chat's profile goes with it: emptied now (cookies, storage, permissions) if this process loaded it,
     * and deleted now or at the next start ([ProfileBook.retire]).
     */
    fun onChatDeleted(sessionId: String) = onMain { runCatching { WebProfiles.book?.retire(forChat(sessionId)) } }

    /** The deleted saved web app's profile goes with it, as a chat's does. */
    fun onAppDeleted(appId: String) = onMain { runCatching { WebProfiles.book?.retire(forApp(appId)) } }

    /**
     * Every page profile emptied (the user erased the browser's data): their chats and apps still exist, so a profile
     * loaded in this process is emptied in place and stays usable; one not loaded is deleted ([ProfileBook.emptyAll]).
     */
    fun deleteAll() = onMain { runCatching { WebProfiles.book?.emptyAll(::isOurs) } }

    private fun onMain(block: () -> Unit) {
        if (Looper.myLooper() == Looper.getMainLooper()) block() else Handler(Looper.getMainLooper()).post(block)
    }
}
