package com.usesenko.app.ui.preview

/**
 * The bookkeeping behind the app's own WebView profiles (chat pages, saved web apps, record previews). Chromium
 * refuses to delete a profile it has loaded in this process (androidx.webkit `ProfileStore.deleteProfile`), so a
 * profile that is retired after use is emptied in place ([Store.clear]: cookies, storage, permissions) and its name
 * is written down ([Pending]); the next process deletes every written-down name before anything can load it
 * ([prepare]), and a written-down name is never handed out again ([use]). A profile never loaded in this process is
 * deleted at once. Record previews each take a fresh profile ([acquire]); a closed one is emptied and retired
 * ([release]), never reused, since service workers and CacheStorage cannot be cleared in place; at most [recordCap]
 * per process, so memory stays bounded (past it, records wait as chips). Pure Kotlin: the store and the list are passed in.
 */
class ProfileBook(private val store: Store, private val pending: Pending, private val recordCap: Int = RECORD_CAP) {
    interface Store {
        fun names(): List<String>
        fun create(name: String)
        /** Throws when Chromium will not delete it now (loaded in this process, or a WebView still uses it). */
        fun delete(name: String)
        /** Empties a loaded profile: its cookies, web storage and site permissions. */
        fun clear(name: String)
    }

    /** The names to delete at the next start; kept across processes. */
    interface Pending {
        fun read(): Set<String>
        fun write(names: Set<String>)
    }

    private val loaded = mutableSetOf<String>()
    private var prepared = false

    /**
     * Once per process, before the first profile is used: deletes every written-down name (none can be loaded yet) and
     * every record slot left from before (emptied or not). A name Chromium still refuses stays written down.
     */
    fun prepare() {
        if (prepared) return
        prepared = true
        val waiting = pending.read()
        val stillWaiting = waiting.filterTo(mutableSetOf()) { name -> !tryDelete(name) }
        store.names().filter { it.startsWith(RECORD_PREFIX) && it !in waiting }.forEach { name -> if (!tryDelete(name)) stillWaiting += name }
        if (stillWaiting != waiting) pending.write(stillWaiting)
    }

    /** [name] made or opened for use; null when it is written down for deletion (it is never used again). */
    fun use(name: String): String? {
        prepare()
        if (name in pending.read()) return null
        store.create(name)
        loaded += name
        return name
    }

    /**
     * [name] is done with (its chat deleted, the browser's data cleared): deleted now when it was never loaded in this
     * process; else emptied in place and written down for the next start.
     */
    fun retire(name: String) {
        prepare()
        if (name !in loaded && tryDelete(name)) return
        if (name in loaded) runCatching { store.clear(name) }
        pending.write(pending.read() + name)
    }

    /** Empties [name] in place when this process loaded it (it stays usable). */
    fun empty(name: String) {
        if (name in loaded) runCatching { store.clear(name) }
    }

    /**
     * The user erased the browser's data: every profile [ours] says is the app's is emptied, its owner (a chat, a
     * saved app) still exists. One loaded in this process is emptied in place and stays usable (not retired: previews,
     * Files previews and saved apps keep opening); one not loaded is deleted at once.
     */
    fun emptyAll(ours: (String) -> Boolean) {
        prepare()
        (store.names().filter(ours) + loaded.filter(ours)).distinct().forEach { name ->
            if (name in loaded) runCatching { store.clear(name) } else tryDelete(name)
        }
    }

    /**
     * Deletes the profile of every chat and saved app that no longer exists ([existing]: the profile names of those that
     * do): left when one was deleted while its profile could not be, or by a version without this code. One in use in
     * this process is kept (its owner may be newer than the list).
     */
    fun sweepOrphans(existing: Set<String>) {
        prepare()
        store.names().filter { (it.startsWith(PageProfiles.CHAT_PREFIX) || it.startsWith(PageProfiles.APP_PREFIX)) && it !in existing && it !in loaded }
            .forEach(::tryDelete)
    }

    private var recordsMade = 0

    /** How many more record profiles this process may make ([recordCap]). */
    fun recordRoom(): Int = (recordCap - recordsMade).coerceAtLeast(0)

    /** A fresh, empty record profile; null once [recordCap] have been made in this process. */
    fun acquire(): String? {
        prepare()
        if (recordsMade >= recordCap) return null
        val name = RECORD_PREFIX + java.util.UUID.randomUUID()
        store.create(name)
        loaded += name
        recordsMade++
        return name
    }

    /**
     * The record's preview closed: its profile is emptied of what can be cleared in place and retired (deleted at the
     * next start, never used again), so nothing it kept (a service worker, CacheStorage) reaches another record.
     */
    fun release(name: String) {
        if (!name.startsWith(RECORD_PREFIX)) return
        // The overflow profile is the one shared slot: emptied for the next page, never retired.
        if (name == OVERFLOW) { runCatching { store.clear(name) }; return }
        retire(name)
    }

    /**
     * The one shared record profile for chip-opened pages past [recordCap] (and restored previews): emptied when taken
     * as far as the API allows, never the default profile, and outside the cap, so memory stays bounded. Pages in it may
     * share what cannot be emptied (service workers, CacheStorage) with each other, never with the user's session.
     */
    fun overflow(): String? {
        prepare()
        store.create(OVERFLOW)
        loaded += OVERFLOW
        runCatching { store.clear(OVERFLOW) }
        return OVERFLOW
    }

    private fun tryDelete(name: String): Boolean = runCatching { store.delete(name) }.isSuccess

    companion object {
        const val RECORD_PREFIX = "senko-record-"
        const val OVERFLOW = "${RECORD_PREFIX}overflow"
        /** Record profiles one process may make (each a loaded browser context until the process ends). */
        const val RECORD_CAP = 8
    }
}
