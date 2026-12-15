package com.usesenko.app.ui.settings

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.usesenko.app.data.MountedFoldersStore
import com.usesenko.app.data.normalizedMountName
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch

internal class AddFolderDraft(val uri: String, initialName: String) {
    var name by mutableStateOf(initialName)
    var allowWrite by mutableStateOf(true)
    var busy by mutableStateOf(false)
        private set
    var error by mutableStateOf<String?>(null)
        private set

    fun connect(
        scope: CoroutineScope,
        failureMessage: String,
        add: suspend () -> MountedFoldersStore.Entry?,
        onConnected: () -> Unit,
        refusal: () -> String? = { null },
    ) {
        if (busy) return
        busy = true
        error = null
        scope.launch {
            try {
                // A refusal the store can name (the folder is already connected) gets its own message.
                if (add() != null) onConnected() else error = refusal() ?: failureMessage
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                error = failureMessage
            } finally {
                busy = false
            }
        }
    }
}

internal fun isValidMountName(raw: String): Boolean = normalizedMountName(raw) != null

/** A failed rename must not apply a separate permission edit or dismiss the draft. */
internal suspend fun saveFolderDraft(
    entry: MountedFoldersStore.Entry,
    name: String,
    allowWrite: Boolean,
    rename: suspend (String, String) -> Boolean,
    setWrite: suspend (String, Boolean) -> Boolean,
): Boolean {
    val normalized = normalizedMountName(name) ?: return false
    if (normalized != entry.name && !rename(entry.id, normalized)) return false
    if (allowWrite != entry.userAllowWrite) setWrite(entry.id, allowWrite)
    return true
}
