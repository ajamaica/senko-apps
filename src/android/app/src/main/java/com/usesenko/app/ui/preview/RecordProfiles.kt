package com.usesenko.app.ui.preview

import androidx.webkit.WebViewFeature
import com.usesenko.app.logging.AppLogger

/**
 * The private WebView profiles a guest record's web page opens in ([com.usesenko.app.terminal.RecordWebOpen]): a fresh
 * one per preview ([ProfileBook.acquire]), with none of the default profile's cookies or storage (the in-app
 * browser's). When the preview closes it is emptied of what can be cleared in place (cookies, web storage, geolocation
 * permissions, its HTTP cache) and retired: never used again, deleted by the next process before anything loads it.
 * At most [ProfileBook.RECORD_CAP] per process; past that, records wait as chips. Main thread only.
 */
object RecordProfiles {
    const val PREFIX = ProfileBook.RECORD_PREFIX

    private val answer = ProfileSupport.Once { WebViewFeature.isFeatureSupported(WebViewFeature.MULTI_PROFILE) }

    /** The process's one answer to whether this WebView has profiles ([ProfileSupport]). */
    fun support(): ProfileSupport = answer.get()

    /**
     * False only when this WebView definitely has no profiles (guest pages then take the fallback). A failed check is
     * true here: the profile way is taken, no profile can be made ([WebProfiles.book] is null), and the page is blocked.
     */
    fun supported(): Boolean = !support().takesFallback

    /** Whether this process may still make a record profile ([ProfileBook.recordRoom]); past the cap records wait as chips. */
    fun hasRoom(): Boolean = runCatching { (WebProfiles.book?.recordRoom() ?: 0) > 0 }.getOrDefault(false)

    /** A fresh, empty profile's name; null when profiles are not supported, the cap is reached, or one cannot be made. */
    fun create(): String? = runCatching { WebProfiles.book?.acquire() }
        .onFailure { AppLogger.warning("RecordProfiles", "private profile not made: ${it.javaClass.simpleName}") }.getOrNull()

    /** The shared overflow profile ([ProfileBook.overflow]); null when none can be had. */
    fun overflow(): String? = runCatching { WebProfiles.book?.overflow() }
        .onFailure { AppLogger.warning("RecordProfiles", "overflow profile not made: ${it.javaClass.simpleName}") }.getOrNull()

    /** The preview closed: its profile is emptied and retired (deleted at the next start, never reused). */
    fun delete(name: String) {
        runCatching { WebProfiles.book?.release(name) }
    }
}
