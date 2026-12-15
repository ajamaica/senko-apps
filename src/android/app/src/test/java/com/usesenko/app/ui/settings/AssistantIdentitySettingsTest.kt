package com.usesenko.app.ui.settings

import com.usesenko.app.agent.SoulBodyLimitCheck
import com.usesenko.app.agent.SoulFile
import com.usesenko.app.agent.SoulIcon
import com.usesenko.app.agent.SoulMDParser
import com.usesenko.app.agent.SoulMetadata
import com.usesenko.app.agent.SoulStore
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test

class AssistantIdentitySettingsTest {
    private val original = SoulFile(SoulMetadata.DEFAULT.copy(name = "Senko", emoji = "legacy 🦊", style = "Warm", lang = "fr-CA", icon = "🐱"), "Keep it short.")

    @Test fun cleanChangeRevertAndLoad() {
        val editor = SoulIdentityDraft(original)
        assertFalse(editor.isDirty)
        editor.draft = original.copy(body = "Changed")
        assertTrue(editor.isDirty)
        editor.draft = original
        assertFalse(editor.isDirty)
        editor.draft = original.copy(body = "Changed")
        editor.load(original)
        assertEquals(original, editor.draft)
        assertFalse(editor.isDirty)
    }

    @Test fun normalizationRetainsPaddingLegacyEmojiCustomLanguageAndIcon() = runBlocking {
        val padded = original.copy(metadata = original.metadata.copy(name = " Senko "))
        val editor = SoulIdentityDraft(padded)
        assertFalse(editor.isDirty)
        editor.draft = padded.copy(body = "Changed")
        editor.save { assertEquals(padded.copy(body = "Changed"), it) }
        assertFalse(editor.isDirty)
        editor.draft = original.copy(metadata = original.metadata.copy(name = " \n ", emoji = "", lang = ""))
        assertEquals(SoulMetadata.DEFAULT.name, editor.saveValue.metadata.name)
        assertEquals(SoulMetadata.DEFAULT.emoji, editor.saveValue.metadata.emoji)
        assertEquals(SoulMetadata.DEFAULT.lang, editor.saveValue.metadata.lang)
        assertEquals("🐱", editor.saveValue.metadata.icon)
        assertFalse(SoulIdentityDraft(editor.draft).isDirty)
    }

    @Test fun failureAndCancellationLeaveBaselineAndDraftUntouched() = runBlocking {
        for (failure in listOf(IllegalStateException("disk"), CancellationException("cancelled"))) {
            val editor = SoulIdentityDraft(original)
            editor.draft = original.copy(body = "Unsaved")
            val changed = editor.draft
            try {
                editor.save { throw failure }
                fail("Save should fail")
            } catch (actual: Exception) { assertSame(failure, actual) }
            assertEquals(changed, editor.draft)
            assertTrue(editor.isDirty)
            editor.draft = original
            assertFalse(editor.isDirty)
        }
    }

    @Test fun delayedSaveCapturesFirstAndKeepsLaterDraftDirty() = runBlocking {
        val editor = SoulIdentityDraft(original)
        editor.draft = original.copy(body = "First")
        val started = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        var written: SoulFile? = null
        val job = launch {
            editor.save { snapshot ->
                written = snapshot
                started.complete(Unit)
                release.await()
            }
        }
        started.await()
        editor.draft = original.copy(body = "Second")
        release.complete(Unit)
        job.join()
        assertEquals("First", written?.body)
        assertEquals("Second", editor.draft.body)
        assertTrue(editor.isDirty)
        editor.draft = original.copy(body = "First")
        assertFalse(editor.isDirty)
    }

    @Test fun resetRemainsUnsavedUntilSave() = runBlocking {
        val editor = SoulIdentityDraft(original)
        editor.draft = SoulMDParser.parse(SoulStore.DEFAULT_CONTENT)
        assertTrue(editor.isDirty)
        editor.save { assertEquals(SoulMDParser.parse(SoulStore.DEFAULT_CONTENT), it) }
        assertFalse(editor.isDirty)
    }

    @Test fun nativeExactAndOverLimitsKeepMixedScriptPolicies() {
        val cjk = "中".repeat(1598) + "ab"
        assertEquals(SoulBodyLimitCheck.Ok, SoulStore.isOverLimit(cjk))
        assertEquals(SoulBodyLimitCheck.OverLimitChinese(1601, 1600), SoulStore.isOverLimit(cjk + "c"))
        val words = "word ".repeat(999) + "中"
        assertEquals(SoulBodyLimitCheck.Ok, SoulStore.isOverLimit(words))
        assertEquals(SoulBodyLimitCheck.OverLimitEnglish(1001, 1000), SoulStore.isOverLimit(words + " tail"))
    }

    @Test fun nativeEmojiNormalizationKeepsWholeLastGrapheme() {
        for (emoji in listOf("🐳", "👩🏽‍💻", "🇯🇵", "1️⃣")) {
            assertEquals(emoji, SoulIcon.normalizeEmojiInput("✨abc$emoji"))
        }
        assertEquals("", SoulIcon.normalizeEmojiInput("123 abc#*"))
    }

    @Test fun anUnloadedEditorKnowsItIsNotLoadedAndLoadingMarksIt() {
        val editor = SoulIdentityDraft(SoulFile(SoulMetadata.DEFAULT, ""))
        assertFalse(editor.loaded)
        editor.load(original)
        assertTrue(editor.loaded)
    }

    @Test fun aStoredIdentityChangedSinceTheLoadIsNoticedBeforeSave() {
        val editor = SoulIdentityDraft(SoulFile(SoulMetadata.DEFAULT, ""))
        editor.load(original)
        editor.draft = original.copy(body = "Mine")
        assertFalse(editor.storedChangedSinceLoad(original))
        // Only the blank-name normalisation differs: the same identity, not a change.
        assertFalse(editor.storedChangedSinceLoad(original))
        val rewritten = original.copy(body = "Written by the assistant meanwhile")
        assertTrue(editor.storedChangedSinceLoad(rewritten))
        editor.adoptStored(rewritten)
        assertEquals(rewritten, editor.draft)
        assertFalse(editor.isDirty)
        assertFalse(editor.storedChangedSinceLoad(rewritten))
    }
}
