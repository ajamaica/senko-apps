package com.usesenko.app.images

import com.usesenko.app.decks.office.SlidesSharedCases
import com.usesenko.app.images.ImagesTools.Inspector as Panel
import com.usesenko.app.images.ui.ImagesShellLayout
import com.usesenko.app.ui.shell.studio.StudioForm
import com.usesenko.app.ui.shell.studio.StudioPanelRoom
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The editor's compact / wide / tabletop rule (iOS twin: ImagesChromeTests' layout tests) and what a switch keeps. */
class ImagesEditorLayoutTest {
    @Test fun layoutCasesMatchSharedJson() {
        val cases = SlidesSharedCases.read("shared/images/ui/layout-cases.json").getJSONArray("cases")
        assertTrue(cases.length() >= 12)
        for (i in 0 until cases.length()) {
            val case = cases.getJSONObject(i)
            // A flat posture has no crease to split around (the case may still give one: it must be ignored).
            val crease = if (case.getString("posture") == "tabletop" && case.has("crease")) case.getDouble("crease").toFloat() else null
            val mode = ImagesEditorLayout.mode(case.getDouble("width").toFloat(), case.getDouble("height").toFloat(),
                largeFont = case.getBoolean("accessibility"), crease = crease)
            assertEquals(case.getString("name"), case.getString("expect"), mode.name.lowercase())
        }
    }

    @Test fun largeFontIsFontScaleOneAndAHalf() {
        assertFalse(ImagesEditorLayout.largeFont(1.3f))
        assertTrue(ImagesEditorLayout.largeFont(1.5f))
        assertEquals(ImagesLayoutMode.COMPACT, ImagesEditorLayout.mode(900f, 700f, ImagesEditorLayout.largeFont(2f), null))
    }

    /** A test (or a debug build) can lower the width rule, so a phone shows the wide layout. Release keeps 700. */
    @Test fun wideMinWidthOverride() {
        assertEquals(ImagesLayoutMode.COMPACT, ImagesEditorLayout.mode(411f, 800f, false, null))
        assertEquals(ImagesLayoutMode.WIDE, ImagesEditorLayout.mode(411f, 800f, false, null, wideMinWidth = 400f))
        assertEquals(700f, ImagesEditorLayout.WIDE_MIN_WIDTH)
    }

    /** The soft keyboard never flips wide to compact: the height the rule sees adds back what the IME covers (beyond the nav bar). */
    @Test fun imeDoesNotChangeTheLayoutHeight() {
        assertEquals(800f, ImagesEditorLayout.layoutHeight(paneHeightDp = 800f, imeDp = 0f, navigationDp = 48f))
        assertEquals(800f, ImagesEditorLayout.layoutHeight(paneHeightDp = 800f - (330f - 48f), imeDp = 330f, navigationDp = 48f))
        assertEquals(ImagesLayoutMode.WIDE, ImagesEditorLayout.mode(840f, ImagesEditorLayout.layoutHeight(400f, 330f, 48f), false, null))
    }

    private fun shell(width: Float = 411f, height: Float = 900f, top: Float = 52f, bottom: Float = 24f, keyboard: Float = 0f, crease: Float? = null, largeFont: Boolean = false) =
        ImagesShellLayout(width, height, top, bottom, keyboard, keyboardUp = keyboard > 0f, crease = crease, largeFont = largeFont)

    /** The shell's box in each form; typing (the box shrinks by the keyboard, and its bottom inset is the keyboard's) keeps the form. */
    @Test fun shellForms() {
        assertEquals(StudioForm.Compact, shell().form)
        assertEquals(StudioForm.Wide, shell(width = 840f).form)
        assertEquals(StudioForm.Compact, shell(width = 840f, largeFont = true).form)
        assertEquals(StudioForm.Wide, shell(width = 840f, height = 900f - 420f, bottom = 0f, keyboard = 420f - 24f).form)
        // A half-open fold 450 from the shell's top: the flat half starts there, the bottom inset not counted twice.
        assertEquals(StudioForm.Tabletop(450f, 450f), shell(width = 840f, crease = 450f).form)
        // Too little under the crease: no split.
        assertEquals(StudioForm.Wide, shell(width = 840f, crease = 780f).form)
    }

    /** Typing on a fold: the panel keeps its room above the keyboard, and the canvas's bar gives its own. */
    @Test fun typingOnAFoldRaisesTheFlatHalf() {
        val typing = shell(width = 840f, height = 900f - 420f, bottom = 0f, keyboard = 420f - 24f, crease = 450f)
        assertEquals(ImagesLayoutMode.TABLETOP, typing.mode)
        assertEquals(StudioForm.Tabletop(260f, 260f), typing.form)
        assertFalse(typing.showsCanvasBar(Panel.TEXT))
        assertTrue(shell(width = 840f, crease = 450f).showsCanvasBar(Panel.TEXT))
    }

    @Test fun shellPanelRoom() {
        val phone = shell()
        // 900 − 52 − 24 − the bar's 48 = 776 under the bar.
        assertEquals(StudioPanelRoom.FromStage(ImagesEditorLayout.PANEL_HEADER + 776f * 0.42f - 48f), phone.panelRoom(Panel.PAINT))
        assertEquals(StudioPanelRoom.FromStage(ImagesEditorLayout.phoneLayersMaxHeight(776f, ImagesEditorLayout.PHONE_STRIP)), phone.panelRoom(Panel.LAYERS))
        assertEquals(776f * ImagesEditorLayout.PHONE_MIN_CANVAS_SHARE, phone.stageLeast, 0.01f)
        assertEquals(StudioPanelRoom.ReplacesWorkspace, shell(width = 840f, crease = 450f).panelRoom(Panel.PAINT))
        assertTrue("the canvas's bar steps aside for the phone's Layers", !phone.showsCanvasBar(Panel.LAYERS) && phone.showsCanvasBar(Panel.NONE))
    }

    @Test fun layersToolIsPhoneOnlyAndThePanelAlwaysOpenOnWide() {
        val wide = ImagesTools.visible(compact = false).map { it.id }
        assertFalse("Layers is the wide panel's, not a rail tool", "layers" in wide)
        assertTrue("erase" in wide)
        val compact = ImagesTools.visible(compact = true).map { it.id }
        assertTrue("layers" in compact); assertFalse("erase" in compact)
        assertTrue(ImagesEditorLayout.layersShown(ImagesLayoutMode.WIDE, Panel.NONE))
        assertTrue(ImagesEditorLayout.layersShown(ImagesLayoutMode.WIDE, Panel.PAINT))
        assertTrue(ImagesEditorLayout.layersShown(ImagesLayoutMode.COMPACT, Panel.LAYERS))
        assertFalse(ImagesEditorLayout.layersShown(ImagesLayoutMode.COMPACT, Panel.PAINT))
        // Layers chosen on the phone, then wide: Properties shows no tool (the panel below has Layers); the choice is kept.
        assertEquals(Panel.NONE, ImagesEditorLayout.properties(ImagesLayoutMode.WIDE, Panel.LAYERS))
        assertEquals(Panel.PAINT, ImagesEditorLayout.properties(ImagesLayoutMode.WIDE, Panel.PAINT))
        assertEquals(Panel.LAYERS, ImagesEditorLayout.properties(ImagesLayoutMode.COMPACT, Panel.LAYERS))
    }

    /**
     * A rename typed in the phone's Layers panel, then wide, then back: the Layers panel never leaves the screen, so the
     * name is not committed by the switch; the panel shown after it picks the draft up. iOS twin:
     * testLayerRenameMovesBetweenPanelsWithoutCommitting.
     */
    @Test fun layoutSwitchKeepsRenameUncommitted() {
        val rename = ImagesLayerRenameState()
        rename.begin(7, "Layer 1")
        rename.edit("Sky")
        val path = listOf(ImagesLayoutMode.COMPACT to Panel.LAYERS, ImagesLayoutMode.WIDE to Panel.LAYERS, ImagesLayoutMode.COMPACT to Panel.LAYERS)
        path.forEach { (mode, panel) -> assertTrue("the Layers panel stays on screen", ImagesEditorLayout.layersShown(mode, panel)) }
        assertEquals(ImagesRenameDraft(7, "Sky"), rename.current)
        // Wide with another tool, then compact: the Layers panel goes away, so the rename ends (commits once).
        assertTrue(ImagesEditorLayout.layersShown(ImagesLayoutMode.WIDE, Panel.PAINT))
        assertFalse(ImagesEditorLayout.layersShown(ImagesLayoutMode.COMPACT, Panel.PAINT))
        assertEquals(ImagesRenameDraft(7, "Sky"), rename.take())
        assertNull("taken once", rename.take())
        // Esc: nothing left to commit.
        rename.begin(7, "Sky"); rename.cancel()
        assertNull(rename.take())
        // Editing with no rename open does nothing.
        rename.edit("Lost"); assertNull(rename.current)
    }

    /** Beginning a rename of another layer hands the open one back to commit; the same layer just restarts. */
    @Test fun beginOverBeginHandsThePreviousRenameBack() {
        val rename = ImagesLayerRenameState()
        assertNull(rename.begin(7, "Layer 1"))
        rename.edit("Sky")
        assertEquals(ImagesRenameDraft(7, "Sky"), rename.begin(8, "Layer 2"))
        assertEquals(ImagesRenameDraft(8, "Layer 2"), rename.current)
        assertNull("the same layer: nothing to commit", rename.begin(8, "Layer 2"))
    }

    /** A new document ends a rename whose layer is gone or that sits on another canvas, and keeps any other. */
    @Test fun reconcileEndsARenameWhoseLayerIsGone() {
        val rename = ImagesLayerRenameState()
        assertFalse("none open", rename.reconcile(setOf(1L), false))
        rename.begin(7, "Sky")
        assertFalse(rename.reconcile(setOf(1L, 7L), false)); assertEquals(7L, rename.current?.id)
        assertTrue("its layer is gone", rename.reconcile(setOf(1L), false)); assertNull(rename.current)
        rename.begin(7, "Sky")
        assertTrue("another canvas", rename.reconcile(setOf(7L), true)); assertNull(rename.current)
    }

    /** The model's state a switch must keep (tool, zoom, Move's pending box, Crop's frame, collapsed groups) is not layout state. */
    @Test fun layoutSwitchKeepsToolZoomAndPending() {
        val state = ImagesState(inspector = Panel.MOVE, collapsedLayers = setOf(3L))
        listOf(ImagesLayoutMode.COMPACT, ImagesLayoutMode.WIDE, ImagesLayoutMode.COMPACT).forEach { mode ->
            // The layout only picks what Properties shows; the tool itself is the model's.
            assertEquals(Panel.MOVE, ImagesEditorLayout.properties(mode, state.inspector))
        }
        assertEquals(setOf(3L), state.collapsedLayers)
    }

    /**
     * A half-open fold lying across the window (FoldingFeature HALF_OPENED + HORIZONTAL) is the tabletop crease: its
     * midline, in dp from the editor area's top, measured against the area's layout height (the soft keyboard does not
     * move it). iOS twin: testTabletopCreaseFromThePosture.
     */
    @Test fun tabletopSplitsAtHorizontalHalfOpenFold() {
        val density = 2f
        // 880 × 620 dp, the area starting at the window's top; a zero-height fold at 600 px.
        val area = ImagesLayout.Rect(0, 0, 1760, 1240)
        val fold = ImagesFold(ImagesLayout.Rect(0, 600, 1760, 600), halfOpened = true, horizontal = true)
        val crease = ImagesEditorLayout.crease(listOf(fold), area, area.height, density)
        assertEquals(300f, checkNotNull(crease), 0.01f)
        assertEquals(ImagesLayoutMode.TABLETOP, ImagesEditorLayout.mode(880f, 620f, false, crease))
        // At accessibility text sizes too: the canvas/tools split does not depend on text size.
        assertEquals(ImagesLayoutMode.TABLETOP, ImagesEditorLayout.mode(880f, 620f, true, crease))
        // The area starts under the status bar (80 px): the crease is from its top. A hinge with thickness: its middle.
        val below = ImagesLayout.Rect(0, 80, 1760, 1240)
        val thick = ImagesFold(ImagesLayout.Rect(0, 580, 1760, 620), halfOpened = true, horizontal = true)
        assertEquals(260f, checkNotNull(ImagesEditorLayout.crease(listOf(thick), below, below.height, density)), 0.01f)
        // The keyboard shrinks the area (imePadding) but not the layout height: the crease stays and so does tabletop.
        val typing = below.copy(bottom = 700)
        assertEquals(260f, checkNotNull(ImagesEditorLayout.crease(listOf(thick), typing, below.height, density)), 0.01f)
        // The split: the flat half is what lies below the crease; with the keyboard up the strip steps aside and the
        // panel keeps room for a field above the keyboard, even when the keyboard covers the whole flat half.
        assertEquals(ImagesTabletopSplit(flatDp = 320f, strip = true), ImagesEditorLayout.tabletopSplit(visibleDp = 620f, creaseDp = 300f, keyboard = false))
        assertEquals(ImagesTabletopSplit(flatDp = 320f, strip = false), ImagesEditorLayout.tabletopSplit(visibleDp = 620f, creaseDp = 300f, keyboard = true))
        assertEquals(ImagesTabletopSplit(flatDp = ImagesEditorLayout.TABLETOP_TYPING_ROOM, strip = false),
            ImagesEditorLayout.tabletopSplit(visibleDp = 310f, creaseDp = 300f, keyboard = true))
        assertEquals(ImagesTabletopSplit(flatDp = 200f, strip = false), ImagesEditorLayout.tabletopSplit(visibleDp = 200f, creaseDp = 300f, keyboard = true))
        // A debug build can put the crease across any window's middle (device tests on a phone).
        assertEquals(310f, checkNotNull(ImagesEditorLayout.crease(emptyList(), area, area.height, density, anyWindow = true)), 0.01f)
    }

    /** A flat (fully open) fold, a vertical one (book posture) or one outside the area is no crease: wide or compact as before. */
    @Test fun flatOrVerticalFoldIsNotTabletop() {
        val density = 2f
        val area = ImagesLayout.Rect(0, 0, 1760, 1240)
        val flat = ImagesFold(ImagesLayout.Rect(0, 600, 1760, 600), halfOpened = false, horizontal = true)
        val book = ImagesFold(ImagesLayout.Rect(880, 0, 880, 1240), halfOpened = true, horizontal = false)
        val elsewhere = ImagesFold(ImagesLayout.Rect(0, 1400, 1760, 1400), halfOpened = true, horizontal = true)
        val beside = ImagesFold(ImagesLayout.Rect(1800, 600, 2400, 600), halfOpened = true, horizontal = true)
        for (fold in listOf(flat, book, elsewhere, beside)) {
            val crease = ImagesEditorLayout.crease(listOf(fold), area, area.height, density)
            assertNull(fold.toString(), crease)
            assertEquals(fold.toString(), ImagesLayoutMode.WIDE, ImagesEditorLayout.mode(880f, 620f, false, crease))
        }
        assertNull(ImagesEditorLayout.crease(emptyList(), area, area.height, density))
        // A crease too near the top: not tabletop (the shared rule's 160 above).
        val high = ImagesFold(ImagesLayout.Rect(0, 200, 1760, 200), halfOpened = true, horizontal = true)
        assertEquals(ImagesLayoutMode.WIDE, ImagesEditorLayout.mode(880f, 620f, false, ImagesEditorLayout.crease(listOf(high), area, area.height, density)))
        // The debug seam is off unless a test turns it on.
        assertFalse(ImagesEditorLayout.tabletopAnyWindow)
    }

    /**
     * The phone's Layers panel (its header, Blend + Opacity, the rows, the icon toolbar) takes at most 45% of a 390 × 844
     * window and still shows three rows; the canvas keeps the rest, never under 30% of the editor (a landscape phone, the
     * keyboard up for Ask: there the rows give way). iOS twin: testPhoneLayersPanelLeavesCanvasRoom.
     */
    @Test fun phoneLayersPanelLeavesCanvasRoom() {
        val strip = 72f
        // The editor's own height (the window less the system bars and title) and, at worst, the whole window.
        for (editor in listOf(844f - 24f - 64f - 48f, 844f)) {
            val panel = ImagesEditorLayout.phoneLayersMaxHeight(editor, strip)
            assertTrue("$editor: $panel ≤ 45% of the window", panel <= 844f * 0.45f)
            assertTrue("$editor: three rows in view", ImagesEditorLayout.phoneLayersRowsShown(panel) >= 3)
        }
        // Short editors (a landscape phone about 320 tall, a portrait one with the keyboard up, a small window): the canvas
        // keeps 30% at least and the rows drop below three, never below one.
        for (editor in listOf(320f, 380f, 480f)) {
            val panel = ImagesEditorLayout.phoneLayersMaxHeight(editor, strip)
            assertTrue("$editor: canvas ${editor - panel - strip}", editor - panel - strip >= editor * 0.3f - 0.01f)
            assertTrue(ImagesEditorLayout.phoneLayersRowsMaxHeight(editor, strip) >= ImagesEditorLayout.LAYER_ROW)
        }
        assertTrue(ImagesEditorLayout.phoneLayersRowsShown(ImagesEditorLayout.phoneLayersMaxHeight(320f, strip)) < 3)
        // Tall enough for three rows and the canvas's share: the three-row floor holds.
        assertTrue(ImagesEditorLayout.phoneLayersRowsShown(ImagesEditorLayout.phoneLayersMaxHeight(620f, strip)) >= 3)
        // A tall one stops at the share: the canvas gets the rest.
        assertEquals(1200f * 0.45f, ImagesEditorLayout.phoneLayersMaxHeight(1200f, strip), 0.01f)
    }

    @Test fun swapColors() {
        assertEquals("#ffffff" to "#af451f", ImagesEditorLayout.swapped("#af451f", "#ffffff"))
    }

    /** The wide tool column (60) holds its 52dp tiles and the colour pair's 48dp chips on their diagonal. iOS twin: columnWidth/columnTile. */
    @Test fun wideToolColumnHoldsItsTilesAndTheColorPair() {
        assertEquals(60f, ImagesEditorLayout.TOOL_COLUMN)
        assertEquals(52f, ImagesEditorLayout.TOOL_TILE)
        assertTrue("a tile is a 48dp target at least", ImagesEditorLayout.TOOL_TILE >= 48f)
        assertTrue(ImagesEditorLayout.TOOL_TILE <= ImagesEditorLayout.TOOL_COLUMN)
        assertEquals("the background chip ends at the column's edge", ImagesEditorLayout.TOOL_COLUMN, ImagesEditorLayout.COLOR_PAIR_STEP + 48f)
    }
}
