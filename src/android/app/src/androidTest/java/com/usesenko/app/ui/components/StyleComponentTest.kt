package com.usesenko.app.ui.components

import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.LiveRegionMode
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.assertEquals
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoOpacity
import androidx.compose.ui.test.assertTextEquals
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.performTextReplacement
import org.junit.Assert.assertNotEquals
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.outlined.FavoriteBorder
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.longClick
import androidx.compose.ui.test.swipe
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.requestFocus
import androidx.compose.ui.test.pressKey
import androidx.compose.ui.test.performKeyInput
import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.Column
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Info
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.assertHeightIsEqualTo
import androidx.compose.ui.test.*
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.material3.Text
import androidx.compose.material3.MaterialTheme
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.requiredWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import com.usesenko.app.ui.theme.SenkoMotion
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.foundation.background
import com.usesenko.app.ui.theme.senkoItemMotion
import com.usesenko.app.ui.theme.SenkoEntranceState
import com.usesenko.app.ui.theme.rememberSenkoEntrance
import com.usesenko.app.ui.theme.senkoEntrance
import com.usesenko.app.ui.theme.SenkoTheme
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoType
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.verticalScroll
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

/** Senko Style 1.0 components: sizes, font scale, loading, RTL order and the passing note. */
class StyleComponentTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()

    private fun themed(content: @androidx.compose.runtime.Composable () -> Unit) =
        compose.setContent { SenkoTheme(darkTheme = false) { content() } }

    private fun SemanticsNodeInteraction.heightDp(): Float = with(compose.density) { fetchSemanticsNode().size.height.toDp().value }

    @Test fun actionButtonHeights() {
        themed {
            Column {
                SenkoActionButton("Regular", Icons.Outlined.Add, {}, modifier = Modifier.testTag("regular"))
                SenkoActionButton("Compact", Icons.Outlined.Add, {}, size = SenkoActionSize.Compact, modifier = Modifier.testTag("compact"))
            }
        }
        assertEquals(48f, compose.onNodeWithTag("regular").heightDp(), 0.5f)
        // The compact action draws 40 dp inside a 48 dp touch area.
        assertEquals(48f, compose.onNodeWithTag("compact").heightDp(), 0.5f)
        assertEquals(40f, compose.onNode(hasTestTag("senko-action-visual") and hasAnyAncestor(hasTestTag("compact")), useUnmergedTree = true).heightDp(), 0.5f)
    }

    @Test fun actionButtonGrowsAtFontScale2() {
        compose.setContent {
            SenkoTheme(darkTheme = false) {
                CompositionLocalProvider(LocalDensity provides Density(LocalDensity.current.density, fontScale = 2f)) {
                    Box(Modifier.widthIn(max = 200.dp)) {
                        SenkoActionButton("Save all changes to this document", Icons.Outlined.Check, {}, modifier = Modifier.testTag("big"))
                    }
                }
            }
        }
        compose.waitForIdle()
        val results = mutableListOf<TextLayoutResult>()
        val label = compose.onNodeWithText("Save all changes to this document", useUnmergedTree = true).fetchSemanticsNode()
        label.config.getOrNull(SemanticsActions.GetTextLayoutResult)?.action?.invoke(results)
        assertTrue("no text layout", results.isNotEmpty())
        val layout = results.last()
        val buttonHeight = compose.onNodeWithTag("big").heightDp()
        assertTrue("label should wrap at font scale 2, lines=${layout.lineCount}", layout.lineCount > 1)
        assertTrue("button should grow past 48 dp, was $buttonHeight", buttonHeight > 48f)
        // Nothing clipped: the wrapped text is no taller than the button that holds it.
        val buttonPx = compose.onNodeWithTag("big").fetchSemanticsNode().size.height
        assertTrue("text ${label.size.height} px taller than button $buttonPx px", label.size.height <= buttonPx)
    }

    @Test fun typeRolesFollowTheAppTextSize() {
        var body = 0f
        var caption = 0f
        val scale = androidx.compose.runtime.mutableFloatStateOf(1.21f)
        compose.setContent {
            SenkoTheme(darkTheme = false, fontScale = scale.floatValue) {
                body = SenkoType.body.fontSize.value
                caption = SenkoType.emphasis(SenkoType.caption).fontSize.value
                Text("Label", style = SenkoType.body, modifier = Modifier.testTag("label"))
            }
        }
        compose.waitForIdle()
        assertEquals(15f * 1.21f, body, 0.01f)
        assertEquals(12f * 1.21f, caption, 0.01f)
        compose.runOnIdle { scale.floatValue = 1f }
        compose.waitForIdle()
        assertEquals(15f, body, 0.01f)
    }

    @Test fun actionButtonFillWidthStretchesTheCapsule() {
        themed {
            Box(Modifier.width(300.dp)) {
                Column {
                    SenkoActionButton("Save", Icons.Outlined.Check, {}, fillWidth = true, modifier = Modifier.fillMaxWidth().testTag("wide"))
                    SenkoActionButton("Save", Icons.Outlined.Check, {}, size = SenkoActionSize.Compact, fillWidth = true,
                        modifier = Modifier.fillMaxWidth().testTag("wide-compact"))
                    SenkoActionButton("Save", Icons.Outlined.Check, {}, modifier = Modifier.fillMaxWidth().testTag("narrow"))
                }
            }
        }
        fun visual(tag: String) = compose.onNode(hasTestTag("senko-action-visual") and hasAnyAncestor(hasTestTag(tag)), useUnmergedTree = true)
        fun SemanticsNodeInteraction.widthDp(): Float = with(compose.density) { fetchSemanticsNode().size.width.toDp().value }
        assertEquals(300f, visual("wide").widthDp(), 0.5f)
        assertEquals(48f, visual("wide").heightDp(), 0.5f)
        assertEquals(300f, visual("wide-compact").widthDp(), 0.5f)
        assertEquals(40f, visual("wide-compact").heightDp(), 0.5f)
        assertEquals(48f, compose.onNodeWithTag("wide-compact").heightDp(), 0.5f)
        assertTrue("without fillWidth the capsule wraps its content", visual("narrow").widthDp() < 200f)
    }

    @Test fun loadingActionButtonIgnoresClicks() {
        var clicks = 0
        themed { SenkoActionButton("Go", Icons.Outlined.Check, { clicks++ }, loading = true, modifier = Modifier.testTag("go")) }
        compose.onNodeWithTag("go").performClick()
        assertEquals(0, clicks)
        compose.onNodeWithTag("go").assertIsNotEnabled()
    }

    @Test fun compactShortcutKeepsItsTouchTargetAndLongPress() {
        var taps = 0
        themed {
            SenkoChip("Add an event", Icons.Outlined.Add, selected = null, onClick = { taps++ },
                compactIcon = true, onLongClick = {}, onLongClickLabel = "Edit shortcut", modifier = Modifier.testTag("shortcut"))
        }
        val chip = compose.onNodeWithTag("shortcut")
        assertEquals(48f, chip.heightDp(), 0.5f)
        assertEquals(40f, compose.onNodeWithTag("senko-chip-visual", useUnmergedTree = true).heightDp(), 0.5f)
        assertEquals("Edit shortcut", chip.fetchSemanticsNode().config.getOrNull(SemanticsActions.OnLongClick)?.label)
        // The top of the hit area lies outside the visible outline.
        chip.performTouchInput { click(androidx.compose.ui.geometry.Offset(center.x, 2f)) }
        compose.runOnIdle { assertEquals(1, taps) }
    }

    @Test fun scrollingToolbarChipStillFitsItsWholeLabel() {
        themed {
            Row(Modifier.width(120.dp).horizontalScroll(rememberScrollState())) {
                SenkoChip("Organize the files from last week", Icons.Outlined.Info, selected = null, onClick = {},
                    singleLine = true, trailing = Icons.Outlined.Close)
                SenkoActionButton("View all files", Icons.Outlined.Add, {},
                    arrangement = SenkoActionArrangement.Forward, fullWidth = false)
            }
        }
        for (label in listOf("Organize the files from last week", "View all files")) {
            val title = laidOut(label)
            assertFalse(label, title.hasVisualOverflow)
            assertFalse(label, title.isLineEllipsized(0))
        }
    }

    @Test fun wrappedControlsKeepTrailingIconsAtFullWidth() {
        var direction by mutableStateOf(LayoutDirection.Ltr)
        themed {
            CompositionLocalProvider(LocalLayoutDirection provides direction,
                LocalDensity provides Density(LocalDensity.current.density, fontScale = 2f)) {
                Column(Modifier.width(200.dp).verticalScroll(rememberScrollState())) {
                    SenkoChip("Organize the files from last week", Icons.Outlined.Info, selected = null, onClick = {},
                        compactIcon = true, trailing = Icons.Outlined.Close, modifier = Modifier.testTag("chip"))
                    SenkoActionButton("Find the plan that suits you", Icons.Outlined.Add, {},
                        arrangement = SenkoActionArrangement.Forward, fullWidth = false, modifier = Modifier.testTag("action"))
                }
            }
        }
        for (layout in listOf(LayoutDirection.Ltr, LayoutDirection.Rtl)) {
            compose.runOnIdle { direction = layout }
            compose.waitForIdle()
            val trailing = compose.onNodeWithTag("senko-chip-trailing", useUnmergedTree = true)
            val forward = compose.onNodeWithTag("senko-action-icon", useUnmergedTree = true)
            assertEquals(16f, trailing.widthDp(), 0.5f)
            assertEquals(18f, forward.widthDp(), 0.5f)
            for ((tag, icon) in listOf("chip" to trailing, "action" to forward)) {
                val face = compose.onNodeWithTag(tag)
                assertTrue(face.heightDp() > 48)
                val right = icon.fetchSemanticsNode().boundsInRoot.center.x > face.fetchSemanticsNode().boundsInRoot.center.x
                assertEquals(layout == LayoutDirection.Ltr, right)
            }
        }
    }

    @Test fun chipIconButtonSegmentedAreAtLeast48() {
        themed {
            Column {
                SenkoChip("Chip", Icons.Outlined.Add, selected = false, onClick = {}, modifier = Modifier.testTag("chip"))
                SenkoIconButton(Icons.Outlined.Add, "Add", {}, modifier = Modifier.testTag("icon"))
                SenkoSegmented(listOf(1 to "One", 2 to "Two"), 1, {}, modifier = Modifier.testTag("seg"))
            }
        }
        for (tag in listOf("chip", "icon", "seg")) assertTrue("$tag under 48", compose.onNodeWithTag(tag).heightDp() >= 47.5f)
        assertTrue(compose.onNodeWithTag("icon").fetchSemanticsNode().size.width >= with(compose.density) { 47.5.dp.roundToPx() })
    }

    @Test fun standaloneSpinnerIsItsOwnSize() {
        themed {
            Column {
                SenkoSpinner(modifier = Modifier.testTag("spinner"))
                SenkoSpinner(size = 16.dp, modifier = Modifier.testTag("spinner-small"))
            }
        }
        for ((tag, dp) in listOf("spinner" to 20f, "spinner-small" to 16f)) {
            val node = compose.onNodeWithTag(tag).fetchSemanticsNode()
            with(compose.density) {
                assertEquals("$tag width", dp, node.size.width.toDp().value, 0.5f)
                assertEquals("$tag height", dp, node.size.height.toDp().value, 0.5f)
            }
        }
    }

    @Test fun searchFieldTestTagIsOnTheEditableNode() {
        var text by mutableStateOf("")
        themed { SenkoSearchField(text, { text = it }, "Search languages", modifier = Modifier.testTag("box"), testTag = "field") }
        compose.onNodeWithTag("field").assert(SemanticsMatcher.keyIsDefined(SemanticsActions.SetText))
            .assertContentDescriptionContains("Search languages").performTextInput("ja")
        assertEquals("ja", text)
        compose.onNodeWithTag("box").assert(SemanticsMatcher.keyNotDefined(SemanticsActions.SetText))
    }

    @Test fun emptySearchFieldReadsItsPlaceholderOnce() {
        themed { SenkoSearchField("", {}, "Search languages", testTag = "field") }
        // One TalkBack stop: the editable node's description; the drawn hint has no semantics of its own.
        val withText = compose.onAllNodes(hasText("Search languages"), useUnmergedTree = true).fetchSemanticsNodes()
        val described = compose.onAllNodes(hasContentDescription("Search languages"), useUnmergedTree = true).fetchSemanticsNodes()
        assertEquals(0, withText.size)
        assertEquals(1, described.size)
        compose.onNodeWithTag("field").assertContentDescriptionContains("Search languages")
    }

    @Test fun iconButtonFillSlotTakesItsWholeSlot() {
        var taps = 0
        themed {
            androidx.compose.foundation.layout.Row(Modifier.width(300.dp)) {
                SenkoIconButton(Icons.Outlined.Add, "Wide", { taps++ }, selected = null,
                    modifier = Modifier.weight(1f).testTag("wide"), fillSlot = true)
                SenkoIconButton(Icons.Outlined.Close, "Plain", {}, selected = null, modifier = Modifier.testTag("plain"))
                SenkoIconButton("Count", {}, selected = null, modifier = Modifier.testTag("drawn")) { Text("3") }
            }
        }
        val wide = compose.onNodeWithTag("wide")
        assertEquals("wide fills its slot", 204f, with(compose.density) { wide.fetchSemanticsNode().size.width.toDp().value }, 0.5f)
        assertTrue(wide.heightDp() >= 47.5f)
        wide.assertContentDescriptionEquals("Wide").assert(SemanticsMatcher.expectValue(androidx.compose.ui.semantics.SemanticsProperties.Role, androidx.compose.ui.semantics.Role.Button))
        // a tap near the slot's edge, far outside a centred 48 dp circle, still lands
        wide.performTouchInput { click(androidx.compose.ui.geometry.Offset(4f, centerY)) }
        assertEquals(1, taps)
        assertEquals("plain stays 48", 48f, with(compose.density) { compose.onNodeWithTag("plain").fetchSemanticsNode().size.width.toDp().value }, 0.5f)
        compose.onNodeWithTag("drawn").assertContentDescriptionEquals("Count")
        assertEquals(48f, compose.onNodeWithTag("drawn").heightDp(), 0.5f)
    }

    @Test fun iconButtonToneDrawsItsColourRole() {
        // Each tone draws its glyph in its Style colour (ink default, ember, muted, error): each button's capture holds
        // its tone's exact colour.
        val expected = mutableMapOf<SenkoIconTone, Int>()
        themed {
            val scheme = MaterialTheme.colorScheme
            Row {
                SenkoIconTone.entries.forEach { tone ->
                    expected[tone] = tone.color().toArgb()
                    SenkoIconButton(Icons.Outlined.Delete, tone.name, {}, selected = null, tone = tone, modifier = Modifier.testTag("tone.${tone.name}"))
                }
            }
            check(scheme.error != scheme.onSurface)
        }
        for (tone in SenkoIconTone.entries) {
            val image = compose.onNodeWithTag("tone.${tone.name}").captureToImage().asAndroidBitmap()
            val want = expected.getValue(tone)
            var found = false
            for (x in 0 until image.width) for (y in 0 until image.height) if (image.getPixel(x, y) == want) found = true
            assertTrue("$tone glyph draws ${Integer.toHexString(want)}", found)
        }
        // The roles differ: ink is not error.
        assertNotEquals(expected[SenkoIconTone.Ink], expected[SenkoIconTone.Error])
    }

    /** The tagged node is the one TalkBack stop: it carries the name, the button role and the click, and no other node has the name. */
    @Test fun iconButtonNameRoleAndClickAreOnTheTaggedNode() {
        themed {
            Column {
                SenkoIconButton(Icons.Outlined.Add, "Vector name", {}, selected = null, modifier = Modifier.testTag("vector"))
                SenkoIconButton("Glyph name", {}, selected = null, modifier = Modifier.testTag("glyph")) { Text("3") }
                // Working: the glyph is the spinner, which has semantics of its own (a progress bar).
                SenkoIconButton("Working name", {}, selected = null, modifier = Modifier.testTag("working")) { SenkoSpinner() }
            }
        }
        for ((tag, name) in listOf("vector" to "Vector name", "glyph" to "Glyph name", "working" to "Working name")) {
            val node = compose.onNodeWithTag(tag, useUnmergedTree = true).fetchSemanticsNode()
            assertEquals("$tag: the name is on the tagged node", listOf(name),
                node.config.getOrNull(androidx.compose.ui.semantics.SemanticsProperties.ContentDescription))
            assertEquals(androidx.compose.ui.semantics.Role.Button, node.config.getOrNull(androidx.compose.ui.semantics.SemanticsProperties.Role))
            assertNotNull("$tag: the tagged node takes the click", node.config.getOrNull(SemanticsActions.OnClick))
            compose.onAllNodesWithContentDescription(name, useUnmergedTree = true).assertCountEquals(1)
            // What TalkBack reads: the tagged node merged with what sits under it. A glyph whose own semantics (the "3"
            // text, the spinner's progress) merge into the button changes what is read and moves the name onto a
            // child node, so the merged button may carry only its name, role and state.
            val merged = compose.onNodeWithTag(tag).fetchSemanticsNode().config
            for (key in listOf(androidx.compose.ui.semantics.SemanticsProperties.Text,
                    androidx.compose.ui.semantics.SemanticsProperties.ProgressBarRangeInfo)) {
                assertFalse("$tag: the glyph's ${key.name} reaches the button", key in merged)
            }
        }
    }

    @Test fun indeterminateBarIsIndeterminateAndTakesAShorterParent() {
        themed {
            Column {
                // Material widens a progress bar's semantics bounds for touch exploration, so the laid-out
                // height is read from a wrapper that takes the bar's own size.
                Box(Modifier.width(200.dp).testTag("barBox")) { SenkoProgressBar(Modifier.testTag("bar")) }
                Box(Modifier.width(200.dp).height(2.dp)) { Box(Modifier.testTag("stripBox")) { SenkoProgressBar() } }
            }
        }
        val bar = compose.onNodeWithTag("bar").fetchSemanticsNode()
        assertEquals(androidx.compose.ui.semantics.ProgressBarRangeInfo.Indeterminate,
            bar.config.getOrNull(androidx.compose.ui.semantics.SemanticsProperties.ProgressBarRangeInfo))
        assertEquals("bar height", 4f, compose.onNodeWithTag("barBox").heightDp(), 0.5f)
        assertEquals("strip height", 2f, compose.onNodeWithTag("stripBox").heightDp(), 0.5f)
    }

    @Test fun indeterminateBarUnderReduceMotionIsStillAndIndeterminate() {
        compose.mainClock.autoAdvance = false
        compose.setContent {
            SenkoTheme(darkTheme = false) {
                CompositionLocalProvider(com.usesenko.app.ui.theme.LocalReduceMotion provides true) {
                    Box(Modifier.width(200.dp).testTag("calmBox")) { SenkoProgressBar(Modifier.testTag("calm")) }
                }
            }
        }
        compose.mainClock.advanceTimeBy(300)
        val bar = compose.onNodeWithTag("calm").fetchSemanticsNode()
        assertEquals(androidx.compose.ui.semantics.ProgressBarRangeInfo.Indeterminate,
            bar.config.getOrNull(androidx.compose.ui.semantics.SemanticsProperties.ProgressBarRangeInfo))
        assertEquals("bar height", 4f, compose.onNodeWithTag("calmBox").heightDp(), 0.5f)
        // No sliding segment: the bar is one colour from end to end at any moment.
        for (time in listOf(0L, 700L)) {
            compose.mainClock.advanceTimeBy(time)
            val image = compose.onNodeWithTag("calmBox").captureToImage().asAndroidBitmap()
            val y = image.height / 2
            val start = image.getPixel(image.width / 8, y)
            assertEquals("middle at $time", start, image.getPixel(image.width / 2, y))
            assertEquals("end at $time", start, image.getPixel(image.width * 7 / 8, y))
        }
    }

    @Test fun sliderRowTouchHeight48() {
        themed { SenkoSliderRow("Size", 0.5f, {}, 0f..1f, "50 %", modifier = Modifier.testTag("slider")) }
        // The Slider itself carries the tag (not a wrapper), so this is its own touch bounds.
        val slider = compose.onNode(hasTestTag("senko-slider") and SemanticsMatcher.keyIsDefined(SemanticsActions.SetProgress), useUnmergedTree = true)
        assertTrue("slider h=${slider.heightDp()}", slider.heightDp() >= 47.5f)
    }

    @Test fun sliderFillEndsAtThumbCentre() {
        var value by mutableStateOf(0f)
        var rtl by mutableStateOf(false)
        compose.setContent {
            SenkoTheme(darkTheme = false) {
                CompositionLocalProvider(LocalLayoutDirection provides if (rtl) LayoutDirection.Rtl else LayoutDirection.Ltr) {
                    Box(Modifier.width(300.dp)) { SenkoSliderRow("Size", value, { value = it }, 0f..1f, "x") }
                }
            }
        }
        val onePx = with(compose.density) { 1.dp.toPx() }
        for (direction in listOf(false, true)) for (v in listOf(0f, 0.5f, 1f)) {
            compose.runOnIdle { rtl = direction; value = v }
            compose.waitForIdle()
            // positionInRoot + size: a zero-width fill reports empty bounds, but its position is still where it starts.
            val thumbNode = compose.onNodeWithTag("senko-slider-thumb", useUnmergedTree = true).fetchSemanticsNode()
            val fillNode = compose.onNodeWithTag("senko-slider-fill", useUnmergedTree = true).fetchSemanticsNode()
            val thumbCentre = thumbNode.positionInRoot.x + thumbNode.size.width / 2f
            val fillEnd = fillNode.positionInRoot.x + if (direction) 0f else fillNode.size.width.toFloat()
            assertEquals("value $v rtl $direction", thumbCentre, fillEnd, onePx)
        }
    }

    @Test fun dialogActionsCarryIcons() {
        themed {
            SenkoDialog("Delete?", "Gone for good.", listOf(
                SenkoDialogAction("Cancel", Icons.Outlined.Close) {},
                SenkoDialogAction("Delete", Icons.Outlined.Check, SenkoActionKind.Destructive) {},
            ), onDismiss = {})
        }
        for (label in listOf("Cancel", "Delete")) {
            compose.onNode(hasClickAction() and hasText(label)).assertExists()
        }
        for (index in 0..1) {
            compose.onNode(hasTestTag("senko-action-icon") and hasAnyAncestor(hasTestTag("senko-dialog-action.$index")), useUnmergedTree = true).assertExists()
        }
    }

    /** A note host under a stopped clock, with its first note one frame in. */
    private fun shownPassingNote(reduceMotion: Boolean, durationMillis: Long): SenkoPassingNoteState {
        lateinit var state: SenkoPassingNoteState
        compose.mainClock.autoAdvance = false
        themed {
            CompositionLocalProvider(com.usesenko.app.ui.theme.LocalReduceMotion provides reduceMotion) {
                state = rememberSenkoPassingNoteState()
                SenkoPassingNoteHost(state)
            }
        }
        compose.runOnIdle { state.show("Copied", Icons.Outlined.Check, durationMillis) }
        compose.mainClock.advanceTimeByFrame()
        return state
    }

    @Test fun passingNoteRisesIntoPlace() {
        shownPassingNote(reduceMotion = false, durationMillis = 60_000)
        val entering = top("senko-passing-note")
        compose.mainClock.advanceTimeBy(SenkoMotion.STANDARD + 32L)
        val resting = top("senko-passing-note")
        val rise = with(compose.density) { SenkoMotion.RISE.dp.roundToPx() }
        assertTrue("starts below its resting place: $entering, rest $resting", entering > resting)
        assertTrue("starts no further than the rise below: $entering, rest $resting", entering - resting <= rise)
    }

    @Test fun passingNoteLeavesOverTheQuickExit() {
        val duration = 1_000L
        shownPassingNote(reduceMotion = false, durationMillis = duration)
        compose.mainClock.advanceTimeBy(duration - 100)
        compose.onNodeWithTag("senko-passing-note").assertExists()
        compose.mainClock.advanceTimeBy(100 + SenkoMotion.QUICK / 2L)
        compose.onNodeWithTag("senko-passing-note").assertExists()
        compose.mainClock.advanceTimeBy(SenkoMotion.exitOf(SenkoMotion.STANDARD) + 32L - SenkoMotion.QUICK / 2L)
        compose.onNodeWithTag("senko-passing-note").assertDoesNotExist()
    }

    @Test fun passingNoteDoesNotMoveUnderReducedMotion() {
        shownPassingNote(reduceMotion = true, durationMillis = 60_000)
        val entering = top("senko-passing-note")
        compose.mainClock.advanceTimeBy(SenkoMotion.STANDARD + 32L)
        assertEquals(top("senko-passing-note"), entering, 0f)
    }

    @Test fun passingNoteReplacesPrevious() {
        lateinit var state: SenkoPassingNoteState
        compose.mainClock.autoAdvance = false
        themed {
            state = rememberSenkoPassingNoteState()
            SenkoPassingNoteHost(state)
        }
        compose.runOnIdle { state.show("First", Icons.Outlined.Check, 60_000) }
        compose.mainClock.advanceTimeByFrame()
        compose.runOnIdle { state.show("Second", Icons.Outlined.Check, 60_000) }
        compose.mainClock.advanceTimeByFrame()
        compose.onAllNodesWithTag("senko-passing-note").assertCountEquals(1)
        compose.onNodeWithText("Second").assertExists()
        compose.onNodeWithText("First").assertDoesNotExist()
    }

    @Test fun rightToLeftPutsIconFirstInReadingOrder() {
        compose.setContent {
            SenkoTheme(darkTheme = false) {
                CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Rtl) {
                    SenkoChip("Label", Icons.Outlined.Add, selected = false, onClick = {}, modifier = Modifier.testTag("chip"))
                }
            }
        }
        val inChip = hasAnyAncestor(hasTestTag("chip"))
        val icon = compose.onNode(hasTestTag("senko-chip-icon") and inChip, useUnmergedTree = true)
            .fetchSemanticsNode().boundsInRoot
        val label = compose.onNode(hasText("Label") and inChip, useUnmergedTree = true)
            .fetchSemanticsNode().boundsInRoot
        assertTrue("icon should be right of label in RTL", icon.left >= label.right - 0.5f)
    }

    @Test fun fieldCarriesItsLabelTagAndError() {
        themed {
            Column {
                SenkoField("Name", "", {}, placeholder = "Your name", modifier = Modifier.testTag("caller.field"))
                SenkoField("Key", "abc", {}, isError = true, supportingText = "Key is not valid", testTag = "key.field")
            }
        }
        // The label belongs to the node that takes text, as an outlined field's label did.
        compose.onNode(hasSetTextAction() and hasText("Name")).assertExists()
        compose.onNode(hasSetTextAction() and hasText("Key")).assertExists()
        // A caller's tag, in the modifier or the testTag parameter, lands on that node.
        compose.onNodeWithTag("caller.field").assert(hasSetTextAction())
        compose.onNodeWithTag("key.field").assert(hasSetTextAction())
        // The help line of a field in error is its error.
        compose.onNodeWithTag("key.field").assert(SemanticsMatcher.expectValue(androidx.compose.ui.semantics.SemanticsProperties.Error, "Key is not valid"))
    }

    @Test fun actionChipHasNoSelectedStateAndKeepsItsLongPressLabel() {
        themed {
            Column {
                SenkoChip("Action", Icons.Outlined.Add, selected = null, onClick = {}, modifier = Modifier.testTag("action"),
                    onLongClick = {}, onLongClickLabel = "Edit Action shortcut")
                SenkoChip("Off", Icons.Outlined.Add, selected = false, onClick = {}, modifier = Modifier.testTag("off"))
                SenkoChip("On", Icons.Outlined.Add, selected = true, onClick = {}, modifier = Modifier.testTag("on"))
            }
        }
        val selected = androidx.compose.ui.semantics.SemanticsProperties.Selected
        val action = compose.onNodeWithTag("action").fetchSemanticsNode().config
        assertNull("an action chip announces no selected state", action.getOrNull(selected))
        assertEquals("Edit Action shortcut", action.getOrNull(SemanticsActions.OnLongClick)?.label)
        compose.onNodeWithTag("off").assert(SemanticsMatcher.expectValue(selected, false))
        compose.onNodeWithTag("on").assert(SemanticsMatcher.expectValue(selected, true))
    }

    @Test fun forwardArrangementPutsTheIconAtTheEnd() {
        var current by mutableStateOf(LayoutDirection.Ltr)
        compose.setContent {
            SenkoTheme(darkTheme = false) {
                CompositionLocalProvider(LocalLayoutDirection provides current) {
                    Box(Modifier.width(320.dp)) {
                        SenkoActionButton("Next", Icons.Outlined.Add, {}, modifier = Modifier.fillMaxWidth().testTag("next"),
                            arrangement = SenkoActionArrangement.Forward)
                    }
                }
            }
        }
        for (direction in listOf(LayoutDirection.Ltr, LayoutDirection.Rtl)) {
            compose.runOnIdle { current = direction }
            compose.waitForIdle()
            val root = compose.onNodeWithTag("next").fetchSemanticsNode().boundsInRoot
            val icon = compose.onNode(hasTestTag("senko-action-icon"), useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
            val label = compose.onNode(hasText("Next"), useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
            assertEquals("full width", 320f, with(compose.density) { root.width.toDp().value }, 0.5f)
            if (direction == LayoutDirection.Ltr) assertTrue("LTR: icon after the label", icon.left >= label.right - 0.5f)
            else assertTrue("RTL: icon before the label, at the physical left", icon.right <= label.left + 0.5f)
        }
    }

    private fun visual(tag: String) =
        compose.onNode(hasTestTag("senko-action-visual") and hasAnyAncestor(hasTestTag(tag)), useUnmergedTree = true)

    private fun SemanticsNodeInteraction.widthDp(): Float = with(compose.density) { fetchSemanticsNode().size.width.toDp().value }

    @Test fun compactLoadingSwapsTheIconForTheSpinner() {
        themed {
            SenkoActionButton("Send", Icons.Outlined.Check, {}, size = SenkoActionSize.Compact, loading = true, fillWidth = true,
                modifier = Modifier.fillMaxWidth().testTag("send"))
        }
        compose.onNode(hasTestTag("senko-action-icon") and hasAnyAncestor(hasTestTag("send")), useUnmergedTree = true).assertDoesNotExist()
        assertEquals(40f, visual("send").heightDp(), 0.5f)
        compose.onNodeWithTag("send").assertIsNotEnabled()
    }

    @Test fun denseCompactNarrowsPaddingAndGap() {
        themed {
            Column {
                SenkoActionButton("Directions", Icons.Outlined.Add, {}, size = SenkoActionSize.Compact, modifier = Modifier.testTag("plain"))
                SenkoActionButton("Directions", Icons.Outlined.Add, {}, size = SenkoActionSize.Compact, dense = true, modifier = Modifier.testTag("dense"))
                SenkoActionButton("Directions", Icons.Outlined.Add, {}, dense = true, modifier = Modifier.testTag("regular"))
                SenkoActionButton("Directions", Icons.Outlined.Add, {}, modifier = Modifier.testTag("regular-plain"))
            }
        }
        // 20 -> 12 on each side and 8 -> 6 between icon and label.
        assertEquals(18f, visual("plain").widthDp() - visual("dense").widthDp(), 0.5f)
        // Dense applies to the compact size only.
        assertEquals(visual("regular-plain").widthDp(), visual("regular").widthDp(), 0.5f)
    }

    @Test fun forwardKeepsTheLabelWidthWhenNotFullWidth() {
        themed {
            Box(Modifier.width(300.dp)) {
                Column {
                    SenkoActionButton("View all", Icons.Outlined.Add, {}, kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact,
                        arrangement = SenkoActionArrangement.Forward, modifier = Modifier.testTag("full"))
                    SenkoActionButton("View all", Icons.Outlined.Add, {}, kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact,
                        arrangement = SenkoActionArrangement.Forward, fullWidth = false, modifier = Modifier.testTag("label"))
                }
            }
        }
        assertEquals(300f, visual("full").widthDp(), 0.5f)
        assertTrue("fullWidth = false wraps the label", visual("label").widthDp() < 150f)
        val label = compose.onNode(hasText("View all") and hasAnyAncestor(hasTestTag("label")), useUnmergedTree = true)
            .fetchSemanticsNode().boundsInRoot
        val icon = compose.onNode(hasTestTag("senko-action-icon") and hasAnyAncestor(hasTestTag("label")), useUnmergedTree = true)
            .fetchSemanticsNode().boundsInRoot
        assertTrue("the icon stays after the label", icon.left >= label.right - 0.5f)
    }

    @Test fun valueChipHasNoIconAndReadsAsACheckbox() {
        var taps = 0
        themed {
            Column {
                SenkoChip("18%", null, selected = true, onClick = { taps++ }, value = true, modifier = Modifier.testTag("on"))
                SenkoChip("20%", null, selected = false, onClick = { taps++ }, value = true, modifier = Modifier.testTag("off"))
            }
        }
        compose.onNode(hasTestTag("senko-chip-icon"), useUnmergedTree = true).assertDoesNotExist()
        val checkbox = SemanticsMatcher.expectValue(androidx.compose.ui.semantics.SemanticsProperties.Role,
            androidx.compose.ui.semantics.Role.Checkbox)
        compose.onNodeWithTag("on").assert(checkbox).assertIsSelected()
        compose.onNodeWithTag("off").assert(checkbox).assertIsNotSelected().performClick()
        assertEquals(1, taps)
        assertEquals(48f, compose.onNodeWithTag("on").heightDp(), 0.5f)
        assertTrue("a value chip stays narrow", compose.onNodeWithTag("on").widthDp() < 60f)
    }

    @Test fun iconButtonWithoutSelectionStateAnnouncesNone() {
        themed {
            Column {
                // No selected argument: the default is the plain action.
                SenkoIconButton(Icons.Outlined.Add, "Next", {}, modifier = Modifier.testTag("plain"))
                SenkoIconButton("Count", {}, modifier = Modifier.testTag("plainDrawn")) { Text("3") }
                SenkoIconButton(Icons.Outlined.Add, "Bold", {}, selected = false, modifier = Modifier.testTag("off"))
                SenkoIconButton(Icons.Outlined.Add, "Italic", {}, selected = true, modifier = Modifier.testTag("on"))
                SenkoIconButton(Icons.Outlined.Add, "Ripple", {}, selected = true, toggle = true, modifier = Modifier.testTag("toggle"))
            }
        }
        val selected = androidx.compose.ui.semantics.SemanticsProperties.Selected
        compose.onNodeWithTag("plain").assert(SemanticsMatcher.keyNotDefined(selected))
        compose.onNodeWithTag("plainDrawn").assert(SemanticsMatcher.keyNotDefined(selected))
        compose.onNodeWithTag("off").assertIsNotSelected()
        compose.onNodeWithTag("on").assertIsSelected()
        compose.onNodeWithTag("toggle").assertIsOn()
    }

    @Test fun segmentedOptionTagNamesEachSegment() {
        var chosen by mutableIntStateOf(1)
        themed { SenkoSegmented(listOf(1 to "One", 2 to "Two", 3 to "Three"), chosen, { chosen = it }, optionTag = { "seg.$it" }) }
        for (option in 1..3) compose.onNodeWithTag("seg.$option").assertExists()
        compose.onNodeWithTag("seg.3").performClick()
        compose.runOnIdle { assertEquals(3, chosen) }
        compose.onNodeWithTag("seg.3").assertIsSelected()
    }

    @Test fun segmentedOptionIconDrawsBeforeTheLabelAndKeepsTheSegment() {
        var chosen by mutableIntStateOf(1)
        themed {
            Box(Modifier.width(300.dp)) {
                SenkoSegmented(listOf(1 to "Paint", 2 to "Erase"), chosen, { chosen = it }, optionTag = { "seg.$it" },
                    optionIcon = { if (it == 1) Icons.Outlined.Add else Icons.Outlined.Check })
            }
        }
        val icons = compose.onAllNodesWithTag("senko-segment-icon", useUnmergedTree = true).fetchSemanticsNodes()
        assertEquals(2, icons.size)
        assertEquals(18f, icons[0].size.width / compose.density.density, 0.5f)
        // The glyph leads its label, and the segment is still a 48 dp radio choice.
        val label = compose.onNodeWithText("Paint", useUnmergedTree = true).fetchSemanticsNode()
        assertTrue(icons[0].positionInRoot.x < label.positionInRoot.x)
        assertEquals(48f, compose.onNodeWithTag("seg.1").heightDp(), 0.5f)
        compose.onNodeWithTag("seg.2").performClick()
        compose.runOnIdle { assertEquals(2, chosen) }
        compose.onNodeWithTag("seg.2").assertIsSelected()
    }

    @Test fun chipLeadingContentAndTrailingGlyphKeepTheChip() {
        var taps = 0
        themed {
            Column {
                SenkoChip("Layer 1", null, selected = false, onClick = { taps++ }, modifier = Modifier.testTag("layer"),
                    leading = { Box(Modifier.size(24.dp).testTag("thumb")) }, trailing = Icons.Outlined.Add, onClickLabel = "Open layers")
                SenkoChip("Hidden name", null, selected = true, onClick = {}, modifier = Modifier.testTag("bare"),
                    leading = { Box(Modifier.size(24.dp)) }, showsLabel = false)
            }
        }
        compose.onNodeWithTag("thumb", useUnmergedTree = true).assertExists()
        compose.onNodeWithTag("senko-chip-trailing", useUnmergedTree = true).assertExists()
        compose.onNodeWithTag("senko-chip-icon", useUnmergedTree = true).assertDoesNotExist()
        assertEquals(48f, compose.onNodeWithTag("layer").heightDp(), 0.5f)
        val click = compose.onNodeWithTag("layer").fetchSemanticsNode().config[androidx.compose.ui.semantics.SemanticsActions.OnClick]
        assertEquals("Open layers", click.label)
        compose.onNodeWithTag("layer").performClick(); assertEquals(1, taps)
        // No visible name: TalkBack still reads it, and the chip keeps its selected state.
        compose.onNodeWithText("Hidden name").assertDoesNotExist()
        compose.onNodeWithTag("bare").assert(hasContentDescription("Hidden name")).assertIsSelected()
    }

    @Test fun sheetHeaderIsAtLeast56AndKeepsTheTitleClearOfTheActions() {
        themed {
            Box(Modifier.width(360.dp)) {
                SenkoSheetHeader({ Text("A title long enough to run under both of the actions on a phone", Modifier.testTag("title")) },
                    leading = { Text("L") }, trailing = { Text("T") }, modifier = Modifier.testTag("header"))
            }
        }
        assertTrue(compose.onNodeWithTag("header").heightDp() >= 56f)
        val slot = compose.onNodeWithTag("senko-sheet-title", useUnmergedTree = true).fetchSemanticsNode()
        val header = compose.onNodeWithTag("header").fetchSemanticsNode()
        val start = (slot.positionInRoot.x - header.positionInRoot.x) / compose.density.density
        // 8 dp padding, then the title's 96 dp inset each side: the title slot itself starts 104 in.
        val title = compose.onNodeWithTag("title").fetchSemanticsNode()
        assertTrue("title starts ${(title.positionInRoot.x - header.positionInRoot.x) / compose.density.density}",
            (title.positionInRoot.x - header.positionInRoot.x) / compose.density.density >= 8f + 96f - 0.5f)
        assertTrue("title ends", (title.positionInRoot.x + title.size.width - header.positionInRoot.x) / compose.density.density <= 360f - 8f - 96f + 0.5f)
        assertEquals(8f + 96f, start, 0.5f)
    }

    @Test fun sliderMonospacedDigitsAndLabelStyleReachTheValueText() {
        themed {
            Column {
                SenkoSliderRow("Mono", 0.5f, {}, 0f..1f, "50%", monospacedDigits = true, modifier = Modifier.testTag("mono"))
                SenkoSliderRow("Plain", 0.5f, {}, 0f..1f, "50%", labelStyle = SenkoType.headlinePlain, modifier = Modifier.testTag("plain"))
            }
        }
        fun style(row: String): androidx.compose.ui.text.TextStyle {
            val node = compose.onAllNodesWithTag("senko-slider-value", useUnmergedTree = true).fetchSemanticsNodes()
                .first { n -> generateSequence(n) { it.parent }.any { it.config.getOrNull(androidx.compose.ui.semantics.SemanticsProperties.TestTag) == row } }
            val results = mutableListOf<androidx.compose.ui.text.TextLayoutResult>()
            node.config[androidx.compose.ui.semantics.SemanticsActions.GetTextLayoutResult].action!!.invoke(results)
            return results.first().layoutInput.style
        }
        assertEquals("tnum", style("mono").fontFeatureSettings)
        assertNull(style("plain").fontFeatureSettings)
        assertEquals(17f, style("plain").fontSize.value, 0.01f)
        assertEquals(13f, style("mono").fontSize.value, 0.01f)
    }

    @Test fun sliderTagSitsOnTheSliderNode() {
        var value by mutableStateOf(0.2f)
        themed { Box(Modifier.width(300.dp)) { SenkoSliderRow("Opacity", value, { value = it }, 0f..1f, "20%", showsLabel = false, sliderTag = "my.slider") } }
        compose.onNodeWithTag("my.slider").assert(hasContentDescription("Opacity"))
        compose.onNodeWithTag("my.slider").performSemanticsAction(androidx.compose.ui.semantics.SemanticsActions.SetProgress) { it(0.8f) }
        compose.runOnIdle { assertEquals(0.8f, value, 0.01f) }
    }

    @OptIn(ExperimentalTestApi::class)
    @Test fun adjustRulerDragsSetsAndNudges() {
        val drags = mutableListOf<Double>(); var ends = 0; val sets = mutableListOf<Double>()
        themed {
            Box(Modifier.width(300.dp)) {
                SenkoAdjustRuler("Exposure", 0.0, -100.0..100.0, "0", onDrag = { drags += it }, onDragEnd = { ends++ }, onSet = { sets += it },
                    Modifier.fillMaxWidth(), origin = 0.0, nudge = 5.0, tag = "ruler")
            }
        }
        val node = compose.onNodeWithTag("ruler")
        node.assert(hasContentDescription("Exposure"))
        assertEquals(48f, node.heightDp(), 0.5f)
        node.performTouchInput { swipe(centerLeft + androidx.compose.ui.geometry.Offset(20f, 0f), centerRight - androidx.compose.ui.geometry.Offset(20f, 0f), 300) }
        compose.runOnIdle { assertTrue("drags $drags", drags.size > 1 && drags.last() > 50.0); assertEquals(1, ends) }
        // A vertical drag is left to the scroll around it.
        drags.clear()
        node.performTouchInput { swipe(topCenter, bottomCenter, 200) }
        compose.runOnIdle { assertTrue("vertical drags $drags", drags.isEmpty()) }
        node.performSemanticsAction(androidx.compose.ui.semantics.SemanticsActions.SetProgress) { it(40f) }
        compose.runOnIdle { assertEquals(40.0, sets.last(), 0.001) }
        node.requestFocus()
        node.performKeyInput { pressKey(androidx.compose.ui.input.key.Key.DirectionRight) }
        compose.runOnIdle { assertEquals(5.0, sets.last(), 0.001) }
    }

    @Test fun adjustReadoutShrinksALongValueTo60PercentOfMicroAtMost() {
        // The 30 dp ring leaves 22 dp for the text. "−100" at `micro` (11) needs about 26: it fits only shrunk.
        // A value that would need less than 60% of micro stops at the floor and clips rather than going smaller.
        // The long value's own width at the 60% floor and at full micro, measured in the readout's style.
        var atFloor = 0f; var atMicro = 0f
        themed {
            val measurer = androidx.compose.ui.text.rememberTextMeasurer()
            val style = MaterialTheme.typography.labelSmall.copy(fontFeatureSettings = "tnum", fontWeight = androidx.compose.ui.text.font.FontWeight.Medium)
            atFloor = measurer.measure("−1000000000000000", style.copy(fontSize = SenkoType.micro.fontSize * 0.6f)).size.width.toFloat()
            atMicro = measurer.measure("−1000000000000000", style.copy(fontSize = SenkoType.micro.fontSize)).size.width.toFloat()
            Column {
                Box(Modifier.size(30.dp)) { SenkoAdjustDialReadout("−100", Color.Black) }
                Box(Modifier.size(30.dp)) { SenkoAdjustDialReadout("−1000000000000000", Color.Black) }
            }
        }
        fun layout(index: Int): androidx.compose.ui.text.TextLayoutResult {
            val results = mutableListOf<androidx.compose.ui.text.TextLayoutResult>()
            compose.onAllNodesWithTag("senko-adjust-readout", useUnmergedTree = true).fetchSemanticsNodes()[index]
                .config[androidx.compose.ui.semantics.SemanticsActions.GetTextLayoutResult].action!!.invoke(results)
            return results.first()
        }
        assertFalse("−100 clips", layout(0).hasVisualOverflow)
        assertTrue("the floor value does not clip, so the shrink has no floor", layout(1).hasVisualOverflow)
        // The floor is 60% of micro (11 → 6.6 sp): the long value is laid out at the floor's width, not micro's.
        val laid = layout(1).multiParagraph.maxIntrinsicWidth
        assertEquals("laid out at 60% of micro ($atFloor px), not micro ($atMicro px)", atFloor, laid, 2f)
    }

    /** Photos' Move toggles read as switches, Selection's shape and mode as radio buttons (fix round 3). */
    @Test fun chipRoleFormsAreSwitchAndRadio() {
        var snap by mutableStateOf(false)
        themed {
            Column {
                SenkoChip("Snap", Icons.Outlined.Add, selected = snap, onClick = { snap = !snap }, modifier = Modifier.testTag("switch"),
                    role = SenkoChipRole.Switch)
                SenkoChip("Ellipse", Icons.Outlined.Add, selected = true, onClick = {}, modifier = Modifier.testTag("radio"), showsLabel = false,
                    role = SenkoChipRole.Radio)
                SenkoChip("Filter", Icons.Outlined.Add, selected = true, onClick = {}, modifier = Modifier.testTag("button"))
            }
        }
        val props = androidx.compose.ui.semantics.SemanticsProperties
        compose.onNodeWithTag("switch").assert(SemanticsMatcher.expectValue(props.Role, androidx.compose.ui.semantics.Role.Switch))
            .assert(SemanticsMatcher.expectValue(props.ToggleableState, androidx.compose.ui.state.ToggleableState.Off))
        assertNull("a switch announces on or off, not selected",
            compose.onNodeWithTag("switch").fetchSemanticsNode().config.getOrNull(props.Selected))
        compose.onNodeWithTag("switch").performClick()
        compose.onNodeWithTag("switch").assert(SemanticsMatcher.expectValue(props.ToggleableState, androidx.compose.ui.state.ToggleableState.On))
        compose.runOnIdle { assertTrue(snap) }
        compose.onNodeWithTag("radio").assert(SemanticsMatcher.expectValue(props.Role, androidx.compose.ui.semantics.Role.RadioButton))
            .assertIsSelected().assert(hasContentDescription("Ellipse"))
        compose.onNodeWithTag("button").assert(SemanticsMatcher.expectValue(props.Role, androidx.compose.ui.semantics.Role.Button)).assertIsSelected()
    }

    /** The armed eyedropper: an action chip with a trailing ✕ announces no selected state, and a tap still acts. */
    @Test fun chipTrailingGlyphOnAnActionChip() {
        var taps = 0
        themed {
            SenkoChip("Tap a color", Icons.Outlined.Info, selected = null, onClick = { taps++ }, modifier = Modifier.testTag("armed"),
                trailing = Icons.Outlined.Close)
        }
        compose.onNodeWithTag("senko-chip-trailing", useUnmergedTree = true).assertExists()
        assertNull(compose.onNodeWithTag("armed").fetchSemanticsNode().config.getOrNull(androidx.compose.ui.semantics.SemanticsProperties.Selected))
        compose.onNodeWithTag("armed").performClick()
        compose.runOnIdle { assertEquals(1, taps) }
    }

    /** `emberIcon` draws the chip's glyph in primary: the capture holds ember with it and none without it. */
    @Test fun chipEmberIconTintsTheGlyph() {
        var ember = 0
        themed {
            ember = MaterialTheme.colorScheme.primary.toArgb()
            Row {
                SenkoChip("Split", Icons.Outlined.Delete, selected = null, onClick = {}, modifier = Modifier.testTag("ember"), emberIcon = true)
                SenkoChip("Split", Icons.Outlined.Delete, selected = null, onClick = {}, modifier = Modifier.testTag("ink"))
            }
        }
        fun holdsEmber(tag: String): Boolean {
            val image = compose.onNodeWithTag(tag).captureToImage().asAndroidBitmap()
            for (x in 0 until image.width) for (y in 0 until image.height) if (image.getPixel(x, y) == ember) return true
            return false
        }
        assertTrue("the ember chip's glyph is primary", holdsEmber("ember"))
        assertFalse("the plain chip draws no primary", holdsEmber("ink"))
    }

    /** The label of [text] as laid out (its style and line count), from the unmerged tree. */
    private fun laidOut(text: String): TextLayoutResult {
        val results = mutableListOf<TextLayoutResult>()
        compose.onNodeWithText(text, useUnmergedTree = true).fetchSemanticsNode()
            .config[SemanticsActions.GetTextLayoutResult].action!!.invoke(results)
        return results.last()
    }

    /** Videos' "+ Media": emberLabel draws a Secondary action's label (and glyph) in primary; without it, no primary. */
    @Test fun actionButtonEmberLabelIsPrimaryOnSecondary() {
        var ember = 0
        themed {
            ember = MaterialTheme.colorScheme.primary.toArgb()
            Column {
                SenkoActionButton("Media", Icons.Outlined.Add, {}, kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact,
                    emberLabel = true, modifier = Modifier.testTag("ember"))
                SenkoActionButton("Plain", Icons.Outlined.Add, {}, kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact,
                    modifier = Modifier.testTag("ink"))
            }
        }
        assertEquals(ember, laidOut("Media").layoutInput.style.color.toArgb())
        assertNotEquals(ember, laidOut("Plain").layoutInput.style.color.toArgb())
    }

    /** bodyLabel keeps a compact action's label at body emphasis; without it the compact label is caption. */
    @Test fun actionButtonBodyLabelKeepsBodySize() {
        var body = androidx.compose.ui.unit.TextUnit.Unspecified
        var caption = androidx.compose.ui.unit.TextUnit.Unspecified
        themed {
            body = SenkoType.body.fontSize
            caption = SenkoType.caption.fontSize
            Column {
                SenkoActionButton("Body", Icons.Outlined.Add, {}, kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, bodyLabel = true)
                SenkoActionButton("Caption", Icons.Outlined.Add, {}, kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
            }
        }
        assertNotEquals(body, caption)
        assertEquals(body, laidOut("Body").layoutInput.style.fontSize)
        assertEquals(caption, laidOut("Caption").layoutInput.style.fontSize)
    }

    /** singleLine keeps a chip's label on one line at font scale 2 in a narrow row; the plain chip wraps there. */
    @Test fun chipSingleLineStaysOneLineAtFontScale2() {
        compose.setContent {
            SenkoTheme(darkTheme = false) {
                CompositionLocalProvider(LocalDensity provides Density(LocalDensity.current.density, fontScale = 2f)) {
                    Column(Modifier.width(160.dp)) {
                        SenkoChip("Split the clip here", Icons.Outlined.Add, selected = null, onClick = {}, singleLine = true,
                            modifier = Modifier.testTag("one"))
                        SenkoChip("Wrap the clip here", Icons.Outlined.Add, selected = null, onClick = {}, modifier = Modifier.testTag("wraps"))
                    }
                }
            }
        }
        compose.waitForIdle()
        assertEquals("the singleLine chip keeps one line", 1, laidOut("Split the clip here").lineCount)
        assertTrue("the plain chip wraps in the same room", laidOut("Wrap the clip here").lineCount > 1)
    }

    /** Code's find field: the TextFieldValue form keeps the caller's selection (the String form cannot carry one). */
    @Test fun searchFieldValueFormKeepsTheSelection() {
        var value by mutableStateOf(androidx.compose.ui.text.input.TextFieldValue("needle", androidx.compose.ui.text.TextRange(1, 4)))
        themed { SenkoSearchField(value, { value = it }, "Find", Modifier.testTag("frame"), testTag = "find", icon = null) }
        val props = androidx.compose.ui.semantics.SemanticsProperties
        val node = compose.onNodeWithTag("find")
        assertEquals(androidx.compose.ui.text.TextRange(1, 4), node.fetchSemanticsNode().config[props.TextSelectionRange])
        node.performTextReplacement("hay")
        compose.waitForIdle()
        assertEquals("hay", value.text)
        assertEquals(48f, compose.onNodeWithTag("frame").heightDp(), 1f)
    }

    /** Code's language-server chip: the status form is drawn 30 dp tall with a 16 dp glyph and a micro label; the
     *  ordinary chip is 48. */
    @Test fun chipStatusFormIsThirtyHigh() {
        var micro = androidx.compose.ui.unit.TextUnit.Unspecified
        var tapped = 0
        themed {
            micro = SenkoType.micro.fontSize
            Column {
                SenkoChip("Pyright · Ready", Icons.Outlined.Check, selected = null, onClick = { tapped++ }, status = true,
                    modifier = Modifier.testTag("status"))
                SenkoChip("Pyright · Ready", Icons.Outlined.Add, selected = null, onClick = {}, modifier = Modifier.testTag("chip"))
            }
        }
        assertEquals(30f, compose.onNodeWithTag("status").heightDp(), 0.5f)
        assertEquals(48f, compose.onNodeWithTag("chip").heightDp(), 0.5f)
        val icon = compose.onNode(hasTestTag("senko-chip-icon") and hasAnyAncestor(hasTestTag("status")), useUnmergedTree = true)
        assertEquals(16f, icon.heightDp(), 0.5f)
        assertEquals(micro, compose.onAllNodesWithText("Pyright · Ready", useUnmergedTree = true).fetchSemanticsNodes().first().let {
            val results = mutableListOf<TextLayoutResult>(); it.config[SemanticsActions.GetTextLayoutResult].action!!.invoke(results)
            results.last().layoutInput.style.fontSize
        })
        compose.onNodeWithTag("status").assert(SemanticsMatcher.expectValue(androidx.compose.ui.semantics.SemanticsProperties.Role,
            androidx.compose.ui.semantics.Role.Button)).performClick()
        assertEquals(1, tapped)
    }

    /** The accent card draws its one border in primary; the plain card draws no primary. */
    @Test fun cardAccentBorderIsPrimary() {
        var ember = 0
        themed {
            ember = MaterialTheme.colorScheme.primary.toArgb()
            Column {
                Box(Modifier.size(80.dp).senkoCard(accent = true).testTag("accent"))
                Box(Modifier.size(80.dp).senkoCard().testTag("plain"))
            }
        }
        fun holdsEmber(tag: String): Boolean {
            val image = compose.onNodeWithTag(tag).captureToImage().asAndroidBitmap()
            for (x in 0 until image.width) for (y in 0 until image.height) if (image.getPixel(x, y) == ember) return true
            return false
        }
        assertTrue("the accent card's border is primary", holdsEmber("accent"))
        assertFalse("the plain card draws no primary", holdsEmber("plain"))
    }

    /** Code's ahead/behind badges: the icon form draws its glyph in the tone; the plain badge has none. */
    @Test fun badgeIconFormDrawsItsGlyph() {
        themed {
            Column {
                SenkoBadge("2 to push", SenkoTone.Neutral, Modifier.testTag("arrow"), icon = Icons.Outlined.Add)
                SenkoBadge("Git", SenkoTone.Neutral, Modifier.testTag("plain"))
            }
        }
        compose.onNode(hasTestTag("senko-badge-icon") and hasAnyAncestor(hasTestTag("arrow")), useUnmergedTree = true).assertExists()
        compose.onNode(hasTestTag("senko-badge-icon") and hasAnyAncestor(hasTestTag("plain")), useUnmergedTree = true).assertDoesNotExist()
        compose.onNodeWithTag("arrow").assertTextEquals("2 to push")
    }

    private fun countBadge(count: androidx.compose.runtime.State<Int>, reduceMotion: Boolean = false) = themed {
        CompositionLocalProvider(com.usesenko.app.ui.theme.LocalReduceMotion provides reduceMotion) {
            Box(Modifier.testTag("badge.stage").background(Color.Magenta).size(40.dp), contentAlignment = androidx.compose.ui.Alignment.Center) {
                SenkoBadge(count.value, Modifier.testTag("badge"))
            }
        }
    }

    @Test fun countBadgeIsAtLeastEighteenSquare() {
        themed {
            Column {
                SenkoBadge(1, Modifier.testTag("one"))
                SenkoBadge(100, Modifier.testTag("hundred"))
            }
        }
        assertEquals(18f, compose.onNodeWithTag("one").widthDp(), 0.5f)
        assertEquals(18f, compose.onNodeWithTag("one").heightDp(), 0.5f)
        assertEquals(18f, compose.onNodeWithTag("hundred").heightDp(), 0.5f)
        assertTrue("100 is wider than 1", compose.onNodeWithTag("hundred").widthDp() > 18.5f)
    }

    /** Everything around the pill is still the stage's colour at each step of each roll. */
    @Test fun countBadgeKeepsItsDigitsInsideThePill() {
        compose.mainClock.autoAdvance = false
        val count = mutableIntStateOf(9)
        countBadge(count)
        compose.mainClock.advanceTimeByFrame()
        for (next in listOf(10, 100, 0)) {
            val from = count.intValue
            count.intValue = next
            var elapsed = 0L
            while (elapsed <= SenkoMotion.STANDARD) {
                compose.mainClock.advanceTimeBy(40L)
                elapsed += 40L
                val stage = compose.onNodeWithTag("badge.stage").fetchSemanticsNode().positionInRoot
                // One pixel wider than the badge, for the anti-aliased edge of its own fill.
                val pill = compose.onNodeWithTag("badge").fetchSemanticsNode().boundsInRoot.translate(-stage.x, -stage.y).inflate(1f)
                val image = pixelsOf("badge.stage")
                val outside = (0 until image.width).sumOf { x ->
                    (0 until image.height).count { y ->
                        !pill.contains(androidx.compose.ui.geometry.Offset(x + 0.5f, y + 0.5f)) && image.getPixel(x, y) != Color.Magenta.toArgb()
                    }
                }
                assertEquals("pixels outside the pill, $from to $next at $elapsed ms", 0, outside)
            }
            compose.mainClock.advanceTimeBy(SenkoMotion.STANDARD.toLong())
        }
    }

    /** While the pill widens for a longer number, the digits stay on its centre line. */
    @Test fun countBadgeKeepsItsDigitsCentredWhileItWidens() {
        compose.mainClock.autoAdvance = false
        val count = mutableIntStateOf(9)
        var error = Color.Unspecified
        var onError = Color.Unspecified
        themed {
            error = MaterialTheme.colorScheme.error
            onError = MaterialTheme.colorScheme.onError
            CompositionLocalProvider(com.usesenko.app.ui.theme.LocalReduceMotion provides false) {
                Box(Modifier.background(Color.Magenta).size(40.dp), contentAlignment = androidx.compose.ui.Alignment.Center) {
                    SenkoBadge(count.intValue, Modifier.testTag("badge"))
                }
            }
        }
        compose.mainClock.advanceTimeByFrame()
        // The digits are told from the fill, and from the stage at the rounded corners, by their green.
        val fill = android.graphics.Color.green(error.toArgb())
        val ink = android.graphics.Color.green(onError.toArgb())
        assertTrue("digits are greener than the fill", ink - fill > 60)
        val threshold = fill + (ink - fill) * 3 / 10
        /** How far right of the pill's centre the digits' ink is drawn. */
        fun offCentre(at: String): Float {
            val image = pixelsOf("badge")
            val columns = (0 until image.width).filter { x ->
                (0 until image.height).any { y -> android.graphics.Color.green(image.getPixel(x, y)) > threshold }
            }
            assertTrue("digits are drawn at $at", columns.isNotEmpty())
            return (columns.first() + columns.last() + 1) / 2f - image.width / 2f
        }
        count.intValue = 10
        val steps = mutableListOf<Pair<Long, Float>>()
        var elapsed = 0L
        while (elapsed <= SenkoMotion.STANDARD) {
            compose.mainClock.advanceTimeBy(40L)
            elapsed += 40L
            steps += elapsed to offCentre("$elapsed ms")
        }
        compose.mainClock.advanceTimeBy(SenkoMotion.STANDARD.toLong())
        // The ink of "10" is not centred in its own box (the 1 is narrow), so the resting pill is the measure.
        val resting = offCentre("rest")
        assertEquals("resting digits", 0f, resting, 1.5f)
        for ((at, offset) in steps) assertEquals("digits off centre at $at ms", resting, offset, 1.5f)
    }

    /** Halfway through each roll and at rest, the badge reads as the current number alone. */
    @Test fun countBadgeReadsOnlyTheCurrentNumber() {
        compose.mainClock.autoAdvance = false
        val count = mutableIntStateOf(9)
        countBadge(count)
        compose.mainClock.advanceTimeByFrame()
        for (next in listOf(10, 100, 0)) {
            count.intValue = next
            compose.mainClock.advanceTimeBy(SenkoMotion.STANDARD / 2L)
            compose.onNodeWithTag("badge").assertTextEquals("$next")
        }
        compose.mainClock.advanceTimeBy(SenkoMotion.STANDARD + 32L)
        compose.onNodeWithTag("badge").assertTextEquals("0")
    }

    @Test fun countBadgeChangesAtOnceUnderReducedMotion() {
        compose.mainClock.autoAdvance = false
        val count = mutableIntStateOf(9)
        countBadge(count, reduceMotion = true)
        compose.mainClock.advanceTimeByFrame()
        val nine = pixelsOf("badge.stage")
        count.intValue = 10
        compose.mainClock.advanceTimeBy(32L)
        val atOnce = pixelsOf("badge.stage")
        compose.mainClock.advanceTimeBy(SenkoMotion.STANDARD + 32L)
        assertFalse("the new number is drawn", atOnce.sameAs(nine))
        assertTrue("nothing is left to move", atOnce.sameAs(pixelsOf("badge.stage")))
    }

    /** onClickLabel is the tap's spoken description; without it the click action has no label. */
    @Test fun actionButtonOnClickLabelIsSpoken() {
        themed {
            Column {
                SenkoActionButton("Problems", Icons.Outlined.Add, {}, kind = SenkoActionKind.Secondary, onClickLabel = "Opens Problems",
                    modifier = Modifier.testTag("labelled"))
                SenkoActionButton("Problems", Icons.Outlined.Add, {}, kind = SenkoActionKind.Secondary, modifier = Modifier.testTag("bare"))
            }
        }
        assertEquals("Opens Problems", compose.onNodeWithTag("labelled").fetchSemanticsNode().config[SemanticsActions.OnClick].label)
        assertNull(compose.onNodeWithTag("bare").fetchSemanticsNode().config[SemanticsActions.OnClick].label)
    }

    /** Videos' Ripple: the toggle form is a checkbox, checked or not, with no selected state; a tap toggles. */
    @Test fun iconButtonToggleFormIsACheckbox() {
        var on by mutableStateOf(false)
        themed { SenkoIconButton(Icons.Outlined.Add, "Ripple", { on = !on }, selected = on, toggle = true, modifier = Modifier.testTag("ripple")) }
        val props = androidx.compose.ui.semantics.SemanticsProperties
        val node = compose.onNodeWithTag("ripple")
        node.assert(SemanticsMatcher.expectValue(props.Role, androidx.compose.ui.semantics.Role.Checkbox))
            .assert(SemanticsMatcher.expectValue(props.ToggleableState, androidx.compose.ui.state.ToggleableState.Off))
            .assertContentDescriptionEquals("Ripple")
        assertNull(node.fetchSemanticsNode().config.getOrNull(props.Selected))
        node.performClick()
        node.assert(SemanticsMatcher.expectValue(props.ToggleableState, androidx.compose.ui.state.ToggleableState.On))
        assertEquals(48f, node.heightDp(), 0.5f)
    }

    /** Videos' Play: the filled circle is an ember disc in a 48 dp target; with progress, a ring over a raised disc. */
    @Test fun circleButtonFilledFormAndRing() {
        var ember = 0
        themed {
            ember = MaterialTheme.colorScheme.primary.toArgb()
            Row {
                SenkoCircleButton(Icons.Outlined.Add, "Play", {}, Modifier.testTag("play"), filled = true, glyphSize = SenkoIconSize.large)
                SenkoCircleButton(Icons.Outlined.Close, "Cancel preview", {}, Modifier.testTag("ring"), filled = true, progress = 0.5f)
            }
        }
        val play = compose.onNodeWithTag("play")
        assertEquals(48f, play.heightDp(), 0.5f)
        play.assertContentDescriptionEquals("Play").assert(SemanticsMatcher.expectValue(androidx.compose.ui.semantics.SemanticsProperties.Role,
            androidx.compose.ui.semantics.Role.Button))
        // The disc is ember at its edge (inside the 40 dp circle, clear of the glyph).
        val image = play.captureToImage().asAndroidBitmap()
        val edge = with(compose.density) { (24.dp - 17.dp).toPx() }.toInt()
        assertEquals("the filled disc is primary", ember, image.getPixel(edge, image.height / 2))
        compose.onNodeWithTag("senko-circle-ring", useUnmergedTree = true).assertExists()
        assertEquals(1, compose.onAllNodesWithTag("senko-circle-ring", useUnmergedTree = true).fetchSemanticsNodes().size)
    }

    /** Fit text shrinks to fit a narrow width, never under 9 sp, and keeps its size where it fits. */
    @Test fun fitTextShrinksToItsFloor() {
        var narrow: TextLayoutResult? = null
        var wide: TextLayoutResult? = null
        var size = 0f
        themed {
            val style = SenkoType.footnote
            size = style.fontSize.value
            Column {
                Box(Modifier.width(20.dp)) { SenkoFitText("00:00:12:05", style, Color.Black, onTextLayout = { narrow = it }) }
                Box(Modifier.width(400.dp)) { SenkoFitText("00:00:12:05", style, Color.Black, onTextLayout = { wide = it }) }
            }
        }
        compose.runOnIdle {
            assertEquals("never under the floor", SenkoFitTextDefaults.Floor.value, narrow!!.layoutInput.style.fontSize.value, 0.01f)
            assertEquals("keeps its size where it fits", size, wide!!.layoutInput.style.fontSize.value, 0.01f)
        }
    }

    /** Videos' pan: `fillFrom` fills from that value to the thumb, either side (the track's middle here). */
    @Test fun sliderFillFromRunsFromTheOriginToTheThumb() {
        var value by mutableStateOf(50f)
        themed {
            Box(Modifier.width(320.dp)) {
                SenkoSliderRow("Pan", value, { value = it }, -100f..100f, "${value.toInt()}", fillFrom = 0f)
            }
        }
        fun bounds(tag: String) = compose.onNodeWithTag(tag, useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
        val track = bounds("senko-slider-track")
        val middle = track.left + track.width / 2
        var fill = bounds("senko-slider-fill")
        assertEquals("starts at the origin", middle, fill.left, 2f)
        assertEquals("ends at the thumb (75 %)", track.left + track.width * 0.75f, fill.right, 2f)
        value = -100f
        compose.waitForIdle()
        fill = bounds("senko-slider-fill")
        assertEquals("from the start", track.left, fill.left, 2f)
        assertEquals("to the origin", middle, fill.right, 2f)
    }

    @Test fun chipDisabledIgnoresTapsAndStaysAChip() {
        var taps = 0
        themed { SenkoChip("Split", Icons.Outlined.Info, selected = null, onClick = { taps++ }, modifier = Modifier.testTag("chip"), enabled = false, emberIcon = true) }
        compose.onNodeWithTag("chip").assertIsNotEnabled().assertHeightIsAtLeast(48.dp).performClick()
        compose.runOnIdle { assertEquals(0, taps) }
    }

    @Test fun sliderValueFieldReplacesTheValueText() {
        themed {
            SenkoSliderRow("Volume", 0.5f, {}, 0f..1f, "-6 dB", valueField = { Text("field", Modifier.testTag("field")) }, modifier = Modifier.testTag("row"))
        }
        compose.onNodeWithTag("field", useUnmergedTree = true).assertExists()
        assertEquals(0, compose.onAllNodesWithTag("senko-slider-value", useUnmergedTree = true).fetchSemanticsNodes().size)
        compose.onNodeWithTag("senko-slider").assert(androidx.compose.ui.test.SemanticsMatcher.expectValue(
            androidx.compose.ui.semantics.SemanticsProperties.StateDescription, "-6 dB"))
    }

    @Test fun choiceRowActionFormDisabledIgnoresTaps() {
        var taps = 0
        themed { SenkoChoiceRow("Anchor 1", onClick = { taps++ }, modifier = Modifier.testTag("row"), enabled = false) }
        compose.onNodeWithTag("row").assertIsNotEnabled().performClick()
        compose.runOnIdle { assertEquals(0, taps) }
    }

    @Test fun untitledDialogShowsItsMessageOnly() {
        themed { SenkoDialog(null, "Save failed: disk full", listOf(SenkoDialogAction("OK", Icons.Outlined.Check) {}), onDismiss = {}) }
        compose.onNodeWithText("Save failed: disk full").assertExists()
        compose.onNode(hasClickAction() and hasText("OK")).assertExists()
    }

    @Test fun checkboxIsACheckboxInStyleColours() {
        var on by mutableStateOf(true)
        var colors: List<Color> = emptyList()
        themed {
            val scheme = MaterialTheme.colorScheme
            colors = listOf(scheme.primary, scheme.error)
            Row {
                SenkoCheckbox(on, { on = it }, Modifier.testTag("box"))
                SenkoCheckbox(true, null, Modifier.testTag("delete"), destructive = true)
            }
        }
        // Sample the resting fills before the tap can draw a ripple over the checkbox.
        compose.waitForIdle()
        assertTrue("ember fill", colors[0].toArgb() in pixelsOf("box").colours())
        assertTrue("error fill", colors[1].toArgb() in pixelsOf("delete").colours())
        compose.onNodeWithTag("box").assertIsOn().performClick()
        compose.onNodeWithTag("box").assertIsOff().performClick()
        compose.onNodeWithTag("box").assertIsOn()
        compose.runOnIdle { assertTrue(on) }
    }

    @Test fun menuItemIsOneClickableNodeNamedByItsLabelAtLeast48Tall() {
        var taps = 0
        themed {
            Column {
                SenkoMenuItem("Rename", { taps++ }, Modifier.testTag("row"), icon = Icons.Outlined.Info)
                SenkoMenuItem("Choose image", {}, Modifier.testTag("two"), icon = Icons.Outlined.Info, detail = "Cropped to a square")
            }
        }
        compose.onNodeWithTag("row").assertTextEquals("Rename").assertHasClickAction().assertIsEnabled()
            .assertHeightIsAtLeast(48.dp).performClick()
        compose.runOnIdle { assertEquals(1, taps) }
        // The second line is part of the one node, not a node of its own.
        compose.onNodeWithTag("two").assertTextEquals("Choose image", "Cropped to a square")
        compose.onNodeWithText("Cropped to a square", useUnmergedTree = true).assertHasNoClickAction()
    }

    @Test fun disabledMenuItemIsNotEnabledAndDoesNotRun() {
        var taps = 0
        themed { SenkoMenuItem("Redo", { taps++ }, Modifier.testTag("row"), icon = Icons.Outlined.Info, enabled = false) }
        compose.onNodeWithTag("row").assertIsNotEnabled().performClick()
        compose.runOnIdle { assertEquals(0, taps) }
    }

    private fun pixelsOf(tag: String, unmerged: Boolean = false): android.graphics.Bitmap =
        compose.onNodeWithTag(tag, useUnmergedTree = unmerged).captureToImage().asAndroidBitmap()

    private fun android.graphics.Bitmap.colours(): Set<Int> =
        buildSet { for (x in 0 until width) for (y in 0 until height) add(getPixel(x, y)) }

    /** [colour] at [alpha] over [under], as the screen composites it. */
    private fun over(colour: Color, alpha: Float, under: Int): Int {
        fun mix(top: Float, bottom: Int) = (top * 255f * alpha + bottom * (1f - alpha)).let { kotlin.math.round(it).toInt() }
        return android.graphics.Color.rgb(mix(colour.red, android.graphics.Color.red(under)),
            mix(colour.green, android.graphics.Color.green(under)), mix(colour.blue, android.graphics.Color.blue(under)))
    }

    private fun Set<Int>.hasNear(target: Int, tolerance: Int = 3) = any {
        kotlin.math.abs(android.graphics.Color.red(it) - android.graphics.Color.red(target)) <= tolerance &&
            kotlin.math.abs(android.graphics.Color.green(it) - android.graphics.Color.green(target)) <= tolerance &&
            kotlin.math.abs(android.graphics.Color.blue(it) - android.graphics.Color.blue(target)) <= tolerance
    }

    /** True when a pixel leans toward [hue] (error red or ember) more than the neutral ink can: red well over blue. */
    private fun Set<Int>.hasTint() = any { android.graphics.Color.red(it) - android.graphics.Color.blue(it) > 40 }

    @Test fun destructiveMenuItemDrawsInErrorAndDisabledDimsTo40Percent() {
        var error = Color.Unspecified
        var ink = Color.Unspecified
        themed {
            error = MaterialTheme.colorScheme.error
            ink = MaterialTheme.colorScheme.onSurface
            Column {
                SenkoMenuItem("Delete", {}, Modifier.testTag("delete"), icon = Icons.Outlined.Delete, tone = SenkoMenuTone.Destructive)
                SenkoMenuItem("Redo", {}, Modifier.testTag("off"), icon = Icons.Outlined.Delete, enabled = false)
            }
        }
        assertTrue("error glyph and label", error.toArgb() in pixelsOf("delete").colours())
        val off = pixelsOf("off")
        val under = off.getPixel(off.width - 2, 2)
        val colours = off.colours()
        // The glyph's solid strokes are ink at exactly 40% over what is under the row; nothing is darker (no full ink).
        assertTrue("ink at 40%", colours.hasNear(over(ink, SenkoOpacity.disabled, under)))
        assertFalse("ink at 50% or more", colours.hasNear(over(ink, 0.5f, under), tolerance = 1))
        assertFalse("full ink", ink.toArgb() in colours)
    }

    @Test fun disabledMenuItemIsNeutralInEveryTone() {
        var ink = Color.Unspecified
        themed {
            ink = MaterialTheme.colorScheme.onSurface
            Column {
                SenkoMenuItem("Delete", {}, Modifier.testTag("delete"), icon = Icons.Outlined.Delete, tone = SenkoMenuTone.Destructive, enabled = false)
                SenkoMenuItem("Ask Senko", {}, Modifier.testTag("ask"), tone = SenkoMenuTone.Senko, enabled = false)
                SenkoMenuItem("Ask Senko", {}, Modifier.testTag("mark"), senkoMark = true, enabled = false)
            }
        }
        for (tag in listOf("delete", "ask", "mark")) {
            val pixels = pixelsOf(tag)
            val colours = pixels.colours()
            assertFalse("$tag: no error or ember when disabled", colours.hasTint())
            assertTrue("$tag: neutral ink at 40%", colours.hasNear(over(ink, SenkoOpacity.disabled, pixels.getPixel(pixels.width - 2, 2))))
        }
    }

    @Test fun senkoToneDrawsAnEmberLabelAndTheMarkFormKeepsInk() {
        var ember = Color.Unspecified
        themed {
            ember = MaterialTheme.colorScheme.primary
            Column {
                SenkoMenuItem("Ask Senko", {}, Modifier.testTag("senko"), tone = SenkoMenuTone.Senko)
                SenkoMenuItem("Ask Senko about it", {}, Modifier.testTag("mark"), senkoMark = true)
            }
        }
        // Both draw the ember mark; only the Senko tone's label is ember.
        assertTrue(ember.toArgb() in pixelsOf("senko").colours())
        assertTrue(ember.toArgb() in pixelsOf("mark").colours())
        assertTrue("ember label", compose.onNodeWithText("Ask Senko", useUnmergedTree = true).captureToImage().asAndroidBitmap().colours().hasTint())
        assertFalse("ink label", compose.onNodeWithText("Ask Senko about it", useUnmergedTree = true).captureToImage().asAndroidBitmap().colours().hasTint())
    }

    @Test fun choiceMenuItemsReadSelectedAndShowTheirCheck() {
        themed {
            Column {
                SenkoMenuItem("Name", {}, Modifier.testTag("lead.on"), selected = true)
                SenkoMenuItem("Size", {}, Modifier.testTag("lead.off"), selected = false)
                SenkoMenuItem("Helvetica", {}, Modifier.testTag("end.on"), selected = true, check = SenkoMenuCheck.Trailing)
                SenkoMenuItem("Bold", {}, Modifier.testTag("tint.on"), icon = Icons.Outlined.Info, selected = true, check = SenkoMenuCheck.Highlight)
                SenkoMenuItem("Plain", {}, Modifier.testTag("plain"))
            }
        }
        compose.onNodeWithTag("lead.on").assertIsSelected()
        compose.onNodeWithTag("lead.off").assertIsNotSelected()
        compose.onNodeWithTag("end.on").assertIsSelected()
        compose.onNodeWithTag("tint.on").assertIsSelected()
        assertFalse(compose.onNodeWithTag("plain").fetchSemanticsNode().config.contains(androidx.compose.ui.semantics.SemanticsProperties.Selected))
        // An unselected leading choice keeps the icon column, so its label lines up with the checked row's.
        val on = compose.onNodeWithText("Name", useUnmergedTree = true).fetchSemanticsNode().positionInRoot.x
        val off = compose.onNodeWithText("Size", useUnmergedTree = true).fetchSemanticsNode().positionInRoot.x
        val plain = compose.onNodeWithText("Plain", useUnmergedTree = true).fetchSemanticsNode().positionInRoot.x
        assertEquals(on, off, 0.5f)
        assertTrue("the icon column comes before a choice's label", on > plain)
    }

    @Test fun menuItemTrailingFormsToggleAndOpen() {
        var box by mutableStateOf(false)
        var switch by mutableStateOf(false)
        themed {
            Column {
                SenkoMenuItem("Gridlines", { box = !box }, Modifier.testTag("box"), trailing = SenkoMenuTrailing.Checkbox(box))
                SenkoMenuItem("Fast mode", {}, Modifier.testTag("switch"), trailing = SenkoMenuTrailing.Switch(switch) { switch = it })
                SenkoMenuItem("Arrange", {}, Modifier.testTag("sub"), icon = Icons.Outlined.Info, trailing = SenkoMenuTrailing.Submenu)
            }
        }
        compose.onNodeWithTag("box").performClick()
        compose.runOnIdle { assertTrue(box) }
        compose.onNode(isToggleable() and hasAnyAncestor(hasTestTag("switch"))).assertIsOff().performClick()
        compose.runOnIdle { assertTrue(switch) }
        compose.onNodeWithTag("sub").assertTextEquals("Arrange").assertHasClickAction()
    }

    @Test fun menuIsOnTokensAndPassesItsColoursToItsRows() {
        var colours: SenkoMenuColors? = null
        var ember = Color.Unspecified
        themed {
            colours = SenkoMenuDefaults.colors()
            ember = MaterialTheme.colorScheme.primary
            Box {
                SenkoMenu(true, {}, Modifier.testTag("menu")) {
                    SenkoMenuItem("Rename", {}, Modifier.testTag("row"), icon = Icons.Outlined.Delete)
                    SenkoMenuItem("Name", {}, Modifier.testTag("choice"), selected = true)
                }
            }
        }
        val c = colours!!
        compose.runOnIdle {}
        assertEquals("rows' glyphs are the label's ink", c.label, c.glyph)
        val menu = pixelsOf("menu")
        val r = with(compose.density) { SenkoRadius.lg.toPx() }
        // The fill shows at the end of a short row; the 18 corner is cut (a point well inside the corner's square but
        // outside its arc is not fill), and a 12 corner's arc would have reached it.
        assertEquals(c.fill.toArgb(), menu.getPixel(menu.width - r.toInt(), menu.height / 4))
        val cornerOnly = (r * 0.25f).toInt()
        assertNotEquals("the corner is rounded at 18", c.fill.toArgb(), menu.getPixel(menu.width - 1 - cornerOnly, cornerOnly))
        // The hairline edge: the menu's top middle is not the fill but leans to the line colour.
        val top = menu.getPixel(menu.width / 2, 0)
        assertNotEquals("an edge at the top", c.fill.toArgb(), top)
        assertTrue("the edge is no darker than the line colour",
            android.graphics.Color.red(top) >= android.graphics.Color.red(c.edge.toArgb()) - 3)
        // The row's glyph draws in the menu's ink; the choice's check in ember.
        assertTrue("ink glyph", c.glyph.toArgb() in pixelsOf("row").colours())
        assertTrue("ember check", ember.toArgb() in pixelsOf("choice").colours())
    }

    @Test fun menuButtonOpensItsMenuAndReadsItsSpokenName() {
        var picked by mutableStateOf("")
        themed {
            Column {
                SenkoMenuButton("Normal", Icons.Outlined.Info, modifier = Modifier.testTag("blend"), singleLine = true, spoken = "Blend · Normal") { close ->
                    SenkoMenuItem("Multiply", onClick = { picked = "Multiply"; close() })
                }
            }
        }
        compose.onNodeWithTag("blend").assertContentDescriptionEquals("Blend · Normal").assert(SemanticsMatcher.expectValue(
            androidx.compose.ui.semantics.SemanticsProperties.Role, androidx.compose.ui.semantics.Role.Button)).performClick()
        compose.onNodeWithText("Multiply").performClick()
        compose.runOnIdle { assertEquals("Multiply", picked) }
        compose.onNodeWithText("Multiply").assertDoesNotExist()
    }

    @Test fun fieldThatFillsHeightDrawsItsBoxToTheBottom() {
        var fill = Color.Unspecified
        themed {
            fill = MaterialTheme.colorScheme.surfaceContainer
            Box(Modifier.height(240.dp).width(300.dp)) {
                SenkoField("Notes", "one line", {}, singleLine = false, showsLabel = false, fillsHeight = true,
                    modifier = Modifier.height(200.dp), testTag = "editor")
            }
        }
        compose.onNodeWithTag("editor").assertHeightIsEqualTo(200.dp)
        // The box's surface fill reaches the field's foot, not only its one line of text.
        val pixels = compose.onNodeWithTag("editor").captureToImage().asAndroidBitmap()
        val foot = pixels.getPixel(pixels.width / 2, pixels.height - with(compose.density) { 8.dp.roundToPx() })
        assertEquals(fill.toArgb(), foot)
    }

    @Test fun pickerFieldOpensOnTapOnly() {
        var opened by mutableIntStateOf(0)
        var cleared by mutableIntStateOf(0)
        themed {
            Column(Modifier.height(400.dp).verticalScroll(rememberScrollState()).testTag("form")) {
                Box(Modifier.height(200.dp))
                SenkoField("When", "Any day", {}, readOnly = true, testTag = "picker", onClick = { opened++ },
                    trailing = { SenkoIconButton(Icons.Outlined.Close, "Clear when", { cleared++ }, selected = null, modifier = Modifier.testTag("picker.clear")) })
                Box(Modifier.height(600.dp))
            }
        }
        val picker = compose.onNodeWithTag("picker")
        // A clickable button node: TalkBack activates it with its label, and it takes no text.
        picker.assert(SemanticsMatcher.keyIsDefined(SemanticsActions.OnClick)).assert(hasClickAction())
        picker.assert(SemanticsMatcher.keyNotDefined(SemanticsActions.SetText))
        assertEquals("When", picker.fetchSemanticsNode().config[SemanticsActions.OnClick].label)
        picker.performClick()
        compose.runOnIdle { assertEquals(1, opened) }
        // The trailing button clears without opening.
        compose.onNodeWithTag("picker.clear").performClick()
        compose.runOnIdle { assertEquals(1, opened); assertEquals(1, cleared) }
        // A drag that starts on the field scrolls the form and opens nothing.
        picker.performTouchInput { down(center); moveBy(androidx.compose.ui.geometry.Offset(0f, -viewConfiguration.touchSlop * 4)); moveBy(androidx.compose.ui.geometry.Offset(0f, -40f)); up() }
        compose.runOnIdle { assertEquals(1, opened) }
    }

    @Test fun toolButtonTakesA44SlotWith48TargetAndSaysOnOrOff() {
        var on by mutableStateOf(false)
        themed {
            androidx.compose.foundation.layout.Row(Modifier.testTag("row")) {
                SenkoToolButton(Icons.Outlined.Check, "Bold", on = on, onClick = { on = !on }, modifier = Modifier.testTag("tool"))
                SenkoToolButton(Icons.Outlined.Close, "Italic", on = false, onClick = {})
            }
        }
        // Two tools side by side take two 44 slots; each one's tile and touch target are 48.
        compose.onNodeWithTag("row").assertWidthIsEqualTo(88.dp)
        val tool = compose.onNodeWithTag("tool")
        tool.assertTouchWidthIsEqualTo(48.dp).assertTouchHeightIsEqualTo(48.dp).assertContentDescriptionEquals("Bold")
        val off = tool.fetchSemanticsNode().config[androidx.compose.ui.semantics.SemanticsProperties.StateDescription]
        tool.performClick()
        compose.runOnIdle { assertTrue(on) }
        assertNotEquals(off, tool.fetchSemanticsNode().config[androidx.compose.ui.semantics.SemanticsProperties.StateDescription])
    }

    @Test fun panelTabsAreOneGroupAndSelectByTap() {
        var selected by mutableIntStateOf(0)
        themed {
            SenkoPanelTabs(selected, { selected = it }, listOf("Text" to "tab.a", "Paragraph" to "tab.b"), "tabs", Modifier.width(320.dp))
        }
        compose.onNodeWithTag("tabs").assertHeightIsEqualTo(48.dp)
        compose.onNodeWithTag("tab.a").assertIsSelected()
        compose.onNodeWithTag("tab.b").assertIsNotSelected().performClick()
        compose.runOnIdle { assertEquals(1, selected) }
        compose.onNodeWithTag("tab.b").assertIsSelected()
        val info = compose.onNodeWithTag("tabs").fetchSemanticsNode().config[androidx.compose.ui.semantics.SemanticsProperties.CollectionInfo]
        assertEquals(2, info.columnCount)
    }

    @Test fun panelHeaderStacksItsActionsWhenNarrow() {
        val tabs = listOf("Text" to "tab.a", "Paragraph" to "tab.b")
        themed {
            Column {
                SenkoPanelHeader(0, {}, tabs, "wide.tabs", oneRowWidth = 300.dp, modifier = Modifier.width(400.dp)) {
                    SenkoIconButton(Icons.Outlined.Close, "Close", {}, selected = null, modifier = Modifier.testTag("wide.close"))
                }
                SenkoPanelHeader(0, {}, listOf("Text" to "n.a", "Paragraph" to "n.b"), "narrow.tabs", oneRowWidth = 300.dp, modifier = Modifier.width(260.dp)) {
                    SenkoIconButton(Icons.Outlined.Close, "Close", {}, selected = null, modifier = Modifier.testTag("narrow.close"))
                }
            }
        }
        val wideTabs = compose.onNodeWithTag("wide.tabs").getUnclippedBoundsInRoot()
        val wideClose = compose.onNodeWithTag("wide.close").getUnclippedBoundsInRoot()
        assertTrue("one row", wideClose.top < wideTabs.bottom && wideClose.bottom > wideTabs.top)
        val narrowTabs = compose.onNodeWithTag("narrow.tabs").getUnclippedBoundsInRoot()
        val narrowClose = compose.onNodeWithTag("narrow.close").getUnclippedBoundsInRoot()
        assertTrue("actions above the tabs", narrowClose.bottom <= narrowTabs.top)
        compose.onNodeWithTag("narrow.tabs").assertWidthIsEqualTo(260.dp)
    }

    @Test fun findBarStepsAndSearchesFromTheKeyboard() {
        var query by mutableStateOf("")
        var next by mutableIntStateOf(0)
        var previous by mutableIntStateOf(0)
        themed {
            SenkoFindBar(query, { query = it }, "Find", "find.field", count = "1 of 3", canStep = query.isNotEmpty(),
                previousLabel = "Previous", nextLabel = "Next", onPrevious = { previous++ }, onNext = { next++ },
                countTag = "find.count", previousTag = "find.prev", nextTag = "find.next") {
                SenkoIconButton(Icons.Outlined.Close, "Close", {}, selected = null)
            }
        }
        compose.onNodeWithTag("find.next").assertIsNotEnabled()
        compose.onNodeWithTag("find.field").performTextInput("cat")
        compose.runOnIdle { assertEquals("cat", query) }
        compose.onNodeWithTag("find.count").assertTextEquals("1 of 3")
        compose.onNodeWithTag("find.next").assertIsEnabled().performClick()
        compose.onNodeWithTag("find.prev").performClick()
        compose.onNodeWithTag("find.field").performImeAction()
        compose.runOnIdle { assertEquals(2, next); assertEquals(1, previous) }
    }

    @Test fun keyboardBarScrollsItsToolsAndKeepsTheTrailing() {
        themed {
            SenkoKeyboardBar("bar.tools", Modifier.width(200.dp).testTag("bar"), trailing = {
                SenkoIconButton(Icons.Outlined.Add, "Ask", {}, selected = null, modifier = Modifier.testTag("bar.ask"))
            }) {
                repeat(8) { SenkoToolButton(Icons.Outlined.Check, "Tool $it", on = false, onClick = {}, filled = false, modifier = Modifier.testTag("bar.tool.$it")) }
            }
        }
        compose.onNodeWithTag("bar.tools").assert(SemanticsMatcher.keyIsDefined(androidx.compose.ui.semantics.SemanticsProperties.HorizontalScrollAxisRange))
        val bar = compose.onNodeWithTag("bar").getUnclippedBoundsInRoot()
        val ask = compose.onNodeWithTag("bar.ask").getUnclippedBoundsInRoot()
        assertTrue("Ask stays inside the bar", ask.right <= bar.right)
    }

    @Test fun denseCompactKeepsA48TouchArea() {
        themed {
            SenkoActionButton("Search", Icons.Outlined.Add, {}, kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact,
                dense = true, singleLine = true, modifier = Modifier.testTag("tool"))
        }
        compose.onNodeWithTag("tool").assertHeightIsAtLeast(48.dp).assertTouchHeightIsEqualTo(48.dp)
    }

    /** The card without a window: its actions take their tags, its width stays in Material's dialog range. */
    @Test fun dialogCardTagsItsActionsAndKeepsTheDialogWidths() {
        themed {
            Column {
                // Room to spare: a short card still takes Material's least dialog width.
                Box(Modifier.requiredWidth(700.dp)) { SenkoDialogCard("Narrow", null, emptyList(), Modifier.testTag("narrow")) }
                Box(Modifier.requiredWidth(700.dp)) {
                    SenkoDialogCard("Wide", "A long message that wraps. ".repeat(12), listOf(
                        SenkoDialogAction("Cancel", Icons.Outlined.Close) {},
                        SenkoDialogAction("Save", Icons.Outlined.Check, tag = "save") {},
                    ), Modifier.testTag("wide"))
                }
            }
        }
        val width = { tag: String -> with(compose.density) { compose.onNodeWithTag(tag).fetchSemanticsNode().size.width.toDp().value } }
        assertEquals("at least 280", 280f, width("narrow"), 0.5f)
        assertEquals("at most 560", 560f, width("wide"), 0.5f)
        compose.onNodeWithTag("senko-dialog-action.0").assertExists()
        compose.onNodeWithTag("save").assertExists()
        compose.onAllNodesWithTag("senko-dialog-action.1").assertCountEquals(0)
        // No actions, no action row.
        compose.onAllNodes(hasAnyAncestor(hasTestTag("narrow")) and hasClickAction()).assertCountEquals(0)
    }

    /** The action form reads as a button with no selected state; the choice form stays a radio choice. */
    @Test fun choiceRowActionFormIsAButtonWithoutSelection() {
        var taps = 0
        themed {
            Column {
                SenkoChoiceRow("Go to slide 3", onClick = { taps++ }, modifier = Modifier.testTag("action"), icon = Icons.Outlined.Add)
                SenkoChoiceRow("Never", selected = false, onSelect = {}, modifier = Modifier.testTag("choice"))
            }
        }
        val action = compose.onNodeWithTag("action").fetchSemanticsNode()
        assertEquals(androidx.compose.ui.semantics.Role.Button, action.config.getOrNull(androidx.compose.ui.semantics.SemanticsProperties.Role))
        assertNull("no selected state", action.config.getOrNull(androidx.compose.ui.semantics.SemanticsProperties.Selected))
        compose.onNodeWithTag("action").performClick()
        assertEquals(1, taps)
        val choice = compose.onNodeWithTag("choice").fetchSemanticsNode()
        assertEquals(androidx.compose.ui.semantics.Role.RadioButton, choice.config.getOrNull(androidx.compose.ui.semantics.SemanticsProperties.Role))
        assertEquals(false, choice.config.getOrNull(androidx.compose.ui.semantics.SemanticsProperties.Selected))
        // The action form is a dialog list's row: 48 dp at least, not the Settings row's 60 (the selection form keeps it).
        compose.onNodeWithTag("action").assertHeightIsEqualTo(48.dp)
        compose.onNodeWithTag("choice").assertHeightIsAtLeast(60.dp)
    }

    @Test fun centredSliderSnapsReadsItsValueAndFillsFromTheOrigin() {
        var value by mutableStateOf(0f)
        compose.setContent {
            SenkoTheme(darkTheme = false) {
                // Right to left too: the straighten track keeps its physical direction (the value's sign is physical).
                CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Rtl) {
                    Box(Modifier.width(300.dp)) {
                        SenkoSliderRow("Straighten", value, { value = it }, -45f..45f, "${value}°", origin = 0f,
                            snap = { Math.round(it * 10) / 10f }, modifier = Modifier.testTag("centred"))
                    }
                }
            }
        }
        val node = compose.onNodeWithTag("centred")
        node.assert(SemanticsMatcher.expectValue(androidx.compose.ui.semantics.SemanticsProperties.ContentDescription, listOf("Straighten")))
        node.performSemanticsAction(SemanticsActions.SetProgress) { it(12.345f) }
        compose.runOnIdle { assertEquals(12.3f, value, 0.0001f) }
        node.assert(SemanticsMatcher.expectValue(androidx.compose.ui.semantics.SemanticsProperties.StateDescription, "12.3°"))
        // A tap right of centre is positive in both directions.
        val track = compose.onNodeWithTag("senko-slider", useUnmergedTree = true)
        track.performTouchInput { click(androidx.compose.ui.geometry.Offset(width * 0.75f, height / 2f)) }
        compose.runOnIdle { assertTrue("value $value", value > 0f) }
    }

    @Test fun bareSliderHasNoNameRowButSaysItsName() {
        themed {
            Column(Modifier.testTag("host")) { SenkoSliderRow("Opacity", 0.5f, {}, 0f..1f, "50%", showsLabel = false, monospacedDigits = true) }
        }
        compose.onNodeWithText("Opacity").assertDoesNotExist()
        compose.onNodeWithText("50%").assertDoesNotExist()
        compose.onNode(hasContentDescription("Opacity") and SemanticsMatcher.expectValue(androidx.compose.ui.semantics.SemanticsProperties.StateDescription, "50%")).assertExists()
        assertEquals(48f, compose.onNodeWithTag("host").heightDp(), 0.5f)
    }

    @Test fun inlineFieldHasNoVisibleLabelButIsNamed() {
        themed { SenkoField("Layer name", "Background", {}, showsLabel = false, modifier = Modifier.testTag("inline")) }
        compose.onNodeWithText("Layer name").assertDoesNotExist()
        compose.onNodeWithTag("inline").assert(hasContentDescription("Layer name")).assertTextContains("Background")
    }

    @Test fun stackedToolButtonSelectedSaysSoAndACommandDoesNot() {
        themed {
            Column {
                SenkoStackedToolButton(Icons.Outlined.Add, "Brush", "Brush", enabled = true, Modifier.testTag("tool"), selected = true, onClick = {})
                SenkoStackedToolButton(Icons.Outlined.Add, "Insert", "Insert", enabled = true, Modifier.testTag("command"), onClick = {})
            }
        }
        compose.onNodeWithTag("tool").assertIsSelected()
        assertNull(compose.onNodeWithTag("command").fetchSemanticsNode().config.getOrNull(androidx.compose.ui.semantics.SemanticsProperties.Selected))
    }

    @Test fun modelPickerCentresTheHeadingAndKeepsDoneReachable() {
        var dismissed = false
        themed {
            ModelPickerSheetFrame("Choose model", "", {}, { dismissed = true }) {
                item { Box(Modifier.fillMaxWidth().height(48.dp).testTag("model-row")) }
            }
        }
        val title = compose.onNodeWithText("Choose model").fetchSemanticsNode().boundsInRoot
        val row = compose.onNodeWithTag("model-row").fetchSemanticsNode().boundsInRoot
        assertEquals(row.center.x, title.center.x, 1f)
        compose.onNodeWithText(compose.activity.getString(com.usesenko.app.R.string.model_picker_done)).performClick()
        compose.runOnIdle { assertTrue(dismissed) }
    }

    @Test fun navigationCentresAsymmetricActionsAndReflowsLongTitles() {
        var opened = false
        themed {
            Column(Modifier.width(320.dp)) {
                SenkoNavigationBar(title = { Text("Files", Modifier.testTag("centre")) }, insetTop = false,
                    navigationIcon = { SenkoCloseButton({}) }) {
                    SenkoCircleButton(Icons.Outlined.Add, "Add", {})
                    SenkoCircleButton(Icons.Outlined.Close, "Cancel", {})
                }
                CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Rtl) {
                    SenkoNavigationBar(title = {
                        SenkoNavigationPicker({ opened = true }) { Text("Choose the model for this conversation", Modifier.testTag("long")) }
                    }, insetTop = false, navigationIcon = { SenkoCloseButton({}, Modifier.testTag("close")) })
                }
            }
        }
        val title = compose.onNodeWithTag("centre").fetchSemanticsNode()
        assertEquals(160f, (title.positionInRoot.x + title.size.width / 2f) / compose.density.density, 1f)
        val close = compose.onNodeWithTag("close").fetchSemanticsNode()
        val long = compose.onNodeWithTag("long", useUnmergedTree = true).fetchSemanticsNode()
        assertTrue(close.positionInRoot.x > title.positionInRoot.x)
        assertTrue(long.positionInRoot.y >= close.positionInRoot.y + close.size.height)
        compose.onNodeWithText("Choose the model for this conversation").performClick()
        compose.runOnIdle { assertTrue(opened) }
    }

    @Test fun editorIdentityKeepsSaveStatusAndRename() {
        var renamed = false
        themed {
            SenkoEditorTitle("Budget", "Not saved", true, "Rename", "editor", app = SenkoEditorApp.Slides) { renamed = true }
        }
        compose.onNodeWithText(compose.activity.getString(SenkoEditorApp.Slides.label), useUnmergedTree = true).assertExists()
        compose.onNodeWithText("Not saved", useUnmergedTree = true).assertExists()
        compose.onNodeWithTag("editor").performClick()
        compose.runOnIdle { assertTrue(renamed) }
    }

    @Test fun actionTileKeepsItsHeightAndSaysWhyItIsOff() {
        themed { SenkoActionTile("Share", Icons.Outlined.Add, {}, Modifier.width(80.dp).testTag("tile"), enabled = false, note = "Add a clip") }
        compose.onNodeWithTag("tile").assertHeightIsEqualTo(62.dp).assertIsNotEnabled()
            .assert(SemanticsMatcher.expectValue(androidx.compose.ui.semantics.SemanticsProperties.StateDescription, "Add a clip"))
    }

    @Test fun toolDockSharesItsWidthAndPutsTheActionLast() {
        var held = false
        themed {
            SenkoToolDock(listOf(
                SenkoToolDockItem("Play", Icons.Outlined.Add, "play", isAction = true, holdMenu = { held = true }, onClick = {}),
                SenkoToolDockItem("Format", Icons.Outlined.Check, "format", selected = true, onClick = {}),
                SenkoToolDockItem("Insert", Icons.Outlined.Add, "insert", onClick = {}),
            ), Modifier.width(360.dp))
        }
        compose.onNodeWithTag("format").assertIsSelected()
        val format = compose.onNodeWithTag("format").getUnclippedBoundsInRoot()
        val play = compose.onNodeWithTag("play").getUnclippedBoundsInRoot()
        assertTrue("The action is at the end", play.left > compose.onNodeWithTag("insert").getUnclippedBoundsInRoot().left)
        assertEquals((format.right - format.left).value, (play.right - play.left).value, 1f)
        compose.onNodeWithTag("play").performTouchInput { longClick() }
        compose.runOnIdle { assertTrue(held) }
    }

    @Test fun shellBarKeepsEveryItemAtTheLargestText() {
        val menu = com.usesenko.app.ui.shell.ShellMenu(rename = {}, share = {}, delete = {})
        themed {
            val density = androidx.compose.ui.platform.LocalDensity.current
            androidx.compose.runtime.CompositionLocalProvider(
                androidx.compose.ui.platform.LocalDensity provides androidx.compose.ui.unit.Density(density.density, 2f)) {
                Box(Modifier.width(320.dp).testTag("box")) {
                    com.usesenko.app.ui.shell.ShellBar(
                        com.usesenko.app.ui.shell.ShellTopForm.Phone,
                        com.usesenko.app.ui.shell.ShellDocument(SenkoEditorApp.Docs, "Haushaltsplanung für die ganze Familie", "Gespeichert"),
                        com.usesenko.app.ui.shell.ShellCommands({}, {}, {}, canUndo = true, canRedo = true, ask = {}),
                        com.usesenko.app.ui.shell.ShellIds.office, com.usesenko.app.ui.shell.ShellAskForm.Button, menu,
                        com.usesenko.app.ui.shell.rememberShellMenuState(),
                    )
                }
            }
        }
        val edge = compose.onNodeWithTag("box").getUnclippedBoundsInRoot().right
        for (tag in listOf("office.close", "office.undo", "office.redo", "office.ask")) {
            compose.onNodeWithTag(tag).assertIsDisplayed().assertWidthIsEqualTo(48.dp)
            assertTrue(tag, compose.onNodeWithTag(tag).getUnclippedBoundsInRoot().right <= edge)
        }
        compose.onNodeWithTag("office.title").performClick()
        compose.onNodeWithTag("office.menu.name").assertExists()
        compose.onNodeWithTag("office.menu.delete").assertExists()
    }

    @Test fun sheetHeaderCentresItsTitleAndKeepsBothActions() {
        themed {
            Box(Modifier.width(360.dp)) {
                SenkoSheetHeader({ Text("New image", Modifier.testTag("title")) }, leading = { Text("L", Modifier.testTag("lead")) },
                    trailing = { Text("T", Modifier.testTag("trail")) })
            }
        }
        val title = compose.onNodeWithTag("title").fetchSemanticsNode()
        val centre = (title.positionInRoot.x + title.size.width / 2f) / compose.density.density
        assertEquals(180f, centre, 1f)
        compose.onNodeWithTag("lead").assertExists(); compose.onNodeWithTag("trail").assertExists()
        assertTrue(compose.onNodeWithTag("title").heightDp() <= 56f)
    }

    /** A count that rolls, even on a device with animations off. */
    private fun rolling(value: androidx.compose.runtime.State<Int>) = themed {
        CompositionLocalProvider(com.usesenko.app.ui.theme.LocalReduceMotion provides false) {
            SenkoRollingCount(value.value, Modifier.testTag("rolling"))
        }
    }

    /** A number that gains digits is not clipped to the width it had before. */
    @Test fun rollingCountMakesRoomForAWiderNumberAtFontScale2() {
        val value = mutableIntStateOf(9)
        compose.setContent {
            SenkoTheme(darkTheme = false) {
                CompositionLocalProvider(
                    LocalDensity provides Density(LocalDensity.current.density, fontScale = 2f),
                    com.usesenko.app.ui.theme.LocalReduceMotion provides false,
                ) {
                    Column {
                        SenkoRollingCount(value.intValue, Modifier.testTag("rolling"))
                        SenkoRollingCount(100, Modifier.testTag("alone"))
                    }
                }
            }
        }
        value.intValue = 100
        compose.waitForIdle()
        val rolling = compose.onNodeWithTag("rolling", useUnmergedTree = true).fetchSemanticsNode().size.width
        val alone = compose.onNodeWithTag("alone", useUnmergedTree = true).fetchSemanticsNode().size.width
        assertTrue("$rolling px for 100, which needs $alone px", rolling >= alone)
    }

    @Test fun rollingCountEndsOnTheLastOfSeveralChangesInOneFrame() {
        val value = mutableIntStateOf(0)
        rolling(value)
        compose.runOnUiThread {
            value.intValue = 1
            value.intValue = 2
            value.intValue = 3
        }
        compose.waitForIdle()
        compose.onNodeWithText("3").assertExists()
        for (gone in listOf("0", "1", "2")) compose.onNodeWithText(gone, useUnmergedTree = true).assertDoesNotExist()
    }

    /** Halfway through a roll both numbers are drawn, and only the arriving one is read. */
    @Test fun rollingCountReadsOnlyTheArrivingNumber() {
        compose.mainClock.autoAdvance = false
        val value = mutableIntStateOf(4)
        rolling(value)
        compose.mainClock.advanceTimeByFrame()
        value.intValue = 5
        compose.mainClock.advanceTimeBy(100)
        compose.onNodeWithTag("rolling", useUnmergedTree = true).onChildren().assertCountEquals(2)
        compose.onNodeWithText("5").assertExists()
        compose.onNodeWithText("4", useUnmergedTree = true).assertDoesNotExist()
    }

    @Test fun rollingCountIsReplacedAtOnceUnderReducedMotion() {
        compose.mainClock.autoAdvance = false
        val value = mutableIntStateOf(4)
        themed {
            CompositionLocalProvider(com.usesenko.app.ui.theme.LocalReduceMotion provides true) {
                SenkoRollingCount(value.intValue)
            }
        }
        compose.mainClock.advanceTimeByFrame()
        value.intValue = 5
        compose.mainClock.advanceTimeByFrame()
        compose.onNodeWithText("5").assertExists()
        compose.onNodeWithText("4", useUnmergedTree = true).assertDoesNotExist()
    }

    private fun revealed(open: androidx.compose.runtime.State<Boolean>) = themed {
        // Set here, so these run the animated path even on a device with animations off.
        CompositionLocalProvider(com.usesenko.app.ui.theme.LocalReduceMotion provides false) {
            SenkoReveal(open.value, Modifier.testTag("reveal")) { Text("Detail", Modifier.height(200.dp)) }
        }
    }

    @Test fun closedRevealHasNoContent() {
        revealed(mutableStateOf(false))
        compose.onNodeWithText("Detail", useUnmergedTree = true).assertDoesNotExist()
    }

    @Test fun revealStacksItsChildren() {
        themed {
            SenkoReveal(true, Modifier.testTag("reveal")) {
                Text("First", Modifier.height(40.dp))
                Text("Second", Modifier.height(60.dp))
            }
        }
        assertEquals(100f, compose.onNodeWithTag("reveal").heightDp(), 1f)
    }

    @Test fun revealReopenedAFrameAfterClosingEndsOpen() {
        val open = mutableStateOf(true)
        revealed(open)
        compose.mainClock.autoAdvance = false
        open.value = false
        compose.mainClock.advanceTimeByFrame()
        open.value = true
        compose.mainClock.autoAdvance = true
        compose.waitForIdle()
        compose.onNodeWithText("Detail").assertIsDisplayed()
        assertEquals(200f, compose.onNodeWithTag("reveal").heightDp(), 1f)
    }

    /** Halfway through closing the content is still there at part of its height; reopening carries on from it. */
    @Test fun revealReopensFromHalfwayThroughClosing() {
        val open = mutableStateOf(true)
        revealed(open)
        compose.mainClock.autoAdvance = false
        open.value = false
        compose.mainClock.advanceTimeByFrame()
        compose.mainClock.advanceTimeBy(64)
        val closing = compose.onNodeWithTag("reveal").heightDp()
        assertTrue("$closing dp while closing", closing > 0f && closing < 200f)
        open.value = true
        // The frame that applies the reversal may still take one more closing step, so every frame must keep more
        // than half the height: a snap to 0 would not.
        var height = closing
        repeat(6) {
            compose.mainClock.advanceTimeByFrame()
            height = compose.onNodeWithTag("reveal").heightDp()
            assertTrue("$height dp after reopening at $closing dp", height > closing / 2)
        }
        assertTrue("$height dp, not yet past $closing dp", height >= closing)
        compose.mainClock.autoAdvance = true
        compose.waitForIdle()
        assertEquals(200f, compose.onNodeWithTag("reveal").heightDp(), 1f)
    }

    /** The row states expanded or collapsed; the chevron adds nothing to it. */
    @Test fun disclosureChevronSaysNothing() {
        themed { SenkoDisclosureChevron(open = true, Modifier.testTag("chevron")) }
        val config = compose.onNodeWithTag("chevron", useUnmergedTree = true).fetchSemanticsNode().config
        assertNull(config.getOrNull(androidx.compose.ui.semantics.SemanticsProperties.ContentDescription))
    }

    @Test fun disclosureChevronTakesAnIconSizeToken() {
        themed { SenkoDisclosureChevron(open = false, Modifier.testTag("chevron"), size = com.usesenko.app.ui.theme.SenkoIconSize.large) }
        assertEquals(com.usesenko.app.ui.theme.SenkoIconSize.large.value,
            compose.onNodeWithTag("chevron", useUnmergedTree = true).heightDp(), 1f)
    }

    /** Closed it points the way the language reads; open it is a "v" in both directions. */
    @Test fun disclosureChevronPointsForwardClosedAndDownOpen() {
        val cases = listOf(LayoutDirection.Ltr, LayoutDirection.Rtl).flatMap { direction -> listOf(false, true).map { direction to it } }
        themed {
            Column {
                for ((direction, open) in cases) {
                    CompositionLocalProvider(LocalLayoutDirection provides direction) {
                        Box(Modifier.background(Color.White).testTag("chevron.$direction.$open")) { SenkoDisclosureChevron(open) }
                    }
                }
            }
        }
        for ((direction, open) in cases) {
            val ink = inkRows("chevron.$direction.$open")
            val top = ink.first()
            val bottom = ink.last()
            val middle = ink[ink.size / 2]
            when {
                // The arms spread across the top and meet at the bottom.
                open -> assertTrue("$direction open: top $top, bottom $bottom", top.last - top.first > 2 * (bottom.last - bottom.first))
                // The apex is the middle row: further right than the arm's end in left-to-right, further left otherwise.
                direction == LayoutDirection.Ltr -> assertTrue("closed: middle $middle, top $top", middle.last > top.last)
                else -> assertTrue("closed, right-to-left: middle $middle, top $top", middle.first < top.first)
            }
        }
    }

    /** The drawn pixels of the node, as the leftmost..rightmost ink of each row that has any, top to bottom. */
    private fun inkRows(tag: String): List<IntRange> {
        val image = compose.onNodeWithTag(tag).captureToImage()
        val pixels = image.toPixelMap()
        return (0 until image.height).mapNotNull { y ->
            val inked = (0 until image.width).filter { x -> pixels[x, y].red < 0.6f }
            if (inked.isEmpty()) null else inked.first()..inked.last()
        }
    }

    private fun rowList(rows: androidx.compose.runtime.State<List<String>>, reduceMotion: Boolean) = themed {
        CompositionLocalProvider(com.usesenko.app.ui.theme.LocalReduceMotion provides reduceMotion) {
            LazyColumn {
                items(rows.value, key = { it }) { row ->
                    Text(row, Modifier.senkoItemMotion(this).fillMaxWidth().height(40.dp).testTag(row))
                }
            }
        }
    }

    private fun top(tag: String): Float = compose.onNodeWithTag(tag).fetchSemanticsNode().positionInRoot.y

    @Test fun rowsBelowARemovedRowMoveUp() {
        val rows = mutableStateOf(listOf("first", "second", "third"))
        compose.mainClock.autoAdvance = false
        rowList(rows, reduceMotion = false)
        val target = top("second")
        val start = top("third")
        rows.value = listOf("first", "third")
        compose.mainClock.advanceTimeByFrame()
        compose.waitForIdle()
        compose.mainClock.advanceTimeBy(64)
        val moving = top("third")
        assertTrue("$moving px, not between $target and $start", moving > target && moving < start)
        compose.mainClock.advanceTimeBy(SenkoMotion.EMPHASIZED + 16L)
        assertEquals(target, top("third"), 1f)
    }

    @Test fun underReduceMotionRowsBelowARemovedRowLandAtOnce() {
        val rows = mutableStateOf(listOf("first", "second", "third"))
        compose.mainClock.autoAdvance = false
        rowList(rows, reduceMotion = true)
        val target = top("second")
        rows.value = listOf("first", "third")
        // One frame removes the row; a snap spec still lands on the frame after it.
        compose.mainClock.advanceTimeByFrame()
        compose.waitForIdle()
        compose.mainClock.advanceTimeByFrame()
        assertEquals(target, top("third"), 1f)
    }

    @Test fun gridCellsAfterARemovedCellMoveUp() {
        val cells = mutableStateOf(listOf("first", "second", "third"))
        compose.mainClock.autoAdvance = false
        themed {
            CompositionLocalProvider(com.usesenko.app.ui.theme.LocalReduceMotion provides false) {
                LazyVerticalGrid(GridCells.Fixed(1)) {
                    items(cells.value, key = { it }) { cell ->
                        Text(cell, Modifier.senkoItemMotion(this).fillMaxWidth().height(40.dp).testTag(cell))
                    }
                }
            }
        }
        val target = top("second")
        val start = top("third")
        cells.value = listOf("first", "third")
        compose.mainClock.advanceTimeByFrame()
        compose.waitForIdle()
        compose.mainClock.advanceTimeBy(64)
        val moving = top("third")
        assertTrue("$moving px, not between $target and $start", moving > target && moving < start)
        compose.mainClock.advanceTimeBy(SenkoMotion.EMPHASIZED + 16L)
        assertEquals(target, top("third"), 1f)
    }

    /** Black bars on white, so a pixel at a bar's centre shows how far its entrance has come. */
    @androidx.compose.runtime.Composable
    private fun EntranceBars(state: SenkoEntranceState, count: Int = 4) {
        Column(Modifier.background(Color.White).size(80.dp, 200.dp).testTag("entrance")) {
            repeat(count) { order ->
                Box(Modifier.senkoEntrance(order, state).size(80.dp, 40.dp).background(Color.Black))
            }
        }
    }

    /** The red channel at each bar's centre: 1 is not there yet, 0 is fully there. */
    private fun bars(count: Int = 4): List<Float> {
        val image = compose.onNodeWithTag("entrance").captureToImage()
        val pixels = image.toPixelMap()
        val bar = with(compose.density) { 40.dp.toPx() }
        return List(count) { pixels[image.width / 2, (bar * it + bar / 2).toInt()].red }
    }

    private fun entranceContent(reduceMotion: Boolean, content: @androidx.compose.runtime.Composable () -> Unit) = themed {
        CompositionLocalProvider(com.usesenko.app.ui.theme.LocalReduceMotion provides reduceMotion, content = content)
    }

    @Test fun entranceItemsArriveInOrderAndThenStayPlayed() {
        compose.mainClock.autoAdvance = false
        lateinit var state: SenkoEntranceState
        val count = mutableIntStateOf(4)
        entranceContent(reduceMotion = false) {
            state = rememberSenkoEntrance()
            EntranceBars(state, count.intValue)
        }
        // The fourth waits 135 ms; by 96 ms only the earlier ones have begun.
        compose.mainClock.advanceTimeBy(96)
        val early = bars()
        assertTrue("first has not started: $early", early[0] < 0.9f)
        assertEquals("fourth started early: $early", 1f, early[3], 0.01f)
        compose.mainClock.advanceTimeBy(SenkoMotion.ENTRANCE + 225L)
        for (red in bars()) assertEquals(0f, red, 0.01f)
        assertTrue(state.played)
        // An item that appears after the entrance is there at once.
        count.intValue = 5
        compose.mainClock.advanceTimeByFrame()
        assertEquals(0f, bars(5)[4], 0.01f)
    }

    @Test fun underReduceMotionEntranceItemsAreThereOnTheFirstFrame() {
        compose.mainClock.autoAdvance = false
        lateinit var state: SenkoEntranceState
        entranceContent(reduceMotion = true) {
            state = rememberSenkoEntrance()
            EntranceBars(state)
        }
        compose.mainClock.advanceTimeByFrame()
        for (red in bars()) assertEquals(0f, red, 0.01f)
        assertTrue(state.played)
    }

    /** The holder saves and restores as rotation does, one frame at a time. */
    @Test fun aRestoredEntranceDoesNotReplay() {
        compose.mainClock.autoAdvance = false
        lateinit var state: SenkoEntranceState
        val shown = mutableStateOf(true)
        entranceContent(reduceMotion = false) {
            val holder = rememberSaveableStateHolder()
            if (shown.value) {
                holder.SaveableStateProvider("screen") {
                    state = rememberSenkoEntrance()
                    EntranceBars(state)
                }
            }
        }
        compose.mainClock.advanceTimeBy(SenkoMotion.ENTRANCE + 225L)
        val first = state
        assertTrue(first.played)
        shown.value = false
        compose.mainClock.advanceTimeByFrame()
        compose.onNodeWithTag("entrance").assertDoesNotExist()
        shown.value = true
        compose.mainClock.advanceTimeByFrame()
        assertNotSame(first, state)
        assertTrue(state.played)
        for (red in bars()) assertEquals(0f, red, 0.01f)
    }

    /** One control on a magenta stage, so whatever is not magenta on the stage's middle row is the control's face. */
    @androidx.compose.runtime.Composable
    private fun Stage(tag: String, content: @androidx.compose.runtime.Composable () -> Unit) {
        Box(Modifier.testTag("$tag.stage").background(Color.Magenta).padding(8.dp)) { content() }
    }

    private fun pressables(reduceMotion: Boolean) = themed {
        CompositionLocalProvider(com.usesenko.app.ui.theme.LocalReduceMotion provides reduceMotion) {
            Column {
                for (kind in SenkoActionKind.entries) Stage(kind.name) {
                    SenkoActionButton("Keep this document", Icons.Outlined.Check, {}, kind = kind, modifier = Modifier.testTag(kind.name))
                }
                Stage("circle") { SenkoCircleButton(Icons.Outlined.Add, "New", {}, Modifier.testTag("circle")) }
                Stage("chip") { SenkoChip("Filter by date", Icons.Outlined.Info, false, {}, Modifier.testTag("chip")) }
                Stage("value") { SenkoChip("15 %", null, false, {}, Modifier.testTag("value"), value = true) }
                Stage("status") { SenkoChip("Language server", Icons.Outlined.Info, null, {}, Modifier.testTag("status"), status = true) }
            }
        }
    }

    /** How wide the face is drawn on the stage's middle row. The faint ripple around a face does not count as face. */
    private fun drawnWidth(tag: String): Int {
        val image = compose.onNodeWithTag("$tag.stage").captureToImage().asAndroidBitmap()
        val face = (0 until image.width).filter {
            val pixel = image.getPixel(it, image.height / 2)
            255 - android.graphics.Color.red(pixel) + android.graphics.Color.green(pixel) + 255 - android.graphics.Color.blue(pixel) > 100
        }
        return face.last() - face.first() + 1
    }

    /** The face's width at rest and under a finger that has been down long enough to settle. */
    private fun restingAndPressedWidth(tag: String): Pair<Int, Int> {
        val rest = drawnWidth(tag)
        compose.onNodeWithTag(tag).performTouchInput { down(center) }
        compose.mainClock.advanceTimeBy(SenkoMotion.QUICK + 32L)
        val pressed = drawnWidth(tag)
        compose.onNodeWithTag(tag).performTouchInput { up() }
        compose.mainClock.advanceTimeBy(SenkoMotion.QUICK + 32L)
        return rest to pressed
    }

    private fun assertShrinksWhilePressed(vararg tags: String) {
        for (tag in tags) {
            val (rest, pressed) = restingAndPressedWidth(tag)
            assertEquals("$tag pressed, from $rest px", rest * SenkoMotion.PRESS_SCALE, pressed.toFloat(), 1f)
            assertTrue("$tag is narrower pressed: $pressed px, from $rest px", pressed < rest)
        }
    }

    private fun assertKeepsItsSizeWhilePressed(vararg tags: String) {
        for (tag in tags) {
            val (rest, pressed) = restingAndPressedWidth(tag)
            assertEquals("$tag pressed", rest, pressed)
        }
    }

    @Test fun actionButtonShrinksWhilePressed() {
        compose.mainClock.autoAdvance = false
        pressables(reduceMotion = false)
        assertShrinksWhilePressed("Primary", "Secondary", "Destructive")
    }

    @Test fun circleButtonDiscShrinksWhilePressed() {
        compose.mainClock.autoAdvance = false
        pressables(reduceMotion = false)
        assertShrinksWhilePressed("circle")
    }

    @Test fun chipShrinksWhilePressed() {
        compose.mainClock.autoAdvance = false
        pressables(reduceMotion = false)
        assertShrinksWhilePressed("chip", "value", "status")
    }

    @Test fun pressedButtonsDoNotShrinkUnderReducedMotion() {
        compose.mainClock.autoAdvance = false
        pressables(reduceMotion = true)
        assertKeepsItsSizeWhilePressed("Primary", "Secondary", "Destructive", "circle", "chip", "value", "status")
    }

    @Test fun disabledAndLoadingActionButtonsDoNotShrink() {
        compose.mainClock.autoAdvance = false
        themed {
            CompositionLocalProvider(com.usesenko.app.ui.theme.LocalReduceMotion provides false) {
                Column {
                    Stage("disabled") {
                        SenkoActionButton("Keep this document", Icons.Outlined.Check, {}, enabled = false, modifier = Modifier.testTag("disabled"))
                    }
                    Stage("loading") {
                        SenkoActionButton("Keep this document", Icons.Outlined.Check, {}, loading = true, modifier = Modifier.testTag("loading"))
                    }
                }
            }
        }
        assertKeepsItsSizeWhilePressed("disabled", "loading")
    }

    /** A selected icon button, whose raised disc is the face to measure. */
    @Test fun iconButtonDoesNotShrinkWhilePressed() {
        compose.mainClock.autoAdvance = false
        themed {
            CompositionLocalProvider(com.usesenko.app.ui.theme.LocalReduceMotion provides false) {
                Stage("icon") { SenkoIconButton(Icons.Outlined.Info, "Details", {}, selected = true, modifier = Modifier.testTag("icon")) }
            }
        }
        assertKeepsItsSizeWhilePressed("icon")
    }

    /** A heart that is selected while [on] is, on a stage. */
    private fun favourite(on: androidx.compose.runtime.State<Boolean>) = themed {
        CompositionLocalProvider(com.usesenko.app.ui.theme.LocalReduceMotion provides false) {
            Stage("heart") {
                SenkoIconButton(Icons.Outlined.FavoriteBorder, "Favourite", {}, selected = on.value,
                    selectedIcon = Icons.Filled.Favorite, modifier = Modifier.testTag("heart"))
            }
        }
    }

    /** The heart's unselected and selected pictures at rest; it is left unselected. The clock is stopped. */
    private fun restingHearts(on: androidx.compose.runtime.MutableState<Boolean>): Pair<android.graphics.Bitmap, android.graphics.Bitmap> {
        fun settle(selected: Boolean): android.graphics.Bitmap {
            on.value = selected
            compose.mainClock.advanceTimeBy(SenkoMotion.STANDARD + 32L)
            return pixelsOf("heart")
        }
        val off = settle(false)
        val selected = settle(true)
        assertTrue("comes back to rest unselected", settle(false).sameAs(off))
        assertFalse(off.sameAs(selected))
        return off to selected
    }

    @Test fun iconButtonSwapsToItsSelectedGlyphOverTime() {
        compose.mainClock.autoAdvance = false
        val on = mutableStateOf(false)
        favourite(on)
        val (off, selected) = restingHearts(on)
        on.value = true
        compose.mainClock.advanceTimeBy(SenkoMotion.QUICK / 2L)
        val mid = pixelsOf("heart")
        assertFalse("still unselected mid-swap", mid.sameAs(off))
        assertFalse("already selected mid-swap", mid.sameAs(selected))
        compose.mainClock.advanceTimeBy(SenkoMotion.STANDARD + 32L)
        assertTrue("ends selected", pixelsOf("heart").sameAs(selected))
    }

    @Test fun iconButtonSelectionChangedTwiceEndsUnselected() {
        compose.mainClock.autoAdvance = false
        val on = mutableStateOf(false)
        favourite(on)
        val (off, selected) = restingHearts(on)
        on.value = true
        compose.mainClock.advanceTimeBy(SenkoMotion.QUICK / 2L)
        val mid = pixelsOf("heart")
        assertFalse("the first change is in flight", mid.sameAs(off))
        assertFalse("the first change is in flight", mid.sameAs(selected))
        on.value = false
        compose.mainClock.advanceTimeBy(SenkoMotion.STANDARD + 32L)
        assertTrue("ends unselected", pixelsOf("heart").sameAs(off))
    }

    @Test fun iconButtonCircleFadesIn() {
        compose.mainClock.autoAdvance = false
        val on = mutableStateOf(false)
        favourite(on)
        val (off, selected) = restingHearts(on)
        // Just inside the top of the 40 dp circle, clear of the glyph.
        fun edge(image: android.graphics.Bitmap) = image.getPixel(image.width / 2, with(compose.density) { 6.dp.roundToPx() })
        assertNotEquals(edge(off), edge(selected))
        on.value = true
        compose.mainClock.advanceTimeBy(SenkoMotion.QUICK / 2L)
        val mid = edge(pixelsOf("heart"))
        assertNotEquals("circle not there yet", edge(off), mid)
        assertNotEquals("circle not full yet", edge(selected), mid)
        for (channel in listOf<(Int) -> Int>(android.graphics.Color::red, android.graphics.Color::green, android.graphics.Color::blue)) {
            val ends = listOf(channel(edge(off)), channel(edge(selected)))
            assertTrue("${Integer.toHexString(mid)} lies between the resting colours", channel(mid) in ends.min()..ends.max())
        }
        compose.mainClock.advanceTimeBy(SenkoMotion.QUICK + 32L)
        assertEquals(edge(selected), edge(pixelsOf("heart")))
    }

    @Test fun iconButtonWithoutASelectedGlyphDrawsOneIcon() {
        themed {
            Column {
                SenkoIconButton(Icons.Outlined.Add, "Bold", {}, selected = true, modifier = Modifier.testTag("sameGlyph"))
                SenkoIconButton(Icons.Outlined.FavoriteBorder, "Next", {}, selected = null,
                    selectedIcon = Icons.Filled.Favorite, modifier = Modifier.testTag("plain"))
                SenkoIconButton(Icons.Outlined.FavoriteBorder, "Star", {}, selected = false,
                    selectedIcon = Icons.Filled.Favorite, modifier = Modifier.testTag("pair"))
            }
        }
        // A pair stacks both glyphs; anything else composes only the one it shows.
        for ((tag, count) in listOf("sameGlyph" to 1, "plain" to 1, "pair" to 2)) {
            compose.onAllNodes(hasTestTag("senko-icon-glyph") and hasAnyAncestor(hasTestTag(tag)), useUnmergedTree = true)
                .assertCountEquals(count)
        }
    }

    private var ember = 0

    /** A choice row without an icon, selected while [on] is, so its check is all it draws in ember. */
    private fun choice(on: androidx.compose.runtime.State<Boolean>, reduceMotion: Boolean) = themed {
        ember = MaterialTheme.colorScheme.primary.toArgb()
        CompositionLocalProvider(com.usesenko.app.ui.theme.LocalReduceMotion provides reduceMotion) {
            SenkoChoiceRow("Never", selected = on.value, onSelect = {}, modifier = Modifier.testTag("choice"))
        }
    }

    private fun emberPixels(image: android.graphics.Bitmap): Int {
        val pixels = IntArray(image.width * image.height)
        image.getPixels(pixels, 0, image.width, 0, 0, image.width, image.height)
        return pixels.count { setOf(it).hasNear(ember) }
    }

    /** The row's unselected and selected pictures at rest; it is left unselected. The clock is stopped. */
    private fun restingChoices(on: androidx.compose.runtime.MutableState<Boolean>): Pair<android.graphics.Bitmap, android.graphics.Bitmap> {
        fun settle(selected: Boolean): android.graphics.Bitmap {
            on.value = selected
            compose.mainClock.advanceTimeBy(SenkoMotion.QUICK + SenkoMotion.STANDARD + 32L)
            return pixelsOf("choice")
        }
        val off = settle(false)
        val selected = settle(true)
        assertTrue("comes back to rest unselected", settle(false).sameAs(off))
        assertEquals(0, emberPixels(off))
        assertTrue("a check at rest", emberPixels(selected) > 0)
        return off to selected
    }

    @Test fun choiceRowDrawsItsCheckOverTime() {
        compose.mainClock.autoAdvance = false
        val on = mutableStateOf(true)
        choice(on, reduceMotion = false)
        compose.mainClock.advanceTimeByFrame()
        val rest = pixelsOf("choice")
        assertTrue("a row that starts selected has its check", emberPixels(rest) > 0)
        on.value = false
        compose.mainClock.advanceTimeBy(SenkoMotion.STANDARD + 32L)
        on.value = true
        compose.mainClock.advanceTimeByFrame()
        val first = emberPixels(pixelsOf("choice"))
        assertTrue("not drawn yet: $first of ${emberPixels(rest)} px", first < emberPixels(rest))
        compose.mainClock.advanceTimeBy(SenkoMotion.QUICK + SenkoMotion.STANDARD + 32L)
        assertTrue("ends drawn", pixelsOf("choice").sameAs(rest))
    }

    @Test fun choiceRowSelectionChangedTwiceEndsUnchecked() {
        compose.mainClock.autoAdvance = false
        val on = mutableStateOf(false)
        choice(on, reduceMotion = false)
        val (off, selected) = restingChoices(on)
        on.value = true
        compose.mainClock.advanceTimeBy(SenkoMotion.QUICK + SenkoMotion.STANDARD / 2L)
        val mid = pixelsOf("choice")
        assertFalse("the draw has started", mid.sameAs(off))
        assertFalse("the draw has not finished", mid.sameAs(selected))
        on.value = false
        compose.mainClock.advanceTimeBy(SenkoMotion.STANDARD + 32L)
        assertTrue("ends unchecked", pixelsOf("choice").sameAs(off))
    }

    @Test fun choiceRowCheckAppearsAtOnceUnderReducedMotion() {
        compose.mainClock.autoAdvance = false
        val on = mutableStateOf(false)
        choice(on, reduceMotion = true)
        val (off, selected) = restingChoices(on)
        on.value = true
        compose.mainClock.advanceTimeBy(32L)
        assertTrue("checked at once", pixelsOf("choice").sameAs(selected))
        on.value = false
        compose.mainClock.advanceTimeBy(32L)
        assertTrue("unchecked at once", pixelsOf("choice").sameAs(off))
    }

    private var pill = 0
    private var track = 0

    /** A segmented control 300 dp wide unless [width] says otherwise, keeping the pill's and the track's colours. */
    private fun segmented(
        options: androidx.compose.runtime.State<List<Int>>,
        selection: androidx.compose.runtime.State<Int>,
        reduceMotion: Boolean = false,
        direction: LayoutDirection = LayoutDirection.Ltr,
        width: androidx.compose.runtime.State<androidx.compose.ui.unit.Dp> = mutableStateOf(300.dp),
    ) = themed {
        pill = MaterialTheme.colorScheme.surfaceContainerHigh.toArgb()
        track = MaterialTheme.colorScheme.surfaceContainer.toArgb()
        CompositionLocalProvider(com.usesenko.app.ui.theme.LocalReduceMotion provides reduceMotion, LocalLayoutDirection provides direction) {
            Box(Modifier.width(width.value)) {
                SenkoSegmented(options.value.map { it to "$it" }, selection.value, {}, modifier = Modifier.testTag("seg"))
            }
        }
    }

    /** From the first to the last pill-coloured pixel on the control's middle row; empty when there is none. */
    private fun pillRun(): IntRange {
        val image = pixelsOf("seg")
        val found = (0 until image.width).filter { setOf(image.getPixel(it, image.height / 2)).hasNear(pill, tolerance = 1) }
        return if (found.isEmpty()) IntRange.EMPTY else found.first()..found.last()
    }

    /** The pill rests 2 dp inside segment [index] of [count], counted from the left. */
    private fun assertPillRestsAt(index: Int, count: Int, run: IntRange = pillRun()) {
        val width = compose.onNodeWithTag("seg").fetchSemanticsNode().size.width.toFloat()
        val inset = with(compose.density) { 2.dp.toPx() }
        assertFalse("no pill under segment $index of $count", run.isEmpty())
        assertEquals("left edge under segment $index of $count", width / count * index + inset, run.first.toFloat(), 2f)
        assertEquals("right edge under segment $index of $count", width / count * (index + 1) - inset, run.last + 1f, 2f)
    }

    @Test fun segmentedRestingLookIsUnchanged() {
        segmented(mutableStateOf(listOf(1, 2, 3)), mutableIntStateOf(2))
        assertNotEquals(pill, track)
        val image = pixelsOf("seg")
        val inset = with(compose.density) { 2.dp.roundToPx() }
        val segment = image.width / 3
        fun assertColour(what: String, colour: Int, x: Int, y: Int) =
            assertTrue("$what at $x,$y was ${Integer.toHexString(image.getPixel(x, y))}", setOf(image.getPixel(x, y)).hasNear(colour, tolerance = 1))
        val middle = image.height / 2
        assertColour("selected, centre left", pill, segment + inset + 2, middle)
        assertColour("unselected, centre left", track, inset + 2, middle)
        assertColour("unselected, centre left", track, 2 * segment + inset + 2, middle)
        // 2 dp inside the segment on every side, with rounded corners.
        assertColour("left of the pill", track, segment + inset - 2, middle)
        assertColour("above the pill", track, segment + segment / 2, inset - 2)
        assertColour("top of the pill", pill, segment + segment / 2, inset + 1)
        assertColour("below the pill", track, segment + segment / 2, image.height - inset + 1)
        assertColour("bottom of the pill", pill, segment + segment / 2, image.height - inset - 2)
        assertColour("rounded corner", track, segment + inset + 1, inset + 1)
    }

    @Test fun segmentedPillTravelsToTheNewSegment() {
        compose.mainClock.autoAdvance = false
        val chosen = mutableIntStateOf(1)
        segmented(mutableStateOf(listOf(1, 2, 3)), chosen)
        val first = pillRun()
        assertPillRestsAt(0, 3, first)
        chosen.intValue = 3
        compose.mainClock.advanceTimeBy(SenkoMotion.STANDARD / 2L)
        val mid = pillRun()
        assertFalse("no pill mid-travel", mid.isEmpty())
        compose.mainClock.advanceTimeBy(SenkoMotion.STANDARD + 32L)
        val third = pillRun()
        assertPillRestsAt(2, 3, third)
        assertTrue("$mid is between $first and $third", mid.first > first.first + 4 && mid.first < third.first - 4)
        assertTrue("$mid is between $first and $third", mid.last > first.last + 4 && mid.last < third.last - 4)
    }

    @Test fun segmentedPillMirrorsInRightToLeft() {
        compose.mainClock.autoAdvance = false
        val chosen = mutableIntStateOf(1)
        segmented(mutableStateOf(listOf(1, 2, 3)), chosen, direction = LayoutDirection.Rtl)
        val first = pillRun()
        assertPillRestsAt(2, 3, first)
        chosen.intValue = 2
        compose.mainClock.advanceTimeBy(SenkoMotion.STANDARD / 2L)
        val mid = pillRun()
        compose.mainClock.advanceTimeBy(SenkoMotion.STANDARD + 32L)
        val second = pillRun()
        assertPillRestsAt(1, 3, second)
        assertTrue("$mid is between $second and $first", mid.first > second.first + 4 && mid.first < first.first - 4)
    }

    @Test fun segmentedPillJumpsUnderReducedMotion() {
        compose.mainClock.autoAdvance = false
        val chosen = mutableIntStateOf(1)
        segmented(mutableStateOf(listOf(1, 2, 3)), chosen, reduceMotion = true)
        chosen.intValue = 3
        compose.mainClock.advanceTimeByFrame()
        assertPillRestsAt(2, 3)
    }

    @Test fun segmentedPillFollowsAChangeOfOptions() {
        compose.mainClock.autoAdvance = false
        val options = mutableStateOf(listOf(1, 2, 3))
        val chosen = mutableIntStateOf(3)
        val width = mutableStateOf(300.dp)
        segmented(options, chosen, width = width)
        assertPillRestsAt(2, 3)
        // Fewer options and a narrower control at once.
        options.value = listOf(1, 2)
        chosen.intValue = 2
        width.value = 240.dp
        compose.mainClock.advanceTimeByFrame()
        assertPillRestsAt(1, 2)
        // As many options as before, but different ones.
        options.value = listOf(4, 5)
        chosen.intValue = 4
        compose.mainClock.advanceTimeByFrame()
        assertPillRestsAt(0, 2)
    }

    @Test fun segmentedDrawsNoPillWhenNothingIsSelected() {
        compose.mainClock.autoAdvance = false
        val chosen = mutableIntStateOf(0)
        segmented(mutableStateOf(listOf(1, 2, 3)), chosen)
        assertTrue("a pill with nothing selected", pillRun().isEmpty())
        // The first choice appears under its segment, not sliding in from outside the track.
        chosen.intValue = 3
        compose.mainClock.advanceTimeByFrame()
        assertPillRestsAt(2, 3)
        chosen.intValue = 0
        compose.mainClock.advanceTimeByFrame()
        assertTrue("a pill left behind", pillRun().isEmpty())
    }

    // Confirm in place

    private var clicks = 0
    private var confirmation: SenkoConfirmationState? = null

    /** A "Copy" button tagged `copy` that confirms when tapped. */
    private fun copyButton(reduceMotion: Boolean = false, durationMillis: Long = SenkoMotion.TOAST_SHORT.toLong(), loading: androidx.compose.runtime.State<Boolean>? = null, now: (() -> Long)? = null) = themed {
        CompositionLocalProvider(com.usesenko.app.ui.theme.LocalReduceMotion provides reduceMotion) {
            val copied = if (now == null) rememberSenkoConfirmation("Copied", durationMillis)
            else rememberSenkoConfirmation("Copied", durationMillis, now)
            confirmation = copied
            SenkoActionButton("Copy", Icons.Outlined.Add, { clicks++; copied.confirm() }, modifier = Modifier.testTag("copy"),
                loading = loading?.value == true, confirmation = copied)
        }
    }

    private fun copyNode() = compose.onNodeWithTag("copy")

    /** Taps without a touch: a touch leaves a ripple, which runs on real time and would be in the captured pictures. */
    private fun tapWithoutRipple() = copyNode().performSemanticsAction(SemanticsActions.OnClick)

    private fun copyIcon() = compose.onNode(hasTestTag("senko-action-icon") and hasAnyAncestor(hasTestTag("copy")), useUnmergedTree = true)

    private fun assertLiveRegion(node: SemanticsNodeInteraction, live: Boolean) = node.assert(
        if (live) SemanticsMatcher.expectValue(SemanticsProperties.LiveRegion, LiveRegionMode.Polite)
        else SemanticsMatcher.keyNotDefined(SemanticsProperties.LiveRegion),
    )

    @Test fun confirmedActionButtonShowsTheWordAndReturns() {
        compose.mainClock.autoAdvance = false
        copyButton()
        copyNode().assertTextEquals("Copy")
        val idle = copyIcon().captureToImage().asAndroidBitmap()
        tapWithoutRipple()
        compose.mainClock.advanceTimeBy(SenkoMotion.STANDARD + 32L)
        copyNode().assertTextEquals("Copied")
        compose.onAllNodesWithTag("senko-action-icon", useUnmergedTree = true).assertCountEquals(1)
        assertFalse("the icon is the check", copyIcon().captureToImage().asAndroidBitmap().sameAs(idle))
        // Still showing shortly before its time is up: the timer runs on the test clock.
        compose.mainClock.advanceTimeBy(SenkoMotion.TOAST_SHORT - SenkoMotion.STANDARD - 132L)
        copyNode().assertTextEquals("Copied")
        compose.mainClock.advanceTimeBy(100L + SenkoMotion.STANDARD + 32L)
        copyNode().assertTextEquals("Copy")
        compose.onAllNodesWithTag("senko-action-icon", useUnmergedTree = true).assertCountEquals(1)
        assertTrue("the icon is back", copyIcon().captureToImage().asAndroidBitmap().sameAs(idle))
    }

    @Test fun confirmedActionButtonKeepsOneWidth() {
        val word = "Kopiert in die Zwischenablage"
        val fontScale = mutableStateOf(1f)
        var state: SenkoConfirmationState? = null
        var forwardState: SenkoConfirmationState? = null
        compose.mainClock.autoAdvance = false
        themed {
            val density = LocalDensity.current.density
            CompositionLocalProvider(
                LocalDensity provides androidx.compose.ui.unit.Density(density, fontScale.value),
                com.usesenko.app.ui.theme.LocalReduceMotion provides false,
            ) {
                val copied = rememberSenkoConfirmation(word).also { state = it }
                val forward = rememberSenkoConfirmation(word).also { forwardState = it }
                Column {
                    SenkoActionButton("Copy", Icons.Outlined.Add, {}, modifier = Modifier.testTag("copy"), confirmation = copied)
                    SenkoActionButton(word, Icons.Outlined.Check, {}, modifier = Modifier.testTag("plain"))
                    SenkoActionButton("Copy", Icons.Outlined.Add, {}, modifier = Modifier.testTag("forward"),
                        arrangement = SenkoActionArrangement.Forward, fullWidth = false, confirmation = forward)
                    SenkoActionButton(word, Icons.Outlined.Check, {}, modifier = Modifier.testTag("forwardPlain"),
                        arrangement = SenkoActionArrangement.Forward, fullWidth = false)
                }
            }
        }
        fun size(tag: String) = visual(tag).fetchSemanticsNode().size
        for (scale in listOf(1f, 2f)) {
            fontScale.value = scale
            compose.mainClock.advanceTimeBy(SenkoMotion.TOAST_SHORT + SenkoMotion.STANDARD + 64L)
            compose.onNodeWithTag("copy").assertTextEquals("Copy")
            val idle = size("copy")
            val forwardIdle = size("forward")
            assertEquals("idle at $scale", size("plain"), idle)
            assertEquals("forward idle at $scale", size("forwardPlain"), forwardIdle)
            compose.runOnUiThread { state!!.confirm(); forwardState!!.confirm() }
            compose.mainClock.advanceTimeBy(SenkoMotion.STANDARD + 32L)
            compose.onNodeWithTag("copy").assertTextEquals(word)
            assertEquals("confirmed at $scale", idle, size("copy"))
            assertEquals("forward confirmed at $scale", forwardIdle, size("forward"))
        }
    }

    @Test fun aSecondConfirmationWhileShowingDoesNotRestart() {
        compose.mainClock.autoAdvance = false
        copyButton(now = { compose.mainClock.currentTime })
        val width = copyNode().fetchSemanticsNode().size.width
        val first = compose.mainClock.currentTime
        copyNode().performClick()
        compose.mainClock.advanceTimeBy(800L)
        copyNode().assertTextEquals("Copied")
        copyNode().performClick()
        assertEquals("the second tap still runs", 2, clicks)
        compose.mainClock.advanceTimeBy(first + SenkoMotion.TOAST_SHORT + SenkoMotion.STANDARD + 64L - compose.mainClock.currentTime)
        copyNode().assertTextEquals("Copy")
        assertEquals(width, copyNode().fetchSemanticsNode().size.width)
    }

    @Test fun confirmedActionButtonStillRunsItsClick() {
        compose.mainClock.autoAdvance = false
        copyButton()
        copyNode().performClick()
        compose.mainClock.advanceTimeBy(SenkoMotion.STANDARD + 32L)
        copyNode().performClick()
        compose.mainClock.advanceTimeBy(32L)
        assertEquals(2, clicks)
    }

    @Test fun confirmedWordIsAPoliteLiveRegion() {
        compose.mainClock.autoAdvance = false
        copyButton()
        // The button's own node, not what it merges from its children.
        fun node() = compose.onNodeWithTag("copy", useUnmergedTree = true)
        assertLiveRegion(node(), false)
        copyNode().performClick()
        compose.mainClock.advanceTimeBy(SenkoMotion.STANDARD + 32L)
        assertLiveRegion(node(), true)
        compose.mainClock.advanceTimeBy(SenkoMotion.TOAST_SHORT + 64L)
        assertLiveRegion(node(), false)
    }

    @Test fun loadingWinsOverConfirmed() {
        val loading = mutableStateOf(true)
        compose.mainClock.autoAdvance = false
        copyButton(loading = loading)
        compose.runOnUiThread { confirmation!!.confirm() }
        compose.mainClock.advanceTimeBy(SenkoMotion.STANDARD + 32L)
        copyNode().assertTextEquals("Copy")
        assertLiveRegion(copyNode(), false)
        compose.onAllNodesWithTag("senko-action-icon", useUnmergedTree = true).assertCountEquals(0)
        loading.value = false
        compose.mainClock.advanceTimeBy(SenkoMotion.STANDARD + 32L)
        copyNode().assertTextEquals("Copied")
    }

    /** Where the two labels are drawn, resting then confirmation, shown or hidden. */
    private fun labelTops(): List<Float> = listOf("Copy", "Copied").map {
        compose.onNode(hasText(it) and hasAnyAncestor(hasTestTag("copy")), useUnmergedTree = true).fetchSemanticsNode().positionInRoot.y
    }

    @Test fun confirmedLabelsDoNotMoveUnderReducedMotion() {
        compose.mainClock.autoAdvance = false
        copyButton(reduceMotion = true)
        val rest = labelTops()
        val idle = pixelsOf("copy")
        assertEquals("both labels share one line", rest[0], rest[1], 0.5f)
        tapWithoutRipple()
        compose.mainClock.advanceTimeBy(SenkoMotion.STANDARD / 2L)
        assertEquals(rest, labelTops())
        val mid = pixelsOf("copy")
        compose.mainClock.advanceTimeBy(SenkoMotion.STANDARD + 32L)
        assertEquals(rest, labelTops())
        val confirmed = pixelsOf("copy")
        assertFalse("it fades: not the idle picture mid-way", mid.sameAs(idle))
        assertFalse("it fades: not the confirmed picture mid-way", mid.sameAs(confirmed))
    }

    @Test fun confirmedLabelsMoveHalfTheRise() {
        compose.mainClock.autoAdvance = false
        copyButton()
        val travel = with(compose.density) { (SenkoMotion.RISE / 2).dp.toPx() }
        val (word, confirmed) = labelTops()
        assertEquals("the confirmation waits below", travel, confirmed - word, 1f)
        copyNode().performClick()
        compose.mainClock.advanceTimeBy(SenkoMotion.STANDARD + 32L)
        val (gone, arrived) = labelTops()
        assertEquals("the label leaves upwards", word - travel, gone, 1f)
        assertEquals("the confirmation arrives in place", word, arrived, 1f)
    }

    /** An icon button tagged `copy` that confirms when tapped, beside resting buttons to compare it with. */
    private fun copyIconButton(selected: Boolean? = null) = themed {
        CompositionLocalProvider(com.usesenko.app.ui.theme.LocalReduceMotion provides false) {
            val copied = rememberSenkoConfirmation("Copied")
            Column {
                SenkoIconButton(Icons.Outlined.FavoriteBorder, "Copy", { clicks++; copied.confirm() }, selected = selected,
                    selectedIcon = Icons.Filled.Favorite, modifier = Modifier.testTag("copy"), confirmation = copied)
                SenkoIconButton(Icons.Outlined.Check, "Done", {}, selected = selected, modifier = Modifier.testTag("check"))
            }
        }
    }

    /** The same picture but for the rounding of an edge drawn through a layer. */
    private fun android.graphics.Bitmap.looksLike(other: android.graphics.Bitmap): Boolean =
        width == other.width && height == other.height &&
            (0 until width).all { x -> (0 until height).all { y -> setOf(getPixel(x, y)).hasNear(other.getPixel(x, y)) } }

    private fun assertConfirmsAndReturns(selected: Boolean?) {
        val idle = pixelsOf("copy")
        val check = pixelsOf("check")
        assertFalse(idle.looksLike(check))
        tapWithoutRipple()
        compose.mainClock.advanceTimeBy(SenkoMotion.QUICK / 2L)
        assertFalse("changing mid-confirmation", pixelsOf("copy").sameAs(idle))
        compose.mainClock.advanceTimeBy(SenkoMotion.STANDARD + 32L)
        assertTrue("shows the check", pixelsOf("copy").looksLike(check))
        copyNode().assert(hasContentDescription("Copy"))
        copyNode().assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, "Copied"))
        assertLiveRegion(copyNode(), true)
        if (selected != null) copyNode().assertIsSelected()
        compose.mainClock.advanceTimeBy(SenkoMotion.TOAST_SHORT + 64L)
        assertTrue("returns to its own glyph", pixelsOf("copy").sameAs(idle))
        copyNode().assert(hasContentDescription("Copy"))
        copyNode().assert(SemanticsMatcher.keyNotDefined(SemanticsProperties.StateDescription))
        assertLiveRegion(copyNode(), false)
        assertEquals(1, clicks)
    }

    @Test fun confirmedIconButtonSwapsToACheckAndKeepsItsDescription() {
        compose.mainClock.autoAdvance = false
        copyIconButton()
        assertConfirmsAndReturns(selected = null)
    }

    @Test fun confirmedSelectedIconButtonReturnsToItsSelectedGlyph() {
        compose.mainClock.autoAdvance = false
        copyIconButton(selected = true)
        assertConfirmsAndReturns(selected = true)
    }
}
