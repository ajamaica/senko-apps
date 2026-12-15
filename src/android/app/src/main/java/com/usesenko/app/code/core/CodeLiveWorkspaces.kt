package com.usesenko.app.code.core

/**
 * The projects a workspace has open, one workspace per project: a second [claim] (a double tap that started two
 * activities, a second window) is refused, so two workspaces never share one project's buffers and state file. A
 * workspace claims in its load and releases at the end of its close. Main thread only. iOS twin: CodeLiveWorkspaces in
 * Code/UI/CodeProjectClosings.swift.
 */
object CodeLiveWorkspaces {
    private val live = HashSet<CodeProjectId>()

    /** True when [id] was free and is now this caller's. */
    fun claim(id: CodeProjectId): Boolean = live.add(id)

    fun release(id: CodeProjectId) {
        live.remove(id)
    }

    fun isLive(id: CodeProjectId): Boolean = id in live
}
