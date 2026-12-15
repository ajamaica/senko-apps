package com.usesenko.app.office.docs.ask

import androidx.annotation.MainThread
import com.usesenko.app.office.editor.OfficeEditorModel
import com.usesenko.app.provider.LLMProvider
import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.editor.host.ScriptedEditorChatProvider
import com.usesenko.app.ui.editor.host.ScriptedEditorTurns
import com.usesenko.app.ui.editor.panel.EditorAskPanel
import org.json.JSONObject
import java.io.File
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * Ask Senko's panel on the open Word document (phase 5 plan; the iOS twin is DocsAskLaunch and OfficeEditorView's panel):
 * the document's [DocsEditorHost] and the chat session the shared panel shows. OfficeEditorActivity owns one per screen;
 * OfficeEditorScreen shows the panel while [isOpen]. The lifecycle (close, drop, Done, backgrounding, the bounded letting
 * go) is [EditorAskPanel]'s, shared with Slides, Sheets and Photos; this adds the document: the host is made once its
 * stable id ([DocsDocumentId], extended attributes) has been read off the main thread by [documentId]. Main thread.
 */
@MainThread
class DocsAskPanel(
    scope: CoroutineScope,
    stopBoundMs: Long = 10_000,
    /** The document's stable id; reads (and may write) the file's attributes, so it runs off the main thread. */
    private val documentId: suspend (File) -> String = { file -> withContext(Dispatchers.IO) { DocsDocumentId.id(file) } },
) : EditorAskPanel<DocsEditorHost>(scope, stopBoundMs) {
    /** Tests (the DEBUG `docsAskFake` extra): the chat model the panel's chat runs on instead of the user's. */
    var scriptedProvider: LLMProvider? = null

    /** The host is being made (its id read) for this open; a close or drop in between cancels it. */
    private var making: Job? = null
    /** The chip the open being made asked for. */
    private var makingChip = false
    /** The editor the current host was made for. */
    private var madeFor: OfficeEditorModel? = null

    override fun cancelPending() {
        making?.cancel()
    }

    /**
     * Shows the panel on [model]'s document: the host and session it already has for it, else a new host from [make] once
     * the document's id is read. The chip follows [withSelection] unless a message is running, whose note keeps the chip it
     * was sent with. False when the document isn't open (nothing opens).
     */
    fun open(
        model: OfficeEditorModel,
        withSelection: Boolean,
        make: (OfficeEditorModel, String) -> DocsEditorHost? = { m, id -> DocsEditorHost.forOpenDocument(m, scope, id) },
    ): Boolean {
        if (model.isClosed || model.wordcraft?.isOpen != true) return false
        if (reopen(withSelection) { madeFor === model }) return true
        makingChip = withSelection
        if (making != null) return true
        if (host != null) drop()
        making = scope.launch {
            try {
                val id = documentId(model.session.target)
                val made = make(model, id) ?: return@launch
                madeFor = model
                adopt(made, makingChip)
                // The chat's `senko-docs` writes to this document come through the host only from this panel's chat.
                val chat = session
                made.chatSessionID = { chat?.vm?.value?.currentSessionId }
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

    companion object {
        /**
         * The DEBUG `docsAskFake` extra's chat model: `YES` runs [scriptedTurns], anything else is a
         * [ScriptedEditorTurns.parse] script (calls without a name are `senko_docs_edit`). Null for a script that doesn't parse.
         */
        fun scriptedProvider(script: String): LLMProvider? {
            val turns = if (script == "YES") scriptedTurns()
            else runCatching { ScriptedEditorTurns.parse(script, delayMs = 60, defaultName = DocsAsk.TOOL_NAME) }.getOrNull() ?: return null
            return ScriptedEditorChatProvider(turns, "Docs")
        }

        /**
         * The built-in script (iOS twin: ScriptedEditorTurns.docs): Senko reads the outline, adds "Next steps from Senko"
         * after the last block, then answers in about 27 words, slowly enough (about 7 s) for a test or a screenshot to
         * catch Senko holding the document.
         */
        fun scriptedTurns(): ScriptedEditorTurns = ScriptedEditorTurns(
            listOf(
                ScriptedEditorTurns.Turn("Reading the document first. ", JSONObject().put("action", "outline")),
                ScriptedEditorTurns.Turn("Adding the next steps at the end. ",
                    JSONObject().put("action", "append").put("markdown", "## Next steps from Senko\n\n- Share the notes\n- Book the follow-up")),
                ScriptedEditorTurns.Turn(
                    "I added a Next steps section at the end of the document with two items: share the notes and book the " +
                        "follow-up. Undo takes the whole change back in one step.",
                ),
            ),
            delayMs = 250, defaultName = DocsAsk.TOOL_NAME,
        )
    }
}
