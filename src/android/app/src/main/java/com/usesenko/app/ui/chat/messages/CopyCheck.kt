package com.usesenko.app.ui.chat.messages

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** The check mark on a copy button: each tap restarts the wait, so an older tap can't clear it early. */
internal class CopyCheck(private val showMs: Long) {
    var shown by mutableStateOf(false)
        private set

    private var clearing: Job? = null

    fun copied(scope: CoroutineScope) {
        clearing?.cancel()
        shown = true
        clearing = scope.launch {
            delay(showMs)
            shown = false
        }
    }
}
