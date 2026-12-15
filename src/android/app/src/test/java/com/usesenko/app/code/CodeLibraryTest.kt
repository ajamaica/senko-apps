package com.usesenko.app.code

import com.usesenko.app.code.core.CodeFeature
import com.usesenko.app.R
import com.usesenko.app.code.core.CodeCloneFailure
import com.usesenko.app.code.core.CodeFailure
import com.usesenko.app.code.ui.cloneFailureStrings
import com.usesenko.app.code.ui.CodeTreeGrants
import com.usesenko.app.code.ui.codeFailureString
import com.usesenko.app.code.ui.freeName
import com.usesenko.app.code.ui.suggestedCloneName
import com.usesenko.app.ui.sessions.ProductionTab
import com.usesenko.app.ui.sessions.productionTab
import com.usesenko.app.ui.sessions.productionTabs
import java.io.File
import javax.xml.parsers.DocumentBuilderFactory
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The Code library's pure rules (Phase 2 Task 4) on the JVM: the flagged Production tab, the clone dialog's suggested
 * name and the failure sentences (read from values/code_strings.xml). iOS twin: SenkoTests/Code/CodeLibraryTests.swift.
 */
class CodeLibraryTest {
    @Test
    fun productionOmitsCodeWithFlagOff() {
        assertEquals(listOf(ProductionTab.VIDEOS, ProductionTab.IMAGES, ProductionTab.TERMINAL), productionTabs(code = false))
        assertEquals(listOf(ProductionTab.VIDEOS, ProductionTab.IMAGES, ProductionTab.CODE, ProductionTab.TERMINAL), productionTabs(code = true))
        // A saved Code tab from a build with the flag on falls back to Videos when it is off.
        assertEquals(ProductionTab.VIDEOS, productionTab(ProductionTab.CODE, code = false))
        assertEquals(ProductionTab.CODE, productionTab(ProductionTab.CODE, code = true))
        assertEquals(ProductionTab.IMAGES, productionTab(ProductionTab.IMAGES, code = false))
    }

    @Test
    fun productionIncludesCodeWithTheShippingAvailability() {
        assertEquals(listOf(ProductionTab.VIDEOS, ProductionTab.IMAGES, ProductionTab.CODE, ProductionTab.TERMINAL), productionTabs(CodeFeature.isEnabled))
        assertEquals(ProductionTab.CODE, productionTab(ProductionTab.CODE, CodeFeature.isEnabled))
    }

    @Test
    fun cloneNameFromUrl() {
        assertEquals("senko", suggestedCloneName("https://github.com/ajamaica/senko.git", emptySet()))
        assertEquals("b", suggestedCloneName("https://x.org/a/b/", emptySet()))
        assertEquals("senko 2", suggestedCloneName("https://github.com/ajamaica/senko.git", setOf("senko")))
        assertEquals("senko 3", suggestedCloneName("https://github.com/ajamaica/senko", setOf("senko", "senko 2")))
        assertEquals("", suggestedCloneName("https://x.org/", emptySet()))
        assertEquals("", suggestedCloneName("", emptySet()))
        assertEquals("dotfiles", suggestedCloneName("https://x.org/a/.dotfiles.git", emptySet()))
        // Only percent-escapes are decoded: a plus stays a plus (as on iOS).
        assertEquals("c++", suggestedCloneName("https://github.com/someone/c++.git", emptySet()))
        assertEquals("my tool", suggestedCloneName("https://x.org/a/my%20tool.git", emptySet()))
        assertEquals("", suggestedCloneName("https://x.org/.git", emptySet()))
        // The unused-name rule both platforms share (iOS CodeCloneSheet.freeName).
        assertEquals("", freeName("", emptySet()))
        assertEquals("Project 2", freeName("Project", setOf("Project")))
    }

    @Test
    fun aPickedFoldersGrantGoesOnlyWhenNothingUsesIt() {
        val tree = "content://com.android.externalstorage.documents/tree/primary%3ASites"
        assertTrue(CodeTreeGrants.shouldRelease(tree, emptyList(), emptyList()))
        assertFalse(CodeTreeGrants.shouldRelease(tree, listOf(tree), emptyList()))
        assertFalse(CodeTreeGrants.shouldRelease(tree, emptyList(), listOf(tree)))
    }

    @Test
    fun aRepeatedPickKeepsTheGrantItJustTook() {
        val sites = "content://com.android.externalstorage.documents/tree/primary%3ASites"
        val notes = "content://com.android.externalstorage.documents/tree/primary%3ANotes"
        // The same folder picked again while its copy offer shows: nothing goes, whatever the result.
        assertEquals(emptyList<String>(), CodeTreeGrants.afterPick(sites, sites, CodeTreeGrants.PickOutcome.COPY_NEEDED))
        assertEquals(emptyList<String>(), CodeTreeGrants.afterPick(sites, sites, CodeTreeGrants.PickOutcome.OPENED))
        // Another folder replaces the offer: the old offer's grant goes.
        assertEquals(listOf(sites), CodeTreeGrants.afterPick(notes, sites, CodeTreeGrants.PickOutcome.COPY_NEEDED))
        assertEquals(listOf(sites), CodeTreeGrants.afterPick(notes, sites, CodeTreeGrants.PickOutcome.OPENED))
        assertEquals(emptyList<String>(), CodeTreeGrants.afterPick(notes, null, CodeTreeGrants.PickOutcome.OPENED))
    }

    @Test
    fun aFailedOpenGivesBackTheGrantItTook() {
        val sites = "content://com.android.externalstorage.documents/tree/primary%3ASites"
        val notes = "content://com.android.externalstorage.documents/tree/primary%3ANotes"
        assertEquals(listOf(notes), CodeTreeGrants.afterPick(notes, null, CodeTreeGrants.PickOutcome.FAILED))
        // The offer that still shows keeps its own grant; only the failed pick's goes.
        assertEquals(listOf(notes), CodeTreeGrants.afterPick(notes, sites, CodeTreeGrants.PickOutcome.FAILED))
        // A failed re-pick of the offer's own folder keeps it: the offer still needs it.
        assertEquals(emptyList<String>(), CodeTreeGrants.afterPick(sites, sites, CodeTreeGrants.PickOutcome.FAILED))
    }

    @Test
    fun cloneFailureMessages() {
        val url = "https://someone:secret@github.com/tidepool-notes/harbor.git"
        val name = suggestedCloneName(url, emptySet())
        assertEquals("harbor", name)
        val english = englishStrings()
        val titles = mutableSetOf<String>()
        for (failure in CodeCloneFailure.entries) {
            val (titleId, messageId) = cloneFailureStrings(failure)
            val title = english.getValue(resourceName(titleId))
            val message = english.getValue(resourceName(messageId)).replace("%1\$s", name)
            assertTrue("$failure title", title.isNotBlank())
            assertTrue("$failure message", message.isNotBlank())
            for (text in listOf(title, message)) {
                for (part in listOf(url, "github.com", "secret", "someone")) assertFalse("$failure: $text", part in text)
            }
            titles += title
        }
        assertEquals("each failure reads differently", CodeCloneFailure.entries.size, titles.size)
        assertTrue("%1\$s" in english.getValue(resourceName(cloneFailureStrings(CodeCloneFailure.NAME_TAKEN).second)))
    }

    @Test
    fun everyCodeFailureHasAMessage() {
        val english = englishStrings()
        val failures = listOf(CodeFailure.InvalidPath, CodeFailure.InvalidName, CodeFailure.NameTaken, CodeFailure.Stale,
            CodeFailure.DiskChanged, CodeFailure.NotOpen, CodeFailure.ReadOnly, CodeFailure.Binary, CodeFailure.Limit,
            CodeFailure.Storage("rename failed")) + CodeCloneFailure.entries.map { CodeFailure.Clone(it) }
        for (failure in failures) assertTrue("$failure", english.getValue(resourceName(codeFailureString(failure))).isNotBlank())
    }

    private fun resourceName(id: Int): String =
        R.string::class.java.fields.first { it.getInt(null) == id }.name

    private fun englishStrings(): Map<String, String> {
        val file = listOf(File("src/main/res/values/code_strings.xml"), File("app/src/main/res/values/code_strings.xml"))
            .first { it.isFile }
        val document = DocumentBuilderFactory.newInstance().newDocumentBuilder().parse(file)
        val nodes = document.getElementsByTagName("string")
        return (0 until nodes.length).associate { index ->
            val node = nodes.item(index)
            node.attributes.getNamedItem("name").nodeValue to node.textContent.replace("\\'", "'")
        }
    }
}
