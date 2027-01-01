package com.usesenko.app.office.shell

import com.usesenko.app.office.shell.OfficeShellRules.PanelPlace
import com.usesenko.app.office.shell.OfficeShellRules.PanelRelease
import com.usesenko.app.ui.shell.ShellTopForm.Phone
import com.usesenko.app.ui.shell.ShellTopForm.Wide
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class OfficeShellRulesTest {
    @Test fun wideNeedsTheWidthTheHeightAndTheApp() {
        assertEquals(Wide, OfficeShellRules.form(600.0, 480.0))
        assertEquals(Phone, OfficeShellRules.form(599.0, 900.0))
        // A phone on its side.
        assertEquals(Phone, OfficeShellRules.form(915.0, 412.0))
        assertEquals(Phone, OfficeShellRules.form(900.0, 900.0, supportsWide = false))
    }

    @Test fun theDockHidesForTheRibbonForTypingAndForAskSenko() {
        assertTrue(OfficeShellRules.showsDock(Phone, isEditingText = false, askOpen = false))
        assertFalse(OfficeShellRules.showsDock(Wide, isEditingText = false, askOpen = false))
        assertFalse(OfficeShellRules.showsDock(Phone, isEditingText = true, askOpen = false))
        assertFalse(OfficeShellRules.showsDock(Phone, isEditingText = false, askOpen = true))
    }

    @Test fun thePanelIsBesideTheCanvasFrom700() {
        assertEquals(PanelPlace.Sheet, OfficeShellRules.panelPlace(Phone, 699.0))
        assertEquals(PanelPlace.Side, OfficeShellRules.panelPlace(Phone, 700.0))
        assertEquals(PanelPlace.None, OfficeShellRules.panelPlace(Wide, 900.0))
    }

    @Test fun typingClosesTheSheetAndKeepsTheSidePanel() {
        assertTrue(OfficeShellRules.closesPanel(PanelPlace.Sheet, isEditingText = true, askOpen = false))
        assertFalse(OfficeShellRules.closesPanel(PanelPlace.Side, isEditingText = true, askOpen = false))
        assertTrue(OfficeShellRules.closesPanel(PanelPlace.Side, isEditingText = false, askOpen = true))
        assertFalse(OfficeShellRules.closesPanel(PanelPlace.Sheet, isEditingText = false, askOpen = false))
    }

    @Test fun aSheetLetGoGoesToTheNearestStop() {
        assertEquals(PanelRelease.Compact, OfficeShellRules.release(300f, 0f, compact = 320f, room = 800f))
        assertEquals(PanelRelease.Large, OfficeShellRules.release(600f, 0f, compact = 320f, room = 800f))
        assertEquals(PanelRelease.Close, OfficeShellRules.release(100f, 0f, compact = 320f, room = 800f))
        // A flick up from compact, a flick down from it.
        assertEquals(PanelRelease.Large, OfficeShellRules.release(330f, 2000f, compact = 320f, room = 800f))
        assertEquals(PanelRelease.Close, OfficeShellRules.release(310f, -2000f, compact = 320f, room = 800f))
    }

    @Test fun aShortWindowHasOneHeight() {
        assertEquals(250f, OfficeShellRules.panelHeight(false, compact = 320f, room = 250f))
        assertEquals(PanelRelease.Compact, OfficeShellRules.release(250f, 500f, compact = 320f, room = 250f))
    }
}
