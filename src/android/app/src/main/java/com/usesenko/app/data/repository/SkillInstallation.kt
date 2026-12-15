package com.usesenko.app.data.repository

import com.usesenko.app.data.repository.SkillRepository.ImportSource
import com.usesenko.app.data.repository.SkillRepository.Skill

/** Installation policy for packaged skills, with document recovery independent of metadata upgrades. */
internal class SkillInstallation(
    private val snapshot: () -> List<Skill>,
    private val publish: (List<Skill>) -> Unit,
    private val mutations: SkillMutations,
    private val documentExists: (String) -> Boolean,
    private val writeDocument: (Skill) -> Unit,
    private val execute: (String, Array<Any>) -> Unit,
    private val clock: () -> Long = System::currentTimeMillis,
    private val info: (String) -> Unit = {},
) {
    fun bundled(id: String, version: String, content: String) {
        val current = snapshot().firstOrNull { it.id == id }
        // Keep the established string-version comparison, including newer local versions.
        if (current != null && current.version >= version) {
            restoreDocument(current) { SkillDocumentCodec.decode(content)?.body }
            return
        }
        val document = SkillDocumentCodec.decode(content) ?: return
        if (current == null) {
            mutations.add(document.name, document.description, document.body, version, ImportSource.BUNDLED, null)
            info("Installed bundled skill: $id (v$version)")
            return
        }
        val upgraded = current.copy(description = document.description, version = version,
            body = document.body, updatedAt = clock())
        execute("UPDATE skills SET description=?, version=?, updated_at=? WHERE id=?",
            arrayOf(upgraded.description, version, upgraded.updatedAt, id))
        writeDocument(upgraded)
        publish(snapshot().map { if (it.id == id) upgraded else it })
        info("Upgraded bundled skill: $id → v$version")
    }

    fun managed(loadAsset: () -> String) {
        val content = runCatching(loadAsset).getOrNull() ?: return
        val document = SkillDocumentCodec.decode(content) ?: return
        val id = SkillMutations.idForName(document.name)
        if (!SkillRepository.isSenkoManaged(id)) return
        val current = snapshot().firstOrNull { it.id == id }
        val unchanged = current != null && current.importSource == ImportSource.BUNDLED &&
            current.body == document.body && current.version == document.version && current.description == document.description
        if (unchanged) restoreDocument(current!!) { document.body }
        else mutations.importContent(content, ImportSource.BUNDLED, null)
    }

    fun removeManaged(id: String) {
        if (SkillRepository.isSenkoManaged(id) && snapshot().any { it.id == id }) mutations.delete(id)
    }

    private fun restoreDocument(current: Skill, packagedBody: () -> String?) {
        if (documentExists(current.id)) return
        // A missing disk document loads as an empty body. Recover packaged text only when needed;
        // retain known local content, metadata, timestamps and usage even for a newer local version.
        val restored = if (current.body.isEmpty()) current.copy(body = packagedBody() ?: return) else current
        writeDocument(restored)
        if (restored != current) publish(snapshot().map { if (it.id == current.id) restored else it })
        info("Restored missing skill document: ${current.id}")
    }
}
