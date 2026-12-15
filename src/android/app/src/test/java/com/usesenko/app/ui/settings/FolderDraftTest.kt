package com.usesenko.app.ui.settings

import org.junit.Assert.*
import org.junit.Test
import com.usesenko.app.data.MountedFoldersStore
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.runCurrent

class FolderDraftTest {
    private val entry = MountedFoldersStore.Entry(name = "Vault A", sourceDisplayName = "Original",
        treeUri = "content://provider/tree/Vault")
    @Test fun screenAcceptsNamesTheStoreAcceptsIncludingSpaces() {
        for (name in listOf("Vault A", "资料", "  Vault A  ", "x".repeat(64), "x".repeat(65))) {
            assertTrue("Expected valid name: $name", isValidMountName(name))
        }
    }

    @Test fun screenRejectsNullCharacterInsteadOfSubmittingAnUnsaveableDraft() {
        for (name in listOf("", "   ", ".", "..", "a/b", "a\u0000b", "\n")) {
            assertFalse("Expected invalid name: $name", isValidMountName(name))
        }
    }

    @Test fun failedRenameStopsBeforeWriteIntentAndReportsFailure() = runTest {
        val calls = mutableListOf<String>()
        assertFalse(saveFolderDraft(entry, "New", false,
            rename = { _, _ -> calls += "rename"; false },
            setWrite = { _, _ -> calls += "write"; true }))
        assertEquals(listOf("rename"), calls)
    }

    @Test fun successfulSaveKeepsRenameThenWriteOrderAndAllowsNoOpWriteResult() = runTest {
        val calls = mutableListOf<String>()
        assertTrue(saveFolderDraft(entry, "New", false,
            rename = { _, name -> calls += name; true },
            setWrite = { _, _ -> calls += "write"; false }))
        assertEquals(listOf("New", "write"), calls)
    }

    @Test fun invalidAndUnchangedDraftsDoNotMutateStore() = runTest {
        val rename: suspend (String, String) -> Boolean = { _, _ -> error("unexpected rename") }
        val write: suspend (String, Boolean) -> Boolean = { _, _ -> error("unexpected write") }
        assertFalse(saveFolderDraft(entry, "..", false, rename, write))
        assertTrue(saveFolderDraft(entry, " Vault A ", true, rename, write))
    }

    @Test fun busyDraftRejectsDuplicateSubmissionAndFailureRetainsEveryField() = runTest {
        val draft = AddFolderDraft(entry.treeUri, "Vault A")
        draft.allowWrite = false
        val finish = CompletableDeferred<MountedFoldersStore.Entry?>()
        var calls = 0
        var dismissed = 0
        repeat(2) {
            draft.connect(this, "Could not connect", add = { calls++; finish.await() },
                onConnected = { dismissed++ })
        }
        assertTrue(draft.busy)
        runCurrent()
        assertEquals(1, calls)
        finish.complete(null)
        runCurrent()
        assertFalse(draft.busy)
        assertEquals("Vault A", draft.name)
        assertFalse(draft.allowWrite)
        assertEquals(entry.treeUri, draft.uri)
        assertEquals("Could not connect", draft.error)
        assertEquals(0, dismissed)
    }

    @Test fun aRefusalWithItsOwnReasonShowsThatReasonAndAnyOtherFailureTheGeneralOne() = runTest {
        val draft = AddFolderDraft(entry.treeUri, "Vault B")
        var reason: String? = "This folder is already connected."
        draft.connect(this, "Could not connect", add = { null }, onConnected = { fail("not connected") }, refusal = { reason })
        runCurrent()
        assertEquals("This folder is already connected.", draft.error)
        reason = null
        draft.connect(this, "Could not connect", add = { null }, onConnected = { fail("not connected") }, refusal = { reason })
        runCurrent()
        assertEquals("Could not connect", draft.error)
        // The reason is asked for only after the add has answered, and not when it threw.
        reason = "stale"
        draft.connect(this, "Could not connect", add = { error("disk") }, onConnected = { fail("not connected") }, refusal = { reason })
        runCurrent()
        assertEquals("Could not connect", draft.error)
    }
}
