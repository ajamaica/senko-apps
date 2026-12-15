package com.usesenko.app.backup

import java.io.File
import java.nio.file.Files
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

/**
 * A skill import's workspace (`skills/.import-…`: a journal and copies of old files) never travels in a backup,
 * and one that arrives in a package is never restored, so no start replays a journal from another moment.
 * Made-up files in a temporary folder.
 */
class BackupSkillWorkspacesTest {
    private val tmp = Files.createTempDirectory("made-up-skills-backup").toFile()
    @After fun tearDown() { tmp.deleteRecursively() }

    @Test fun theSkillsBackupLeavesOutImportWorkspacesAndManagedSkills() {
        val skills = File(tmp, "skills")
        File(skills, "mine/SKILL.md").apply { parentFile!!.mkdirs(); writeText("made-up skill") }
        File(skills, ".import-made-up/journal").apply { parentFile!!.mkdirs(); writeText("skill\tmine\n") }
        File(skills, ".import-made-up/old-0").writeText("made-up old copy")
        File(skills, "typesafe-ai/SKILL.md").apply { parentFile!!.mkdirs(); writeText("managed") }
        val staging = File(tmp, "staging").apply { mkdirs() }
        val index = File(staging, "files.index.jsonl")
        BackupFileIndexWriter(index).use { writer ->
            BackupExporter.exportSkills(BackupFileTreeExporter(BackupBlobStore(staging, null), writer), skills)
        }
        val paths = index.readLines().filter { it.isNotBlank() }
            .map { BackupFormat.json.decodeFromString(BackupFileIndexEntry.serializer(), it).path }
        assertEquals(listOf("skills/mine/SKILL.md"), paths)
        assertEquals(1, BackupExporter.skillCount(skills))
    }

    @Test fun aRestoreNeverWritesAnImportWorkspace() {
        val target = File(tmp, "senko-global/skills")
        assertNull(BackupImporter.restoredDestination(BackupCategory.SKILLS, target, "skills/.import-made-up/journal"))
        assertNull(BackupImporter.restoredDestination(BackupCategory.SKILLS, target, "skills/.import-made-up/old-0"))
        assertNull(BackupImporter.restoredDestination(BackupCategory.SKILLS, target, "skills/.hidden"))
        assertEquals(File(target, "mine/SKILL.md"), BackupImporter.restoredDestination(BackupCategory.SKILLS, target, "skills/mine/SKILL.md"))
        // A hidden file inside a skill is the skill's own and still comes back.
        assertNotNull(BackupImporter.restoredDestination(BackupCategory.SKILLS, target, "skills/mine/.config"))
        // The other categories read as before.
        assertEquals(File(target, "a/b"), BackupImporter.restoredDestination(BackupCategory.CHATS, target, "chats/a/b"))
        assertNull(BackupImporter.restoredDestination(BackupCategory.CHATS, target, "chats/a"))
    }
}
