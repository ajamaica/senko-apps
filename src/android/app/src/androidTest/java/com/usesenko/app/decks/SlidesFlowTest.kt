package com.usesenko.app.decks

import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.After
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import com.usesenko.app.decks.office.SlidesFormatTab
import android.view.KeyEvent
import androidx.test.platform.app.InstrumentationRegistry
import androidx.compose.ui.unit.dp
import androidx.compose.ui.graphics.asAndroidBitmap
import com.usesenko.app.decks.office.SlideContextMenu
import com.usesenko.app.decks.office.SlideMenuPresses
import com.usesenko.app.decks.office.SlideMenuSelection
import com.usesenko.app.decks.office.SlideSelectionFormat
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

/** The Slides shell: Office top bar and title row, rename from the title, delete from ⋯, and the unavailable state. */
@RunWith(AndroidJUnit4::class)
class SlidesFlowTest {
    @get:Rule val rule = createAndroidComposeRule<DeckActivity>()

    private val model get() = DeckModel.get(rule.activity.application)
    private val created = mutableListOf<DeckModel.Project>()

    private fun settle() = rule.waitUntil(20_000) { !model.busy }

    /** DeckModel is a process singleton: every test starts with nothing open and nothing in flight. */
    private fun closeOpenDeck() {
        settle()
        if (model.opened) { rule.runOnUiThread { model.back() }; rule.waitUntil(20_000) { !model.busy && !model.opened } }
    }

    @Before fun fresh() = closeOpenDeck()

    @After fun cleanUp() {
        holds.forEach { it.countDown() }; holds.clear()
        closeOpenDeck()
        created.forEach { project -> runCatching { model.office { officeDelete(project) } } }
        created.clear()
    }

    private fun openNew() {
        settle()
        val project = model.office { officeCreate() }
        created += project
        rule.runOnUiThread { model.openID(project.id) }
        rule.waitUntil(20_000) { rule.onAllNodesWithTag("slides.editor.title").fetchSemanticsNodes().isNotEmpty() }
    }

    @Test fun topBarAndTitleRowMatchOffice() {
        openNew()
        // A phone in portrait: + and Aa after Undo, then Ask Senko; Play and Share lead ⋯ (below 480 dp wide), so the bar fits.
        listOf("slides.editor.done", "slides.editor.undo", "slides.editor.insert", "slides.editor.format", "slides.ask", "slides.editor.more")
            .forEach { rule.onNodeWithTag(it).assertIsDisplayed() }
        rule.onAllNodesWithTag("slides.editor.play").assertCountEquals(0)
        rule.onAllNodesWithTag("slides.editor.share").assertCountEquals(0)
        // The families strip and the inspector are gone.
        org.junit.Assert.assertTrue(rule.onAllNodesWithText("Tools").fetchSemanticsNodes().isEmpty())
        org.junit.Assert.assertFalse(exists("slides.ribbon"))
        rule.onNodeWithTag("slides.editor.title").assertTextContains("Untitled Presentation", substring = true)
        rule.onNodeWithTag("slides.editor.title").assertTextContains("Saved", substring = true)
    }

    @Test fun renameFromTheTitleRowRefusesABlankName() {
        openNew()
        rule.onNodeWithTag("slides.editor.title").performClick()
        rule.onNodeWithTag("slides.rename.field").performTextReplacement("   ")
        rule.onNodeWithTag("slides.rename.save").performClick()
        rule.onNodeWithText("Enter a presentation name.").assertExists()
        rule.onNodeWithTag("slides.rename.field").performTextReplacement("Quarterly")
        rule.onNodeWithTag("slides.rename.save").performClick()
        rule.waitUntil(10_000) { rule.onAllNodesWithText("Quarterly", substring = true).fetchSemanticsNodes().isNotEmpty() }
        deleteFromMore()
    }

    @Test fun deleteFromMoreClosesTheEditor() {
        openNew()
        deleteFromMore()
        rule.waitUntil(10_000) { rule.activity.isFinishing }
    }

    @Test fun aMissingPresentationShowsUnavailable() {
        settle()
        rule.runOnUiThread { model.openID("00000000-0000-0000-0000-000000000000") }
        rule.waitUntil(20_000) { rule.onAllNodesWithTag("slides.editor.unavailable").fetchSemanticsNodes().isNotEmpty() }
        rule.onNodeWithTag("slides.editor.unavailable.done").performClick()
        rule.waitUntil(10_000) { rule.activity.isFinishing }
    }

    private fun slideExists(n: Int) = rule.onAllNodesWithTag("slides.rail.slide.$n").fetchSemanticsNodes().isNotEmpty()

    private fun menuOn(slide: Int, action: String) {
        rule.onNodeWithTag("slides.rail.slide.$slide").performTouchInput { longClick() }
        rule.onNodeWithTag("slides.rail.menu.$action").performClick()
    }

    @Test fun railShowsThumbnailsAndAddsASlide() {
        openNew()
        rule.onNodeWithTag("slides.rail.slide.1").assertExists().assertIsSelected()
        rule.onNodeWithTag("slides.rail.slide.1").assertContentDescriptionContains("Slide 1 of 1", substring = true)
        menuOn(1, "new")
        rule.waitUntil(10_000) { slideExists(2) }
        rule.onNodeWithTag("slides.rail.slide.2").assertContentDescriptionContains("Slide 2 of 2", substring = true)
        deleteFromMore()
    }

    @Test fun menuActionTargetsTheLongPressedSlideNotTheCurrentOne() {
        openNew()
        menuOn(1, "new")
        rule.waitUntil(10_000) { slideExists(2) }
        settle()
        rule.onNodeWithTag("slides.rail.slide.2").performClick()
        rule.waitUntil(10_000) { !model.busy && runCatching { rule.onNodeWithTag("slides.rail.slide.2").assertIsSelected() }.isSuccess }
        menuOn(1, "delete")
        rule.waitUntil(10_000) { !slideExists(2) }
        rule.onNodeWithTag("slides.rail.slide.1").assertContentDescriptionContains("Slide 1 of 1", substring = true)
        deleteFromMore()
    }

    private fun hasDescription(n: Int, text: String) = runCatching { rule.onNodeWithTag("slides.rail.slide.$n").assertContentDescriptionContains(text, substring = true) }.isSuccess

    @Test fun rightClickOpensTheTileMenu() {
        openNew()
        rule.onNodeWithTag("slides.rail.slide.1").performMouseInput { rightClick() }
        rule.onNodeWithTag("slides.rail.menu.new").assertExists()
        rule.onNodeWithTag("slides.rail.menu.new").performClick()
        rule.waitUntil(10_000) { slideExists(2) }
        deleteFromMore()
    }

    @Test fun hideAndShowTogglesTheHiddenDescription() {
        openNew()
        menuOn(1, "new")
        rule.waitUntil(10_000) { slideExists(2) }
        settle()
        menuOn(1, "hide")
        rule.waitUntil(10_000) { hasDescription(1, "Hidden") }
        settle()
        menuOn(1, "hide")
        rule.waitUntil(10_000) { !hasDescription(1, "Hidden") }
        deleteFromMore()
    }

    @Test fun moveDownSwapsTheTwoSlides() {
        openNew()
        menuOn(1, "new")
        rule.waitUntil(10_000) { slideExists(2) }
        settle()
        menuOn(1, "hide")
        rule.waitUntil(10_000) { hasDescription(1, "Hidden") }
        settle()
        menuOn(1, "down")
        rule.waitUntil(10_000) { hasDescription(2, "Hidden") }
        rule.waitUntil(10_000) { !hasDescription(1, "Hidden") }
        deleteFromMore()
    }

    @Test fun rotatingKeepsTheSlideAndDoesNotRecreate() {
        openNew()
        rule.onNodeWithTag("slides.rail.slide.1").performTouchInput { longClick() }
        rule.onNodeWithTag("slides.rail.menu.new").performClick()
        rule.waitUntil(10_000) { rule.onAllNodesWithTag("slides.rail.slide.2").fetchSemanticsNodes().isNotEmpty() }
        val before = rule.activity
        try {
            rule.activity.requestedOrientation = android.content.pm.ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE
            rule.waitForIdle()
            rule.waitUntil(10_000) { rule.activity.resources.configuration.orientation == android.content.res.Configuration.ORIENTATION_LANDSCAPE }
            rule.waitUntil(10_000) { rule.onAllNodesWithTag("slides.rail").fetchSemanticsNodes().isNotEmpty() }
            rule.activity.requestedOrientation = android.content.pm.ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
            rule.waitForIdle()
            rule.waitUntil(10_000) { rule.activity.resources.configuration.orientation == android.content.res.Configuration.ORIENTATION_PORTRAIT }
            rule.waitUntil(10_000) { rule.onAllNodesWithTag("slides.rail.slide.2").fetchSemanticsNodes().isNotEmpty() }
            org.junit.Assert.assertSame("configChanges: no recreation", before, rule.activity)
            rule.onNodeWithTag("slides.rail.slide.2").assertIsSelected()
        } finally {
            rule.activity.requestedOrientation = android.content.pm.ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
        }
        deleteFromMore()
    }

    private fun endShow() {
        settle()
        rule.runOnUiThread { model.show("end") }
        rule.waitUntil(20_000) { !model.presenting && !model.busy }
    }

    /** Spec §10: a phone in portrait plays from ⋯ (Play from Current Slide, Play from Start). */
    @Test fun aPhonePlaysFromMore() {
        openNew()
        rule.onNodeWithTag("slides.editor.more").performClick()
        rule.onNodeWithTag("slides.editor.play").performClick()
        rule.waitUntil(20_000) { model.presenting }
        endShow()
        rule.onNodeWithTag("slides.editor.more").performClick()
        rule.onNodeWithTag("slides.editor.play.start").performClick()
        rule.waitUntil(20_000) { model.presenting }
        endShow()
        deleteFromMore()
    }

    /** Spec §3.1 (from 480 dp wide): a tap on Play presents from the current slide at once; the long-press menu has Play from Start. */
    @Test fun playTapPlaysDirectlyAndLongPressOffersTheMenu() {
        window("2560x1600", 320)
        openNew()
        rule.onNodeWithTag("slides.editor.play").performClick()
        rule.waitUntil(20_000) { model.presenting }
        rule.onAllNodesWithTag("slides.editor.play.current").assertCountEquals(0)
        endShow()
        rule.onNodeWithTag("slides.editor.play").performTouchInput { longClick() }
        rule.onNodeWithTag("slides.editor.play.start").assertExists()
        rule.onNodeWithTag("slides.editor.play.current").assertExists()
        rule.onNodeWithTag("slides.editor.play.start").performClick()
        rule.waitUntil(20_000) { model.presenting }
        endShow()
        deleteFromMore()
    }

    /** F4: a failed command shows a red "Not saved" until the next successful one. */
    @Test fun aFailedCommandShowsNotSavedUntilTheNextSucceeds() {
        openNew()
        rule.runOnUiThread { model.command("no.such.command") }
        rule.waitUntil(20_000) { model.saveFailed }
        rule.onNodeWithTag("slides.editor.title").assertTextContains("Not saved", substring = true)
        settle()
        rule.runOnUiThread { model.command("slide.new") }
        rule.waitUntil(20_000) { !model.saveFailed && !model.busy }
        rule.onNodeWithTag("slides.editor.title").assertTextContains("Saved", substring = true)
        deleteFromMore()
    }

    /** F2/F9: Info is titled with the deck's name and lists Slides, Modified and Size (no Name or Format row). */
    @Test fun presentationInfoListsThreeRowsUnderTheDeckName() {
        openNew()
        rule.onNodeWithTag("slides.editor.more").performClick()
        rule.onNodeWithTag("slides.editor.info").performClick()
        rule.onNodeWithTag("slides.editor.info.dialog").assertExists()
        listOf("Slides", "Modified", "Size").forEach { rule.onNode(hasText(it) and hasAnyAncestor(hasTestTag("slides.editor.info.dialog"))).assertExists() }
        rule.onAllNodes(hasText("Format") and hasAnyAncestor(hasTestTag("slides.editor.info.dialog"))).assertCountEquals(0)
        org.junit.Assert.assertTrue("the dialog is titled with the deck's name", rule.onAllNodesWithText("Untitled Presentation", substring = true).fetchSemanticsNodes().size >= 2)
        rule.onAllNodesWithText("Done").onLast().performClick()
        deleteFromMore()
    }

    /** F8: View replaces the menu's content in place (no detached popup) and has a back row. */
    @Test fun viewSwitchesTheMenuInPlace() {
        openNew()
        rule.onNodeWithTag("slides.editor.more").performClick()
        rule.onNodeWithTag("slides.editor.preferences").assertExists()
        rule.onNodeWithTag("slides.editor.view").performClick()
        rule.onNodeWithTag("slides.editor.view.back").assertExists()
        rule.onAllNodesWithTag("slides.editor.rename").assertCountEquals(0)
        rule.onNodeWithTag("slides.editor.view.back").performClick()
        rule.onNodeWithTag("slides.editor.rename").assertExists()
        rule.onNodeWithTag("slides.editor.delete").performClick()
        rule.onNodeWithTag("slides.delete.confirm").performClick()
    }

    /**
     * Final review I1: a phone (no ribbon) reaches the Review tools from ⋯: Show Comments, Check Spelling and Check
     * Accessibility each open the review dialog on their native query.
     */
    @Test fun aPhoneReachesTheReviewToolsFromMore() {
        openNew()
        org.junit.Assert.assertFalse("a phone: no ribbon", exists("slides.ribbon"))
        for ((tag, query) in listOf("showcomments" to "comment.list", "spelling" to "review.spelling", "accessibility" to "review.accessibility")) {
            rule.onNodeWithTag("slides.editor.more").performClick()
            rule.onNodeWithTag("slides.editor.$tag").performScrollTo().performClick()
            rule.waitUntil(10_000) { exists("slides.review") && model.reviewKind == query }
            rule.onNodeWithTag("slides.review.done").performClick()
            rule.waitUntil(5_000) { !exists("slides.review") }
        }
        deleteFromMore()
    }

    /** F13: Delete Slide is dimmed and inert on a one-slide deck. */
    @Test fun deleteSlideIsDisabledOnASingleSlideDeck() {
        openNew()
        rule.onNodeWithTag("slides.rail.slide.1").performTouchInput { longClick() }
        rule.onNodeWithTag("slides.rail.menu.delete").assertIsNotEnabled()
        rule.onNodeWithTag("slides.rail.menu.new").assertIsEnabled()
        rule.onNodeWithTag("slides.rail.menu.new").performClick()
        rule.waitUntil(10_000) { slideExists(2) }
        deleteFromMore()
    }

    /** F16: a long press then a drag past the next tile moves the slide. */
    @Test fun draggingATileReordersSlides() {
        openNew()
        menuOn(1, "new")
        rule.waitUntil(10_000) { slideExists(2) }
        settle()
        menuOn(1, "hide")
        rule.waitUntil(10_000) { hasDescription(1, "Hidden") }
        settle()
        val railSize = rule.onNodeWithTag("slides.rail").fetchSemanticsNode().size
        val horizontal = railSize.width > railSize.height
        rule.onNodeWithTag("slides.rail.slide.1").performTouchInput {
            val extent = if (horizontal) width else height
            down(center)
            advanceEventTime(viewConfiguration.longPressTimeoutMillis + 200)
            val step = extent * 1.1f
            moveBy(if (horizontal) androidx.compose.ui.geometry.Offset(step, 0f) else androidx.compose.ui.geometry.Offset(0f, step))
            up()
        }
        rule.waitUntil(10_000) { hasDescription(2, "Hidden") }
        deleteFromMore()
    }

    private fun window(size: String, density: Int) {
        com.usesenko.app.office.editor.shell("wm size $size")
        com.usesenko.app.office.editor.shell("wm density $density")
        rule.waitForIdle()
        Thread.sleep(1_500)
    }

    /** Sets the system font scale and lets the activity take in the configuration change. */
    private fun fontScale(scale: String) {
        com.usesenko.app.office.editor.shell("settings put system font_scale $scale")
        Thread.sleep(2_500)
        // Not the rule's waitForIdle: the restore runs after Delete has finished the activity.
        InstrumentationRegistry.getInstrumentation().waitForIdleSync()
    }

    @After fun restoreWindow() { com.usesenko.app.office.editor.resetWindow() }

    private fun exists(tag: String) = rule.onAllNodesWithTag(tag).fetchSemanticsNodes().isNotEmpty()

    /** Spec §7 (tablet): Insert › Text Box opens Shape; Home › Bold bolds; undoing the box on Shape goes Home. */
    @Test fun ribbonFormatsTextAndFollowsTheSelection() {
        window("2560x1600", 320)
        openNew()
        rule.waitUntil(10_000) { exists("slides.ribbon") }
        rule.onNodeWithTag("slides.ribbon.tab.insert").performClick()
        rule.onNodeWithTag("slides.ribbon.textbox").performClick()
        settle()
        rule.waitUntil(10_000) { exists("slides.ribbon.tab.shape") }
        rule.onNodeWithTag("slides.ribbon.tab.shape").assertIsSelected()
        rule.onNodeWithTag("slides.ribbon.tab.home").performClick()
        rule.onNodeWithTag("slides.ribbon.bold").performClick()
        settle()
        org.junit.Assert.assertTrue(model.selectionFormat.bold)
        rule.onNodeWithTag("slides.editor.undo").performClick(); settle()
        rule.onNodeWithTag("slides.ribbon.tab.shape").performClick()
        rule.onNodeWithTag("slides.editor.undo").performClick(); settle()
        rule.waitUntil(10_000) { !exists("slides.ribbon.tab.shape") }
        rule.onNodeWithTag("slides.ribbon.tab.home").assertIsSelected()
        deleteFromMore()
    }

    /** Spec §7: insert a shape from the gallery (tablet ribbon popup). */
    @Test fun ribbonInsertsAShapeFromTheGallery() {
        window("2560x1600", 320)
        openNew()
        rule.onNodeWithTag("slides.ribbon.tab.insert").performClick()
        rule.onNodeWithTag("slides.ribbon.shape").performClick()
        rule.waitUntil(10_000) { exists("slides.ribbon.shape.rect") }
        rule.onNodeWithTag("slides.ribbon.shape.rect").performClick()
        settle()
        rule.waitUntil(10_000) { exists("slides.ribbon.tab.shape") }
        deleteFromMore()
    }

    /** Spec §7 (phone): + › Text Box, Aa on Text, Bold bolds; + › Shapes › Rectangle selects a shape. */
    @Test fun aaSheetAndInsertGridOnAPhone() {
        openNew()
        rule.onNodeWithTag("slides.editor.insert").performClick()
        rule.onNodeWithTag("slides.insert.textbox").performClick()
        settle()
        rule.waitUntil(10_000) { !exists("slides.insert") }
        rule.onNodeWithTag("slides.editor.format").performClick()
        rule.waitUntil(10_000) { exists("slides.format.sheet") }
        rule.onNodeWithTag(SlidesFormatTab.TEXT.testTag).assertIsSelected()
        rule.onNodeWithTag("slides.format.bold").performClick()
        settle()
        org.junit.Assert.assertTrue(model.selectionFormat.bold)
        rule.onNodeWithTag("slides.format.close").performClick()
        rule.onNodeWithTag("slides.editor.insert").performClick()
        rule.onNodeWithTag("slides.insert.shape").performClick()
        rule.waitUntil(10_000) { exists("slides.insert.shape.rect") }
        rule.onNodeWithTag("slides.insert.shape.rect").performClick()
        settle()
        org.junit.Assert.assertEquals(com.usesenko.app.decks.office.SlideSelectionFormat.Kind.SHAPE, model.selectionFormat.kind)
        deleteFromMore()
    }

    /** Review Focus 2: Aa open in portrait, rotate: the side panel shows the same tab; back to portrait: the sheet. */
    @Test fun rotatingWithAaOpenKeepsTheTab() {
        openNew()
        rule.onNodeWithTag("slides.editor.insert").performClick()
        rule.onNodeWithTag("slides.insert.textbox").performClick(); settle()
        rule.onNodeWithTag("slides.editor.format").performClick()
        rule.waitUntil(10_000) { exists("slides.format.sheet") }
        rule.onNodeWithTag(SlidesFormatTab.SHAPE.testTag).performClick()
        try {
            rule.activity.requestedOrientation = android.content.pm.ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE
            rule.waitUntil(10_000) { exists("slides.format.panel") }
            rule.onNodeWithTag(SlidesFormatTab.SHAPE.testTag).assertIsSelected()
            org.junit.Assert.assertFalse(exists("slides.format.sheet"))
            rule.activity.requestedOrientation = android.content.pm.ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
            rule.waitUntil(10_000) { exists("slides.format.sheet") }
            rule.onNodeWithTag(SlidesFormatTab.SHAPE.testTag).assertIsSelected()
            org.junit.Assert.assertFalse(exists("slides.format.panel"))
            rule.onNodeWithTag("slides.format.close").performClick()
            rule.waitUntil(10_000) { !exists("slides.format.sheet") }
        } finally {
            rule.activity.requestedOrientation = android.content.pm.ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
        }
        deleteFromMore()
    }

    /** Spec §6: usable at font scale 1.3 (tablet ribbon: Home's first tools and More; phone: Aa's Text controls). */
    @Test fun largeTextKeepsTheRibbonAndSheetUsable() {
        val scale = com.usesenko.app.office.editor.shell("settings get system font_scale").trim().ifEmpty { "1.0" }
        try {
            fontScale("1.3")
            window("2560x1600", 320)
            openNew()
            listOf("slides.ribbon.font", "slides.ribbon.size", "slides.ribbon.bold", "slides.ribbon.more").forEach { rule.onNodeWithTag(it).assertIsDisplayed() }
            // Deleting from ⋯ would finish the activity: close the deck in place (cleanUp deletes it) and reopen on a phone.
            closeOpenDeck()
            com.usesenko.app.office.editor.resetWindow()
            rule.waitForIdle()
            Thread.sleep(1_500)
            openNew()
            rule.onNodeWithTag("slides.editor.insert").performClick()
            rule.onNodeWithTag("slides.insert.textbox").performClick(); settle()
            rule.onNodeWithTag("slides.editor.format").performClick()
            listOf("slides.format.font", "slides.format.bold", "slides.format.color", "slides.format.alignleft", "slides.format.moretools").forEach {
                rule.onNodeWithTag(it).performScrollTo().assertIsDisplayed()
            }
            rule.onNodeWithTag("slides.format.close").performClick()
            // The canvas control stays usable at large text (spec §6), and the fitted slide isn't under it.
            rule.waitUntil(10_000) { !exists("slides.format.sheet") }
            rule.onNodeWithTag("slides.canvas.tool.zoom").assertIsDisplayed().assertHeightIsAtLeast(48.dp)
            val tools = rule.onNodeWithTag("slides.canvas.tools").fetchSemanticsNode().boundsInWindow
            org.junit.Assert.assertFalse(rule.onNodeWithTag("slides.canvas.slide").fetchSemanticsNode().boundsInWindow.overlaps(tools))
            closeOpenDeck()
        } finally {
            fontScale(scale)
        }
    }

    /**
     * Spec §10: at the largest font scale a phone's bar still fits, Ask Senko included, and ⋯ › Share opens its page. (Share
     * leads ⋯ on phones in portrait at every scale since Ask Senko took its place; Ask plan ruling 13.)
     */
    @Test fun theLargestFontScaleMovesShareIntoMore() {
        val scale = com.usesenko.app.office.editor.shell("settings get system font_scale").trim().ifEmpty { "1.0" }
        try {
            fontScale("2.0")
            openNew()
            listOf("slides.editor.done", "slides.editor.undo", "slides.editor.insert", "slides.editor.format", "slides.ask", "slides.editor.more")
                .forEach { rule.onNodeWithTag(it).assertIsDisplayed() }
            rule.onAllNodesWithTag("slides.editor.share").assertCountEquals(0)
            rule.onNodeWithTag("slides.editor.more").performClick()
            rule.onNodeWithTag("slides.editor.share").performClick()
            rule.onNodeWithTag("slides.editor.share.pdf").assertExists()
            rule.onNodeWithTag("slides.editor.share.up").performClick()
            rule.onNodeWithTag("slides.editor.rename").assertExists()
            // The deck is deleted by cleanUp: deleting it here would finish the activity before the scale is restored.
            closeOpenDeck()
        } finally {
            fontScale(scale)
        }
    }

    /** Spec §4.4: ⋯ › More Tools… → search → a typed form. */
    @Test fun moreToolsOpensATypedForm() {
        openNew()
        rule.onNodeWithTag("slides.editor.more").performClick()
        rule.onNodeWithTag("slides.editor.moretools").performClick()
        rule.onNodeWithTag("slides.moretools.search").performTextInput("Slide Size")
        // The search field holds the words too: the row is the match that is not a text field.
        rule.onAllNodes(hasText("Slide Size") and !hasSetTextAction())[0].performClick()
        rule.waitUntil(10_000) { exists("slides.form.apply") }
        rule.onNodeWithTag("slides.form.cancel").performClick()
        rule.onNodeWithTag("slides.moretools.done").performClick()
        deleteFromMore()
    }

    /**
     * One presentation at a time (SlidesRouterHost): + › More Tools and + › Chart reach the screen's router only once
     * the grid has gone, so More Tools and the chart form never show over it.
     */
    @Test fun theInsertGridHandsMoreToolsAndFormsOn() {
        openNew()
        rule.onNodeWithTag("slides.editor.insert").performClick()
        rule.waitUntil(10_000) { exists("slides.insert.moretools") }
        rule.onNodeWithTag("slides.insert.moretools").performClick()
        rule.waitUntil(10_000) { exists("slides.moretools") }
        org.junit.Assert.assertFalse("More Tools opened over the + grid", exists("slides.insert"))
        rule.onNodeWithTag("slides.moretools.done").performClick()
        rule.waitUntil(10_000) { !exists("slides.moretools") }
        rule.onNodeWithTag("slides.editor.insert").performClick()
        rule.waitUntil(10_000) { exists("slides.insert.chart") }
        rule.onNodeWithTag("slides.insert.chart").performClick()
        rule.waitUntil(10_000) { exists("slides.form") }
        org.junit.Assert.assertFalse("the chart form opened over the + grid", exists("slides.insert"))
        rule.onNodeWithTag("slides.form.cancel").performClick()
        rule.waitUntil(10_000) { !exists("slides.form") }
        deleteFromMore()
    }

    /** Aa › Edit Text on a phone: the sheet closes first, then the text editor opens (one presentation at a time). */
    @Test fun editTextFromTheAaSheetClosesItFirst() {
        openNew()
        rule.onNodeWithTag("slides.editor.insert").performClick()
        rule.onNodeWithTag("slides.insert.textbox").performClick(); settle()
        rule.onNodeWithTag("slides.editor.format").performClick()
        rule.waitUntil(10_000) { exists("slides.format.sheet") }
        rule.onNodeWithTag("slides.format.edittext").performScrollTo().performClick()
        rule.waitUntil(20_000) { model.textEditing && !model.busy }
        org.junit.Assert.assertFalse("the Aa sheet stayed under the text editor", exists("slides.format.sheet"))
        rule.runOnUiThread { model.textEditing = false }
        rule.waitForIdle()
        org.junit.Assert.assertFalse(exists("slides.format.sheet"))
        deleteFromMore()
    }

    /** Phone landscape: Aa is the side panel, which stays beside the canvas while Edit Text runs (iOS: the 320 panel stays). */
    @Test fun editTextFromTheSidePanelKeepsThePanel() {
        openNew()
        rule.onNodeWithTag("slides.editor.insert").performClick()
        rule.onNodeWithTag("slides.insert.textbox").performClick(); settle()
        try {
            rule.activity.requestedOrientation = android.content.pm.ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE
            rule.waitUntil(10_000) { rule.activity.resources.configuration.orientation == android.content.res.Configuration.ORIENTATION_LANDSCAPE }
            rule.waitForIdle()
            rule.onNodeWithTag("slides.editor.format").performClick()
            rule.waitUntil(10_000) { exists("slides.format.panel") }
            rule.onNodeWithTag("slides.format.edittext").performScrollTo().performClick()
            rule.waitUntil(20_000) { model.textEditing && !model.busy }
            org.junit.Assert.assertTrue(exists("slides.format.panel"))
            rule.runOnUiThread { model.textEditing = false }
            rule.waitForIdle()
            rule.onNodeWithTag("slides.format.close").performClick()
            rule.waitUntil(10_000) { !exists("slides.format.panel") }
            rule.activity.requestedOrientation = android.content.pm.ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
            rule.waitUntil(10_000) { rule.activity.resources.configuration.orientation == android.content.res.Configuration.ORIENTATION_PORTRAIT }
        } finally {
            rule.activity.requestedOrientation = android.content.pm.ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
        }
        deleteFromMore()
    }

    /**
     * Review Focus 2, narrow → wide → narrow with Aa open: the sheet closes and the ribbon opens on Aa's tab (Shape);
     * back on the phone, Aa opens on the ribbon's tab (Home → Text).
     */
    @Test fun goingWideWithAaOpenHandsItsTabToTheRibbon() {
        openNew()
        rule.onNodeWithTag("slides.editor.insert").performClick()
        rule.onNodeWithTag("slides.insert.textbox").performClick(); settle()
        rule.waitUntil(10_000) { !exists("slides.insert") }
        rule.onNodeWithTag("slides.editor.format").performClick()
        rule.waitUntil(10_000) { exists("slides.format.sheet") }
        rule.onNodeWithTag(SlidesFormatTab.SHAPE.testTag).performClick()
        rule.onNodeWithTag(SlidesFormatTab.SHAPE.testTag).assertIsSelected()
        window("2560x1600", 320)
        rule.waitUntil(10_000) { exists("slides.ribbon") }
        rule.waitUntil(10_000) { !exists("slides.format.sheet") }
        org.junit.Assert.assertFalse(exists("slides.format.panel"))
        org.junit.Assert.assertFalse(exists("slides.insert"))
        rule.onNodeWithTag("slides.ribbon.tab.shape").assertIsSelected()
        rule.onNodeWithTag("slides.ribbon.tab.home").performClick()
        rule.onNodeWithTag("slides.ribbon.tab.home").assertIsSelected()
        com.usesenko.app.office.editor.resetWindow()
        rule.waitForIdle()
        Thread.sleep(1_500)
        rule.waitUntil(10_000) { !exists("slides.ribbon") }
        org.junit.Assert.assertFalse("Aa came back by itself", exists("slides.format.sheet"))
        rule.onNodeWithTag("slides.editor.format").performClick()
        rule.waitUntil(10_000) { exists("slides.format.sheet") }
        rule.onNodeWithTag(SlidesFormatTab.TEXT.testTag).assertIsSelected()
        rule.onNodeWithTag("slides.format.close").performClick()
        rule.waitUntil(10_000) { !exists("slides.format.sheet") }
        deleteFromMore()
    }

    /** Review m10: Aa › Table › Edit Cells on a phone: the sheet closes first, then the table editor opens. */
    @Test fun editCellsFromTheAaSheetClosesItFirst() {
        openNew()
        rule.runOnUiThread { model.command("insert.table", org.json.JSONObject().put("rows", 3).put("cols", 3)) }
        settle()
        if (model.selectionFormat.kind != com.usesenko.app.decks.office.SlideSelectionFormat.Kind.TABLE) {
            val shapes = model.state.optJSONObject("slide")?.optJSONArray("shapes").objects()
            val table = shapes.first { it.optString("kind") == "table" }.optLong("id")
            rule.runOnUiThread { model.command("edit.select", org.json.JSONObject().put("ids", org.json.JSONArray().put(table))) }
            settle()
        }
        rule.waitUntil(10_000) { model.selectionFormat.kind == com.usesenko.app.decks.office.SlideSelectionFormat.Kind.TABLE }
        rule.onNodeWithTag("slides.editor.format").performClick()
        rule.waitUntil(10_000) { exists("slides.format.sheet") }
        rule.onNodeWithTag(SlidesFormatTab.TABLE.testTag).performClick()
        rule.onNodeWithTag(SlidesFormatTab.TABLE.testTag).assertIsSelected()
        rule.onNodeWithTag("slides.format.editcells").performScrollTo().performClick()
        rule.waitUntil(20_000) { model.tableEditing && !model.busy }
        org.junit.Assert.assertFalse("the Aa sheet stayed under the table editor", exists("slides.format.sheet"))
        rule.runOnUiThread { model.tableEditing = false }
        rule.waitForIdle()
        org.junit.Assert.assertFalse(exists("slides.format.sheet"))
        deleteFromMore()
    }

    /**
     * Review m8, measured: at 360 dp wide in German, every control of the phone bar lies whole inside the window, in
     * order and without overlap, from font scale 1.0 to 2.0; Share is in ⋯ with Play (Ask plan ruling 13, as iOS).
     */
    @Test fun thePhoneBarFits360dpInGerman() {
        val scale = com.usesenko.app.office.editor.shell("settings get system font_scale").trim().ifEmpty { "1.0" }
        val locales = rule.activity.getSystemService(android.app.LocaleManager::class.java)
        try {
            locales.applicationLocales = android.os.LocaleList.forLanguageTags("de")
            window("1080x2400", 480)
            openNew()
            val density = rule.activity.resources.displayMetrics.density
            for (step in listOf("1.0", "1.3", "1.45", "1.5", "2.0")) {
                fontScale(step)
                rule.waitForIdle()
                val width = rule.activity.window.decorView.width
                org.junit.Assert.assertEquals("the window is 360 dp", 360f, width / density, 1f)
                org.junit.Assert.assertFalse("Share is in ⋯ at $step", exists("slides.editor.share"))
                val tags = listOf("slides.editor.done", "slides.editor.undo", "slides.editor.insert", "slides.editor.format", "slides.ask", "slides.editor.more")
                var previous = 0f
                val bounds = tags.map { tag -> tag to rule.onNodeWithTag(tag).fetchSemanticsNode().boundsInWindow }
                for ((tag, b) in bounds) {
                    org.junit.Assert.assertTrue("$tag at $step starts at ${b.left}, after the previous control (${previous})", b.left >= previous - 0.5f)
                    org.junit.Assert.assertTrue("$tag at $step ends at ${b.right}, past the window ($width)", b.right <= width + 0.5f)
                    // Never squeezed: a SenkoIconButton reports its 48 dp target (an M3 IconButton reported its 40 dp face), Done more.
                    org.junit.Assert.assertTrue("$tag at $step is ${b.width / density} dp wide", b.width >= 40 * density - 0.5f)
                    previous = b.right
                }
                // The five icon buttons (Undo, +, Aa, Ask, ⋯) each take exactly their 48 dp touch box, one after the other.
                val icons = bounds.drop(1)
                for ((index, pair) in icons.withIndex()) {
                    val (tag, b) = pair
                    org.junit.Assert.assertEquals("$tag at $step is 48 dp wide", 48f, b.width / density, 0.5f)
                    if (index > 0) org.junit.Assert.assertEquals("$tag at $step starts where ${icons[index - 1].first} ends",
                        icons[index - 1].second.right / density, b.left / density, 0.5f)
                }
                // The bar's spare width: what the window leaves after the controls (gaps and the trailing space), counting each
                // icon button's 40 dp visual face (an M3 IconButton reported its face; a SenkoIconButton reports its 48 dp box).
                val face = 40 * density
                val spare = (width - bounds.first().second.width - icons.size * face - bounds.first().second.left) / density
                // The spare German at 360 dp had when measured with Ask Senko in the bar and Share in ⋯ (Task 11 fix round 1: 91.3,
                // 77.7, 71.0, 67.7, 56.7 dp), less a 6 dp margin: a control that grows is caught before it squeezes the others.
                // Each control lays out 48 dp, which is why Share left the bar for Ask (Ask plan ruling 13, as iOS).
                val floor = mapOf("1.0" to 85f, "1.3" to 71f, "1.45" to 65f, "1.5" to 61f, "2.0" to 50f).getValue(step)
                org.junit.Assert.assertTrue("the bar keeps $floor dp to spare at $step: $spare dp", spare >= floor)
                android.util.Log.i("SlidesBarFit", "font $step: " + bounds.joinToString { (tag, b) -> "${tag.substringAfterLast('.')} ${b.left / density}..${b.right / density}" })
                android.util.Log.i("SlidesBarFit", "font $step: Done ${bounds.first().second.width / density} dp, spare $spare dp")
            }
            closeOpenDeck()
        } finally {
            locales.applicationLocales = android.os.LocaleList.getEmptyLocaleList()
            fontScale(scale)
        }
    }

    /**
     * Task 11 fix round 1 (iOS testThePhoneLandscapeTopBarFitsAtLargeText): a phone in landscape (800 × 360 dp) in German at
     * font scale 2.0 keeps every control of the bar, Ask Senko, Play and Share included, whole inside the window, in order,
     * without overlap, each with its 48 dp touch target.
     */
    @Test fun thePhoneLandscapeBarFitsAtTheLargestFontScale() {
        val scale = com.usesenko.app.office.editor.shell("settings get system font_scale").trim().ifEmpty { "1.0" }
        val locales = rule.activity.getSystemService(android.app.LocaleManager::class.java)
        try {
            locales.applicationLocales = android.os.LocaleList.forLanguageTags("de")
            window("2400x1080", 480)
            openNew()
            fontScale("2.0")
            rule.waitForIdle()
            val density = rule.activity.resources.displayMetrics.density
            val width = rule.activity.window.decorView.width
            org.junit.Assert.assertTrue("a landscape phone: ${width / density} dp", width / density in 700f..900f)
            val tags = listOf("slides.editor.done", "slides.editor.undo", "slides.editor.redo", "slides.editor.insert", "slides.editor.format",
                "slides.ask", "slides.editor.play", "slides.editor.share", "slides.editor.more").filter { exists(it) }
            for (tag in listOf("slides.editor.done", "slides.ask", "slides.editor.play", "slides.editor.share", "slides.editor.more")) {
                org.junit.Assert.assertTrue("$tag is in the landscape bar", tag in tags)
            }
            var previous = 0f
            for (tag in tags) {
                val node = rule.onNodeWithTag(tag).fetchSemanticsNode()
                val b = node.boundsInWindow
                val touch = node.touchBoundsInRoot
                org.junit.Assert.assertTrue("$tag starts at ${b.left}, after the previous control's touch area ($previous)", touch.left >= previous - 0.5f)
                org.junit.Assert.assertTrue("$tag ends at ${b.right}, past the window ($width)", touch.right <= width + 0.5f)
                org.junit.Assert.assertTrue("$tag's touch target is ${touch.width / density} × ${touch.height / density} dp",
                    touch.width >= 48 * density - 0.5f && touch.height >= 48 * density - 0.5f)
                previous = touch.right
            }
            closeOpenDeck()
        } finally {
            locales.applicationLocales = android.os.LocaleList.getEmptyLocaleList()
            fontScale(scale)
        }
    }

    /** A hardware key through the window, as a keyboard sends it: [meta] held, [repeat] > 0 for a held key's repeats. */
    private fun key(code: Int, meta: Int = 0, repeat: Int = 0) {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val now = android.os.SystemClock.uptimeMillis()
        val modifier = when {
            meta and KeyEvent.META_CTRL_ON != 0 -> KeyEvent.KEYCODE_CTRL_LEFT
            meta and KeyEvent.META_SHIFT_ON != 0 -> KeyEvent.KEYCODE_SHIFT_LEFT
            else -> null
        }
        modifier?.let { instrumentation.sendKeySync(KeyEvent(now, now, KeyEvent.ACTION_DOWN, it, 0, meta)) }
        instrumentation.sendKeySync(KeyEvent(now, now, KeyEvent.ACTION_DOWN, code, repeat, meta))
        instrumentation.sendKeySync(KeyEvent(now, now + 30, KeyEvent.ACTION_UP, code, 0, meta))
        modifier?.let { instrumentation.sendKeySync(KeyEvent(now, now + 40, KeyEvent.ACTION_UP, it, 0, 0)) }
        rule.waitForIdle()
        Thread.sleep(300)
        settle()
    }

    private fun ctrl(code: Int, shift: Boolean = false) =
        key(code, KeyEvent.META_CTRL_ON or KeyEvent.META_CTRL_LEFT_ON or (if (shift) KeyEvent.META_SHIFT_ON or KeyEvent.META_SHIFT_LEFT_ON else 0))

    private fun shapes() = model.state.optJSONObject("slide")?.optJSONArray("shapes")?.let { a -> List(a.length()) { a.getJSONObject(it) } } ?: emptyList()
    private fun selectedBox(): List<Double> {
        val id = com.usesenko.app.decks.office.SlideContextMenu.selected(model.state).firstOrNull() ?: return emptyList()
        val box = shapes().firstOrNull { it.optLong("id") == id }?.optJSONArray("box") ?: return emptyList()
        return List(box.length()) { box.getDouble(it) }
    }
    private fun insertTextBox() {
        rule.onNodeWithTag("slides.editor.insert").performClick()
        rule.onNodeWithTag("slides.insert.textbox").performClick(); settle()
        rule.waitUntil(10_000) { model.selectionFormat.context != null && !exists("slides.insert") }
    }

    /** Spec §5.3: arrows nudge 1 pt, Shift+arrows 10, a held arrow repeats; Ctrl+D duplicates, Delete deletes, Ctrl+Enter adds a slide. */
    @Test fun theSlideShortcutsRunTheirCommands() {
        openNew()
        insertTextBox()
        val start = selectedBox()
        org.junit.Assert.assertEquals(4, start.size)
        key(KeyEvent.KEYCODE_DPAD_RIGHT)
        rule.waitUntil(10_000) { selectedBox().firstOrNull() == start[0] + 1 }
        key(KeyEvent.KEYCODE_DPAD_RIGHT, repeat = 1)
        rule.waitUntil(10_000) { selectedBox().firstOrNull() == start[0] + 2 }
        key(KeyEvent.KEYCODE_DPAD_DOWN, KeyEvent.META_SHIFT_ON or KeyEvent.META_SHIFT_LEFT_ON)
        rule.waitUntil(10_000) { selectedBox().getOrNull(1) == start[1] + 10 }
        val count = shapes().size
        ctrl(KeyEvent.KEYCODE_D)
        rule.waitUntil(10_000) { shapes().size == count + 1 }
        key(KeyEvent.KEYCODE_FORWARD_DEL)
        rule.waitUntil(10_000) { shapes().size == count }
        ctrl(KeyEvent.KEYCODE_ENTER)
        rule.waitUntil(10_000) { slideExists(2) }
        deleteFromMore()
    }

    /** A held Ctrl+B runs once: the repeat is taken but does nothing. */
    @Test fun aHeldCtrlBBoldsOnce() {
        openNew()
        insertTextBox()
        ctrl(KeyEvent.KEYCODE_B)
        rule.waitUntil(10_000) { model.selectionFormat.bold }
        key(KeyEvent.KEYCODE_B, KeyEvent.META_CTRL_ON or KeyEvent.META_CTRL_LEFT_ON, repeat = 1)
        org.junit.Assert.assertTrue("the repeat didn't toggle Bold back", model.selectionFormat.bold)
        deleteFromMore()
    }

    /** Ruling 21 (Docs' rule): a held Ctrl+Z repeats; the repeat is never dropped as a second delivery. */
    @Test fun aHeldCtrlZRepeats() {
        openNew()
        insertTextBox()
        insertTextBox()
        val count = shapes().size
        ctrl(KeyEvent.KEYCODE_Z)
        rule.waitUntil(10_000) { shapes().size == count - 1 }
        key(KeyEvent.KEYCODE_Z, KeyEvent.META_CTRL_ON or KeyEvent.META_CTRL_LEFT_ON, repeat = 1)
        rule.waitUntil(10_000) { shapes().size == count - 2 }
        deleteFromMore()
    }

    /** Ruling 22: while a task runs a key the editor would take is taken and does nothing; one it wouldn't take stays the system's. */
    @Test fun aBusyModelSwallowsTheKeysItWouldTake() {
        openNew()
        insertTextBox()
        val start = selectedBox()
        val focused = { rule.onAllNodes(isFocused()).fetchSemanticsNodes().size }
        org.junit.Assert.assertEquals("the editor root has the keys (no control is focused)", 0, focused())
        // Through the window, as a keyboard sends it: mid-task the arrows neither nudge nor move the focus to a control
        // (review M5). This end-to-end half can't tell taken from passed: an arrow the focused editor root passes doesn't
        // move Compose's focus either (measured with Swallow forced to Pass), so the direct handle calls below pin the rule.
        whileBusy {
            val instrumentation = InstrumentationRegistry.getInstrumentation()
            val now = android.os.SystemClock.uptimeMillis()
            repeat(3) {
                instrumentation.sendKeySync(KeyEvent(now, now, KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_DPAD_RIGHT, 0, 0))
                instrumentation.sendKeySync(KeyEvent(now, now + 30, KeyEvent.ACTION_UP, KeyEvent.KEYCODE_DPAD_RIGHT, 0, 0))
            }
            rule.waitForIdle()
            org.junit.Assert.assertEquals("the arrows mid-task moved the focus", 0, focused())
        }
        settle()
        org.junit.Assert.assertEquals("the arrows mid-task nudged", start, selectedBox())
        val right = KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_DPAD_RIGHT)
        val undo = KeyEvent(0, 0, KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_Z, 0, KeyEvent.META_CTRL_ON or KeyEvent.META_CTRL_LEFT_ON)
        whileBusy {
            rule.runOnUiThread {
                org.junit.Assert.assertTrue("an arrow that would nudge is taken mid-task", com.usesenko.app.decks.office.SlideKeys.handle(right, model))
                org.junit.Assert.assertTrue("…and Ctrl+Z", com.usesenko.app.decks.office.SlideKeys.handle(undo, model))
            }
        }
        settle()
        org.junit.Assert.assertEquals("nothing ran while busy", start, selectedBox())
        rule.runOnUiThread { model.command("edit.deselect") }
        settle()
        whileBusy {
            rule.runOnUiThread {
                org.junit.Assert.assertFalse("an arrow with nothing selected isn't taken, busy or not", com.usesenko.app.decks.office.SlideKeys.handle(right, model))
            }
        }
        deleteFromMore()
    }

    /** Runs [block] with the model marked busy, and always frees it after (a failed assertion must not wedge later tests). */
    private fun whileBusy(block: () -> Unit) {
        rule.runOnUiThread { model.busy = true }
        try { block() } finally { rule.runOnUiThread { model.busy = false } }
    }

    /** Ruling 5 (pre-flight D13): with a control focused the arrows move the focus, not the box; on the editor root they nudge. */
    @Test fun arrowsMoveTheFocusWhileAControlHasIt() {
        openNew()
        insertTextBox()
        val start = selectedBox()
        rule.onNodeWithTag("slides.editor.more").requestFocus()
        key(KeyEvent.KEYCODE_DPAD_RIGHT)
        org.junit.Assert.assertEquals("the arrow moved the focus, not the box", start, selectedBox())
        val right = KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_DPAD_RIGHT)
        rule.runOnUiThread {
            org.junit.Assert.assertFalse(com.usesenko.app.decks.office.SlideKeys.handle(right, model, ownsFocus = false))
            org.junit.Assert.assertTrue(com.usesenko.app.decks.office.SlideKeys.handle(right, model, ownsFocus = true))
        }
        rule.waitUntil(10_000) { selectedBox().firstOrNull() == start[0] + 1 }
        deleteFromMore()
    }

    /** Meta+/ lists the Slides shortcuts in five groups, every listed Android key once; Meta chords stay the system's (ruling 23). */
    @Test fun metaSlashListsTheSlidesShortcuts() {
        openNew()
        val groups = mutableListOf<android.view.KeyboardShortcutGroup>()
        rule.runOnUiThread { rule.activity.onProvideKeyboardShortcuts(groups, null, -1) }
        val slides = groups.takeLast(5)
        org.junit.Assert.assertEquals(listOf("Format", "Clipboard", "Edit", "Arrange", "Slides"), slides.map { it.label.toString() })
        val listed = com.usesenko.app.office.core.OfficeShortcuts.SLIDES.sumOf { s -> s.keys.count { !it.hidden && "android" in it.platforms } }
        org.junit.Assert.assertEquals(listed, slides.sumOf { it.items.size })
        org.junit.Assert.assertTrue(slides.flatMap { it.items }.any { it.label.toString() == "Nudge Left ×10" })
        // S2's root also took Meta+Z; S3 leaves every Meta chord to the system, as Docs and Sheets do (ruling 23).
        val metaZ = KeyEvent(0, 0, KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_Z, 0, KeyEvent.META_META_ON or KeyEvent.META_META_LEFT_ON)
        rule.runOnUiThread { org.junit.Assert.assertFalse("Meta+Z is the system's", com.usesenko.app.decks.office.SlideKeys.handle(metaZ, model)) }
    }

    /** S2 carry: typing in the speaker notes keeps Ctrl+Z there; a touch on the canvas gives the keys back to the deck. */
    @Test fun aTouchOnTheCanvasGivesTheKeysBackFromTheNotes() {
        openNew()
        insertTextBox()
        val count = shapes().size
        rule.runOnUiThread { model.showNotes = true }
        rule.onNodeWithTag("slides.notes").performTextInput("Hello")
        ctrl(KeyEvent.KEYCODE_Z)
        org.junit.Assert.assertEquals("Ctrl+Z in the notes field is the field's", count, shapes().size)
        rule.onNodeWithTag("slides.canvas.slide").performTouchInput { click(androidx.compose.ui.geometry.Offset(4f, 4f)) }
        settle()
        ctrl(KeyEvent.KEYCODE_Z)
        rule.waitUntil(10_000) { shapes().size == count - 1 }
        rule.onNodeWithTag("slides.notes").assertTextContains("Hello", substring = true)
        rule.runOnUiThread { model.showNotes = false }
        deleteFromMore()
    }

    /**
     * Ruling 14 (iOS: testATextInputBeingEditedKeepsItsKeys): while the notes field is being edited, Backspace and Delete edit
     * its text and never delete the selected box; the edit chords (Ctrl+B, Ctrl+D) and the slide keys (Ctrl+Enter, F5) are the
     * field's and the system's too.
     */
    @Test fun aTextInputBeingEditedKeepsItsKeys() {
        openNew()
        insertTextBox()
        val count = shapes().size
        val selected = com.usesenko.app.decks.office.SlideContextMenu.selected(model.state)
        org.junit.Assert.assertTrue("a box is selected", selected.isNotEmpty())
        rule.runOnUiThread { model.showNotes = true }
        // Typed on the hardware keyboard, as a person would: performTextInput bypasses the input method, which then drops
        // the first Backspace as having nothing to delete (measured on emulator-5590's LatinIME).
        rule.onNodeWithTag("slides.notes").performClick()
        // An empty field has nothing to delete (review M1). Compose's text field still takes these keys (measured: green with
        // the guard off), so the direct handle calls below are what pin the guard's rule for Backspace and Delete.
        key(KeyEvent.KEYCODE_DEL)
        key(KeyEvent.KEYCODE_FORWARD_DEL)
        org.junit.Assert.assertEquals("Backspace and Delete in the empty notes left the box alone", count, shapes().size)
        org.junit.Assert.assertEquals(selected, com.usesenko.app.decks.office.SlideContextMenu.selected(model.state))
        // The rule itself: with a box selected Delete is the deck's (swallowed here, busy, so nothing runs), unless typing.
        whileBusy {
            rule.runOnUiThread {
                val delete = KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_FORWARD_DEL)
                val backspace = KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_DEL)
                org.junit.Assert.assertTrue(com.usesenko.app.decks.office.SlideKeys.handle(delete, model, ownsFocus = false))
                org.junit.Assert.assertTrue(com.usesenko.app.decks.office.SlideKeys.handle(backspace, model, ownsFocus = false))
                org.junit.Assert.assertFalse(com.usesenko.app.decks.office.SlideKeys.handle(delete, model, ownsFocus = false, typing = true))
                org.junit.Assert.assertFalse(com.usesenko.app.decks.office.SlideKeys.handle(backspace, model, ownsFocus = false, typing = true))
            }
        }
        listOf(KeyEvent.KEYCODE_H, KeyEvent.KEYCODE_E, KeyEvent.KEYCODE_L, KeyEvent.KEYCODE_L, KeyEvent.KEYCODE_O).forEach { key(it) }
        rule.onNodeWithTag("slides.notes").assertTextContains("hello", substring = false)
        key(KeyEvent.KEYCODE_DEL)
        rule.onNodeWithTag("slides.notes").assertTextContains("hell", substring = false)
        org.junit.Assert.assertEquals("Backspace in the notes deleted text, not the box", count, shapes().size)
        org.junit.Assert.assertEquals("…and the box stays selected", selected, com.usesenko.app.decks.office.SlideContextMenu.selected(model.state))
        key(KeyEvent.KEYCODE_DPAD_LEFT)
        key(KeyEvent.KEYCODE_FORWARD_DEL)
        rule.onNodeWithTag("slides.notes").assertTextContains("hel", substring = false)
        org.junit.Assert.assertEquals("Delete in the notes deleted text, not the box", count, shapes().size)
        ctrl(KeyEvent.KEYCODE_B)
        org.junit.Assert.assertFalse("Ctrl+B while typing doesn't bold the box", model.selectionFormat.bold)
        ctrl(KeyEvent.KEYCODE_D)
        org.junit.Assert.assertEquals("Ctrl+D while typing doesn't duplicate the box", count, shapes().size)
        ctrl(KeyEvent.KEYCODE_ENTER)
        org.junit.Assert.assertFalse("Ctrl+Enter while typing adds no slide", slideExists(2))
        key(KeyEvent.KEYCODE_F5)
        org.junit.Assert.assertFalse("F5 while typing doesn't play", model.presenting)
        rule.runOnUiThread { model.showNotes = false }
        deleteFromMore()
    }

    /**
     * S1 regression guard with the strip and inspector gone: hardware keys still reach the editor after More Tools
     * opened and closed; Ctrl+B never undoes, and Ctrl+Z undoes exactly one step.
     */
    @Test fun ctrlZUndoesOnceAndCtrlBNeverUndoes() {
        openNew()
        menuOn(1, "new")
        rule.waitUntil(10_000) { slideExists(2) }
        settle()
        rule.onNodeWithTag("slides.editor.insert").performClick()
        rule.onNodeWithTag("slides.insert.textbox").performClick(); settle()
        rule.waitUntil(10_000) { model.selectionFormat.context != null && !exists("slides.insert") }
        rule.onNodeWithTag("slides.editor.more").performClick()
        rule.onNodeWithTag("slides.editor.moretools").performClick()
        rule.waitUntil(10_000) { exists("slides.moretools") }
        rule.onNodeWithTag("slides.moretools.done").performClick()
        rule.waitUntil(10_000) { !exists("slides.moretools") }
        ctrl(KeyEvent.KEYCODE_B)
        // Ctrl+B reached the editor and bolded the selected box (Bold is enabled on it, as the ribbon test shows); it undid nothing.
        rule.waitUntil(10_000) { model.selectionFormat.bold }
        org.junit.Assert.assertNotNull("Ctrl+B took the text box back", model.selectionFormat.context)
        org.junit.Assert.assertTrue(slideExists(2))
        // One Ctrl+Z takes the bold back and nothing more: the box and the new slide stay.
        ctrl(KeyEvent.KEYCODE_Z)
        rule.waitUntil(10_000) { !model.selectionFormat.bold }
        org.junit.Assert.assertNotNull("one Ctrl+Z undid the text box too", model.selectionFormat.context)
        org.junit.Assert.assertTrue("one Ctrl+Z undid the new slide too", slideExists(2))
        // A second Ctrl+Z takes the box back (each press is one step).
        ctrl(KeyEvent.KEYCODE_Z)
        rule.waitUntil(10_000) { model.selectionFormat.context == null }
        org.junit.Assert.assertTrue("the second Ctrl+Z undid the new slide too", slideExists(2))
        deleteFromMore()
    }

    /** The selected box's centre in the slide node's pixels. */
    private fun selectedCentre(): androidx.compose.ui.geometry.Offset {
        val box = selectedBox()
        val node = rule.onNodeWithTag("slides.canvas.slide").fetchSemanticsNode()
        val slideWidth = model.state.optJSONObject("document")?.optJSONArray("slideSize")?.optDouble(0, 960.0) ?: 960.0
        val scale = node.size.width / slideWidth
        return androidx.compose.ui.geometry.Offset(((box[0] + box[2] / 2) * scale).toFloat(), ((box[1] + box[3] / 2) * scale).toFloat())
    }

    /** Spec §5.2: a long press on an object opens its menu; Duplicate adds a copy. */
    @Test fun aLongPressOpensTheObjectMenu() {
        openNew()
        insertTextBox()
        val count = shapes().size
        rule.onNodeWithTag("slides.canvas.slide").performTouchInput { longClick(selectedCentre()) }
        rule.waitUntil(10_000) { exists("slides.menu.duplicate") }
        org.junit.Assert.assertTrue("a text box offers Edit Text", exists("slides.menu.edittext"))
        // Ask Senko ends every menu (Ask plan ruling 15).
        org.junit.Assert.assertTrue("the menu ends with Ask Senko", exists("slides.menu.asksenko"))
        rule.onNodeWithTag("slides.menu.duplicate").performClick()
        rule.waitUntil(10_000) { shapes().size == count + 1 }
        deleteFromMore()
    }

    /** A right-click on empty slide area offers Paste and Ask Senko only, and draws nothing. */
    @Test fun aRightClickOnEmptyAreaOffersPaste() {
        openNew()
        val count = shapes().size
        rule.onNodeWithTag("slides.canvas.slide").performMouseInput { rightClick(androidx.compose.ui.geometry.Offset(4f, 4f)) }
        rule.waitUntil(10_000) { exists("slides.menu.paste") }
        org.junit.Assert.assertFalse(exists("slides.menu.cut"))
        org.junit.Assert.assertTrue("empty area offers Paste and Ask Senko", exists("slides.menu.asksenko"))
        rule.onNodeWithTag("slides.canvas.slide").performTouchInput { click(androidx.compose.ui.geometry.Offset(6f, 6f)) }
        rule.waitUntil(5_000) { !exists("slides.menu") }
        org.junit.Assert.assertEquals(count, shapes().size)
        deleteFromMore()
    }

    /**
     * Arrange ▸ opens beside the menu, and Back returns to the menu (spec "Arrange ▸"; pre-flight D15); Send to Back puts the
     * box first in drawing order; Alt Text opens its form.
     */
    @Test fun arrangeAndAltTextFromTheMenu() {
        openNew()
        insertTextBox()
        val id = SlideContextMenu.selected(model.state).single()
        rule.onNodeWithTag("slides.canvas.slide").performMouseInput { rightClick(selectedCentre()) }
        rule.waitUntil(10_000) { exists("slides.menu.arrange") }
        val arrangeState = { rule.onNodeWithTag("slides.menu.arrange").fetchSemanticsNode().config.getOrElseNullable(androidx.compose.ui.semantics.SemanticsProperties.StateDescription) { null } }
        org.junit.Assert.assertEquals("TalkBack hears Arrange ▸ collapsed", "Collapsed", arrangeState())
        rule.onNodeWithTag("slides.menu.arrange").performClick()
        rule.waitUntil(5_000) { exists("slides.menu.back") }
        org.junit.Assert.assertTrue("the menu stays under Arrange ▸", exists("slides.menu.cut"))
        org.junit.Assert.assertEquals("…and expanded", "Expanded", arrangeState())
        // Beside the row (its measured width) where the screen has room; each popup is its own window, so on screen.
        val row = rule.onNodeWithTag("slides.menu.arrange").fetchSemanticsNode().let { it.positionOnScreen.x to it.positionOnScreen.x + it.size.width }
        val back = rule.onNodeWithTag("slides.menu.back").fetchSemanticsNode().let { it.positionOnScreen.x to it.size.width }
        val screen = rule.activity.window.decorView.width
        // The 1080-px portrait test emulator takes the "on screen" branch (row 540–930 + a 419-px submenu > 1080; Task 14); "beside" needs a wider window.
        if (row.second + back.second <= screen) {
            org.junit.Assert.assertTrue("Arrange ▸ opens beside its row: $row, $back", back.first >= row.second - 2f)
        } else {
            org.junit.Assert.assertTrue("Arrange ▸ stays on screen: $back", back.first + back.second <= screen + 1)
        }
        InstrumentationRegistry.getInstrumentation().sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
        rule.waitUntil(5_000) { !exists("slides.menu.back") }
        org.junit.Assert.assertTrue("Back leaves Arrange ▸ for the menu, which is still open", exists("slides.menu.cut"))
        rule.onNodeWithTag("slides.menu.arrange").performClick()
        rule.waitUntil(5_000) { exists("slides.menu.back") }
        rule.onNodeWithTag("slides.menu.back").performClick()
        rule.waitUntil(10_000) { shapes().firstOrNull()?.optLong("id") == id }
        rule.onNodeWithTag("slides.canvas.slide").performMouseInput { rightClick(selectedCentre()) }
        rule.waitUntil(10_000) { exists("slides.menu.alttext") }
        rule.onNodeWithTag("slides.menu.alttext").performClick()
        rule.waitUntil(10_000) { exists("slides.form") }
        rule.onNodeWithTag("slides.form.cancel").performClick()
        deleteFromMore()
    }

    /** A mouse wheel moves the slide (pre-flight D3: the pan itself is checked); it never draws or changes the selection; the Pan chip is gone. */
    @Test fun aWheelPansWithoutDrawing() {
        openNew()
        insertTextBox()
        val count = shapes().size
        val selected = SlideContextMenu.selected(model.state)
        val before = rule.onNodeWithTag("slides.canvas.slide").fetchSemanticsNode().positionInRoot
        // The mouse first moves onto the slide: a wheel turned anywhere else doesn't reach it.
        rule.onNodeWithTag("slides.canvas.slide").performMouseInput { moveTo(center); scroll(3f) }
        settle()
        val after = rule.onNodeWithTag("slides.canvas.slide").fetchSemanticsNode().positionInRoot
        // Three wheel steps down move the slide up by three 48 dp steps (DeckCanvas's wheelStep); x is unchanged.
        val step = with(rule.density) { 48.dp.toPx() }
        org.junit.Assert.assertEquals("the wheel panned the slide up: $before → $after", before.y - 3 * step, after.y, 2f)
        org.junit.Assert.assertEquals(before.x, after.x, 1f)
        org.junit.Assert.assertEquals(count, shapes().size)
        org.junit.Assert.assertEquals(selected, SlideContextMenu.selected(model.state))
        rule.onAllNodesWithText("Pan").assertCountEquals(0)
        deleteFromMore()
    }

    /**
     * Ruling 9: two fingers move the slide once by their own travel (never twice) and a pinch zooms it, both without
     * drawing or changing the selection.
     */
    @Test fun twoFingersPanAndPinchTheSlide() {
        openNew()
        insertTextBox()
        val count = shapes().size
        val selected = SlideContextMenu.selected(model.state)
        val slide = rule.onNodeWithTag("slides.canvas.slide")
        // Read now: a semantics node's position and size are live.
        val start = slide.fetchSemanticsNode().positionInRoot
        val width = slide.fetchSemanticsNode().size.width
        slide.performTouchInput {
            down(0, center - androidx.compose.ui.geometry.Offset(60f, 0f))
            down(1, center + androidx.compose.ui.geometry.Offset(60f, 0f))
            repeat(10) {
                updatePointerBy(0, androidx.compose.ui.geometry.Offset(0f, 10f))
                updatePointerBy(1, androidx.compose.ui.geometry.Offset(0f, 10f))
                move()
            }
            up(0); up(1)
        }
        settle()
        val panned = slide.fetchSemanticsNode().positionInRoot
        org.junit.Assert.assertEquals("two fingers moved the slide by their 100 px: $start → $panned", start.y + 100f, panned.y, 2f)
        org.junit.Assert.assertEquals(start.x, panned.x, 1f)
        org.junit.Assert.assertEquals(width, slide.fetchSemanticsNode().size.width)
        slide.performTouchInput {
            pinch(center - androidx.compose.ui.geometry.Offset(50f, 0f), center - androidx.compose.ui.geometry.Offset(100f, 0f),
                center + androidx.compose.ui.geometry.Offset(50f, 0f), center + androidx.compose.ui.geometry.Offset(100f, 0f))
        }
        settle()
        val zoomed = slide.fetchSemanticsNode().size.width
        org.junit.Assert.assertEquals("the pinch doubled the slide", 2f * width, zoomed.toFloat(), 0.05f * width)
        org.junit.Assert.assertEquals(count, shapes().size)
        org.junit.Assert.assertEquals(selected, SlideContextMenu.selected(model.state))
        deleteFromMore()
    }

    /** Dark (text) pixels the slide node shows inside [left, top, right, bottom], in slide points. */
    private fun darkPixels(left: Double, top: Double, right: Double, bottom: Double): Int {
        val bitmap = rule.onNodeWithTag("slides.canvas.slide").captureToImage().asAndroidBitmap()
        val slideWidth = model.state.optJSONObject("document")?.optJSONArray("slideSize")?.optDouble(0, 960.0) ?: 960.0
        val scale = bitmap.width / slideWidth
        var count = 0
        for (x in (left * scale).toInt() until (right * scale).toInt()) for (y in (top * scale).toInt() until (bottom * scale).toInt()) {
            val pixel = bitmap.getPixel(x, y)
            if (android.graphics.Color.red(pixel) < 128 && android.graphics.Color.green(pixel) < 128 && android.graphics.Color.blue(pixel) < 128) count++
        }
        return count
    }

    /**
     * A Select drag of the subtitle placeholder on a new presentation lands, partly off the slide: on release the saved box
     * has moved, the subtitle is selected, no drag preview is left, and the slide shown no longer has the prompt text at
     * its old place.
     */
    @Test fun aSelectDragOfTheSubtitleLandsAndTheSlideRedraws() {
        openNew()
        org.junit.Assert.assertEquals("Select", model.touchTool)
        fun boxOf(shape: org.json.JSONObject) = shape.getJSONArray("box").let { b -> List(b.length()) { b.getDouble(it) } }
        val subtitle = shapes().first { it.optString("placeholder") == "subTitle" }
        val id = subtitle.optLong("id")
        val before = boxOf(subtitle)
        val image = model.preview!!.copyOf()
        // "Click to add subtitle" sits at the box's top centre; the middle of that line is checked on screen.
        val centre = before[0] + before[2] / 2
        val prompt = listOf(centre - 70, before[1] + 2, centre + 70, before[1] + 30)
        org.junit.Assert.assertTrue("the prompt shows at first", darkPixels(prompt[0], prompt[1], prompt[2], prompt[3]) > 50)
        val slideWidth = model.state.optJSONObject("document")?.optJSONArray("slideSize")?.optDouble(0, 960.0) ?: 960.0
        val scale = (rule.onNodeWithTag("slides.canvas.slide").fetchSemanticsNode().size.width / slideWidth).toFloat()
        // From 0.8 to 0.3 of the slide's width, as the emulator check dragged: the box ends partly off the left edge.
        val start = androidx.compose.ui.geometry.Offset((0.8 * slideWidth * scale).toFloat(), ((before[1] + before[3] / 2) * scale).toFloat())
        val end = androidx.compose.ui.geometry.Offset((0.3 * slideWidth * scale).toFloat(), start.y)
        rule.onNodeWithTag("slides.canvas.slide").performTouchInput {
            down(start)
            for (i in 1..20) { advanceEventTime(16); moveTo(start + (end - start) * (i / 20f)) }
            advanceEventTime(16); up()
        }
        rule.waitUntil(10_000) { !model.busy && model.gestureState == null && model.state.optLong("revision") > 1 }
        settle()
        rule.waitForIdle()
        val moved = boxOf(shapes().first { it.optLong("id") == id })
        org.junit.Assert.assertTrue("the saved box moved left past the edge: $before → $moved", moved[0] < 0 && moved[0] <= before[0] - 300)
        org.junit.Assert.assertEquals("y stays within the snap: $before → $moved", before[1], moved[1], 40.0)
        org.junit.Assert.assertEquals(listOf(id), SlideContextMenu.selected(model.state))
        org.junit.Assert.assertNull("no drag preview is left", model.gesturePreview)
        org.junit.Assert.assertFalse("the engine rendered the slide again", image.contentEquals(model.preview!!))
        org.junit.Assert.assertEquals("the prompt is gone from its old place on screen", 0, darkPixels(prompt[0], prompt[1], prompt[2], prompt[3]))
        deleteFromMore()
    }

    /**
     * S4 carry (ruling 16; Task 6 review minors 1, 4): a two-finger pinch about a point right of and below the slide's
     * centre zooms in, and the slide point under the fingers stays under them once they lift (the focal shift joins the
     * pan). The slide box's unclipped position and size are compared before and after; `size` in DeckCanvas's
     * pointerInput is this box's, so the fingers' point is measured from its centre.
     */
    @Test fun aPinchKeepsTheSlidePointUnderTheFingers() {
        openNew()
        val node = rule.onNodeWithTag("slides.canvas.slide")
        val before = node.fetchSemanticsNode()
        val w0 = before.size.width.toFloat(); val h0 = before.size.height.toFloat()
        // The fingers' midpoint, in the box: off centre on both axes.
        val focal = androidx.compose.ui.geometry.Offset(w0 * 0.75f, h0 * 0.7f)
        val fraction = androidx.compose.ui.geometry.Offset(focal.x / w0, focal.y / h0)
        val onScreen = before.positionInRoot + focal
        val spread = minOf(w0, h0) * 0.08f
        node.performTouchInput {
            pinch(focal - androidx.compose.ui.geometry.Offset(spread, 0f), focal - androidx.compose.ui.geometry.Offset(spread * 2, 0f),
                  focal + androidx.compose.ui.geometry.Offset(spread, 0f), focal + androidx.compose.ui.geometry.Offset(spread * 2, 0f), durationMillis = 400)
        }
        rule.waitForIdle()
        val after = rule.onNodeWithTag("slides.canvas.slide").fetchSemanticsNode()
        val w1 = after.size.width.toFloat(); val h1 = after.size.height.toFloat()
        org.junit.Assert.assertTrue("the pinch zoomed in: $w0 → $w1", w1 > w0 * 1.5f)
        val landed = after.positionInRoot + androidx.compose.ui.geometry.Offset(fraction.x * w1, fraction.y * h1)
        val tolerance = maxOf(8f, w0 * 0.02f)
        org.junit.Assert.assertEquals("x of the slide point under the fingers ($w0 → $w1)", onScreen.x, landed.x, tolerance)
        org.junit.Assert.assertEquals("y of the slide point under the fingers ($h0 → $h1)", onScreen.y, landed.y, tolerance)
        deleteFromMore()
    }

    /**
     * S4 carry (Task 6 re-review minor): a finger lifting mid-pinch ends the transform where it was. The finger left down
     * moves on, but it neither pans, zooms nor drags (its stroke was cancelled when the second finger landed). When it lifts,
     * the slide lands at the pinch's zoom with the focal point still under where the fingers met, and nothing on the slide
     * changed.
     */
    @Test fun aFingerLiftingMidPinchEndsThePinchWhereItWas() {
        openNew()
        val node = rule.onNodeWithTag("slides.canvas.slide")
        val before = node.fetchSemanticsNode()
        val w0 = before.size.width.toFloat(); val h0 = before.size.height.toFloat()
        val focal = androidx.compose.ui.geometry.Offset(w0 * 0.3f, h0 * 0.4f)
        val fraction = androidx.compose.ui.geometry.Offset(focal.x / w0, focal.y / h0)
        val onScreen = before.positionInRoot + focal
        val revision = model.state.optLong("revision")
        val boxes = shapes().map { it.optJSONArray("box")?.toString() }
        val spread = androidx.compose.ui.geometry.Offset(minOf(w0, h0) * 0.08f, 0f)
        node.performTouchInput {
            down(0, focal - spread); down(1, focal + spread)
            // Spread to twice the distance: zoom 2 about the focal point.
            for (i in 1..10) {
                val s = spread * (1f + i / 10f)
                advanceEventTime(16); updatePointerTo(0, focal - s); updatePointerTo(1, focal + s); move()
            }
            advanceEventTime(16); up(1)
            // The finger left down keeps moving: down and to the right, well past the touch slop.
            val from = focal - spread * 2f
            for (i in 1..10) { advanceEventTime(16); moveTo(0, from + androidx.compose.ui.geometry.Offset(12f * i, 8f * i)) }
            advanceEventTime(16); up(0)
        }
        rule.waitForIdle()
        settle()
        val after = rule.onNodeWithTag("slides.canvas.slide").fetchSemanticsNode()
        val w1 = after.size.width.toFloat(); val h1 = after.size.height.toFloat()
        org.junit.Assert.assertEquals("the zoom is the pinch's (2x) when the first finger lifted", w0 * 2, w1, 4f)
        val landed = after.positionInRoot + androidx.compose.ui.geometry.Offset(fraction.x * w1, fraction.y * h1)
        val tolerance = maxOf(8f, w0 * 0.02f)
        org.junit.Assert.assertEquals("x: the lone finger didn't pan the slide ($w0 → $w1)", onScreen.x, landed.x, tolerance)
        org.junit.Assert.assertEquals("y: the lone finger didn't pan the slide ($h0 → $h1)", onScreen.y, landed.y, tolerance)
        org.junit.Assert.assertEquals("nothing committed", revision, model.state.optLong("revision"))
        org.junit.Assert.assertEquals("no box moved", boxes, shapes().map { it.optJSONArray("box")?.toString() })
        org.junit.Assert.assertNull("no drag preview is left", model.gesturePreview)
        deleteFromMore()
    }

    /**
     * Review M3 ruling: while a task runs a pen stroke never starts (no ink that would vanish), and nothing commits; a long
     * press still opens the object menu once the model is free.
     */
    @Test fun aStrokeDuringATaskDrawsNothingButTheMenuStillOpens() {
        openNew()
        insertTextBox()
        val count = shapes().size
        val centre = selectedCentre()
        val slide = rule.onNodeWithTag("slides.canvas.slide")
        rule.runOnUiThread { model.touchTool = "Pen" }
        rule.waitForIdle()
        val pixels = { slide.captureToImage().asAndroidBitmap().let { b -> IntArray(b.width * b.height).also { b.getPixels(it, 0, b.width, 0, 0, b.width, b.height) } } }
        try {
            whileBusy {
                val before = pixels()
                slide.performTouchInput { down(androidx.compose.ui.geometry.Offset(20f, 20f)); repeat(10) { moveBy(androidx.compose.ui.geometry.Offset(15f, 10f)) } }
                val during = pixels()
                slide.performTouchInput { up() }
                org.junit.Assert.assertTrue("a stroke mid-task drew ink", before.contentEquals(during))
            }
            settle()
            org.junit.Assert.assertEquals("a stroke mid-task committed", count, shapes().size)
        } finally {
            // DeckModel is a process singleton: later tests expect Select.
            rule.runOnUiThread { model.touchTool = "Select" }
        }
        rule.waitForIdle()
        whileBusy { slide.performTouchInput { longClick(centre) } }
        rule.waitUntil(10_000) { exists("slides.menu.duplicate") }
        InstrumentationRegistry.getInstrumentation().sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
        rule.waitUntil(5_000) { !exists("slides.menu") }
        deleteFromMore()
    }

    /** Review M8: zoomed to 200 %, a long press on an object selects that object and opens its menu (hit-testing scales). */
    @Test fun aLongPressAtTwiceTheZoomSelectsTheObjectUnderIt() {
        openNew()
        insertTextBox()
        val id = SlideContextMenu.selected(model.state).single()
        val slide = rule.onNodeWithTag("slides.canvas.slide")
        val width = slide.fetchSemanticsNode().size.width
        slide.performTouchInput {
            pinch(center - androidx.compose.ui.geometry.Offset(50f, 0f), center - androidx.compose.ui.geometry.Offset(100f, 0f),
                center + androidx.compose.ui.geometry.Offset(50f, 0f), center + androidx.compose.ui.geometry.Offset(100f, 0f))
        }
        settle()
        org.junit.Assert.assertEquals("zoomed to 200 %", 2f * width, slide.fetchSemanticsNode().size.width.toFloat(), 0.05f * width)
        val centre = selectedCentre()
        rule.runOnUiThread { model.command("edit.deselect") }
        settle()
        org.junit.Assert.assertTrue(SlideContextMenu.selected(model.state).isEmpty())
        slide.performTouchInput { longClick(centre) }
        rule.waitUntil(10_000) { exists("slides.menu.duplicate") }
        org.junit.Assert.assertEquals("the press selected the box under it", listOf(id), SlideContextMenu.selected(model.state))
        InstrumentationRegistry.getInstrumentation().sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
        rule.waitUntil(5_000) { !exists("slides.menu") }
        deleteFromMore()
    }

    /** The selection's text caret, if any. */
    private fun caret() = model.state.optJSONObject("document")?.optJSONObject("selection")?.optJSONObject("text")

    /**
     * Task 3 carry (iOS: testAPressOnATextBoxSelectsTheBoxAndTheMenusDeleteRemovesIt): a menu press on a text box being edited
     * selects the box, not its text, so the menu's Delete removes the box.
     */
    @Test fun theMenuOnATextBoxBeingEditedDeletesTheBox() {
        openNew()
        insertTextBox()
        val count = shapes().size
        val centre = selectedCentre()
        val box = selectedBox()
        // The engine's Select tap on the selected box puts a caret in it.
        rule.runOnUiThread { model.selectAt(box[0] + box[2] / 2, box[1] + box[3] / 2, 8.0) }
        settle()
        org.junit.Assert.assertNotNull("the box is being edited", caret())
        rule.onNodeWithTag("slides.canvas.slide").performTouchInput { longClick(centre) }
        rule.waitUntil(10_000) { exists("slides.menu.delete") }
        org.junit.Assert.assertNull("the press selected the box, not its text", caret())
        org.junit.Assert.assertTrue(exists("slides.menu.edittext"))
        rule.onNodeWithTag("slides.menu.delete").performClick()
        rule.waitUntil(10_000) { shapes().size == count - 1 }
        deleteFromMore()
    }

    /**
     * iOS I1 twin: a menu press whose wait is overtaken by a newer press, the menu going away or another deck opening never
     * selects anything; another canvas's presses are untouched.
     */
    @Test fun aStalePressSelectsNothing() {
        settle()
        val other = model.office { officeCreate() }
        created += other
        openNew()
        insertTextBox()
        val selected = SlideContextMenu.selected(model.state)
        val results = java.util.Collections.synchronizedList(mutableListOf<SlideSelectionFormat.Kind?>())
        val scope = MainScope()
        val presses = SlideMenuPresses()
        val elsewhere = SlideMenuPresses()
        // An empty-area press: were it to run, its tap would clear the selection.
        fun pressEmpty(press: SlideMenuPresses.Press) = scope.launch { results += SlideMenuSelection.select(model, 2.0, 2.0, 8.0, live = { press.isCurrent }) }
        try {
            rule.runOnUiThread {
                model.busy = true
                val kept = elsewhere.press()
                pressEmpty(presses.press())
                pressEmpty(presses.press())
                presses.invalidate()
                org.junit.Assert.assertTrue("another canvas's press is still current", kept.isCurrent)
                model.busy = false
            }
            rule.waitUntil(10_000) { results.size == 2 }
            settle()
            org.junit.Assert.assertEquals("a newer press and the menu going away made both stale", listOf(null, null), results.toList())
            org.junit.Assert.assertEquals(selected, SlideContextMenu.selected(model.state))
            // Another deck opens while a live press waits.
            rule.runOnUiThread {
                model.busy = true
                pressEmpty(presses.press())
                model.busy = false
                model.openID(other.id)
            }
            rule.waitUntil(20_000) { results.size == 3 }
            settle()
            org.junit.Assert.assertNull("a press on another deck never selects", results[2])
            org.junit.Assert.assertEquals(other.id, model.project?.id)
        } finally {
            scope.cancel()
            rule.runOnUiThread { model.busy = false }
        }
        deleteFromMore()
    }

    /** iOS M3 twin: a model still busy past the wait selects nothing and offers Paste and Ask Senko only. */
    @Test fun aBusyModelPastTheWaitOffersPasteAndAskSenkoOnly() {
        openNew()
        insertTextBox()
        val selected = SlideContextMenu.selected(model.state)
        val results = java.util.Collections.synchronizedList(mutableListOf<SlideSelectionFormat.Kind?>())
        val scope = MainScope()
        try {
            whileBusy {
                rule.runOnUiThread { scope.launch { results += SlideMenuSelection.select(model, 2.0, 2.0, 8.0, timeoutMillis = 300) } }
                rule.waitUntil(5_000) { results.size == 1 }
            }
        } finally { scope.cancel() }
        org.junit.Assert.assertEquals(SlideSelectionFormat.Kind.NONE, results.single())
        // Ask plan ruling 15: Ask Senko ends the empty-area menu too (disabled while busy), as iOS's twin expects.
        org.junit.Assert.assertEquals(listOf(SlideContextMenu.Item(SlideContextMenu.Action.PASTE), SlideContextMenu.Item(SlideContextMenu.Action.ASK_SENKO)),
            SlideContextMenu.items(results.single()!!, onObject = false))
        settle()
        org.junit.Assert.assertEquals("nothing was selected", selected, SlideContextMenu.selected(model.state))
        deleteFromMore()
    }

    /** S2 carry (drawPreset): + › Shapes › Oval inserts an ellipse. A pin for the chips' removal: it passes before and after Task 11. */
    @Test fun insertDrawsTheChosenShape() {
        openNew()
        rule.onNodeWithTag("slides.editor.insert").performClick()
        rule.onNodeWithTag("slides.insert.shape").performClick()
        rule.waitUntil(10_000) { exists("slides.insert.shape.ellipse") }
        rule.onNodeWithTag("slides.insert.shape.ellipse").performClick(); settle()
        val id = com.usesenko.app.decks.office.SlideContextMenu.selected(model.state).single()
        org.junit.Assert.assertEquals("ellipse", shapes().first { it.optLong("id") == id }.optString("preset"))
        deleteFromMore()
    }

    private fun stateOf(tag: String) =
        rule.onNodeWithTag(tag).fetchSemanticsNode().config.getOrElseNullable(androidx.compose.ui.semantics.SemanticsProperties.StateDescription) { null }

    /**
     * Spec §5.1: one control replaces the chips; Draw ▾ › Pen draws ink; Zoom ▾ zooms and fits and shows its level; Select
     * Multiple is its own toggle (On/Off, selected), Select's tap and a draw tool end it, and Select's hold offers it too.
     */
    @Test fun theCanvasToolsReplaceTheChips() {
        openNew()
        listOf("Pan", "Shape", "Multi-select", "Zoom in", "Fit").forEach { rule.onAllNodesWithText(it).assertCountEquals(0) }
        rule.onNodeWithTag("slides.canvas.tool.select").assertIsSelected()
        rule.onNodeWithTag("slides.canvas.tool.draw").performClick()
        rule.onNodeWithTag("slides.canvas.tool.draw.pen").performClick()
        org.junit.Assert.assertEquals("Pen", model.touchTool)
        rule.onNodeWithTag("slides.canvas.tool.draw").assertIsSelected()
        rule.onNodeWithTag("slides.canvas.tool.select").assertIsNotSelected()
        val count = shapes().size
        rule.onNodeWithTag("slides.canvas.slide").performTouchInput {
            swipe(androidx.compose.ui.geometry.Offset(width * 0.2f, height * 0.85f), androidx.compose.ui.geometry.Offset(width * 0.6f, height * 0.9f), 300)
        }
        rule.waitUntil(10_000) { shapes().size == count + 1 }
        rule.onNodeWithTag("slides.canvas.tool.select").performClick()
        org.junit.Assert.assertEquals("Select", model.touchTool)
        // Zoom shows its level, and TalkBack hears the same words.
        val percent = java.text.NumberFormat.getPercentInstance()
        rule.onNodeWithTag("slides.canvas.tool.zoom").assert(hasText(percent.format(1.0)))
        rule.onNodeWithTag("slides.canvas.tool.zoom").performClick()
        rule.onNodeWithTag("slides.canvas.tool.zoom.in").performClick()
        rule.onNodeWithTag("slides.canvas.tool.zoom").assert(SemanticsMatcher.expectValue(androidx.compose.ui.semantics.SemanticsProperties.StateDescription, percent.format(1.25)))
        rule.onNodeWithTag("slides.canvas.tool.zoom").assert(hasText(percent.format(1.25)))
        rule.onNodeWithTag("slides.canvas.tool.zoom").performClick()
        rule.onNodeWithTag("slides.canvas.tool.zoom.fit").performClick()
        rule.onNodeWithTag("slides.canvas.tool.zoom").assert(SemanticsMatcher.expectValue(androidx.compose.ui.semantics.SemanticsProperties.StateDescription, percent.format(1.0)))
        // TalkBack: Select and Draw are one choice (radio buttons, selected); Select Multiple is a switch; Zoom is a button.
        val role = { r: androidx.compose.ui.semantics.Role -> SemanticsMatcher.expectValue(androidx.compose.ui.semantics.SemanticsProperties.Role, r) }
        rule.onNodeWithTag("slides.canvas.tool.select").assert(role(androidx.compose.ui.semantics.Role.RadioButton)).assertIsSelected()
        org.junit.Assert.assertNull("Select says nothing while Select Multiple is off", stateOf("slides.canvas.tool.select"))
        rule.onNodeWithTag("slides.canvas.tool.draw").assert(role(androidx.compose.ui.semantics.Role.RadioButton)).assertIsNotSelected()
        rule.onNodeWithTag("slides.canvas.tool.select.multiple").assert(role(androidx.compose.ui.semantics.Role.Switch)).assertIsToggleable()
        rule.onNodeWithTag("slides.canvas.tool.zoom").assert(role(androidx.compose.ui.semantics.Role.Button))
            .assert(SemanticsMatcher.keyNotDefined(androidx.compose.ui.semantics.SemanticsProperties.Selected))
        val selectMultiple = rule.activity.getString(com.usesenko.app.R.string.deck_canvas_select_multiple)
        org.junit.Assert.assertEquals("Select's hold is labelled", selectMultiple,
            rule.onNodeWithTag("slides.canvas.tool.select").fetchSemanticsNode().config[androidx.compose.ui.semantics.SemanticsActions.OnLongClick].label)
        // Select Multiple: one tap away, with its state; Select's tap ends it.
        val on = rule.activity.getString(com.usesenko.app.R.string.office_toggle_on)
        rule.onNodeWithTag("slides.canvas.tool.select.multiple").assertIsOff().performClick()
        org.junit.Assert.assertTrue(model.multiselect)
        rule.onNodeWithTag("slides.canvas.tool.select.multiple").assertIsOn()
        org.junit.Assert.assertEquals(on, stateOf("slides.canvas.tool.select"))
        rule.onNodeWithTag("slides.canvas.tool.select").performClick()
        org.junit.Assert.assertFalse(model.multiselect)
        rule.onNodeWithTag("slides.canvas.tool.select.multiple").assertIsOff()
        org.junit.Assert.assertNull(stateOf("slides.canvas.tool.select"))
        // A draw tool ends it too.
        rule.onNodeWithTag("slides.canvas.tool.select.multiple").performClick()
        org.junit.Assert.assertTrue(model.multiselect)
        rule.onNodeWithTag("slides.canvas.tool.draw").performClick()
        rule.onNodeWithTag("slides.canvas.tool.draw.highlighter").performClick()
        org.junit.Assert.assertEquals("Highlighter", model.touchTool)
        org.junit.Assert.assertFalse(model.multiselect)
        rule.onNodeWithTag("slides.canvas.tool.select.multiple").assertIsOff()
        rule.onNodeWithTag("slides.canvas.tool.draw").assertIsSelected()
        rule.onNodeWithTag("slides.canvas.tool.select").assertIsNotSelected()
        // Select's hold is a shortcut to it, and chooses Select.
        rule.onNodeWithTag("slides.canvas.tool.select").performTouchInput { longClick() }
        rule.waitUntil(5_000) { rule.onAllNodes(hasText(selectMultiple) and hasClickAction()).fetchSemanticsNodes().isNotEmpty() }
        rule.onNode(hasText(selectMultiple) and hasClickAction()).performClick()
        org.junit.Assert.assertTrue(model.multiselect)
        org.junit.Assert.assertEquals("Select", model.touchTool)
        rule.onNodeWithTag("slides.canvas.tool.select").performClick()
        org.junit.Assert.assertFalse(model.multiselect)
        deleteFromMore()
    }

    /** The control's bounds and the slide's, in the window. */
    private fun bounds(tag: String) = rule.onNodeWithTag(tag).fetchSemanticsNode().boundsInWindow

    /**
     * Spec §6 and the band rule, measured at 360 dp and font scale 2.0: the control's glyphs stop growing at the cap (it is
     * as wide as at 1.3), it lies inside the window with 48 dp targets, and the fitted slide never sits under it nor under the
     * path row, which keeps the full font scale and wraps in portrait; in
     * landscape, with a path tool chosen and while a path is drawn, the slide stays clear of the control and the path row.
     */
    @Test fun theCanvasToolsFitASmallPhoneAtTheLargestFontScale() {
        val scale = com.usesenko.app.office.editor.shell("settings get system font_scale").trim().ifEmpty { "1.0" }
        try {
            window("1080x2400", 480)
            fontScale("1.3")
            openNew()
            val capped = bounds("slides.canvas.tools").width
            closeOpenDeck()
            fontScale("2.0")
            openNew()
            val density = rule.activity.resources.displayMetrics.density
            val windowWidth = rule.activity.window.decorView.width
            org.junit.Assert.assertEquals("the window is 360 dp", 360f, windowWidth / density, 1f)
            val tools = bounds("slides.canvas.tools")
            org.junit.Assert.assertEquals("the control stops growing past the cap", capped, tools.width, 1f)
            org.junit.Assert.assertTrue("the control is inside the window: $tools", tools.left >= 0f && tools.right <= windowWidth + 0.5f)
            listOf("slides.canvas.tool.select", "slides.canvas.tool.select.multiple", "slides.canvas.tool.draw", "slides.canvas.tool.zoom")
                .forEach { rule.onNodeWithTag(it).assertIsDisplayed().assertHeightIsAtLeast(48.dp).assertWidthIsAtLeast(48.dp) }
            org.junit.Assert.assertFalse("the slide is under the control", bounds("slides.canvas.slide").overlaps(tools))
            // The path row keeps the full font scale and wraps at 360 dp; the band counts its taller, wrapped height.
            rule.onNodeWithTag("slides.canvas.tool.draw").performClick()
            rule.onNodeWithTag("slides.canvas.tool.draw.freeform").performClick()
            rule.waitForIdle()
            rule.onNodeWithTag("slides.canvas.slide").performTouchInput { click(androidx.compose.ui.geometry.Offset(width * 0.3f, height * 0.5f)) }
            settle()
            rule.waitUntil(10_000) { exists("slides.canvas.tool.path.cancel") }
            val wrapped = listOf("finish", "close", "cancel").map { bounds("slides.canvas.tool.path.$it") }
            org.junit.Assert.assertTrue("the path row wraps at 360 dp and 2.0: $wrapped", wrapped.map { it.top }.distinct().size > 1)
            wrapped.forEach {
                org.junit.Assert.assertFalse("portrait: the slide is under the path row: $it", bounds("slides.canvas.slide").overlaps(it))
                org.junit.Assert.assertTrue("portrait: the path row is inside the window: $it", it.left >= 0f && it.right <= windowWidth + 0.5f)
            }
            rule.onNodeWithTag("slides.canvas.tool.path.cancel").performClick(); settle()
            // Landscape: little height, so the slide fits below the control's band.
            window("2400x1080", 480)
            rule.waitUntil(10_000) { exists("slides.canvas.slide") }
            org.junit.Assert.assertFalse("landscape: the slide is under the control", bounds("slides.canvas.slide").overlaps(bounds("slides.canvas.tools")))
            rule.onNodeWithTag("slides.canvas.tool.draw").performClick()
            rule.onNodeWithTag("slides.canvas.tool.draw.freeform").performClick()
            rule.waitForIdle()
            // The row's room is kept from the moment Freeform is chosen: the slide doesn't move when the path starts.
            val chosen = bounds("slides.canvas.slide")
            rule.onNodeWithTag("slides.canvas.slide").performTouchInput { click(androidx.compose.ui.geometry.Offset(width * 0.3f, height * 0.5f)) }
            settle()
            rule.waitUntil(10_000) { exists("slides.canvas.tool.path.cancel") }
            org.junit.Assert.assertEquals("the slide stays put when the path starts", chosen, bounds("slides.canvas.slide"))
            val row = listOf("finish", "close", "cancel").map { bounds("slides.canvas.tool.path.$it") }
            row.forEach { org.junit.Assert.assertFalse("the slide is under the path row: $it", bounds("slides.canvas.slide").overlaps(it)) }
            row.forEach { org.junit.Assert.assertTrue("the path row is inside the window: $it", it.right <= rule.activity.window.decorView.width + 0.5f) }
            rule.onNodeWithTag("slides.canvas.tool.path.cancel").performClick(); settle()
            closeOpenDeck()
        } finally {
            // The window and orientation as well as the font scale (the next test starts from the device's own).
            com.usesenko.app.office.editor.resetWindow()
            rule.activity.requestedOrientation = android.content.pm.ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
            fontScale(scale)
        }
    }

    /** Opens the text editor on a new text box (+ › Text Box, then the editor as Aa › Edit Text opens it). */
    private fun openTextEditor() {
        insertTextBox()
        rule.runOnUiThread { model.beginText() }
        rule.waitUntil(20_000) { model.textEditing && !model.busy }
        rule.waitUntil(10_000) { exists("slides.keyboard.field") }
    }

    /** The editor's text view, in the editor's dialog window. */
    private fun <T> onField(block: (android.widget.EditText) -> T): T {
        var result: Result<T>? = null
        rule.runOnUiThread {
            result = runCatching {
                block(android.view.inspector.WindowInspector.getGlobalWindowViews()
                    .firstNotNullOf { it.findViewById<android.widget.EditText>(com.usesenko.app.R.id.deck_slide_text) })
            }
        }
        return result!!.getOrThrow()
    }

    /** Saves [text] into the open editor (the engine's own toggle for [format] over [start]+[length]) and waits for the view. */
    private fun seed(text: String, start: Int, length: Int, format: String? = null) {
        settle()
        var sent = false
        rule.runOnUiThread { sent = model.saveText(text, start, length, format) }
        org.junit.Assert.assertTrue("the seed save went out", sent)
        rule.waitUntil(10_000) { !model.busy && model.textDraft.optString("text") == text }
        rule.waitUntil(10_000) { onField { it.text.toString() } == text }
        rule.waitForIdle()
    }

    /** Runs the editor's pauses (typing 800 ms, the paragraph sync 300 ms) out on the test clock, then waits for the model. */
    private fun quiet() {
        rule.mainClock.advanceTimeBy(1_000)
        rule.waitForIdle()
        settle()
        rule.waitForIdle()
    }

    /** A hardware key through the window without waiting for the model (it may be busy on purpose). */
    private fun press(code: Int, meta: Int = 0, repeat: Int = 0) {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val now = android.os.SystemClock.uptimeMillis()
        if (meta != 0) instrumentation.sendKeySync(KeyEvent(now, now, KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_CTRL_LEFT, 0, meta))
        instrumentation.sendKeySync(KeyEvent(now, now, KeyEvent.ACTION_DOWN, code, repeat, meta))
        instrumentation.sendKeySync(KeyEvent(now, now + 30, KeyEvent.ACTION_UP, code, 0, meta))
        if (meta != 0) instrumentation.sendKeySync(KeyEvent(now, now + 40, KeyEvent.ACTION_UP, KeyEvent.KEYCODE_CTRL_LEFT, 0, 0))
    }
    private val ctrlMeta = KeyEvent.META_CTRL_ON or KeyEvent.META_CTRL_LEFT_ON

    /**
     * Holds the engine's worker (the model's saves queue behind it, really in flight) until the returned latch is released.
     */
    private fun holdWorker(queued: Boolean = false): java.util.concurrent.CountDownLatch {
        val release = java.util.concurrent.CountDownLatch(1)
        holds += release
        val held = java.util.concurrent.CountDownLatch(1)
        Thread {
            // Behind work already queued, the hold only starts later: count it as placed once it is handed to the worker.
            if (queued) held.countDown()
            model.office { held.countDown(); release.await(20, java.util.concurrent.TimeUnit.SECONDS) }
        }.start()
        org.junit.Assert.assertTrue(held.await(5, java.util.concurrent.TimeUnit.SECONDS))
        if (queued) rule.waitForIdle()
        return release
    }

    /** Every worker hold a test placed: released before cleanUp, so a failed test never leaves the worker held. */
    private val holds = mutableListOf<java.util.concurrent.CountDownLatch>()

    /** Polls [condition] in real time, for while the test clock is paused (the rule's waitUntil would advance it). */
    private fun poll(timeout: Long, condition: () -> Boolean) {
        val end = android.os.SystemClock.uptimeMillis() + timeout
        while (!condition()) {
            org.junit.Assert.assertTrue("condition not met in $timeout ms", android.os.SystemClock.uptimeMillis() < end)
            Thread.sleep(20)
        }
    }

    /** A bar button's click action, fetched now, to run on the main thread (two in one turn, or right as the model frees). */
    private fun action(tag: String) = bar(tag).fetchSemanticsNode().config[androidx.compose.ui.semantics.SemanticsActions.OnClick].action!!

    private fun revision() = model.textDraft.optLong("revision")
    private fun fieldCaret() = onField { it.selectionStart }
    private fun bar(tag: String) = rule.onNodeWithTag("slides.keyboard.$tag")
    private fun shows(tag: String, on: Boolean) = rule.waitUntil(5_000) { runCatching { bar(tag).assert(if (on) isOn() else isOff()) }.isSuccess }
    private fun runs() = model.textDraft.optJSONArray("runs")!!.let { a -> List(a.length()) { a.getJSONObject(it) } }.filter { it.optString("text").isNotEmpty() }

    /** Spec §4.3: the bar above the keyboard formats the selected text; ruling 13: none with a hardware keyboard, back on detach. */
    @Test fun theKeyboardBarFormatsTheSelectedText() {
        com.usesenko.app.office.editor.OfficeHardwareKeyboardOverride.attached = false
        try {
            openNew()
            openTextEditor()
            listOf("bold", "italic", "underline", "strike", "bullets", "numbering", "hide").forEach { rule.onNodeWithTag("slides.keyboard.$it").assertExists() }
            rule.onNodeWithTag("slides.keyboard.field").performClick()
            ctrl(KeyEvent.KEYCODE_A)                                           // the text field selects all its text
            rule.onNodeWithTag("slides.keyboard.bold").performClick()
            rule.waitUntil(10_000) { !model.busy && model.selectionFormat.bold }
            rule.onNodeWithTag("slides.keyboard.bold").assertIsOn()
                .assert(SemanticsMatcher.expectValue(androidx.compose.ui.semantics.SemanticsProperties.Role, androidx.compose.ui.semantics.Role.Switch))
            rule.onNodeWithTag("slides.keyboard.hide")
                .assert(SemanticsMatcher.expectValue(androidx.compose.ui.semantics.SemanticsProperties.Role, androidx.compose.ui.semantics.Role.Button))
            // Ctrl+I typed in the text field does what the bar's Italic does.
            ctrl(KeyEvent.KEYCODE_I)
            rule.waitUntil(10_000) { !model.busy && model.selectionFormat.italic }
            rule.waitUntil(5_000) { runCatching { rule.onNodeWithTag("slides.keyboard.italic").assertIsOn() }.isSuccess }
            com.usesenko.app.office.editor.OfficeHardwareKeyboardOverride.attached = true
            rule.waitUntil(5_000) { !exists("slides.keyboard.bold") }
            com.usesenko.app.office.editor.OfficeHardwareKeyboardOverride.attached = false
            rule.waitUntil(5_000) { exists("slides.keyboard.bold") }
            rule.onNodeWithTag("slides.keyboard.bold").assertIsOn()
            rule.runOnUiThread { model.textEditing = false }
            rule.waitForIdle()
            closeOpenDeck()                                                        // cleanUp deletes the presentation
        } finally {
            com.usesenko.app.office.editor.OfficeHardwareKeyboardOverride.attached = null
        }
    }

    /**
     * B/I/U/S follow the caret from the text view with no engine call; a half-bold range shows Bold Off, and Bold then asks
     * for On (the engine's plain toggle follows the first character, which would turn all of "Bold plain" Off).
     */
    @Test fun theKeyboardBarReadsTheCaretAndAHalfBoldRangeAsksForOn() {
        com.usesenko.app.office.editor.OfficeHardwareKeyboardOverride.attached = false
        try {
            openNew()
            openTextEditor()
            seed("Bold plain", 0, 4, "format.bold")
            rule.onNodeWithTag("slides.keyboard.field").performClick()
            ctrl(KeyEvent.KEYCODE_MOVE_HOME)
            quiet()
            val before = revision()
            bar("bold").assertIsOn()
            ctrl(KeyEvent.KEYCODE_MOVE_END)
            bar("bold").assertIsOff()
            ctrl(KeyEvent.KEYCODE_MOVE_HOME)
            bar("bold").assertIsOn()
            quiet()
            org.junit.Assert.assertEquals("a caret move within a paragraph saves nothing", before, revision())
            ctrl(KeyEvent.KEYCODE_A)
            bar("bold").assertIsOff()
            bar("bold").performClick()
            rule.waitUntil(10_000) { !model.busy && revision() > before }
            org.junit.Assert.assertTrue("all of the half-bold range is bold: ${runs()}", runs().all { it.optBoolean("bold") })
            org.junit.Assert.assertTrue(model.selectionFormat.bold)
            rule.waitUntil(5_000) { runCatching { bar("bold").assertIsOn() }.isSuccess }
            rule.runOnUiThread { model.textEditing = false }
            rule.waitForIdle()
            closeOpenDeck()                                                        // cleanUp deletes the presentation
        } finally {
            com.usesenko.app.office.editor.OfficeHardwareKeyboardOverride.attached = null
        }
    }

    /**
     * Bullets live in the engine: the caret crossing into another paragraph syncs its selection (once, without rebuilding the
     * view's text), and the bar shows that paragraph's Bullets.
     */
    @Test fun theKeyboardBarSyncsBulletsPerParagraphWithoutRebuildingTheText() {
        com.usesenko.app.office.editor.OfficeHardwareKeyboardOverride.attached = false
        try {
            openNew()
            openTextEditor()
            seed("One\nTwo", 4, 0, "format.bullets")
            rule.onNodeWithTag("slides.keyboard.field").performClick()
            ctrl(KeyEvent.KEYCODE_MOVE_END)
            quiet()
            shows("bullets", true)
            val marker = Any()
            onField { it.text.setSpan(marker, 0, 1, android.text.Spanned.SPAN_EXCLUSIVE_EXCLUSIVE) }
            val before = revision()
            ctrl(KeyEvent.KEYCODE_MOVE_HOME)
            rule.waitUntil(10_000) { !model.busy && revision() > before }
            rule.waitUntil(5_000) { runCatching { bar("bullets").assertIsOff() }.isSuccess }
            org.junit.Assert.assertEquals("the sync left the view's text alone", 0, onField { it.text.getSpanStart(marker) })
            org.junit.Assert.assertEquals("the caret stayed", 0, onField { it.selectionStart })
            val synced = revision()
            ctrl(KeyEvent.KEYCODE_MOVE_END)
            rule.waitUntil(10_000) { !model.busy && revision() > synced }
            rule.waitUntil(5_000) { runCatching { bar("bullets").assertIsOn() }.isSuccess }
            org.junit.Assert.assertEquals(0, onField { it.text.getSpanStart(marker) })
            rule.runOnUiThread { model.textEditing = false }
            rule.waitForIdle()
            closeOpenDeck()                                                        // cleanUp deletes the presentation
        } finally {
            com.usesenko.app.office.editor.OfficeHardwareKeyboardOverride.attached = null
        }
    }

    /**
     * Review M1, through the editor's own saves: a typed save goes out with the caret at 1, the caret moves into the second
     * paragraph, and that move's sync goes out as soon as the typed save answers, before the editor's revision effect has
     * seen the answer. The older answer then never moves the caret back; the sync's own answer leaves it where it is.
     */
    @Test fun theKeyboardBarNeverSnapsTheCaretBack() {
        com.usesenko.app.office.editor.OfficeHardwareKeyboardOverride.attached = false
        try {
            openNew()
            openTextEditor()
            seed("One\nTwo", 0, 0)
            rule.onNodeWithTag("slides.keyboard.field").performClick()
            ctrl(KeyEvent.KEYCODE_MOVE_HOME)
            quiet()
            val r0 = revision()
            val first = holdWorker()
            press(KeyEvent.KEYCODE_X)                                          // "xOne\nTwo", the caret at 1
            rule.mainClock.advanceTimeBy(1_000)
            rule.waitUntil(10_000) { model.busy }                              // the typed save went out (held on the worker)
            val second = holdWorker(queued = true)                             // queued behind it: the next save waits
            press(KeyEvent.KEYCODE_MOVE_END, ctrlMeta)                         // caret 8, paragraph 2: its sync waits for the model
            rule.waitUntil(5_000) { fieldCaret() == 8 }
            rule.mainClock.advanceTimeBy(500)
            rule.waitForIdle()
            // No frames: the revision effect can't run while the typed save answers and the waiting sync sends from it.
            rule.mainClock.autoAdvance = false
            try {
                first.countDown()
                poll(10_000) { revision() > r0 && model.busy }
            } finally {
                rule.mainClock.autoAdvance = true
            }
            rule.waitForIdle()                                                 // the effect now sees the typed save's answer (caret 1)
            org.junit.Assert.assertEquals("the older answer snapped the caret back", 8, fieldCaret())
            second.countDown()
            rule.waitUntil(10_000) {
                !model.busy && model.textDraft.optJSONArray("nativeSelection")?.let { it.optInt(0) == 8 && it.optInt(1) == 0 } == true
            }
            rule.waitForIdle()
            org.junit.Assert.assertEquals(8, fieldCaret())
            // Nothing in flight now: a newer selection the editor didn't send (here a save straight to the model) is taken.
            rule.runOnUiThread { model.saveText(model.textDraft.optString("text"), 2, 0) }
            rule.waitUntil(10_000) { !model.busy && fieldCaret() == 2 }
            rule.runOnUiThread { model.textEditing = false }
            rule.waitForIdle()
            closeOpenDeck()                                                        // cleanUp deletes the presentation
        } finally {
            com.usesenko.app.office.editor.OfficeHardwareKeyboardOverride.attached = null
        }
    }

    /** Review M2: a typed save whose pause ran out while the model was busy goes out once the model frees. */
    @Test fun theKeyboardBarRetriesATypedSaveTheBusyModelHeldBack() {
        com.usesenko.app.office.editor.OfficeHardwareKeyboardOverride.attached = false
        try {
            openNew()
            openTextEditor()
            seed("One\nTwo", 0, 0)
            rule.onNodeWithTag("slides.keyboard.field").performClick()
            ctrl(KeyEvent.KEYCODE_MOVE_END)
            quiet()
            val hold = holdWorker()
            bar("bullets").performClick()                                      // a save, held on the worker
            rule.waitUntil(5_000) { model.busy }
            press(KeyEvent.KEYCODE_X)
            rule.waitUntil(5_000) { onField { it.text.toString() } == "One\nTwox" }
            rule.mainClock.advanceTimeBy(2_000)                                // the typing pause runs out while busy
            rule.waitForIdle()
            org.junit.Assert.assertTrue(model.busy)
            hold.countDown()
            rule.waitUntil(10_000) { !model.busy && model.textDraft.optString("text") == "One\nTwox" }
            rule.runOnUiThread { model.textEditing = false }
            rule.waitForIdle()
            closeOpenDeck()                                                        // cleanUp deletes the presentation
        } finally {
            com.usesenko.app.office.editor.OfficeHardwareKeyboardOverride.attached = null
        }
    }

    /** One save per tap: a double tap, or a tap with Ctrl+B in the same turn, saves once; busy buttons read as disabled. */
    @Test fun theKeyboardBarSavesOncePerTap() {
        com.usesenko.app.office.editor.OfficeHardwareKeyboardOverride.attached = false
        try {
            openNew()
            openTextEditor()
            seed("Bold plain", 0, 0)
            rule.onNodeWithTag("slides.keyboard.field").performClick()
            ctrl(KeyEvent.KEYCODE_A)
            quiet()
            val r0 = revision()
            val underline = action("underline")
            rule.runOnUiThread { underline() }
            rule.waitUntil(10_000) { !model.busy && revision() > r0 }
            val one = revision() - r0
            val r1 = revision()
            val italic = action("italic")
            rule.runOnUiThread { italic(); italic() }
            rule.waitUntil(10_000) { !model.busy && revision() > r1 }
            quiet()
            org.junit.Assert.assertEquals("a double tap saved twice", one, revision() - r1)
            org.junit.Assert.assertTrue(runs().all { it.optBoolean("italic") })
            val r2 = revision()
            val strike = action("strike")
            rule.runOnUiThread {
                strike()
                val now = android.os.SystemClock.uptimeMillis()
                val event = KeyEvent(now, now, KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_B, 0, ctrlMeta)
                android.view.inspector.WindowInspector.getGlobalWindowViews()
                    .firstNotNullOf { it.findViewById<android.widget.EditText>(com.usesenko.app.R.id.deck_slide_text) }.onKeyShortcut(KeyEvent.KEYCODE_B, event)
            }
            rule.waitUntil(10_000) { !model.busy && revision() > r2 }
            quiet()
            org.junit.Assert.assertEquals("a tap and Ctrl+B saved twice", one, revision() - r2)
            org.junit.Assert.assertFalse("Ctrl+B ran while Strikethrough saved", runs().any { it.optBoolean("bold") })
            rule.runOnUiThread { model.busy = true }
            rule.waitForIdle()
            listOf("bold", "italic", "underline", "strike", "bullets", "numbering").forEach { bar(it).assertIsNotEnabled() }
            rule.runOnUiThread { model.busy = false }
            rule.waitForIdle()
            bar("bold").assertIsEnabled()
            rule.runOnUiThread { model.textEditing = false }
            rule.waitForIdle()
            closeOpenDeck()                                                        // cleanUp deletes the presentation
        } finally {
            com.usesenko.app.office.editor.OfficeHardwareKeyboardOverride.attached = null
        }
    }

    /**
     * Review M3: a second tap landing the moment the first save frees the model never sends the same On again (it is held
     * until the view shows the answer, or reads the new state), and a held Ctrl+I's repeats format nothing.
     */
    @Test fun theKeyboardBarsSecondTapReadsTheNewStateAndKeyRepeatsAreIgnored() {
        com.usesenko.app.office.editor.OfficeHardwareKeyboardOverride.attached = false
        try {
            openNew()
            openTextEditor()
            seed("Bold plain", 0, 0)
            rule.onNodeWithTag("slides.keyboard.field").performClick()
            ctrl(KeyEvent.KEYCODE_A)
            quiet()
            val r0 = revision()
            val bold = action("bold")
            // No frames: the first save answers and frees the model, but the view can't show the answer yet. Second taps
            // in that window must not send On again (they would read the old, mixed-Off state).
            rule.mainClock.autoAdvance = false
            try {
                rule.runOnUiThread { bold() }
                poll(10_000) { revision() > r0 && !model.busy }
                val until = android.os.SystemClock.uptimeMillis() + 1_000
                while (android.os.SystemClock.uptimeMillis() < until) { rule.runOnUiThread { bold() }; Thread.sleep(50) }
                poll(10_000) { !model.busy }
                org.junit.Assert.assertEquals("a tap before the view showed the answer saved again", r0 + 1, revision())
            } finally {
                rule.mainClock.autoAdvance = true
            }
            rule.waitForIdle()
            shows("bold", true)
            // Once the view shows Bold On, the next tap reads it and turns Bold Off.
            bar("bold").performClick()
            rule.waitUntil(10_000) { !model.busy && revision() > r0 + 1 }
            quiet()
            org.junit.Assert.assertEquals("one save per accepted tap", r0 + 2, revision())
            org.junit.Assert.assertTrue("the second tap sent On again: ${runs()}", runs().none { it.optBoolean("bold") })
            val r1 = revision()
            val handled = onField {
                val now = android.os.SystemClock.uptimeMillis()
                it.onKeyShortcut(KeyEvent.KEYCODE_I, KeyEvent(now, now, KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_I, 1, ctrlMeta))
            }
            org.junit.Assert.assertTrue("the repeat was not swallowed", handled)
            quiet()
            org.junit.Assert.assertEquals("a key repeat formatted", r1, revision())
            rule.runOnUiThread { model.textEditing = false }
            rule.waitForIdle()
            closeOpenDeck()                                                        // cleanUp deletes the presentation
        } finally {
            com.usesenko.app.office.editor.OfficeHardwareKeyboardOverride.attached = null
        }
    }

    /** Review M4: Bold at a caret formats the text typed there next (iOS typingAttributes), and the bar shows it On. */
    @Test fun theKeyboardBarsBoldAtACaretFormatsTheTextTypedThere() {
        com.usesenko.app.office.editor.OfficeHardwareKeyboardOverride.attached = false
        try {
            openNew()
            openTextEditor()
            seed("plain", 0, 0)
            rule.onNodeWithTag("slides.keyboard.field").performClick()
            ctrl(KeyEvent.KEYCODE_MOVE_END)
            quiet()
            val r0 = revision()
            bar("bold").performClick()
            shows("bold", true)
            org.junit.Assert.assertEquals("Bold at a caret saved before anything was typed", r0, revision())
            press(KeyEvent.KEYCODE_X)
            press(KeyEvent.KEYCODE_Y)
            rule.waitUntil(5_000) { onField { it.text.toString() } == "plainxy" }
            org.junit.Assert.assertTrue("the typed xy is not bold in the view", typedBold(5, 7))
            // Review N6: one span for the typing, not one per character.
            org.junit.Assert.assertEquals(1, onField { field ->
                field.text.getSpans(5, 7, android.text.style.StyleSpan::class.java).count { it.style == android.graphics.Typeface.BOLD && field.text.getSpanStart(it) >= 5 }
            })
            shows("bold", true)
            rule.mainClock.advanceTimeBy(1_000)
            rule.waitUntil(10_000) { !model.busy && model.textDraft.optString("text") == "plainxy" }
            quiet()
            org.junit.Assert.assertEquals(listOf(false, false, false, false, false, true, true), engineBold())
            shows("bold", true)
            org.junit.Assert.assertEquals(7, fieldCaret())
            // Review N4: the engine's selection is back at the caret after the format saves.
            org.junit.Assert.assertEquals(listOf(7, 0), model.textDraft.optJSONArray("nativeSelection")!!.let { listOf(it.optInt(0), it.optInt(1)) })
            rule.runOnUiThread { model.textEditing = false }
            rule.waitForIdle()
            closeOpenDeck()                                                        // cleanUp deletes the presentation
        } finally {
            com.usesenko.app.office.editor.OfficeHardwareKeyboardOverride.attached = null
        }
    }

    /** Each character's bold and italic in the engine's runs. */
    private fun engineStyles(): List<Pair<Boolean, Boolean>> = runs().flatMap { run -> List(run.optString("text").length) { run.optBoolean("bold") to run.optBoolean("italic") } }
    private fun engineBold() = engineStyles().map { it.first }

    /** Whether the view shows [a, b) bold. */
    private fun typedBold(a: Int, b: Int) = onField { field ->
        field.text.getSpans(a, b, android.text.style.StyleSpan::class.java)
            .any { it.style and android.graphics.Typeface.BOLD != 0 && field.text.getSpanStart(it) <= a && field.text.getSpanEnd(it) >= b }
    }

    /**
     * Review N1: the formats pending at a caret are flushed by every path that saves or leaves, before the typing pause runs
     * out. The test clock is paused, so the 800 ms typed save can't run first.
     */
    private fun pendingBoldThen(name: String, then: () -> Unit, check: () -> Unit) {
        com.usesenko.app.office.editor.OfficeHardwareKeyboardOverride.attached = false
        try {
            openNew()
            openTextEditor()
            seed("plain", 0, 0)
            rule.onNodeWithTag("slides.keyboard.field").performClick()
            ctrl(KeyEvent.KEYCODE_MOVE_END)
            quiet()
            val bold = action("bold")
            rule.mainClock.autoAdvance = false
            try {
                rule.runOnUiThread { bold() }
                press(KeyEvent.KEYCODE_X)
                poll(5_000) { onField { it.text.toString() } == "plainx" }
                then()
                poll(15_000) { !model.busy && model.textDraft.optString("text") == "plainx" && engineBold().lastOrNull() == true }
            } finally {
                rule.mainClock.autoAdvance = true
            }
            quiet()
            org.junit.Assert.assertEquals("$name: the engine's runs", listOf(false, false, false, false, false, true), engineBold())
            check()
            if (model.textEditing) { rule.runOnUiThread { model.textEditing = false }; rule.waitForIdle() }
            closeOpenDeck()                                                        // cleanUp deletes the presentation
        } finally {
            com.usesenko.app.office.editor.OfficeHardwareKeyboardOverride.attached = null
        }
    }

    @Test fun theKeyboardBarsPendingBoldSurvivesDoneWithinThePause() = pendingBoldThen("Done", then = {
        // The text editor's Done, not the Slides top bar's behind it.
        val done = rule.onNode(hasText("Done") and hasClickAction() and !hasTestTag("slides.editor.done"))
            .fetchSemanticsNode().config[androidx.compose.ui.semantics.SemanticsActions.OnClick].action!!
        rule.runOnUiThread { done() }
    }, check = { rule.waitUntil(10_000) { !model.textEditing } })

    @Test fun theKeyboardBarsPendingBoldSurvivesACaretMoveWithinThePause() = pendingBoldThen("a caret move", then = {
        press(KeyEvent.KEYCODE_MOVE_HOME, ctrlMeta)
    }, check = {
        rule.waitUntil(5_000) { typedBold(5, 6) }                                 // still bold after the rebuild from the runs
        org.junit.Assert.assertEquals(0, fieldCaret())
    })

    @Test fun theKeyboardBarsPendingBoldSurvivesBulletsWithinThePause() = pendingBoldThen("Bullets", then = {
        val bullets = action("bullets")
        rule.runOnUiThread { bullets() }
    }, check = {
        rule.waitUntil(10_000) { !model.busy && model.selectionFormat.bullets }
        rule.waitUntil(5_000) { typedBold(5, 6) }
    })

    /** Whether the view shows [a, b) italic. */
    private fun typedItalic(a: Int, b: Int) = onField { field ->
        field.text.getSpans(a, b, android.text.style.StyleSpan::class.java)
            .any { it.style and android.graphics.Typeface.ITALIC != 0 && field.text.getSpanStart(it) <= a && field.text.getSpanEnd(it) >= b }
    }

    /**
     * Reviews N3 and B: a format sequence that can't finish (the model busy past its bound) drops the pending format from
     * the typed character, while the rest of the view keeps the styling the engine has (Bold on "Bold").
     */
    @Test fun theKeyboardBarDropsPendingFormatsWhenTheirSaveFails() {
        com.usesenko.app.office.editor.OfficeHardwareKeyboardOverride.attached = false
        try {
            openNew()
            openTextEditor()
            seed("Bold plain", 0, 4, "format.bold")
            rule.onNodeWithTag("slides.keyboard.field").performClick()
            ctrl(KeyEvent.KEYCODE_MOVE_END)
            quiet()
            bar("italic").performClick()
            press(KeyEvent.KEYCODE_X)
            rule.waitUntil(5_000) { onField { it.text.toString() } == "Bold plainx" }
            org.junit.Assert.assertTrue(typedItalic(10, 11))
            rule.runOnUiThread { model.busy = true }
            rule.mainClock.advanceTimeBy(1_000)                                    // the typed save's flush waits for the model
            rule.mainClock.advanceTimeBy(25_000)                                   // past its bound: the sequence fails
            rule.waitForIdle()
            shows("italic", false)
            rule.waitUntil(5_000) { !typedItalic(10, 11) }                         // the view no longer shows what the engine lacks
            org.junit.Assert.assertTrue("the styling the engine has was dropped", typedBold(0, 4))
            rule.runOnUiThread { model.busy = false }
            // Once the model frees, the text is saved without the dropped format.
            rule.waitUntil(10_000) { !model.busy && model.textDraft.optString("text") == "Bold plainx" }
            quiet()
            org.junit.Assert.assertEquals(List(11) { false }, engineStyles().map { it.second })
            org.junit.Assert.assertEquals(listOf(true, true, true, true), engineBold().take(4))
            rule.waitUntil(5_000) { typedBold(0, 4) && !typedItalic(10, 11) }
            rule.runOnUiThread { model.textEditing = false }
            rule.waitForIdle()
            closeOpenDeck()                                                        // cleanUp deletes the presentation
        } finally {
            // The model is a process singleton: never leave the hand-set busy behind for the next test.
            rule.runOnUiThread { model.busy = false }
            com.usesenko.app.office.editor.OfficeHardwareKeyboardOverride.attached = null
        }
    }

    /**
     * Review C: a caret move's flush queued behind a busy model saves the text its range was taken from, so an edit made
     * before the range while it waited doesn't move the format onto other characters; the edit goes in the next save.
     */
    @Test fun theKeyboardBarsQueuedFlushFormatsTheCharactersTypedUnderIt() {
        com.usesenko.app.office.editor.OfficeHardwareKeyboardOverride.attached = false
        try {
            openNew()
            openTextEditor()
            seed("plain", 0, 0)
            rule.onNodeWithTag("slides.keyboard.field").performClick()
            ctrl(KeyEvent.KEYCODE_MOVE_END)
            quiet()
            val bold = action("bold")
            rule.mainClock.autoAdvance = false
            try {
                rule.runOnUiThread { bold() }
                press(KeyEvent.KEYCODE_X)
                poll(5_000) { onField { it.text.toString() } == "plainx" }
                rule.runOnUiThread { model.busy = true }                           // the caret move's flush will wait
                press(KeyEvent.KEYCODE_MOVE_HOME, ctrlMeta)
                poll(5_000) { fieldCaret() == 0 }
                press(KeyEvent.KEYCODE_Q)                                          // an edit before the range, while it waits
                poll(5_000) { onField { it.text.toString() }.let { it.length == 7 && it.endsWith("plainx") } }
                rule.runOnUiThread { model.busy = false }
                poll(15_000) { !model.busy && model.textDraft.optString("text").length == 7 }
            } finally {
                rule.mainClock.autoAdvance = true
            }
            quiet()
            org.junit.Assert.assertEquals("the bold landed on other characters: ${runs()}", listOf(false, false, false, false, false, false, true), engineBold())
            rule.runOnUiThread { model.textEditing = false }
            rule.waitForIdle()
            closeOpenDeck()                                                        // cleanUp deletes the presentation
        } finally {
            rule.runOnUiThread { model.busy = false }
            com.usesenko.app.office.editor.OfficeHardwareKeyboardOverride.attached = null
        }
    }

    /**
     * Review A: Done waiting on a busy model shows Saving… and ignores more taps; when its flush fails the error shows and
     * the editor stays. Back (Close) after a failed flush still leaves.
     */
    @Test fun theKeyboardBarsFailedDoneShowsTheErrorAndBackStillLeaves() {
        com.usesenko.app.office.editor.OfficeHardwareKeyboardOverride.attached = false
        try {
            openNew()
            openTextEditor()
            seed("plain", 0, 0)
            rule.onNodeWithTag("slides.keyboard.field").performClick()
            ctrl(KeyEvent.KEYCODE_MOVE_END)
            quiet()
            bar("bold").performClick()
            press(KeyEvent.KEYCODE_X)
            rule.waitUntil(5_000) { onField { it.text.toString() } == "plainx" }
            val done = rule.onNode(hasText("Done") and hasClickAction() and !hasTestTag("slides.editor.done"))
                .fetchSemanticsNode().config[androidx.compose.ui.semantics.SemanticsActions.OnClick].action!!
            rule.runOnUiThread { model.busy = true; done(); done() }
            rule.waitForIdle()
            rule.onNodeWithTag("slides.textedit.saving").assertExists()
            rule.onNode(hasText("Done") and hasClickAction() and !hasTestTag("slides.editor.done")).assertIsNotEnabled()
            rule.mainClock.advanceTimeBy(25_000)                                   // past the bound: the flush fails
            rule.waitUntil(5_000) { !exists("slides.textedit.saving") }
            val message = rule.activity.getString(com.usesenko.app.R.string.deck_error_lead)
            org.junit.Assert.assertEquals(message, model.error)
            // The editor shows it (the slides screen behind it may show it too).
            org.junit.Assert.assertTrue(rule.onAllNodesWithText(message).fetchSemanticsNodes().isNotEmpty())
            org.junit.Assert.assertTrue("a failed Done closed the editor", model.textEditing)
            // Back still leaves, though its flush fails too (the model is still busy).
            // Hide Keyboard first, so Back reaches the editor rather than closing the keyboard.
            bar("hide").performClick()
            rule.waitForIdle()
            androidx.test.espresso.Espresso.pressBack()
            repeat(6) { if (model.textEditing) { rule.mainClock.advanceTimeBy(25_000); rule.waitForIdle() } }
            rule.waitUntil(10_000) { !model.textEditing }
            rule.runOnUiThread { model.busy = false; model.error = null }
            rule.waitForIdle()
            closeOpenDeck()                                                        // cleanUp deletes the presentation
        } finally {
            rule.runOnUiThread { model.busy = false }
            com.usesenko.app.office.editor.OfficeHardwareKeyboardOverride.attached = null
        }
    }


    /** Review N5: a format tapped after typing applies only to what is typed after it. */
    @Test fun theKeyboardBarsSecondCaretFormatAppliesOnlyToTextTypedAfterIt() {
        com.usesenko.app.office.editor.OfficeHardwareKeyboardOverride.attached = false
        try {
            openNew()
            openTextEditor()
            seed("plain", 0, 0)
            rule.onNodeWithTag("slides.keyboard.field").performClick()
            ctrl(KeyEvent.KEYCODE_MOVE_END)
            quiet()
            val bold = action("bold")
            val italic = action("italic")
            // The test clock is paused, so the typing pause can't flush "a" before Italic is tapped.
            rule.mainClock.autoAdvance = false
            try {
                rule.runOnUiThread { bold() }
                press(KeyEvent.KEYCODE_A)
                poll(5_000) { onField { it.text.toString() } == "plaina" }
                rule.runOnUiThread { italic() }
                press(KeyEvent.KEYCODE_B)
                poll(5_000) { onField { it.text.toString() } == "plainab" }
            } finally {
                rule.mainClock.autoAdvance = true
            }
            rule.mainClock.advanceTimeBy(1_000)
            rule.waitUntil(15_000) { !model.busy && model.textDraft.optString("text") == "plainab" && engineStyles().getOrNull(6) == (true to true) }
            quiet()
            org.junit.Assert.assertEquals("a: bold only, b: bold and italic",
                listOf(true to false, true to true), engineStyles().drop(5))
            val italicInView = onField { field ->
                (5..6).map { i -> field.text.getSpans(i, i + 1, android.text.style.StyleSpan::class.java).any { it.style and android.graphics.Typeface.ITALIC != 0 && field.text.getSpanStart(it) <= i && field.text.getSpanEnd(it) > i } }
            }
            org.junit.Assert.assertEquals(listOf(false, true), italicInView)
            rule.runOnUiThread { model.textEditing = false }
            rule.waitForIdle()
            closeOpenDeck()                                                        // cleanUp deletes the presentation
        } finally {
            com.usesenko.app.office.editor.OfficeHardwareKeyboardOverride.attached = null
        }
    }

    /** Spec §6 at 360 dp and font scale 2.0: the bar's seven 48 dp buttons all lie inside the window, glyphs at their capped size. */
    @Test fun theKeyboardBarFitsASmallPhoneAtTheLargestFontScale() {
        val scale = com.usesenko.app.office.editor.shell("settings get system font_scale").trim().ifEmpty { "1.0" }
        com.usesenko.app.office.editor.OfficeHardwareKeyboardOverride.attached = false
        try {
            window("1080x2400", 480)
            fontScale("2.0")
            openNew()
            openTextEditor()
            val density = rule.activity.resources.displayMetrics.density
            val width = rule.activity.window.decorView.width
            org.junit.Assert.assertEquals("the window is 360 dp", 360f, width / density, 1f)
            listOf("bold", "italic", "underline", "strike", "bullets", "numbering", "hide").forEach { tag ->
                val node = bar(tag).assertIsDisplayed().assertHeightIsAtLeast(48.dp).assertWidthIsAtLeast(48.dp)
                node.assertWidthIsEqualTo(48.dp)
                val box = bounds("slides.keyboard.$tag")
                org.junit.Assert.assertTrue("$tag is inside the window: $box", box.left >= 0f && box.right <= width + 0.5f)
            }
            bar("bold").assert(SemanticsMatcher.expectValue(androidx.compose.ui.semantics.SemanticsProperties.ContentDescription, listOf("Bold")))
            rule.runOnUiThread { model.textEditing = false }
            rule.waitForIdle()
            closeOpenDeck()
        } finally {
            com.usesenko.app.office.editor.OfficeHardwareKeyboardOverride.attached = null
            com.usesenko.app.office.editor.resetWindow()
            fontScale(scale)
        }
    }

    private fun deleteFromMore() {
        rule.onNodeWithTag("slides.editor.more").performClick()
        rule.onNodeWithTag("slides.editor.delete").performClick()
        rule.onNodeWithTag("slides.delete.confirm").performClick()
    }
}
