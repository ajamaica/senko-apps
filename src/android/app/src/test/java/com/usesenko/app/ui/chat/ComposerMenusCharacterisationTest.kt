package com.usesenko.app.ui.chat

import com.usesenko.app.data.FileMentionIndex
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Characterisation of the composer's slash and @-mention menus, recorded on
 * the pre-rewrite ChatViewModelSlashExt / ChatViewModelMentionExt and kept
 * green across the chat-core rewrite. Every assertion reads the VM's own
 * StateFlows, so it pins the observable contract the composer depends on.
 */
class ComposerMenusCharacterisationTest {

    private val vm = ChatVmHarness.composerVm()
    private val show get() = ChatVmHarness.flow<Boolean>(vm, "_showSlashMenu").value
    private val filter get() = ChatVmHarness.flow<String>(vm, "_slashFilter").value
    private val selected get() = ChatVmHarness.flow<Int>(vm, "_slashMenuSelectedIndex").value
    private val caret get() = ChatVmHarness.flow<Int?>(vm, "_pendingCaret").value

    // ── slash: typed "/" path ─────────────────────────────────────────────

    @Test
    fun `typing a leading slash opens the menu with the rest as filter`() {
        vm.updateSlashMenuState("/comp")
        assertTrue(show)
        assertEquals("comp", filter)
        assertEquals(-1, selected)
    }

    @Test
    fun `full-width slash also opens the menu`() {
        vm.updateSlashMenuState("／mem")
        assertTrue(show)
        assertEquals("mem", filter)
    }

    @Test
    fun `typed path keeps spaces in the filter while under 30 chars`() {
        vm.updateSlashMenuState("/foo bar")
        assertTrue(show)
        assertEquals("foo bar", filter)
    }

    @Test
    fun `typed path closes on a newline or at 30 chars but keeps the old filter`() {
        vm.updateSlashMenuState("/abc")
        vm.slashMenuSetSelectedIndex(2)
        vm.updateSlashMenuState("/abc\n")
        assertFalse(show)
        assertEquals(-1, selected)
        assertEquals("abc", filter)
        vm.updateSlashMenuState("/" + "x".repeat(28))
        assertTrue(show)
        vm.updateSlashMenuState("/" + "x".repeat(29))
        assertFalse(show)
    }

    @Test
    fun `text without a slash closes the menu`() {
        vm.updateSlashMenuState("/a")
        vm.updateSlashMenuState("a")
        assertFalse(show)
    }

    // ── slash: button over content ────────────────────────────────────────

    @Test
    fun `button on an empty composer returns a bare slash without a caret`() {
        assertEquals("/", vm.showSlashMenuOverInput("   "))
        assertTrue(show)
        assertEquals("", filter)
        assertNull(caret)
        assertNull(vm.savedInputBeforeSlash)
    }

    @Test
    fun `button over text prepends a slash and saves the original`() {
        assertEquals("/ hello", vm.showSlashMenuOverInput("hello"))
        assertTrue(show)
        assertEquals("hello", vm.savedInputBeforeSlash)
        assertEquals(1, caret)
        assertEquals(1, vm.consumePendingCaret())
        assertNull(vm.consumePendingCaret())
    }

    @Test
    fun `button over text that already starts with a slash leaves it alone`() {
        assertEquals("/clear", vm.showSlashMenuOverInput("/clear"))
        assertTrue(show)
        assertEquals("clear", filter)
        assertNull(vm.savedInputBeforeSlash)
    }

    @Test
    fun `over-content filter is the token before the first whitespace`() {
        vm.showSlashMenuOverInput("hello world")
        vm.updateSlashMenuState("/me hello world")
        assertTrue(show)
        assertEquals("me", filter)
        vm.updateSlashMenuState("/memory\thello")
        assertEquals("memory", filter)
    }

    @Test
    fun `deleting the leading slash in over-content mode drops the saved text`() {
        vm.showSlashMenuOverInput("hello")
        vm.updateSlashMenuState("/abc hello")
        vm.updateSlashMenuState("abc hello")
        assertFalse(show)
        assertNull(vm.savedInputBeforeSlash)
        assertEquals("abc", filter)
        // Dismiss after that returns the live text, not the old original.
        assertEquals("abc hello", vm.dismissSlashMenu("abc hello"))
    }

    @Test
    fun `dismiss restores the saved original and places the caret at its end`() {
        vm.showSlashMenuOverInput("draft text")
        vm.updateSlashMenuState("/xy draft text")
        assertEquals("draft text", vm.dismissSlashMenu("/xy draft text"))
        assertFalse(show)
        assertEquals(10, caret)
        assertNull(vm.savedInputBeforeSlash)
        // Filter is not reset by dismiss.
        assertEquals("xy", filter)
    }

    @Test
    fun `dismiss after typing a slash clears the slash query`() {
        vm.updateSlashMenuState("/abc")
        assertEquals("", vm.dismissSlashMenu("/abc"))
        assertEquals("", vm.dismissSlashMenu("／abc"))
        assertEquals("plain", vm.dismissSlashMenu("plain"))
        assertNull(caret)
    }

    @Test
    fun `ending the slash session for a send resets everything and restores nothing`() {
        vm.showSlashMenuOverInput("hello")
        vm.updateSlashMenuState("/m hello")
        vm.slashMenuSetSelectedIndex(3)
        vm.endSlashSessionForSend()
        assertFalse(show)
        assertEquals("", filter)
        assertEquals(-1, selected)
        assertNull(vm.savedInputBeforeSlash)
        // A later dismiss can no longer resurrect the sent text.
        assertEquals("", vm.dismissSlashMenu(""))
    }

    // ── mention ───────────────────────────────────────────────────────────

    private fun entry(path: String) = FileMentionIndex.Entry(
        linuxPath = path,
        scope = FileMentionIndex.Scope.WORKSPACE,
        mountName = null,
        modifiedAt = 0L,
        isDirectory = false,
    )

    private val entries = listOf(entry("/var/senko/workspace/a.txt"), entry("/var/senko/workspace/b.md"), entry("/var/senko/shared/c"))
    private val mvm = ChatVmHarness.composerVm(mentionEntries = entries)
    private val mShow get() = ChatVmHarness.flow<Boolean>(mvm, "_showMentionMenu").value
    private val mFilter get() = ChatVmHarness.flow<String>(mvm, "_mentionFilter").value
    private val mSel get() = ChatVmHarness.flow<Int>(mvm, "_mentionSelectedIndex").value
    private val mAnchor get() = ChatVmHarness.flow<Int>(mvm, "_mentionAnchor").value

    @Test
    fun `an at sign at the start opens the picker with row zero selected`() {
        mvm.updateMentionMenuState("@rea", 4)
        assertTrue(mShow)
        assertEquals("rea", mFilter)
        assertEquals(0, mAnchor)
        assertEquals(0, mSel)
    }

    @Test
    fun `filter runs from the at sign to the caret only`() {
        mvm.updateMentionMenuState("see @readme now", 8)
        assertTrue(mShow)
        assertEquals("rea", mFilter)
        assertEquals(4, mAnchor)
    }

    @Test
    fun `full-width at sign also opens the picker`() {
        mvm.updateMentionMenuState("x ＠ab", 5)
        assertTrue(mShow)
        assertEquals("ab", mFilter)
        assertEquals(2, mAnchor)
    }

    @Test
    fun `an email address does not open the picker`() {
        mvm.updateMentionMenuState("foo@bar", 7)
        assertFalse(mShow)
    }

    @Test
    fun `whitespace between the at sign and caret closes the picker`() {
        mvm.updateMentionMenuState("@ab", 3)
        mvm.updateMentionMenuState("@ab cd", 6)
        assertFalse(mShow)
        assertEquals("", mFilter)
        assertEquals(-1, mAnchor)
        assertEquals(-1, mSel)
    }

    @Test
    fun `caret beyond the text is clamped`() {
        mvm.updateMentionMenuState("@ab", 99)
        assertTrue(mShow)
        assertEquals("ab", mFilter)
    }

    @Test
    fun `an open slash menu wins over the mention picker`() {
        mvm.updateMentionMenuState("@ab", 3)
        mvm.updateSlashMenuState("/x")
        mvm.updateMentionMenuState("/x @ab", 6)
        assertFalse(mShow)
    }

    @Test
    fun `an already open picker keeps its selection while the filter changes`() {
        mvm.updateMentionMenuState("@a", 2)
        mvm.mentionMenuDown()
        mvm.mentionMenuDown()
        mvm.updateMentionMenuState("@ab", 3)
        assertEquals(2, mSel)
    }

    @Test
    fun `an already open picker with no selection selects row zero`() {
        mvm.updateMentionMenuState("@a", 2)
        ChatVmHarness.flow<Int>(mvm, "_mentionSelectedIndex").value = -1
        mvm.updateMentionMenuState("@ab", 3)
        assertEquals(0, mSel)
    }

    @Test
    fun `up and down wrap around the candidate list`() {
        mvm.updateMentionMenuState("@", 1)
        mvm.mentionMenuUp()
        assertEquals(2, mSel)
        mvm.mentionMenuDown()
        assertEquals(0, mSel)
        mvm.mentionMenuDown()
        assertEquals(1, mSel)
        mvm.mentionMenuUp()
        assertEquals(0, mSel)
    }

    @Test
    fun `up and down are no-ops without candidates`() {
        val empty = ChatVmHarness.composerVm()
        empty.updateMentionMenuState("@", 1)
        empty.mentionMenuUp()
        empty.mentionMenuDown()
        assertEquals(0, ChatVmHarness.flow<Int>(empty, "_mentionSelectedIndex").value)
    }

    @Test
    fun `selecting replaces the whole token and closes the picker`() {
        mvm.updateMentionMenuState("open @rea.txt please", 9)
        val (text, newCaret) = mvm.selectMention(entries[1], "open @rea.txt please", 9)
        assertEquals("open @/var/senko/workspace/b.md  please", text)
        assertEquals(5 + "@/var/senko/workspace/b.md ".length, newCaret)
        assertFalse(mShow)
        assertEquals(-1, mAnchor)
    }

    @Test
    fun `selecting at the end appends a trailing space`() {
        mvm.updateMentionMenuState("@a", 2)
        val (text, newCaret) = mvm.selectMention(entries[0], "@a", 2)
        assertEquals("@/var/senko/workspace/a.txt ", text)
        assertEquals(text.length, newCaret)
    }

    @Test
    fun `selecting without an anchor returns the input unchanged`() {
        assertEquals("hi" to 1, mvm.selectMention(entries[0], "hi", 1))
    }

    @Test
    fun `selecting with a stale anchor past the text returns the input unchanged`() {
        mvm.updateMentionMenuState("hello @abc", 10)
        assertEquals("hi" to 2, mvm.selectMention(entries[0], "hi", 2))
        assertFalse(mShow)
    }

    @Test
    fun `return commits the highlighted row, or row zero when out of range`() {
        mvm.updateMentionMenuState("@x", 2)
        mvm.mentionMenuDown()
        assertEquals("@/var/senko/workspace/b.md ", mvm.executeSelectedMention("@x", 2)?.first)
        mvm.updateMentionMenuState("@x", 2)
        ChatVmHarness.flow<Int>(mvm, "_mentionSelectedIndex").value = 7
        assertEquals("@/var/senko/workspace/a.txt ", mvm.executeSelectedMention("@x", 2)?.first)
    }

    @Test
    fun `return without candidates falls through`() {
        val empty = ChatVmHarness.composerVm()
        empty.updateMentionMenuState("@x", 2)
        assertNull(empty.executeSelectedMention("@x", 2))
        assertTrue(ChatVmHarness.flow<Boolean>(empty, "_showMentionMenu").value)
    }

    @Test
    fun `dismissing a closed picker leaves the filter alone`() {
        ChatVmHarness.flow<String>(mvm, "_mentionFilter").value = "stale"
        mvm.dismissMentionMenu()
        assertEquals("stale", mFilter)
    }
}
