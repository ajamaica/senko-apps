package com.usesenko.app.ui.sessions

import com.usesenko.app.data.repository.ChatRepository
import com.usesenko.app.data.SessionForkManager
import java.io.File

/** The duplicate action shared by both history UIs. */
internal suspend fun duplicateHistorySession(repository: ChatRepository, id: String, filesDir: File): String? {
    return SessionForkManager(repository, filesDir = filesDir).duplicateSession(id)
}
