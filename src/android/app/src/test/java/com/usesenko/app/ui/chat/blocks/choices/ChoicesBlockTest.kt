package com.usesenko.app.ui.chat.blocks.choices

import com.usesenko.app.ui.chat.blocks.RichBlockRegistry
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.io.File

class ChoicesBlockTest {
    private fun fixture(name: String): String {
        val path = "shared/blocks/choices/fixtures/$name"
        return File("../../$path").takeIf { it.exists() }?.readText() ?: File("../../../$path").readText()
    }

    private fun parse(name: String) = requireNotNull(ChoicesBlock.parse(fixture(name))) { name }

    @Before fun setUp() { ChoicesLockStore.reset() }

    @Test fun parsesValidBlock() {
        val b = parse("valid.json")
        assertEquals("Which flight should I book?", b.prompt)
        assertEquals(listOf("8:05 AM · $120", "1:30 PM · $95"), b.options.map { it.label })
        assertEquals(listOf("Book the 8:05 flight", "1:30 PM · $95"), b.options.map { it.send })
        assertFalse(b.multi)
    }

    @Test fun parsesMultiBlock() {
        val b = parse("multi.json")
        assertTrue(b.multi)
        assertEquals(listOf("Umbrella", "Add sunscreen", "Jacket"), b.options.map { it.send })
    }

    @Test fun capsAndTruncates() {
        val b = parse("too_many_options.json")
        assertEquals(listOf("Option one with a label that is far too ", "Two", "Three", "Four", "Five", "Six"), b.options.map { it.label })
        assertEquals("x".repeat(500), b.options[1].send)
        assertEquals("Three", b.options[2].send)
        assertEquals("Four", b.options[3].send)
        assertEquals("P".repeat(200), b.prompt)
        assertFalse(b.multi)
    }

    @Test fun truncatesByCodePointsWithoutSplittingEmoji() {
        val json = """{"v":1,"options":[{"label":"${"😀".repeat(41)}"}]}"""
        val label = ChoicesBlock.parse(json)!!.options[0].label
        assertEquals("😀".repeat(40), label)
        assertEquals(40, label.codePointCount(0, label.length))
    }

    @Test fun rejectsPartialMalformedAndOversize() {
        assertNull(ChoicesBlock.parse(fixture("partial.txt")))
        assertNull(ChoicesBlock.parse(fixture("malformed.json")))
        val oversize = fixture("oversize.json")
        assertTrue(oversize.toByteArray(Charsets.UTF_8).size > ChoicesBlock.MAX_BYTES)
        assertNull(ChoicesBlock.parse(oversize))
        assertNull(ChoicesBlock.parse("[1, 2]"))
    }

    @Test fun textJoinsSendValuesInOptionOrder() {
        val b = parse("multi.json")
        assertEquals("Umbrella; Jacket", b.textFor(setOf(2, 0)))
        assertEquals("Add sunscreen", b.textFor(setOf(1, 9)))
    }

    @Test fun cardHeights() {
        assertEquals(176, ChoicesLayout.cardHeightDp(parse("valid.json")))
        assertEquals(276, ChoicesLayout.cardHeightDp(parse("multi.json")))
    }

    @Test fun singleSelectLocksOnSuccess() = runTest {
        val sent = mutableListOf<String>()
        val c = ChoicesController(parse("valid.json"), "k") { sent += it; true }
        c.tap(1)
        assertEquals(listOf("1:30 PM · $95"), sent)
        assertTrue(c.locked)
        assertEquals(setOf(1), c.selected)
        assertFalse(c.sending)
        c.tap(0)
        assertEquals("a locked card ignores taps", 1, sent.size)
        assertEquals(setOf(1), ChoicesLockStore.selection("k"))
    }

    @Test fun rejectedSendLeavesCardUnlocked() = runTest {
        var accept = false
        val c = ChoicesController(parse("valid.json"), "k") { accept }
        c.tap(0)
        assertFalse(c.locked)
        assertEquals(emptySet<Int>(), c.selected)
        assertNull(ChoicesLockStore.selection("k"))
        accept = true
        c.tap(0)
        assertTrue(c.locked)
    }

    @Test fun multiSelectTogglesAndSendsJoined() = runTest {
        val sent = mutableListOf<String>()
        val c = ChoicesController(parse("multi.json"), "m") { sent += it; true }
        c.tap(0); c.tap(2); c.tap(0)
        assertEquals(setOf(2), c.selected)
        assertTrue("toggling sends nothing", sent.isEmpty())
        c.tap(1)
        c.sendSelected()
        assertEquals(listOf("Add sunscreen; Jacket"), sent)
        assertTrue(c.locked)
    }

    @Test fun multiSelectSendWithNothingSelectedDoesNothing() = runTest {
        val sent = mutableListOf<String>()
        val c = ChoicesController(parse("multi.json"), "m") { sent += it; true }
        c.sendSelected()
        assertTrue(sent.isEmpty())
        assertFalse(c.locked)
    }

    @Test fun lockRestoredForSameCardInstanceOnly() = runTest {
        val key = ChoicesLockStore.key("msg-1", "b")
        ChoicesController(parse("valid.json"), key) { true }.tap(0)
        val again = ChoicesController(parse("valid.json"), key) { true }
        assertTrue(again.locked)
        assertEquals(setOf(0), again.selected)
        assertFalse(ChoicesController(parse("valid.json"), ChoicesLockStore.key("msg-2", "b")) { true }.locked)
    }

    @Test fun lockStoreEvictsOldest() {
        for (i in 0..ChoicesLockStore.MAX_ENTRIES) ChoicesLockStore.lock("k$i", setOf(0))
        assertNull(ChoicesLockStore.selection("k0"))
        assertEquals(setOf(0), ChoicesLockStore.selection("k${ChoicesLockStore.MAX_ENTRIES}"))
    }

    @Test fun choicesIsRegistered() {
        assertSame(ChoicesBlockRenderer, RichBlockRegistry.renderer("choices"))
        assertSame(ChoicesBlockRenderer, RichBlockRegistry.renderer("Choices"))
    }
}
