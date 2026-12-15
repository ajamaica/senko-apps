package com.usesenko.app.data.repository

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** A registry row an import saved is checked before it is written back. Made-up values only. */
class SkillRegistryRowTest {
    private val good = """{"id":"made-up","name":"Made Up","description":"","version":"1.0.0","import_source":"file","is_enabled":1,"installed_at":1,"updated_at":2,"use_count":0.5}"""

    @Test fun aRowAsTheRepositorySavesItIsValid() {
        assertTrue(SkillRegistryRow.isValid("made-up", good))
        assertTrue(SkillRegistryRow.isValid("made-up", """{"id":"made-up","name":"M","import_source":"url","source_url":"https://made-up.invalid/x","installed_at":1,"updated_at":2}"""))
    }

    @Test fun anOlderRowWithAnImportSourceTheReaderOnlyDefaultsIsValid() {
        // The reader takes any import source and falls back to a file import for one it does not know.
        assertTrue(SkillRegistryRow.isValid("made-up", """{"id":"made-up","name":"M","import_source":"github","installed_at":1,"updated_at":2}"""))
        assertTrue(SkillRegistryRow.isValid("made-up", """{"id":"made-up","name":"M","import_source":"","is_enabled":0,"installed_at":1,"updated_at":2}"""))
    }

    @Test fun aRowThatDoesNotCheckOutIsRefused() {
        for (row in listOf(
            good.replace("\"made-up\"", "\"another\""), // another skill's id
            good.replace("\"name\":\"Made Up\",", ""), // no name
            good.replace("\"installed_at\":1,", ""), // a required time missing
            good.replace("\"file\"", "3"), // an import source that is not text
            good.replace("\"updated_at\":2", "\"updated_at\":\"soon\""), // a time that is not a number
            good.replace("}", ",\"made_up_column\":1}"), // a column the table does not have
            "not json", "[]",
        )) assertFalse(row, SkillRegistryRow.isValid("made-up", row))
    }
}
