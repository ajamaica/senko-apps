package com.usesenko.app.office.editor

import android.os.Bundle
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityNodeProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.R
import com.usesenko.app.office.docs.editor.DocsPos
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The WordCraft page as TalkBack sees it, on the real editor screen (SPEC.md "Accessibility"): the page is an editable
 * text TalkBack can move the caret in, each line is a node and a heading's first line is marked, a line's actions put
 * the caret at its start or end, Make Larger and Make Smaller are actions, and a selected picture's actions are named
 * buttons. Moved from the old editor's OfficeEditorAccessibilityTest (its table cells and chips were the old editor's).
 * iOS: DocsWordCraftEditorTests (VoiceOver), OfficeEditorAccessibility in the audits.
 */
@RunWith(AndroidJUnit4::class)
class OfficeEditorAccessibilityTest {
    private lateinit var support: OfficeEditorTestSupport
    private var editor: OpenedEditor? = null

    @Before fun setUp() {
        requireEnglishStrings()
        support = OfficeEditorTestSupport("office-editor-accessibility")
    }

    @After fun tearDown() {
        editor?.close()
        editor = null
    }

    /** The editor on a document whose body is [markdown], with TalkBack's paragraphs on (as touch exploration turns them on). */
    private fun open(markdown: String): Pair<OpenedEditor, AccessibilityNodeProvider> {
        val opened = openEditorScreen(support.store.create("Spoken", OfficeTestAssets.docx(markdown)))
        editor = opened
        onMain { opened.canvas.session.wantsParagraphs = true }
        opened.settle()
        val provider = onMain { opened.canvas.accessibilityNodeProvider } ?: throw AssertionError("no node provider with TalkBack's paragraphs")
        return opened to provider
    }

    private fun host(provider: AccessibilityNodeProvider): AccessibilityNodeInfo =
        onMain { provider.createAccessibilityNodeInfo(AccessibilityNodeProvider.HOST_VIEW_ID)!! }

    private fun line(provider: AccessibilityNodeProvider, index: Int): AccessibilityNodeInfo =
        onMain { provider.createAccessibilityNodeInfo(index) ?: throw AssertionError("no line $index") }

    @Test fun thePageIsAnEditableTextWithItsTextAndSelection() {
        val (opened, provider) = open("Dear Ana,\n\nThanks.")
        val info = host(provider)
        assertEquals(android.widget.EditText::class.java.name, info.className)
        assertTrue(info.isEditable)
        assertNull("the text speaks, not a description", info.contentDescription)
        assertTrue("the text: ${info.text}", info.text.toString().startsWith("Dear Ana,\nThanks."))
        val ids = info.actionList.map { it.id }
        assertTrue(AccessibilityNodeInfo.ACTION_SET_SELECTION in ids)
        assertTrue("Make Larger", R.id.docs_make_larger in ids)
        assertTrue("Make Smaller", R.id.docs_make_smaller in ids)
        // ACTION_SET_SELECTION moves WordCraft's caret.
        assertTrue(onMain {
            provider.performAction(AccessibilityNodeProvider.HOST_VIEW_ID, AccessibilityNodeInfo.ACTION_SET_SELECTION, Bundle().apply {
                putInt(AccessibilityNodeInfo.ACTION_ARGUMENT_SELECTION_START_INT, 5)
                putInt(AccessibilityNodeInfo.ACTION_ARGUMENT_SELECTION_END_INT, 8)
            })
        })
        opened.settle()
        val selection = host(provider)
        assertEquals(5, selection.textSelectionStart)
        assertEquals(8, selection.textSelectionEnd)
    }

    @Test fun eachLineIsANodeAndAHeadingIsMarked() {
        val (_, provider) = open("# Title\n\nBody text")
        assertEquals(2, host(provider).childCount)
        val title = line(provider, 0)
        assertEquals("Title", title.text.toString())
        assertTrue("a heading", title.isHeading)
        val body = line(provider, 1)
        assertEquals("Body text", body.text.toString())
        assertFalse(body.isHeading)
        assertTrue(body.isFocusable && body.isClickable)
        assertNotNull("Move Caret to End of Line", body.actionList.firstOrNull { it.id == R.id.docs_caret_line_end })
    }

    @Test fun aLinesActionsPutTheCaretAtItsStartOrEnd() {
        val (opened, provider) = open("One\n\nTwo words")
        assertTrue(onMain { provider.performAction(1, AccessibilityNodeInfo.ACTION_CLICK, null) })
        opened.settle()
        assertEquals(DocsPos(listOf(1), 0), onMain { opened.canvas.session.focus })
        assertTrue(onMain { provider.performAction(1, R.id.docs_caret_line_end, null) })
        opened.settle()
        assertEquals(DocsPos(listOf(1), "Two words".length), onMain { opened.canvas.session.focus })
    }

    @Test fun makeLargerAndSmallerAreActions() {
        val (opened, provider) = open("Text")
        val before = onMain { opened.canvas.userScale }
        assertTrue(onMain { provider.performAction(AccessibilityNodeProvider.HOST_VIEW_ID, R.id.docs_make_larger, null) })
        assertTrue(onMain { opened.canvas.userScale } > before)
        assertTrue(onMain { provider.performAction(AccessibilityNodeProvider.HOST_VIEW_ID, R.id.docs_make_smaller, null) })
        assertEquals(before, onMain { opened.canvas.userScale }, 0.01f)
    }

    @Test fun aSelectedPicturesActionsAreNamedButtons() {
        val opened = openEditorScreen(support.store.create("Picture", OfficeTestAssets.file("fixtures/08-image.docx").readBytes()))
        editor = opened
        check(runBlocking(Dispatchers.Main) { opened.canvas.session.selectPictureByTapping() }) { "no picture on page 0" }
        idle(500)
        waitFor { node("office.picture.actions") } ?: throw AssertionError("no picture actions")
        for ((tag, label) in listOf("office.picture.alt" to "Alt Text", "office.picture.replace" to "Replace", "office.picture.delete" to "Delete")) {
            val button = node(tag) ?: throw AssertionError("no $tag")
            val spoken = listOfNotNull(button.text, button.contentDescription).joinToString(" ") +
                (0 until button.childCount).mapNotNull(button::getChild).joinToString(" ") { listOfNotNull(it.text, it.contentDescription).joinToString(" ") }
            assertTrue("$tag says $label: \"$spoken\"", spoken.contains(label))
            assertTrue(tag, button.isClickable)
        }
    }
}
