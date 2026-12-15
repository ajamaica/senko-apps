package com.usesenko.app.data.repository

import com.usesenko.app.data.model.*
import org.junit.Assert.*
import org.junit.Test

class ProviderRepositorySelectionTest {
    private fun fixture(): ProviderRepositoryLoadGuardTest.Fixture = ProviderRepositoryLoadGuardTest.Fixture(false).also {
        assertTrue(it.repository.ensureConfigLoaded())
    }
    private fun entry(id: String, name: String = id, hidden: Boolean = false) =
        ModelEntry("p", LLMModel(id, name, "Vendor"), uuid = "p/$id", isHidden = hidden)

    @Test fun pickersRankBaseFieldsWhileKeepingDisabledProviderDetailsReadable() {
        val h = fixture(); val r = h.repository
        val a = entry("custom-a", "Same").copy(overrides = ModelOverrides(displayName = "ZZZ"))
        val b = entry("custom-b", "Same").copy(overrides = ModelOverrides(displayName = "AAA"))
        val hidden = entry("custom-hidden", "AAA", true)
        r.addEntry(b); r.addEntry(a); r.addEntry(hidden)
        assertEquals(listOf(hidden.id, a.id, b.id), r.entriesFor("p").filter { it.baseModel.id.startsWith("custom-") }.map { it.id })
        assertEquals(listOf(a.id, b.id), r.visibleEntries("p").filter { it.baseModel.id.startsWith("custom-") }.map { it.id })
        r.updateInstance(r.instance("p")!!.copy(isEnabled = false))
        assertFalse(r.entriesFor("p").isEmpty()); assertTrue(r.allVisibleEntries().isEmpty())
    }
    @Test fun lastUsedSelectionTracksVisibilityAndFreshPublications() {
        val r = fixture().repository; val a = entry("custom-a")
        r.addEntry(a); r.lastUsedEntryId = a.id; assertEquals(a, r.lastUsedVisibleEntry())
        r.updateEntry(a.copy(isHidden = true)); assertNull(r.lastUsedVisibleEntry())
        r.updateEntry(a); assertSame(r.config.value.modelEntries.first { it.id == a.id }, r.lastUsedVisibleEntry())
        r.removeEntry(a.id); assertNull(r.lastUsedVisibleEntry())
    }
    @Test fun titleRoutingSkipsHiddenMembersAndUsesStoredCredential() {
        val h = fixture(); val r = h.repository
        val hidden = entry("hidden", hidden = true); val visible = entry("visible")
        r.addEntry(hidden); r.addEntry(visible)
        val g = ModelGroup("title", "Title", mutableListOf(hidden.id, "missing", visible.id, visible.id))
        r.addGroup(g); r.defaultSubGroupId = g.id
        assertEquals(listOf(hidden, visible, visible), r.enabledMemberEntries(g))
        assertEquals(listOf(visible, visible), r.availableMemberEntries(g))
        assertEquals(visible, r.resolveTitleSubEntry())
        r.updateInstance(r.instance("p")!!.copy(isEnabled = false)); assertNull(r.resolveTitleSubEntry())
    }
    @Test fun newChatUsesEffectiveTextModalityAfterRepositoryEdits() {
        val r = fixture().repository
        val text = entry("text"); val image = entry("image").copy(overrides = ModelOverrides(outputModalities = listOf("image")))
        r.addEntry(text); r.addEntry(image); assertEquals(text, r.newestProviderNewestTextEntry())
        r.updateEntry(image.copy(overrides = ModelOverrides(outputModalities = listOf("text"))))
        assertEquals(image.id, r.newestProviderNewestTextEntry()?.id)
    }
}
