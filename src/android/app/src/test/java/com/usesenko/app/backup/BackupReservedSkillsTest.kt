package com.usesenko.app.backup

import com.usesenko.app.data.repository.SkillRepository
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** A backup never writes into a bundled or managed skill's folder: those are the app's, and always on in managed sessions. */
class BackupReservedSkillsTest {
    private val target = File("/made-up/skills")

    @Test fun aReservedSkillsFilesAreNotRestored() {
        for (id in SkillRepository.SENKO_MANAGED_IDS + SkillRepository.BUNDLED_IDS) {
            assertNull(id, BackupImporter.restoredDestination(BackupCategory.SKILLS, target, "skills/$id/SKILL.md"))
            assertNull(id, BackupImporter.restoredDestination(BackupCategory.SKILLS, target, "skills/$id/scripts/run.py"))
            assertNull(id, BackupImporter.restoredDestination(BackupCategory.SKILLS, target, "skills/${id.uppercase()}/SKILL.md"))
        }
    }

    @Test fun aUsersOwnSkillIsStillRestored() {
        assertEquals(File(target, "made-up-skill/SKILL.md"), BackupImporter.restoredDestination(BackupCategory.SKILLS, target, "skills/made-up-skill/SKILL.md"))
        assertEquals(File(target, "skill-creator-notes/SKILL.md"), BackupImporter.restoredDestination(BackupCategory.SKILLS, target, "skills/skill-creator-notes/SKILL.md"))
    }
}
