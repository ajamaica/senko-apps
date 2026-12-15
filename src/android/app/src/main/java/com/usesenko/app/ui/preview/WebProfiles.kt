package com.usesenko.app.ui.preview

import android.content.Context
import android.content.SharedPreferences
import androidx.webkit.ProfileStore
import kotlinx.coroutines.launch

/**
 * The app's [ProfileBook] on the device: androidx.webkit's [ProfileStore], and the names to delete at the next start
 * kept in the app's own preferences. Nothing here touches WebView until a profile is first needed in the process, so
 * the app's start does not load it ([init] only keeps the context). Main thread only.
 */
object WebProfiles {
    private var preferences: SharedPreferences? = null

    /** Keeps the application context for the list of names to delete; cheap, called when the app starts. */
    fun init(context: Context) {
        preferences = context.applicationContext.getSharedPreferences("web_profiles", Context.MODE_PRIVATE)
    }

    private object Device : ProfileBook.Store {
        override fun names(): List<String> = ProfileStore.getInstance().allProfileNames
        override fun create(name: String) { ProfileStore.getInstance().getOrCreateProfile(name) }
        override fun delete(name: String) { ProfileStore.getInstance().deleteProfile(name) }
        override fun clear(name: String) {
            val profile = ProfileStore.getInstance().getProfile(name) ?: return
            profile.cookieManager.removeAllCookies(null)
            profile.cookieManager.flush()
            profile.webStorage.deleteAllData()
            profile.geolocationPermissions.clearAll()
        }
    }

    private object Saved : ProfileBook.Pending {
        override fun read(): Set<String> = preferences?.getStringSet(KEY, emptySet())?.toSet().orEmpty()
        // Written before returning: a process killed right after a chat's deletion still deletes its profile next time.
        override fun write(names: Set<String>) { preferences?.edit()?.putStringSet(KEY, names)?.commit() }
    }

    private const val KEY = "delete_at_next_start"

    /** The book, or null where this WebView has no profiles. */
    /**
     * The profile names of the chats and saved apps that exist, read off the main thread; set once storage is ready
     * (not in safe mode, where no orphan is swept).
     */
    @Volatile var existingOwners: (suspend () -> Set<String>)? = null

    /**
     * The book, or null unless this WebView definitely has profiles (no profile is then made, and guest pages are
     * blocked or take the fallback). Made at the first profile use; orphaned chat and app profiles are swept then, once
     * their owners have been read off the main thread.
     */
    private var made: ProfileBook? = null

    /** Null while the answer is not a definite "yes"; made once it is (a failed check is asked again later). */
    val book: ProfileBook?
        get() {
            made?.let { return it }
            if (!RecordProfiles.support().usable) return null
            return ProfileBook(Device, Saved).also { made = it; sweepOrphansLater(it) }
        }

    private fun sweepOrphansLater(book: ProfileBook) {
        val owners = existingOwners ?: return
        kotlinx.coroutines.CoroutineScope(kotlinx.coroutines.Dispatchers.IO).launch {
            val existing = runCatching { owners() }.getOrNull() ?: return@launch
            android.os.Handler(android.os.Looper.getMainLooper()).post { runCatching { book.sweepOrphans(existing) } }
        }
    }
}
