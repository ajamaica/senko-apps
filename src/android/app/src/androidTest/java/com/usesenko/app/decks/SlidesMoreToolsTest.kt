package com.usesenko.app.decks

import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.assertContentDescriptionEquals
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotSelected
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextReplacement
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.decks.office.SlideCatalogWords
import com.usesenko.app.decks.office.SlideMoreTools
import com.usesenko.app.decks.office.SlidesMoreTools
import com.usesenko.app.ui.theme.SenkoTheme
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** More Tools opens on the asking tab's group and searches; the typed form's colour field is swatches + Custom…. iOS twin: SlidesMoreToolsTests. */
@RunWith(AndroidJUnit4::class)
class SlidesMoreToolsTest {
    @get:Rule val rule = createComposeRule()
    private val app = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext as android.app.Application
    private val model get() = DeckModel.get(app)
    private var project: DeckModel.Project? = null
    private fun settle() = rule.waitUntil(20_000) { !model.busy }

    @Before fun open() {
        settle()
        if (model.opened) { rule.runOnUiThread { model.back() }; settle() }
        project = model.office { officeCreate() }
        rule.runOnUiThread { model.openID(project!!.id) }
        rule.waitUntil(20_000) { model.opened && !model.busy }
        rule.runOnUiThread { model.insertTextBox("Text") }
        settle()
    }

    @After fun close() {
        settle()
        if (model.opened) { rule.runOnUiThread { model.back() }; settle() }
        project?.let { p -> runCatching { model.office { officeDelete(p) } } }
    }

    @Test fun opensOnTheGroupAndSearches() {
        rule.setContent { SenkoTheme(darkTheme = false) { SlidesMoreTools(model, "Transitions") {} } }
        val transition = SlideMoreTools.entriesFor("transition.set", model.catalog).first()
        rule.onNodeWithTag(transition.testTag).assertExists()
        rule.onNodeWithTag("slides.moretools.search").performTextInput("Slide Size")
        rule.waitForIdle()
        assertTrue(rule.onAllNodesWithText("Slide Size").fetchSemanticsNodes().isNotEmpty())
    }

    /**
     * S4 Task 9: each row says its own name (its text), so a row the list's edge cuts still has one for TalkBack; the
     * German tablet audit found a cut row with none.
     */
    @Test fun everyRowSaysItsOwnName() {
        rule.setContent { SenkoTheme(darkTheme = false) { SlidesMoreTools(model, "Transitions") {} } }
        rule.waitForIdle()
        val row = Regex("""slides\.moretools\.\d+""")
        val rows = rule.onAllNodes(androidx.compose.ui.test.SemanticsMatcher("a More Tools row") { node ->
            node.config.getOrNull(androidx.compose.ui.semantics.SemanticsProperties.TestTag)?.let(row::matches) == true
        }).fetchSemanticsNodes()
        assertTrue("rows on screen", rows.isNotEmpty())
        for (node in rows) {
            val tag = node.config[androidx.compose.ui.semantics.SemanticsProperties.TestTag]
            val text = node.config.getOrNull(androidx.compose.ui.semantics.SemanticsProperties.Text)?.joinToString { it.text }
            val said = node.config.getOrNull(androidx.compose.ui.semantics.SemanticsProperties.ContentDescription)?.joinToString()
            assertTrue("$tag has a name", !said.isNullOrBlank())
            assertEquals("$tag says its text", text, said)
        }
    }

    /** The banner is one-shot for this screen's own runs: a failure from elsewhere (the tour's way) shows no banner here. */
    @Test fun aFailureFromElsewhereShowsNoBanner() {
        rule.setContent { SenkoTheme(darkTheme = false) { SlidesMoreTools(model, "Transitions") {} } }
        rule.runOnUiThread { model.command("no.such.command") }
        rule.waitUntil(20_000) { !model.busy && model.error != null }
        rule.waitForIdle()
        rule.onNodeWithTag("slides.moretools.error").assertDoesNotExist()
        rule.runOnUiThread { model.error = null }
    }

    /**
     * The screen path of the one-shot banner (SlidesOneShot is unit-tested): a field-less entry the engine refuses
     * ("Regroup": nothing to regroup) shows its failure here once, the screen stays open, and Dismiss hides the banner
     * and clears the model's error. iOS twin: SlidesMoreToolsTests.testAFailingOneShotEntryShowsItsErrorInTheSheet.
     */
    @Test fun aFailedTapShowsTheBannerAndDismissClearsIt() {
        val regroup = SlideMoreTools.entriesFor("arrange.regroup", model.catalog).first()
        assertTrue(!SlideMoreTools.needsForm(SlideMoreTools.control(regroup, model.catalog)!!))
        rule.setContent { SenkoTheme(darkTheme = false) { SlidesMoreTools(model, regroup.group) {} } }
        rule.onNodeWithTag("slides.moretools.error").assertDoesNotExist()
        rule.onNodeWithTag(regroup.testTag).performScrollTo().performClick()
        rule.waitUntil(20_000) { !model.busy && model.error != null }
        rule.waitUntil(5_000) { rule.onAllNodesWithTag("slides.moretools.error").fetchSemanticsNodes().isNotEmpty() }
        rule.onNodeWithTag("slides.moretools").assertExists()
        rule.onNodeWithTag("slides.moretools.error.dismiss").performClick()
        rule.waitForIdle()
        rule.onNodeWithTag("slides.moretools.error").assertDoesNotExist()
        assertNull("Dismiss clears this screen's failure from the model", model.error)
    }

    @Test fun colourFieldIsSwatchesThenCustom() {
        val solid = SlideMoreTools.entriesFor("shape.fill", model.catalog).first { it.label == "Solid fill" }
        rule.setContent { SenkoTheme(darkTheme = false) { DeckControlForm(model, SlideMoreTools.control(solid, model.catalog)!!) {} } }
        listOf("slides.form", "slides.form.apply", "slides.form.cancel", "slides.form.color.swatches", "slides.form.color.C00000", "slides.form.color.accent1", "slides.form.color.custom")
            .forEach { rule.onNodeWithTag(it).assertExists() }
        rule.onNodeWithTag("slides.form.color.code").assertDoesNotExist()
    }

    /**
     * Review m4: on a book-style fold (a vertical hinge down the middle) More Tools and a control's form open in one
     * pane, clear of the hinge (DeckDialog places them in DeckLayout.safeRegion).
     */
    @Test fun moreToolsAndFormsStayInOnePaneOfAFold() {
        val solid = SlideMoreTools.entriesFor("shape.fill", model.catalog).first { it.label == "Solid fill" }
        val metrics = app.resources.displayMetrics
        val hinge = DeckLayout.Rect(metrics.widthPixels / 2 - 10, 0, metrics.widthPixels / 2 + 10, metrics.heightPixels * 2)
        val showForm = androidx.compose.runtime.mutableStateOf(false)
        val origin = IntArray(2)
        rule.setContent {
            val view = androidx.compose.ui.platform.LocalView.current
            androidx.compose.runtime.SideEffect { view.rootView.getLocationOnScreen(origin) }
            androidx.compose.runtime.CompositionLocalProvider(LocalDeckHinges provides listOf(hinge)) {
                SenkoTheme(darkTheme = false) {
                    if (showForm.value) DeckControlForm(model, SlideMoreTools.control(solid, model.catalog)!!) {}
                    else SlidesMoreTools(model, "Transitions") {}
                }
            }
        }
        fun assertClear(tag: String) {
            rule.waitForIdle()
            val node = rule.onNodeWithTag(tag).fetchSemanticsNode()
            val left = node.positionOnScreen.x
            val right = left + node.size.width
            val hingeLeft = hinge.left + origin[0]
            val hingeRight = hinge.right + origin[0]
            assertTrue("$tag spans the hinge: $left..$right, hinge $hingeLeft..$hingeRight", right <= hingeLeft || left >= hingeRight)
            assertTrue("$tag is a pane wide: ${node.size.width} of ${metrics.widthPixels}", node.size.width >= hinge.left - 1)
        }
        assertClear("slides.moretools")
        rule.runOnUiThread { showForm.value = true }
        assertClear("slides.form")
    }

    /** Review lessons from iOS: swatches are named (not hex) for TalkBack, and an rgba code ticks its swatch. */
    @Test fun swatchesAreNamedAndAnRgbaCodeTicksItsSwatch() {
        val solid = SlideMoreTools.entriesFor("shape.fill", model.catalog).first { it.label == "Solid fill" }
        rule.setContent { SenkoTheme(darkTheme = false) { DeckControlForm(model, SlideMoreTools.control(solid, model.catalog)!!) {} } }
        rule.onNodeWithTag("slides.form.color.FFC000").assertContentDescriptionEquals(app.getString(com.usesenko.app.R.string.office_color_gold))
        rule.onNodeWithTag("slides.form.color.1F3864").assertContentDescriptionEquals(app.getString(com.usesenko.app.R.string.office_color_navy))
        // The form's current values arrive once (ui.formValues); type only after them so they can't overwrite the code.
        rule.waitUntil(10_000) { runCatching { rule.onNodeWithTag("slides.form.apply").assertIsEnabled() }.isSuccess }
        rule.onNodeWithTag("slides.form.color.custom").performScrollTo().performClick()
        rule.onNodeWithTag("slides.form.color.code").performScrollTo().performTextReplacement("#c00000ff")
        rule.waitForIdle()
        rule.onNodeWithTag("slides.form.color.C00000").assertIsSelected()
        rule.onNodeWithTag("slides.form.color.4472C4").assertIsNotSelected()
        rule.onNodeWithTag("slides.form.color.code").performTextReplacement("ACCENT2")
        rule.waitForIdle()
        rule.onNodeWithTag("slides.form.color.accent2").assertIsSelected()
        rule.onNodeWithTag("slides.form.color.C00000").assertIsNotSelected()
    }

    /**
     * The generated resources, not the JSON the JVM tests read: in German, SlideCatalogWords.of names a command, a group
     * and a field as command-names.json says, and the form's messages come from strings_decks.xml.
     */
    @Test fun theGeneratedTableNamesTheCatalogInGerman() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val configuration = android.content.res.Configuration(context.resources.configuration).apply { setLocale(java.util.Locale.GERMAN) }
        val german = context.createConfigurationContext(configuration).resources
        val words = SlideCatalogWords.of(german)
        assertEquals("Ausschneiden", words.word("Cut"))
        assertEquals("Zwischenablage", words.word("Clipboard"))
        assertEquals("Füllfarbe", words.word("Fill color"))
        assertEquals("A Brand New Command", words.word("A Brand New Command"))
        assertEquals("Pflichtfeld: Breite (pt)", DeckFormMessages.of(german).required(words.word("Width (points)")))
    }
}
