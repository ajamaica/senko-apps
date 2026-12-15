package com.usesenko.app.publish

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/**
 * Which published app a chat's folder is, on this device: chat id + guest folder path → app id.
 * Nothing is written into the folder, so copying or sharing a folder never carries the link along.
 * A record for a deleted chat or folder is harmless: it is only read for the same chat and path.
 *
 * It also keeps the note of a first deploy that was sent but never answered ("pending"), so the
 * next try can find the app that request may have made instead of making a second one.
 *
 * [file] null keeps the records in memory only (tests).
 */
internal class PublishedAppLinks(private val file: File?) {
    private class Link(val chat: String, val folder: String, val app: String, val url: String?)

    private var cache: MutableList<Link>? = null
    /**
     * A first deploy that went out: the name it was sent with, and the ids of every app the owner
     * already had at that moment. An app that is in [known] existed before, so it cannot be the
     * one the lost request made, whatever it is called.
     */
    class Pending(val name: String, val known: List<String>)

    /** Chat and folder (see [key]) → the note. */
    private val pending = LinkedHashMap<String, Pending>()

    private fun key(chat: String, folder: String) = chat + "\n" + normalize(folder)

    @Synchronized fun pending(chat: String, folder: String): Pending? { links(); return pending[key(chat, folder)] }

    @Synchronized fun notePending(name: String, chat: String, folder: String, known: Collection<String> = emptyList()) {
        links()
        pending[key(chat, folder)] = Pending(name, known.toList())
        save()
    }

    @Synchronized fun clearPending(chat: String, folder: String) {
        links()
        if (pending.remove(key(chat, folder)) != null) save()
    }

    /** Folder → pending name for one chat. */
    @Synchronized fun allPending(chat: String): Map<String, String> {
        links()
        return pending.filterKeys { it.substringBefore('\n') == chat }.entries.associate { it.key.substringAfter('\n') to it.value.name }
    }

    /** Folder → the ids noted with its pending name, for one chat. */
    @Synchronized fun allPendingKnown(chat: String): Map<String, List<String>> {
        links()
        return pending.filterKeys { it.substringBefore('\n') == chat }.entries.associate { it.key.substringAfter('\n') to it.value.known }
    }

    /** Every app some folder on this device is linked to, in any chat. */
    @Synchronized fun linkedApps(): Set<String> = links().mapTo(HashSet()) { it.app }

    @Synchronized fun appId(chat: String, folder: String): String? =
        links().lastOrNull { it.chat == chat && it.folder == normalize(folder) }?.app

    /** [url] is the app's address when the reply gave one; the preview menu copies and opens it without asking the backend. */
    @Synchronized fun set(appId: String, chat: String, folder: String, url: String? = null) {
        val path = normalize(folder)
        val links = links()
        val known = url ?: links.lastOrNull { it.app == appId && it.url != null }?.url
        links.removeAll { it.chat == chat && it.folder == path }
        links.add(Link(chat, path, appId, known))
        save()
    }

    /** Whether [address] is on the host of an app published from this device (its address as last seen). */
    @Synchronized fun isPublishedApp(address: String): Boolean {
        val origin = originOf(address) ?: return false
        return links().any { link -> link.url?.let(::originOf) == origin }
    }

    /**
     * [address]'s host and port as the browser compares them: lower case, one trailing dot dropped, and the scheme's
     * default port when none is given (so `Host.:443` is `host`'s https address).
     */
    private fun originOf(address: String): Pair<String, Int>? = runCatching {
        val uri = java.net.URI(address)
        val host = uri.host?.lowercase(java.util.Locale.ROOT)?.removeSuffix(".") ?: return@runCatching null
        val port = if (uri.port != -1) uri.port else when (uri.scheme?.lowercase(java.util.Locale.ROOT)) { "https" -> 443; "http" -> 80; else -> -1 }
        host to port
    }.getOrNull()

    /** The address last seen for [appId], if any. */
    @Synchronized fun url(appId: String): String? = links().lastOrNull { it.app == appId && it.url != null }?.url

    /** The folder [chat] published [appId] from; the latest one when it used several. */
    @Synchronized fun folder(appId: String, chat: String): String? =
        links().lastOrNull { it.chat == chat && it.app == appId }?.folder

    /** Drops every record of [appId], in every chat. */
    @Synchronized fun forget(appId: String) {
        if (links().removeAll { it.app == appId }) save()
    }

    @Synchronized fun forget(chat: String, folder: String) {
        val path = normalize(folder)
        if (links().removeAll { it.chat == chat && it.folder == path }) save()
    }

    /** Folder → app id for one chat. */
    @Synchronized fun all(chat: String): Map<String, String> =
        links().filter { it.chat == chat }.associate { it.folder to it.app }

    private fun links(): MutableList<Link> = cache ?: load().also { cache = it }

    // An unreadable file means "no records": the next deploy asks again, which is the safe side.
    private fun load(): MutableList<Link> = runCatching {
        val root = JSONObject(file!!.readText())
        root.optJSONArray("pending")?.let { saved ->
            for (index in 0 until saved.length()) saved.getJSONObject(index).let {
                val known = it.optJSONArray("known")
                pending[key(it.getString("chat"), it.getString("folder"))] = Pending(
                    it.getString("name"), (0 until (known?.length() ?: 0)).map { index -> known!!.getString(index) },
                )
            }
        }
        val saved = root.getJSONArray("links")
        (0 until saved.length()).map { saved.getJSONObject(it) }
            .mapTo(ArrayList()) { Link(it.getString("chat"), it.getString("folder"), it.getString("app"), it.optString("url").ifEmpty { null }) }
    }.getOrElse { ArrayList() }

    private fun save() {
        val target = file ?: return
        val body = JSONObject().put("links", JSONArray(links().map {
            JSONObject().put("chat", it.chat).put("folder", it.folder).put("app", it.app).apply { it.url?.let { url -> put("url", url) } }
        })).put("pending", JSONArray(pending.map { (key, note) ->
            JSONObject().put("chat", key.substringBefore('\n')).put("folder", key.substringAfter('\n'))
                .put("name", note.name).put("known", JSONArray(note.known))
        })).toString()
        // Written beside the file and moved over it, so a crash never leaves half a list.
        runCatching {
            target.parentFile?.mkdirs()
            val temporary = File(target.parentFile, target.name + ".tmp")
            temporary.writeText(body)
            if (!temporary.renameTo(target)) { target.writeText(body); temporary.delete() }
        }
    }

    companion object {
        @Volatile private var shared: PublishedAppLinks? = null

        /** One store for the app, so two commands never write the file over each other. */
        fun get(context: Context): PublishedAppLinks = shared ?: synchronized(this) {
            shared ?: PublishedAppLinks(File(context.applicationContext.filesDir, "published-apps.json")).also { shared = it }
        }

        /** `/a/./b//c/` and `/a/b/c` are one folder. */
        fun normalize(folder: String): String {
            val parts = ArrayList<String>()
            for (part in folder.split('/')) when (part) {
                "", "." -> Unit
                ".." -> if (parts.isNotEmpty()) parts.removeAt(parts.size - 1)
                else -> parts.add(part)
            }
            return "/" + parts.joinToString("/")
        }
    }
}
