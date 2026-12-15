package com.usesenko.app.data.repository

import com.usesenko.app.data.repository.SkillRepository.ParsedSkill

/** A database row's editable metadata and the narrow repair policy for old or incomplete imports. */
internal data class SkillMetadata(val name: String, val description: String, val version: String) {
    /** Null means no write. The document is loaded only when name or description needs repair. */
    fun repair(loadDocument: () -> ParsedSkill?): SkillMetadata? {
        val repairName = name.isBlank()
        val repairDescription = description.isBlank() || description in setOf("|", ">")
        if (!repairName && !repairDescription) return null
        val document = loadDocument() ?: return null
        val newName = document.name.takeIf { repairName && it.isNotBlank() }
        val newDescription = document.description.takeIf { repairDescription && it.isNotBlank() }
        val newVersion = document.version.takeIf { version.isBlank() }
        if (newName == null && newDescription == null && newVersion == null) return null
        // A replacement can equal the stored value (for example a blank version); retain the write decision.
        return SkillMetadata(newName ?: name, newDescription ?: description, newVersion ?: version)
    }
}
