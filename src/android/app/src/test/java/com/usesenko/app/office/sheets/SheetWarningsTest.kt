package com.usesenko.app.office.sheets

import com.usesenko.app.office.sheets.core.SheetWarning
import com.usesenko.app.office.sheets.core.SheetsEngine
import com.usesenko.app.office.sheets.core.dropped
import com.usesenko.app.office.sheets.core.messages
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.fail
import org.junit.Test

/** The wrapper's reading of `SS_OPEN`'s warnings (src/shared/sheets/warnings.md). */
class SheetWarningsTest {
    /** Review M5: unreadable warnings fail the open as `engine`, never as a file without warnings
     *  (which the R2 editor would open editable). */
    @Test
    fun unreadableOpenWarningsThrowTheWrappersDecodeError() {
        for (bad in listOf("""{"warnings":["a string"]}""", """{"warnings":[{"code":"x"}]}""", "{}", "not json")) {
            try {
                SheetsEngine.decodeOpenWarnings(bad.toByteArray())
                fail("accepted $bad")
            } catch (e: SheetsEngine.BridgeException) {
                assertEquals(bad, SheetsEngine.ENGINE, e.status)
                assertEquals(bad, "engine", e.code)
                assertEquals(bad, "Invalid open metadata.", e.message)
                assertNull(e.reason)
            }
        }
    }

    @Test
    fun warningsDecodeWithTheirEffectAndTheR2Strings() {
        val json = """{"warnings":[
            {"code":"charts","message":"chart formatting is not fully supported","effect":"dropped","summary":"Chart formatting"},
            {"code":"macros_kept","message":"macros kept","effect":"kept","summary":"Macros"},
            {"code":"csv_formulas_as_values","message":"saved as values","effect":"changed","part":"S","summary":"Formulas"},
            {"code":"future","message":"new","effect":"something new"}]}"""
        val warnings = SheetsEngine.decodeOpenWarnings(json.toByteArray())
        assertEquals(listOf("charts", "future"), warnings.dropped.map { it.code })
        assertEquals(SheetWarning.Effect.DROPPED, warnings.last().effect)
        assertEquals("S", warnings[2].part)
        assertEquals(listOf("chart formatting is not fully supported", "macros kept", "new"), warnings.messages)
    }
}
