package com.usesenko.app.office.docs.editor

import com.usesenko.app.office.core.DocsCoreException
import com.usesenko.app.office.core.DocsCoreSession
import com.usesenko.app.office.docs.core.DocsEngine
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * The agent tool's view of a document open in the WordCraft editor (D2): D3's [DocsCoreSession] on the editor's own
 * `wd_call` session, through the canvas session's queue, so reads see what the editor shows, an edit is one
 * "Senko Edit" undo step there and the canvas redraws it. The editor owns the session: [close] does nothing.
 * [edited] runs once an edit is kept (the model takes the written file as saved and shows the banner).
 * iOS: DocsCanvasCore.swift.
 */
class DocsCanvasCore(
    private val canvas: DocsCanvasSession,
    /** Runs before an edit: the editor commits its composition and closes find (SPEC F.2). */
    private val prepare: () -> Unit = {},
    /** Runs before the file is written: the editor holds its autosave. */
    private val beforeWrite: () -> Unit = {},
    /** Refuses a write before anything runs (Ask Senko holds the document for another chat: busy); reads always go through. */
    private val canWrite: () -> DocsCoreException? = { null },
    private val edited: () -> Unit,
) : DocsCoreSession {
    /** Prepare, write and commit in one step on the editor's queue (review I-2); then the editor takes the file as saved. */
    override suspend fun applyAgentEdit(ops: ByteArray, write: (ByteArray) -> Unit): String =
        apply(write) { writing -> canvas.agentApply(ops, beforeWrite, writing) }

    /** `append` in one step on the editor's queue (review I-2). */
    override suspend fun appendAgentMarkdown(markdown: String, write: (ByteArray) -> Unit): String =
        apply(write) { writing -> canvas.agentAppend(markdown, beforeWrite, writing) }

    private suspend fun apply(write: (ByteArray) -> Unit, step: suspend ((ByteArray) -> Unit) -> String): String = withContext(Dispatchers.Main.immediate) {
        canWrite()?.let { throw it }
        prepare()
        val summary = try {
            step { docx ->
                try {
                    write(docx)
                } catch (e: Exception) {
                    throw com.usesenko.app.office.core.DocsAgentWriteException(e)
                }
            }
        } catch (e: DocsEngine.BridgeException) {
            throw DocsCoreException(e.code, e.message.orEmpty(), e.ids)
        }
        edited()
        summary
    }

    /** The canvas session lives on the main thread. */
    private suspend fun <T> onCanvas(work: suspend (DocsCanvasSession) -> T): T = withContext(Dispatchers.Main.immediate) {
        try {
            work(canvas)
        } catch (e: DocsEngine.BridgeException) {
            throw DocsCoreException(e.code, e.message.orEmpty(), e.ids)
        }
    }

    override suspend fun readBlocks(format: String, blocks: List<String>?, from: String?): String =
        onCanvas { it.queued { engine -> engine.readBlocks(format, blocks, from).text() } }

    override suspend fun outline(): String = onCanvas { it.queued { engine -> engine.outline().text() } }

    override suspend fun prepareAgentEdit(ops: ByteArray): Pair<String, ByteArray> = onCanvas {
        canWrite()?.let { refusal -> throw refusal }
        val prepared = it.agentPrepare(ops)
        prepared.summary to prepared.docx
    }

    /** The command wrote the prepared `.docx` to the file: keep the edit, and let the editor take that file as saved. */
    override suspend fun commitEdit() = onCanvas {
        it.agentCommit()
        edited()
    }

    override suspend fun cancelEdit() = onCanvas { it.agentCancel() }

    override suspend fun markdown(): String = onCanvas { it.queued { engine -> engine.markdown() } }

    override suspend fun setMarkdown(markdown: String) {
        throw DocsCoreException("unsupported", "The editor's document can't be replaced while it is open.")
    }

    override suspend fun docx(): ByteArray = onCanvas { it.queued { engine -> engine.save("docx").bytes } }

    /** WordCraft's PDF of what the editor shows (fonts shared, not copied: Senko patch 0004). */
    override suspend fun pdf(): ByteArray = onCanvas { it.queued { engine -> engine.save("pdf").bytes } }

    override fun close() {}
}
