package com.usesenko.app.ui.settings

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The variable editor says when a name is one the app sets itself, whose value the guest will not see. */
class EnvVarManagedNoteTest {
    @Test fun aManagedNameGetsTheNoteAndAnErrorWins() {
        assertEquals(EnvVarNameNote.MANAGED, EnvVarNameNote.of("PATH", invalid = false, taken = false))
        assertEquals(EnvVarNameNote.MANAGED, EnvVarNameNote.of("https_proxy", invalid = false, taken = false))
        assertEquals(EnvVarNameNote.TAKEN, EnvVarNameNote.of("PATH", invalid = false, taken = true))
        assertEquals(EnvVarNameNote.INVALID, EnvVarNameNote.of("1PATH", invalid = true, taken = false))
        assertNull(EnvVarNameNote.of("OPENAI_API_KEY", invalid = false, taken = false))
    }

    @Test fun theNoteIsInEveryLanguage() {
        val folders = File("src/main/res").listFiles()!!.filter { File(it, "strings.xml").isFile && File(it, "strings.xml").readText().contains("name=\"env_var_error_duplicate\"") }
        assertTrue(folders.size >= 23)
        for (folder in folders) assertTrue(folder.name, File(folder, "strings.xml").readText().contains("name=\"env_var_note_managed\""))
    }
}
