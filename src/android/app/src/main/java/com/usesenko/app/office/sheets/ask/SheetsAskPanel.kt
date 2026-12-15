package com.usesenko.app.office.sheets.ask

import androidx.annotation.MainThread
import com.usesenko.app.office.sheets.SheetsModel
import com.usesenko.app.provider.LLMProvider
import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.editor.panel.EditorAskPanel
import java.io.File
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * Ask Senko's panel on the open spreadsheet (phase 3 plan Task 10; the iOS twin is SheetsDocumentModel's askHost and
 * askSession): the spreadsheet's [SheetsEditorHost] and the chat session the shared panel shows. SheetsActivity owns one
 * per screen; SheetsScreen hosts the panel while [isOpen]. The lifecycle (close, drop, Done, backgrounding, the bounded
 * letting go) is [EditorAskPanel]'s, shared with Slides; this adds the spreadsheet: the host is made once its stable id
 * ([SheetsDocumentId], extended attributes) has been read off the main thread by [documentId]. Main thread.
 */
@MainThread
class SheetsAskPanel(
    scope: CoroutineScope,
    stopBoundMs: Long = 10_000,
    /** The spreadsheet's stable id; reads (and may write) the file's attributes, so it runs off the main thread. */
    private val documentId: suspend (File) -> String = { file -> withContext(Dispatchers.IO) { SheetsDocumentId.id(file) } },
) : EditorAskPanel<SheetsEditorHost>(scope, stopBoundMs) {
    /**
     * Tests (the DEBUG `sheetsAskFake` extra): the chat model the panel's chat runs on instead of the user's
     * ([com.usesenko.app.ui.editor.host.ScriptedEditorChatProvider] over the script).
     */
    var scriptedProvider: LLMProvider? = null

    /** The host is being made (its id read) for this open; a close or drop in between cancels it. */
    private var making: Job? = null
    /** The chip the open being made asked for. */
    private var makingChip = false

    override fun cancelPending() {
        making?.cancel()
    }

    /**
     * Shows the panel on [model]: the host and session it already has for it, else new ones from [make] once the
     * spreadsheet's id is read. The chip follows [withSelection] unless a message is running, whose note keeps the chip it
     * was sent with. False when the spreadsheet isn't open (nothing opens).
     */
    fun open(model: SheetsModel, withSelection: Boolean, make: (SheetsModel, String) -> SheetsEditorHost): Boolean {
        if (!model.canAsk) return false
        if (reopen(withSelection) { it.model === model }) return true
        makingChip = withSelection
        if (making != null) return true
        if (host != null) drop()
        making = scope.launch {
            try {
                val id = documentId(model.file)
                if (!model.canAsk) return@launch
                adopt(make(model, id), makingChip)
            } finally {
                making = null
            }
        }
        return true
    }

    /** The chat is ready: with [scriptedProvider] set, it runs on the script and asks for no title. */
    fun prepareChat(vm: ChatViewModel) {
        val provider = scriptedProvider ?: return
        vm.providerOverride = { provider }
        vm.titleGenerationAttempts = vm.TITLE_MAX_ATTEMPTS
    }
}
