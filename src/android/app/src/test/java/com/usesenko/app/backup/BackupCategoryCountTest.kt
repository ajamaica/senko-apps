package com.usesenko.app.backup

import java.io.File
import java.nio.file.Files
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The per-category counts a backup's summary shows, and how a category's stats travel in the manifest. */
class BackupCategoryCountTest {
    private val workDir: File = Files.createTempDirectory("category-count").toFile()
    private val skillsRoot = File(workDir, "skills")

    @After fun removeFolder() {
        workDir.deleteRecursively()
    }

    private fun skill(name: String, vararg files: String) {
        files.forEach { relative -> File(skillsRoot, "$name/$relative").apply { parentFile?.mkdirs(); writeText("x") } }
    }

    private fun serversFile(text: String): File = File(workDir, "servers.json").apply { writeText(text) }

    @Test fun eachSkillFolderCountsOnceWhateverItHolds() {
        skill("alpha", "SKILL.md", "scripts/run.sh", "assets/a.png", "assets/b.png")
        skill("beta", "SKILL.md", "data/1.json", "data/2.json")
        skill("gamma", "SKILL.md")
        assertEquals(3, BackupExporter.skillCount(skillsRoot))
    }

    @Test fun aSkillWithManyFilesIsStillOneSkill() {
        skill("heavy", *Array(569) { "assets/file${it + 1}.bin" })
        assertEquals(1, BackupExporter.skillCount(skillsRoot))
    }

    @Test fun looseFilesAtTheRootAreNotSkills() {
        skill("real", "SKILL.md")
        File(skillsRoot, "stray.md").writeText("x")
        assertEquals(1, BackupExporter.skillCount(skillsRoot))
    }

    @Test fun dotFoldersAndTheManagedSkillAreNotCounted() {
        skill("real", "SKILL.md")
        skill(".import-workspace", "journal.json")
        skill("typesafe-ai", "SKILL.md")
        assertEquals(1, BackupExporter.skillCount(skillsRoot))
    }

    @Test fun aMissingSkillsFolderCountsZero() {
        assertEquals(0, BackupExporter.skillCount(skillsRoot))
    }

    @Test fun mcpServersAreCountedByTheirTopLevelKeys() {
        val cases = listOf(
            """{"mcpServers":{"context7":{"url":"https://a"},"playwright":{"command":"npx"}}}""" to 2,
            """{"mcpServers":{"only":{}}}""" to 1,
            """{"mcpServers":{}}""" to 0,
            "{ not json" to 1,
            """{"somethingElse":{}}""" to 1,
        )
        for ((text, expected) in cases) {
            assertEquals(text, expected, BackupExporter.mcpServerCount(serversFile(text)))
        }
    }

    @Test fun anUnsetThinkingRuleCountIsLeftOutOfTheWire() {
        val encoded = BackupFormat.json.encodeToString(
            BackupManifest.CategoryStat.serializer(),
            BackupManifest.CategoryStat(entries = 8, bytes = 1, encrypted = false),
        )
        assertFalse(encoded.contains("thinking_rules"))
    }

    @Test fun aStatFromAnOlderManifestHasNoOptionalCounts() {
        val decoded = BackupFormat.json.decodeFromString(
            BackupManifest.CategoryStat.serializer(),
            """{"entries":569,"bytes":84400000,"encrypted":false}""",
        )
        assertEquals(569, decoded.entries)
        assertNull(decoded.files)
        assertNull(decoded.thinkingRules)
    }

    @Test fun aThinkingRuleCountTravelsUnderItsSnakeCaseName() {
        val encoded = BackupFormat.json.encodeToString(
            BackupManifest.CategoryStat.serializer(),
            BackupManifest.CategoryStat(entries = 8, bytes = 1, thinkingRules = 2),
        )
        assertTrue(encoded.contains("\"thinking_rules\":2"))
        val decoded = BackupFormat.json.decodeFromString(BackupManifest.CategoryStat.serializer(), encoded)
        assertEquals(2, decoded.thinkingRules)
        assertEquals(8, decoded.entries)
    }
}
