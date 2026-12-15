package com.usesenko.app.code.ui

import com.usesenko.app.code.core.CodeProjectId
import kotlinx.coroutines.CompletableDeferred

/**
 * Workspace closes in flight, per project. [CodeWorkspaceModel.close] registers before its first suspension and `load`
 * waits for none of the same project, so a new workspace never opens a project an old one is still saving and closing.
 * Main thread only. iOS twin: CodeProjectClosings in Code/UI/CodeProjectClosings.swift.
 */
internal object CodeProjectClosings {
    private val running = HashMap<CodeProjectId, MutableList<CompletableDeferred<Unit>>>()

    fun begin(id: CodeProjectId): CompletableDeferred<Unit> = CompletableDeferred<Unit>().also { running.getOrPut(id) { mutableListOf() } += it }

    fun end(id: CodeProjectId, closing: CompletableDeferred<Unit>) {
        closing.complete(Unit)
        running[id]?.let { list -> list -= closing; if (list.isEmpty()) running -= id }
    }

    suspend fun awaitNone(id: CodeProjectId) {
        while (true) {
            val pending = running[id]?.toList().orEmpty()
            if (pending.isEmpty()) return
            pending.forEach { it.await() }
        }
    }
}
