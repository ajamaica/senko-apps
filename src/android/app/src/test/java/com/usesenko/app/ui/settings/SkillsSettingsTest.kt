package com.usesenko.app.ui.settings

import com.usesenko.app.data.repository.SkillRepository
import org.junit.Assert.*
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.IOException
import java.io.InputStream

class SkillsSettingsTest {
    @Test fun failedSaveKeepsDraftAndOriginalBaseline() {
        val raw = "---\nname: original\nunknown: 'keep : this'\n---\n\nBody\n"
        val draft = SkillFileDraft(raw).copy(content = raw + "Changed")
        assertNull(draft.save { false })
        assertTrue(draft.isDirty)
        assertEquals(raw + "Changed", draft.content)
        assertFalse(draft.copy(content = raw).isDirty)
    }

    @Test fun successfulSaveWritesExactBytesAndAdvancesBaseline() {
        val raw = "---\nname: changed\nunknown: keep\n---\n\nBody\n"
        var written: String? = null
        val saved = SkillFileDraft("before").copy(content = raw).save { written = it; true }!!
        assertEquals(raw, written)
        assertFalse(saved.isDirty)
        assertTrue(saved.copy(content = raw + "x").isDirty)
    }

    @Test fun projectionHandlesEmptyTrimmedSearchAndNativeSort() {
        val rows = listOf(
            SkillRepository.Skill(id = "z", name = "Zulu", description = "Needle", updatedAt = 1),
            SkillRepository.Skill(id = "a", name = "alpha", updatedAt = 2),
        )
        assertTrue(projectSkills(emptyList(), "", false, true).isEmpty())
        assertEquals(listOf("z"), projectSkills(rows, " NEEDLE \n", false, true).map { it.id })
        assertTrue(projectSkills(rows, "missing", false, true).isEmpty())
        assertEquals(listOf("a", "z"), projectSkills(rows, "", false, true).map { it.id })
        assertEquals(listOf("a", "z"), projectSkills(rows, "", true, false).map { it.id })
    }

    @Test fun boundedReadAcceptsExactlyTwentyMiBAndRejectsOverflow() {
        val limit = 20 * 1024 * 1024
        assertEquals(limit, ByteArrayInputStream(ByteArray(limit)).use { it.readSkillBytes(limit) }.size)
        assertThrows(SkillInputTooLarge::class.java) {
            ByteArrayInputStream(ByteArray(limit + 1)).use { it.readSkillBytes(limit) }
        }
    }

    @Test fun readFailurePropagatesAndAndroidRetainsNativeReplacementDecoding() {
        val broken = object : InputStream() { override fun read(): Int = throw IOException("fixture") }
        assertThrows(IOException::class.java) { broken.readSkillBytes(8) }
        val decoded = ByteArrayInputStream(byteArrayOf(0xff.toByte())).use { it.readSkillBytes(8) }.toString(Charsets.UTF_8)
        assertEquals("\uFFFD", decoded)
    }
}
