package com.usesenko.app.data.repository

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.util.UUID
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Through the app's real skill repository: an import that was not confirmed as a replacement leaves the user's skill
 * of the same name as it was, for an archive and for a single document. Made-up skills, removed again.
 */
@RunWith(AndroidJUnit4::class)
class SkillRepositoryReplaceTest {
    private val context = ApplicationProvider.getApplicationContext<Context>()
    private val repository = SkillRepository(context)
    private val name = "replace-${UUID.randomUUID().toString().take(8)}"
    private var id: String? = null

    @After fun cleanUp() { id?.let(repository::delete) }

    private fun document(body: String) = "---\nname: $name\ndescription: inert fixture\n---\n$body"
    private fun archive(body: String): ByteArrayInputStream {
        val bytes = ByteArrayOutputStream()
        ZipOutputStream(bytes).use { zip ->
            zip.putNextEntry(ZipEntry("SKILL.md")); zip.write(document(body).toByteArray()); zip.closeEntry()
            zip.putNextEntry(ZipEntry("scripts/run.sh")); zip.write("echo made-up".toByteArray()); zip.closeEntry()
        }
        return ByteArrayInputStream(bytes.toByteArray())
    }

    private fun usersSkill(): SkillRepository.Skill =
        checkNotNull(repository.importFromContent(document("the user's own body"))).also { id = it.id }

    private fun body() = repository.skills.value.single { it.id == id }.body

    @Test fun anArchiveWithoutAYesLeavesTheUsersSkillAsItWas() {
        usersSkill()
        assertNull(repository.importFromArchive(archive("an archive's body"), replaceAllowed = false))
        assertEquals("the user's own body", body().trim())
        // None of the archive's files reached the skill's folder.
        assertFalse(repository.listSkillFiles(id!!).any { it.endsWith("run.sh") })
        // With a yes the same archive replaces it.
        assertNotNull(repository.importFromArchive(archive("an archive's body"), replaceAllowed = true))
        assertEquals("an archive's body", body().trim())
    }

    @Test fun aDocumentWithoutAYesLeavesTheUsersSkillAsItWas() {
        usersSkill()
        assertNull(repository.importDocument(document("a document's body"), SkillRepository.ImportSource.FILE, replaceAllowed = false))
        assertEquals("the user's own body", body().trim())
        assertNotNull(repository.importDocument(document("a document's body"), SkillRepository.ImportSource.FILE, replaceAllowed = true))
        assertEquals("a document's body", body().trim())
    }
}
