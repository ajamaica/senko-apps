package com.usesenko.app.data.repository

import com.usesenko.app.data.db.WebAppShortcutDao
import com.usesenko.app.data.db.WebAppShortcutEntity
import java.util.UUID

class WebAppShortcutRepository(private val dao: WebAppShortcutDao) {
    suspend fun create(htmlPath: String, pathScope: String, scopeContext: String?, title: String, iconRef: String, iconCachePath: String?, sourceSessionId: String?): WebAppShortcutEntity {
        val shortcut = WebAppShortcutEntity(
            id = UUID.randomUUID().toString(), htmlPath = htmlPath, pathScope = pathScope,
            scopeContext = scopeContext, title = title, iconRef = iconRef,
            iconCachePath = iconCachePath, createdAt = System.currentTimeMillis(), sourceSessionId = sourceSessionId,
        )
        dao.insert(shortcut)
        return shortcut
    }
    suspend fun get(id: String): WebAppShortcutEntity? = dao.getById(id)
    suspend fun list(): List<WebAppShortcutEntity> = dao.getAll()
    suspend fun delete(id: String) {
        dao.deleteById(id)
        // Its WebView profile (the app's cookies and storage) goes with it.
        com.usesenko.app.ui.preview.PageProfiles.onAppDeleted(id)
    }
}
