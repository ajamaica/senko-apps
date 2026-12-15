package com.usesenko.app.office.docs.core

import com.usesenko.app.office.core.DocsCoreException
import com.usesenko.app.office.core.DocsCoreSession

/**
 * The agent tool's view of one WordCraft document ([DocsCoreSession], office/core/DocsCommand.kt):
 * a [DocsEngine] and its current revision. `DocsEnvironment.openCore` is [DocsEngineCore.open].
 * iOS: DocsEngineCore.swift. Not thread-safe: the command layer uses one session from one coroutine.
 */
class DocsEngineCore private constructor(private val engine: DocsEngine) : DocsCoreSession {
    /** The session's revision: 1 after opening, then what each write returns. */
    private var revision = 1L

    override suspend fun readBlocks(format: String, blocks: List<String>?, from: String?): String = mapped { engine.readBlocks(format, blocks, from).text() }

    override suspend fun outline(): String = mapped { engine.outline().text() }

    override suspend fun prepareAgentEdit(ops: ByteArray): Pair<String, ByteArray> = mapped {
        val prepared = engine.prepareAgentEdit(ops, revision)
        prepared.summary to prepared.docx
    }

    override suspend fun commitEdit() {
        revision = mapped { engine.commitEdit(revision).revision }
    }

    override suspend fun cancelEdit() {
        runCatching { engine.cancelEdit() }
    }

    override suspend fun markdown(): String = mapped { engine.markdown() }

    override suspend fun setMarkdown(markdown: String) {
        revision = mapped { engine.setMarkdown(markdown, revision).revision }
    }

    override suspend fun docx(): ByteArray = mapped { engine.save("docx").bytes }

    /** WordCraft's PDF, with the fonts its scripts need fed first (as the editor feeds them on open). */
    override suspend fun pdf(): ByteArray {
        runCatching { engine.feedMissingFonts() }
        return mapped { engine.save("pdf").bytes }
    }

    override fun close() = engine.close()

    companion object {
        /** Opens file bytes in the core; [name]'s extension picks the format. */
        suspend fun open(name: String, file: ByteArray): DocsCoreSession = DocsEngineCore(mapped { DocsEngine.open(name, file) })

        /** The bridge's error as the command layer's. */
        private suspend fun <T> mapped(work: suspend () -> T): T = try {
            work()
        } catch (e: DocsEngine.BridgeException) {
            throw DocsCoreException(e.code, e.message.orEmpty(), e.ids)
        }
    }
}
