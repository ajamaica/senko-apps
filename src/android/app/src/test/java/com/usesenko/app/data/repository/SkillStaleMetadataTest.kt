package com.usesenko.app.data.repository

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.fail
import org.junit.Test

/**
 * Repairing a skill's stored name, description or version from its SKILL.md when an older import left
 * them blank or as a bare YAML block marker. Stored values are never erased and the file is read only
 * when something needs repair.
 */
class SkillStaleMetadataTest {
    private val document = SkillRepository.ParsedSkill(name = "Real Name", description = "Real description", version = "2.0.0", body = "")

    private data class Outcome(val row: SkillMetadata, val wrote: Boolean)

    private fun repairRow(stored: SkillMetadata, parsed: SkillRepository.ParsedSkill? = document): Outcome {
        val repaired = stored.repair { parsed }
        return Outcome(repaired ?: stored, repaired != null)
    }

    private fun stored(name: String, description: String, version: String = "1.0.0") = SkillMetadata(name, description, version)

    private val neverCalled: () -> SkillRepository.ParsedSkill? = { fail("the document must not be read"); null }

    @Test fun aBlankNameIsFilledFromTheDocument() {
        val outcome = repairRow(stored("", "A good description"))
        assertEquals(stored("Real Name", "A good description"), outcome.row)
        assertEquals(true, outcome.wrote)
    }

    @Test fun blankNameAndDescriptionAreBothFilled() {
        val outcome = repairRow(stored("", ""))
        assertEquals("Real Name", outcome.row.name)
        assertEquals("Real description", outcome.row.description)
        assertEquals(true, outcome.wrote)
    }

    @Test fun aBareBlockMarkerDescriptionIsReplaced() {
        for (marker in listOf(">", "|")) {
            val outcome = repairRow(stored("Kept Name", marker))
            assertEquals(marker, stored("Kept Name", "Real description"), outcome.row)
            assertEquals(marker, true, outcome.wrote)
        }
    }

    @Test fun healthyMetadataIsLeftAlone() {
        val healthy = stored("妙想", "Imagination skill")
        assertEquals(Outcome(healthy, false), repairRow(healthy))
    }

    @Test fun aRenamedSkillKeepsItsNameWhileItsDescriptionIsFilled() {
        val outcome = repairRow(stored("My Renamed Skill", ""), document.copy(name = "Old File Name"))
        assertEquals("My Renamed Skill", outcome.row.name)
        assertEquals("Real description", outcome.row.description)
        assertEquals(true, outcome.wrote)
    }

    @Test fun anUnreadableOrMissingDocumentWritesNothing() {
        val blank = stored("", "")
        assertEquals(Outcome(blank, false), repairRow(blank, parsed = null))
    }

    @Test fun aBlankParsedDescriptionDoesNotReplaceTheStoredOne() {
        val outcome = repairRow(stored("", ""), document.copy(description = ""))
        assertEquals("Real Name", outcome.row.name)
        assertEquals("", outcome.row.description)
        assertEquals(true, outcome.wrote)
    }

    @Test fun aBlankVersionIsFilledAlongsideARepair() {
        val outcome = repairRow(stored("", "ok", version = ""))
        assertEquals("2.0.0", outcome.row.version)
        assertEquals(true, outcome.wrote)
    }

    @Test fun aBlankVersionAloneDoesNotTriggerARepair() {
        assertEquals(Outcome(stored("Name", "Desc", ""), false), repairRow(stored("Name", "Desc", "")))
        assertNull(stored("Kept", "Healthy", "").repair(neverCalled))
    }

    @Test fun aWhitespaceNameCountsAsBlank() {
        assertEquals("Real Name", repairRow(stored("   ", "ok")).row.name)
    }

    @Test fun theDocumentIsReadOnce() {
        var reads = 0
        val repaired = stored("", "", "").repair {
            reads++
            SkillRepository.ParsedSkill("Name", "Description", "3", "")
        }
        assertEquals(1, reads)
        assertEquals(SkillMetadata("Name", "Description", "3"), repaired)
    }

    @Test fun aFailingReadPropagates() {
        val failure = IllegalStateException("cannot read SKILL.md")
        try {
            stored("", "", "").repair { throw failure }
            fail("the read failure must reach the caller")
        } catch (error: IllegalStateException) {
            assertSame(failure, error)
        }
    }

    @Test fun aWriteIsKeptEvenWhenTheValuesComeOutTheSame() {
        val original = stored("Kept", "|", "")
        val repaired = original.repair { SkillRepository.ParsedSkill("Other", "|", "", "") }
        assertNotNull(repaired)
        assertEquals(original, repaired)
    }

    @Test fun onlyExactBlockMarkersCountAsPlaceholders() {
        for (description in listOf(" >", ">-", "|+", "description")) {
            assertNull(description, stored("Name", description, "1").repair(neverCalled))
        }
    }

    @Test fun blankParsedValuesNeverEraseStoredOnes() {
        assertNull(stored("Kept", ">", "1").repair { SkillRepository.ParsedSkill("", " \n", "", "") })
    }
}
