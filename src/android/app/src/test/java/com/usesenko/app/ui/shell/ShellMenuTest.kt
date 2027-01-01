package com.usesenko.app.ui.shell

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Description
import androidx.compose.runtime.saveable.SaverScope
import com.usesenko.app.ui.components.SenkoEditorApp
import com.usesenko.app.ui.shell.ShellMenu.SectionKind
import com.usesenko.app.ui.shell.ShellMenu.Tile
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ShellMenuTest {
    private val row = ShellMenuRow("office.menu.export.pdf", "PDF", Icons.Outlined.Description) {}
    private fun document(name: String = "Plan") = ShellDocument(SenkoEditorApp.Docs, name, "Saved")

    @Test fun anEmptyMenuHasOnlyTheName() {
        assertEquals(listOf(SectionKind.Name), ShellMenu().sections)
        assertEquals(emptyList<Tile>(), ShellMenu().tiles)
    }

    @Test fun tilesAndSectionsKeepTheirOrder() {
        val menu = ShellMenu(rename = {}, share = {}, export = listOf(row), print = {}, copy = {}, find = {},
            appSection = ShellMenuSection("Review", listOf(row)), delete = {})
        assertEquals(listOf(Tile.Share, Tile.Export, Tile.Print, Tile.Copy), menu.tiles)
        assertEquals(listOf(SectionKind.Name, SectionKind.Actions, SectionKind.View, SectionKind.App, SectionKind.Document), menu.sections)
        assertEquals(listOf(Tile.Share, Tile.Copy), ShellMenu(share = {}, copy = {}).tiles)
    }

    @Test fun acceptsOnlyANewName() {
        assertEquals("Budget", ShellMenu.acceptedName("  Budget ", "Plan"))
        assertNull(ShellMenu.acceptedName("   ", "Plan"))
        assertNull(ShellMenu.acceptedName(" Plan ", "Plan"))
    }

    @Test fun closingRenamesOnce() {
        val names = mutableListOf<String>()
        val menu = ShellMenu(rename = { names += it })
        val state = ShellMenuState(open = true)
        state.type("Budget", document(), menu)
        state.commitName(document(), menu)
        // The document still has its old name: the rename is on its way.
        assertEquals("Budget", state.name(document(), menu))
        state.close(document(), menu)
        assertEquals(listOf("Budget"), names)
        assertFalse(state.open)
    }

    @Test fun typingTheFirstNameAgainAfterARenameRenamesBack() {
        val names = mutableListOf<String>()
        val menu = ShellMenu(rename = { names += it })
        val state = ShellMenuState(open = true)
        state.type("Budget", document(), menu)
        state.commitName(document(), menu)
        state.type("Plan", document(), menu)
        state.close(document(), menu)
        assertEquals(listOf("Budget", "Plan"), names)
    }

    @Test fun deletingDoesNotRename() {
        val names = mutableListOf<String>()
        val menu = ShellMenu(rename = { names += it })
        val state = ShellMenuState(open = true)
        state.type("Budget", document(), menu)
        state.close(document(), menu, committing = false)
        assertTrue(names.isEmpty())
    }

    @Test fun anEmptyNameGoesBackToTheDocuments() {
        val menu = ShellMenu(rename = { error("renamed") })
        val state = ShellMenuState(open = true)
        state.type(" ", document(), menu)
        state.commitName(document(), menu)
        assertEquals("Plan", state.name(document(), menu))
    }

    @Test fun aRefusedOrReplacedNameShowsTheDocumentsOwn() {
        val state = ShellMenuState(open = true)
        state.type("Budget", document(), ShellMenu(rename = {}))
        assertEquals("Plan", state.name(document(), ShellMenu(rename = {}, renamesRefused = 1)))
        assertEquals("Report", state.name(document("Report"), ShellMenu(rename = {})))
    }

    @Test fun aFoldKeepsTheMenuAndTheTypedName() {
        val menu = ShellMenu(rename = {})
        val state = ShellMenuState(open = true)
        state.type("Budget", document(), menu)
        val saved = with(ShellMenuState.Saver) { SaverScope { true }.save(state) }!!
        val restored = ShellMenuState.Saver.restore(saved)!!
        assertTrue(restored.open)
        assertEquals("Budget", restored.name(document(), menu))
        val plain = with(ShellMenuState.Saver) { SaverScope { true }.save(ShellMenuState()) }!!
        assertEquals("Plan", ShellMenuState.Saver.restore(plain)!!.name(document(), menu))
    }
}
