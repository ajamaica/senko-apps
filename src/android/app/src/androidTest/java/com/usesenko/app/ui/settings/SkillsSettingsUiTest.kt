package com.usesenko.app.ui.settings

import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.core.app.ApplicationProvider
import com.usesenko.app.data.repository.SkillRepository
import com.usesenko.app.R
import com.usesenko.app.ui.theme.SenkoTheme
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import java.io.File
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.util.UUID
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream
import org.json.JSONObject
import org.json.JSONArray

class SkillsSettingsUiTest {
    @get:Rule val compose = createComposeRule()
    private val context = ApplicationProvider.getApplicationContext<Context>()
    private val repository = SkillRepository(context)
    private val owned = mutableListOf<String>()
    private fun fixture(): SkillRepository.Skill {
        val name = "skills-ui-${UUID.randomUUID()}"
        val skill = checkNotNull(repository.importFromContent("---\nname: $name\ndescription: inert\n---\nNo commands."))
        owned += skill.id
        return skill
    }
    private fun file(skill: SkillRepository.Skill, path: String) =
        File(context.filesDir, "senko-global/skills/${skill.id}/$path")
    @After fun cleanUp() { owned.forEach(repository::delete) }

    @Test fun actualEditorPreservesRawFrontmatterAndStableRecordIdentity() {
        val skill = fixture()
        val raw = "---\nname: ${skill.name}\nversion: 3.2\nunknown: 'keep : this'\n---\n\nRaw body\n"
        assertTrue(repository.writeSkillFile(skill.id, "SKILL.md", raw))
        var backs = 0
        compose.setContent { SenkoTheme { SkillFileViewerScreen(skill.id, "SKILL.md", repository, { backs++ }) } }
        compose.onNodeWithText("Edit").performClick()
        compose.onNode(hasSetTextAction()).assertTextEquals(raw)
        val changed = raw.replace("Raw body", "Changed body").replace("name: ${skill.name}", "name: ${skill.name}-renamed")
        compose.onNode(hasSetTextAction()).performTextReplacement(changed)
        compose.onNodeWithText("Save").assertIsEnabled().performClick()
        compose.runOnIdle {
            assertEquals(1, backs)
            assertEquals(changed, repository.readSkillFile(skill.id, "SKILL.md"))
            assertEquals("${skill.name}-renamed", repository.skills.value.single { it.id == skill.id }.name)
            assertEquals(1, repository.skills.value.count { it.id == skill.id || it.name == "${skill.name}-renamed" })
        }
    }

    @Test fun missingInitialFileDisablesEdit() {
        val skill = fixture()
        compose.setContent { SenkoTheme { SkillFileViewerScreen(skill.id, "missing.txt", repository, {}) } }
        compose.onNodeWithText("Edit").assertIsNotEnabled()
    }

    @Test fun nestedDraftSurvivesMissingDiskReadAfterMetadataRefreshAndRecreatesFile() {
        val skill = fixture()
        assertTrue(repository.writeSkillFile(skill.id, "notes/nested.txt", "Original"))
        var backs = 0
        compose.setContent { SenkoTheme { SkillFileViewerScreen(skill.id, "notes/nested.txt", repository, { backs++ }) } }
        compose.onNodeWithText("Edit").performClick()
        compose.onNode(hasSetTextAction()).performTextReplacement("Unsaved nested draft")
        compose.runOnIdle {
            assertTrue(file(skill, "notes/nested.txt").delete())
            repository.update(skill.id, name = "${skill.name}-refresh")
        }
        compose.onNode(hasSetTextAction()).assertTextEquals("Unsaved nested draft")
        compose.onNodeWithText("Save").assertIsEnabled().performClick()
        compose.runOnIdle {
            assertEquals(1, backs)
            assertEquals("Unsaved nested draft", repository.readSkillFile(skill.id, "notes/nested.txt"))
        }
    }

    @Test fun failedRealWriteKeepsEditorDraftAndDoesNotNavigateBack() {
        val skill = fixture()
        assertTrue(repository.writeSkillFile(skill.id, "notes.txt", "Original"))
        var backs = 0
        compose.setContent { SenkoTheme { SkillFileViewerScreen(skill.id, "notes.txt", repository, { backs++ }) } }
        compose.onNodeWithText("Edit").performClick()
        compose.onNode(hasSetTextAction()).performTextReplacement("Keep this draft")
        compose.runOnIdle {
            assertTrue(file(skill, "notes.txt").delete())
            assertTrue(file(skill, "notes.txt").mkdir())
        }
        compose.onNodeWithText("Save").performClick()
        compose.onNode(hasSetTextAction()).assertTextEquals("Keep this draft")
        compose.onNodeWithText("Save").assertIsEnabled()
        compose.runOnIdle { assertEquals(0, backs) }
    }

    @Test fun catalogUsesActualJSONDecoderAndRejectsMalformedAndOversizedPayloads() = runBlocking {
        for (payload in listOf("not json", """{"skills":[{"id":"../escape","name":"x","description":"","sha256":"bad"}]}""")) {
            try { SkillCatalogClient { _, _ -> payload.toByteArray() }.load(); fail("Must reject") } catch (_: Exception) {}
        }
        try { SkillCatalogClient { _, limit -> ByteArray(limit + 1) }.load(); fail("Must reject oversize") } catch (_: Exception) {}
        val rows = SkillCatalogClient { _, _ -> """{"skills":[{"id":"local-fixture","name":"Local","description":"inert","sha256":"abc"}]}""".toByteArray() }.load()
        assertEquals("local-fixture", rows.single().id)
    }

    @Test fun malformedArchiveIsRejectedByRealRepository() = runBlocking {
        val bytes = byteArrayOf(80, 75, 3, 4, 1)
        val digest = java.security.MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
        val before = repository.skills.value.map { it.id }
        try {
            SkillCatalogClient { _, _ -> bytes }.install(CatalogSkill("local-fixture", "Local", "", "", digest)) {
                repository.importFromArchive(it, replaceAllowed = true) != null
            }
            fail("Malformed archive must fail")
        } catch (_: Exception) {}
        assertEquals(before, repository.skills.value.map { it.id })
    }

    @Test fun injectedCatalogSearchInstallAndReinstallPreserveOneRecordAndNestedFiles() {
        val id = "skills-ui-${UUID.randomUUID()}"
        owned += id
        val bytes = ByteArrayOutputStream().also { output ->
            ZipOutputStream(output).use { zip ->
                val files = mapOf(
                    "$id/SKILL.md" to "---\nname: $id\ndescription: Inert catalog fixture\n---\nNo commands.".toByteArray(),
                    "$id/notes/nested.txt" to "Nested inert text".toByteArray(),
                    "$id/image.png" to android.util.Base64.decode(
                        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADUlEQVQIHWP4z8AAAAMBAQAY3Y2wAAAAAElFTkSuQmCC",
                        android.util.Base64.DEFAULT,
                    ),
                )
                files.forEach { (path, content) ->
                    zip.putNextEntry(ZipEntry(path)); zip.write(content); zip.closeEntry()
                }
            }
        }.toByteArray()
        val hash = java.security.MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
        val catalog = JSONObject().put("skills", JSONArray().put(JSONObject()
            .put("id", id).put("name", id).put("description", "Inert catalog fixture").put("sha256", hash)))
            .toString().toByteArray()
        val client = SkillCatalogClient { path, _ -> if (path.isEmpty()) catalog else bytes }
        compose.setContent { SenkoTheme { SkillCatalogContent(repository, {}, client) } }
        compose.waitUntil { compose.onAllNodesWithText(id).fetchSemanticsNodes().isNotEmpty() }
        compose.onNode(hasSetTextAction()).performTextReplacement("no-match-fixture")
        compose.onNodeWithText(context.getString(R.string.skills_browser_no_results)).assertExists()
        compose.onNode(hasSetTextAction()).performTextClearance()
        compose.onNodeWithText(id).performClick()
        compose.onNodeWithText(context.getString(R.string.skills_browser_install)).performClick()
        compose.waitUntil(10_000) { repository.skills.value.any { it.id == id } }
        compose.waitForIdle()
        compose.onNodeWithText(id).performClick()
        compose.onNodeWithText(context.getString(R.string.skills_browser_reinstall)).performClick()
        compose.waitUntil(10_000) {
            compose.onAllNodesWithText(context.getString(R.string.skills_browser_reinstall)).fetchSemanticsNodes().isEmpty()
        }
        compose.runOnIdle {
            assertEquals(1, repository.skills.value.count { it.id == id })
            assertEquals("Nested inert text", repository.readSkillFile(id, "notes/nested.txt"))
            assertTrue(File(context.filesDir, "senko-global/skills/$id/image.png").length() > 0)
        }
    }

    @Test fun absentSkillExitsOnceFromEffect() {
        var backs = 0
        val id = "missing-${UUID.randomUUID()}"
        compose.setContent { SenkoTheme { SkillFileViewerScreen(id, "SKILL.md", repository, { backs++ }) } }
        compose.runOnIdle { assertEquals(1, backs) }
    }

    @Test fun shareUriFailureNeverLaunchesAndLaunchFailureReturnsFalse() {
        val zip = File(context.cacheDir, "skills-test-${UUID.randomUUID()}.zip")
        zip.writeBytes(byteArrayOf(1))
        try {
            var launched = false
            assertFalse(shareSkillZip(context, zip, uriBuilder = { throw IOException("fixture") }, launch = { launched = true }))
            assertFalse(launched)
            assertFalse(shareSkillZip(context, zip, uriBuilder = { Uri.parse("content://fixture/skill.zip") }, launch = { throw IOException("fixture") }))
            assertTrue(zip.exists())
        } finally { zip.delete() }
    }

    @Test fun shareSuccessPreservesMimeSubjectGrantAndLifetimeAndCancellationPropagates() {
        val zip = File(context.cacheDir, "skills-test-${UUID.randomUUID()}.zip")
        zip.writeBytes(byteArrayOf(1))
        try {
            assertTrue(shareSkillZip(context, zip, uriBuilder = { Uri.parse("content://fixture/skill.zip") }, launch = { chooser ->
                @Suppress("DEPRECATION") val send = chooser.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)!!
                assertEquals("application/zip", send.type)
                assertEquals(zip.name, send.getStringExtra(Intent.EXTRA_SUBJECT))
                assertTrue(send.flags and Intent.FLAG_GRANT_READ_URI_PERMISSION != 0)
            }))
            assertTrue(zip.exists())
            assertThrows(CancellationException::class.java) {
                shareSkillZip(context, zip, uriBuilder = { throw CancellationException("fixture") }, launch = { fail("Must not launch") })
            }
        } finally { zip.delete() }
    }
}
