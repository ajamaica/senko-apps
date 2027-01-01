package com.usesenko.app.ui.shell.studio

import com.usesenko.app.ui.components.SenkoToolStripMetrics
import com.usesenko.app.ui.shell.ShellTopForm
import com.usesenko.app.ui.shell.studio.StudioPanelRoom.FromStage
import com.usesenko.app.ui.shell.studio.StudioPanelRoom.ReplacesWorkspace
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The studio shell's layout and visibility rules. iOS twin: StudioShellRulesTests. */
class StudioShellRulesTest {
    private val tabletop = StudioForm.Tabletop(upper = 320f, flatTop = 336f)

    @Test fun everyFormHasItsTopToolsAndPanel() {
        for (form in listOf(StudioForm.Compact, tabletop)) {
            assertEquals(ShellTopForm.Phone, StudioShellRules.top(form))
            assertEquals(StudioToolsPlace.Strip, StudioShellRules.tools(form))
            assertEquals(StudioPanelPlace.InPlace, StudioShellRules.panel(form))
        }
        assertEquals(ShellTopForm.Wide, StudioShellRules.top(StudioForm.Wide))
        assertEquals(StudioToolsPlace.Column, StudioShellRules.tools(StudioForm.Wide))
        assertEquals(StudioPanelPlace.Inspector, StudioShellRules.panel(StudioForm.Wide))
        assertEquals(ShellTopForm.Wide, StudioShellRules.top(StudioForm.Landscape))
        assertEquals(StudioToolsPlace.Rail, StudioShellRules.tools(StudioForm.Landscape))
        assertEquals(StudioPanelPlace.Sheet, StudioShellRules.panel(StudioForm.Landscape))
    }

    @Test fun theStripHidesOnlyForTheSoftwareKeyboard() {
        assertTrue(StudioShellRules.showsStrip(StudioForm.Compact, keyboardUp = false))
        assertFalse(StudioShellRules.showsStrip(StudioForm.Compact, keyboardUp = true))
        assertFalse(StudioShellRules.showsStrip(StudioForm.Wide, keyboardUp = false))
        assertFalse(StudioShellRules.showsStrip(StudioForm.Landscape, keyboardUp = false))
    }

    @Test fun aPanelInTheWorkspacesPlaceTakesTheContextBarToo() {
        assertFalse(StudioShellRules.showsWorkspace(StudioForm.Compact, ReplacesWorkspace))
        assertFalse(StudioShellRules.showsContextBar(StudioForm.Compact, ReplacesWorkspace))
        assertTrue(StudioShellRules.showsWorkspace(StudioForm.Compact, FromStage(280f)))
        assertTrue(StudioShellRules.showsContextBar(StudioForm.Compact, FromStage(280f)))
        assertTrue(StudioShellRules.showsContextBar(tabletop, null))
        assertFalse(StudioShellRules.showsContextBar(StudioForm.Wide, null))
        assertTrue("the inspector has the panel", StudioShellRules.showsWorkspace(StudioForm.Wide, ReplacesWorkspace))
    }

    @Test fun aPanelTakesWhatItIsLeftAndKeepsRoomToType() {
        assertEquals(280f, StudioShellRules.panelMost(400f, 280f, keyboardUp = false, typing = 120f))
        assertEquals(240f, StudioShellRules.panelMost(240f, null, keyboardUp = false, typing = 120f))
        assertEquals(0f, StudioShellRules.panelMost(-10f, null, keyboardUp = false, typing = 120f))
        assertEquals(120f, StudioShellRules.panelMost(90f, null, keyboardUp = true, typing = 120f))
    }

    @Test fun aStageWithAGreatestHeightGetsItWhileTheWorkspaceKeepsItsLeast() {
        assertEquals(260f, StudioShellRules.workspace(area = 500f, stageMost = 240f, stageLeast = 120f, workspaceLeast = 200f))
        assertEquals(200f, StudioShellRules.workspace(area = 400f, stageMost = 240f, stageLeast = 120f, workspaceLeast = 200f))
        assertEquals("the stage keeps its least", 80f, StudioShellRules.workspace(200f, 240f, 120f, 200f))
        assertEquals(0f, StudioShellRules.workspace(-20f, 240f, 120f, 200f))
    }

    @Test fun theStripSharesItsWidthOrScrollsByWholeTiles() {
        // Videos' six on a 360 dp phone share it.
        assertEquals(344f / 6, SenkoToolStripMetrics.cell(344f, 6, 1f), 0.01f)
        // Photos' eleven don't: five whole tiles, no label cut.
        assertEquals(344f / 5, SenkoToolStripMetrics.cell(344f, 11, 1f), 0.01f)
        // Larger text, wider tiles.
        assertEquals(344f / 4, SenkoToolStripMetrics.cell(344f, 6, 1.3f), 0.01f)
        assertEquals(40f, SenkoToolStripMetrics.cell(40f, 3, 1f), 0.01f)
    }
}
