package com.usesenko.app.code.core

import android.util.Log
import androidx.compose.runtime.snapshotFlow
import kotlin.coroutines.cancellation.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.FlowPreview
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.debounce
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/** The workspace's pane widths and whether Files is hidden (wide layout), kept with the project's state. */
data class CodePanes(
    /** Dragged widths in dp; null: the layout's defaults. */
    val files: Double? = null,
    val senko: Double? = null,
    val filesHidden: Boolean = false,
)

/**
 * Writes a workspace's state (tabs, cursors, scroll lines, tab recency, the phone tab, pane widths, expanded folders,
 * recent files) to the project's app data: [delayMillis] after the last change, and at once on [flush] (ON_STOP,
 * closing). It watches [snapshot] itself ([snapshotFlow] over the model's Compose state), so every change the snapshot
 * reads is saved without the model calling in. Nothing is written before [start] (the saved tabs are back): an empty,
 * half-loaded workspace never overwrites the saved state. Main thread; [scope] is the workspace's. iOS twin:
 * Code/Core/CodeStateSaver.swift.
 */
class CodeStateSaver(
    private val scope: CoroutineScope,
    private val delayMillis: Long = 500,
    private val snapshot: () -> CodeProjectState,
    private val write: suspend (CodeProjectState) -> Unit,
) {
    var started = false
        private set
    private var stopped = false
    /** What was last written (or loaded): an unchanged snapshot isn't written again. */
    private var last: CodeProjectState? = null
    private var watching: Job? = null
    /** One write at a time, each from a snapshot taken once the previous one is done, so the newest lands last. */
    private val writes = Mutex()

    /** The saved state is restored: from now on every change is written. */
    @OptIn(FlowPreview::class)
    fun start(saved: CodeProjectState) {
        if (started || stopped) return
        started = true
        last = saved
        watching = scope.launch { snapshotFlow { snapshot() }.debounce(delayMillis).collect { flush() } }
    }

    /**
     * Writes now, if anything changed since the last successful write. Writes never overlap: a flush waits for one in
     * flight and then snapshots, so the newest state always lands last. A failed write leaves [last] alone, so the next
     * change or flush writes again.
     */
    suspend fun flush() {
        if (!started) return
        writes.withLock { writeIfChanged(snapshot()) }
    }

    /** The last write, then nothing more (the workspace closed). */
    suspend fun stop() {
        flush()
        stopped = true
        watching?.cancel()
    }

    private suspend fun writeIfChanged(state: CodeProjectState) {
        if (stopped || state == last) return
        try {
            write(state)
            last = state
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (failure: Exception) {
            // Kept unsaved: the next change or flush tries again.
            Log.w(TAG, "state not saved: ${failure.javaClass.simpleName}")
        }
    }

    companion object {
        private const val TAG = "CodeState"
        const val PANE_FILES = "files"
        const val PANE_SENKO = "senko"

        /** The state to write for these tabs and panes. */
        fun snapshot(tabs: List<CodeTab>, active: Int?, phoneTab: CodePhoneTab, senkoOpen: Boolean, panes: CodePanes, expanded: List<String>,
                     recentFiles: List<String>): CodeProjectState = CodeProjectState(
            tabs = tabs.map { CodeTabState(it.path, it.selections, it.scrollLine, it.lastUsed) },
            activeTab = active,
            expandedFolders = expanded.sorted(),
            paneWidths = buildMap {
                panes.files?.let { put(PANE_FILES, it) }
                panes.senko?.let { put(PANE_SENKO, it) }
            },
            recentFiles = recentFiles,
            phoneTab = phoneTab.name.lowercase(),
            filesHidden = panes.filesHidden,
            senkoOpen = senkoOpen,
        )

        /** The panes a saved state had. */
        fun panes(state: CodeProjectState) = CodePanes(state.paneWidths[PANE_FILES], state.paneWidths[PANE_SENKO], state.filesHidden)

        /** The mode a saved state had: the editor for a new project, and for an earlier build's state left on the Senko tab. */
        fun phoneTab(state: CodeProjectState): CodePhoneTab = saved(state).takeIf { it != CodePhoneTab.SENKO } ?: CodePhoneTab.CODE

        /** Whether a saved state had Senko's panel open; a new project opens on it. */
        fun senkoOpen(state: CodeProjectState): Boolean = state.senkoOpen ?: (saved(state) == CodePhoneTab.SENKO)

        private fun saved(state: CodeProjectState): CodePhoneTab =
            CodePhoneTab.entries.firstOrNull { it.name.lowercase() == state.phoneTab } ?: CodePhoneTab.SENKO
    }
}
