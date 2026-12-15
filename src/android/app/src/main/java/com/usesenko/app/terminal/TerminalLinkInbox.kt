package com.usesenko.app.terminal

import android.net.Uri
import java.util.Locale
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** Shared pending link and terminal visibility observed by chat and terminal UI. */
object SenkoOpenUrlBroker {
    private val incoming = MutableStateFlow<Uri?>(null)
    private val showingTerminal = MutableStateFlow(false)

    val pendingUrl: StateFlow<Uri?> = incoming.asStateFlow()
    val terminalVisible: StateFlow<Boolean> = showingTerminal.asStateFlow()
    val toolSheetVisible: StateFlow<Boolean> = MutableStateFlow(false).asStateFlow()

    private fun offer(uri: Uri) {
        incoming.value = uri
    }

    /** At most one web record every ten seconds goes on ([RecordWebOpen.Limiter]); tests swap in their own clock. */
    @androidx.annotation.VisibleForTesting
    @Volatile internal var webLimiter = RecordWebOpen.Limiter()

    /**
     * A `senko-open` record's payload, printed by a guest process: offered only when
     * [SenkoOpenRecord.check] accepts it (a web page or a chat resource). [sessionId] is the chat
     * whose run printed it, when a chat's run did. A refusal is logged by its kind and the
     * payload's length, never its text. A record past the limit ([webLimiter]: one every ten seconds, web and file
     * records alike) is dropped,
     * not queued, and logged by count only. How an accepted web record opens is [RecordWebOpen]'s.
     * Returns the refusal, if the record was refused, so the command's output can say so
     * ([SenkoOpenRecord.refusalLine]); a refused host also shows a note in its own chat ([refusalNotes]).
     */
    fun offer(uriString: String, sessionId: String? = null): SenkoOpenRecord.Verdict.Refused? {
        // The same record from the same run again (a long command's live line, then its final output): opened once.
        if (webLimiter.isRepeat(uriString, sessionId)) return null
        val url = when (val verdict = SenkoOpenRecord.check(uriString)) {
            is SenkoOpenRecord.Verdict.Web -> {
                val limiter = webLimiter
                if (!limiter.admit()) { dropped(limiter.droppedInWindow); return null }
                verdict.url
            }
            // A file record can open a page the guest wrote: it counts against the same limit.
            is SenkoOpenRecord.Verdict.Resource -> {
                val limiter = webLimiter
                if (!limiter.admit()) { dropped(limiter.droppedInWindow); return null }
                verdict.url
            }
            is SenkoOpenRecord.Verdict.Refused -> { refused(verdict, uriString, sessionId); return verdict }
        }
        webLimiter.accepted(uriString, sessionId)
        record.value = Record(url, sessionId)
        val parsed = Uri.parse(url) ?: return null
        if (isSupportedScheme(parsed.scheme)) offer(parsed)
        return null
    }

    /** The key of refusals from the terminal and the debug runner (records without a chat). */
    const val TERMINAL_KEY = "terminal"

    private val notes = MutableStateFlow<Map<String, RecordWebOpen.HostProblem>>(emptyMap())

    /**
     * Records refused for their host, not yet acknowledged, by the chat whose run printed them ([TERMINAL_KEY] for the
     * terminal): that chat shows the note whenever it is open, and no other chat does.
     */
    val refusalNotes: StateFlow<Map<String, RecordWebOpen.HostProblem>> = notes.asStateFlow()

    /** The user closed [key]'s note. */
    fun acknowledgeRefusal(key: String) { notes.value = notes.value - key }

    private fun dropped(count: Int) {
        runCatching { android.util.Log.i("SenkoOpenUrlBroker", "record dropped by the limit count=$count") }
    }

    private fun refused(verdict: SenkoOpenRecord.Verdict.Refused, uriString: String, sessionId: String?) {
        if (verdict.why == SenkoOpenRecord.Refusal.HOST) {
            notes.value = notes.value + ((sessionId ?: TERMINAL_KEY) to (verdict.problem ?: RecordWebOpen.HostProblem.OTHER))
        }
        val length = uriString.length
        runCatching { android.util.Log.w("SenkoOpenUrlBroker", "record refused kind=${verdict.why} len=$length") }
    }

    /**
     * A record waiting to be opened, with what it is: its address and the chat whose run printed
     * it (null for the terminal and the debug runner). Whatever opens it takes both from here, so
     * nothing is looked up again by address.
     */
    data class Record(val url: String, val sessionId: String?)
    private val record = MutableStateFlow<Record?>(null)
    val pendingRecord: StateFlow<Record?> = record.asStateFlow()

    fun consume() {
        record.value = null
        incoming.value = null
    }

    fun setTerminalVisible(visible: Boolean) {
        showingTerminal.value = visible
    }

    fun isSupportedScheme(scheme: String?): Boolean = schemeKind(scheme) != 0

    fun isWebScheme(scheme: String?): Boolean = schemeKind(scheme) == 1

    private fun schemeKind(scheme: String?): Int = when (scheme?.lowercase(Locale.ROOT)) {
        "http", "https", "about" -> 1
        "senko" -> 2
        else -> 0
    }
}
