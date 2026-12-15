package com.usesenko.app.data

import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.cancel
import kotlinx.coroutines.test.runTest
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

class MountedFoldersStoreTest {
    @get:Rule val temp = TemporaryFolder()
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }

    private fun store(
        initial: List<MountedFoldersStore.Entry> = emptyList(),
        resolve: suspend (String) -> String? = { "/storage/Vault" },
        probe: (String) -> Boolean = { true },
        release: (String) -> Unit = {},
        write: suspend (File, String) -> Unit = { file, text -> file.writeText(text) },
    ): MountedFoldersStore {
        val file = temp.newFile()
        file.writeText(json.encodeToString(initial))
        return MountedFoldersStore(file, resolve, { "Original" }, probe, release, write)
    }

    private fun entry(name: String = "Vault A", path: String? = "/storage/Vault") =
        MountedFoldersStore.Entry(id = "fixed-id", name = name, sourceDisplayName = "Original",
            treeUri = "content://provider/tree/Vault", createdAt = 123L, resolvedHostPath = path)

    @Test fun legacyEntryRetainsIdentityEpochAndDefaultPermissions() {
        val entry = json.decodeFromString<MountedFoldersStore.Entry>("""{
          "id":"fixed-id","name":"Vault A","sourceDisplayName":"Original",
          "treeUri":"content://com.android.externalstorage.documents/tree/primary%3ADocuments%2FVault",
          "createdAt":123,"unknownFutureField":true
        }""")
        assertEquals("fixed-id", entry.id)
        assertEquals("Vault A", entry.name)
        assertEquals("Original", entry.sourceDisplayName)
        assertEquals(123L, entry.createdAt)
        assertNull(entry.resolvedHostPath)
        assertTrue(entry.isWritable)
        assertTrue(entry.userAllowWrite)
    }

    @Test fun roundTripPreservesUnicodePathsDatesAndAllPermissionCombinations() {
        for (sourceWritable in listOf(false, true)) {
            for (allowWrite in listOf(false, true)) {
                val entry = MountedFoldersStore.Entry(
                    id = "fixed-id", name = "资料 📁", sourceDisplayName = "Original/文件",
                    treeUri = "content://provider/tree/资料", createdAt = 123L,
                    isWritable = sourceWritable, userAllowWrite = allowWrite,
                    resolvedHostPath = "/storage/emulated/0/Documents/资料",
                )
                val decoded = json.decodeFromString<MountedFoldersStore.Entry>(json.encodeToString(entry))
                assertEquals(entry, decoded)
                assertEquals(sourceWritable && allowWrite, decoded.effectiveWritable)
            }
        }
    }

    @Test fun normalizerRetainsTheStoresTrimAndUtf16LengthPolicy() {
        listOf("", "  ", ".", "..", "a/b", "a\u0000b", "\n").forEach {
            assertNull(it, normalizedMountName(it))
        }
        listOf("Vault A", "资料", "x".repeat(64)).forEach {
            assertEquals(it, normalizedMountName(" $it "))
        }
        assertEquals("x".repeat(64), normalizedMountName("x".repeat(65)))
        assertEquals(64, normalizedMountName("x".repeat(63) + "😀")!!.length)
        assertTrue(normalizedMountName("x".repeat(63) + "😀")!!.last().isHighSurrogate())
    }

    @Test fun aFolderStoredWithALineBreakInItsNameIsKeptUnderItsOneLineName() {
        fun entry(id: String, name: String) = MountedFoldersStore.Entry(
            id = id, name = name, sourceDisplayName = "Original", treeUri = "content://provider/tree/$id",
        )
        // Saved by an earlier build, which accepted a line break inside a name.
        val kept = MountedFoldersStore.acceptable(listOf(entry("one", "Work\nshared"), entry("two", "Plain")))
        assertEquals(listOf("Work shared", "Plain"), kept.map { it.name })
        assertEquals(listOf("one", "two"), kept.map { it.id })
        assertEquals("content://provider/tree/one", kept.first().treeUri)
        // Two folders whose names become the same keep both: the later one takes a free number.
        val both = MountedFoldersStore.acceptable(listOf(
            entry("a", "Work\nshared"), entry("b", "work shared"), entry("c", "Work\r\nshared"), entry("d", "Work shared 2"),
        ))
        assertEquals(listOf("a", "b", "c", "d"), both.map { it.id })
        assertEquals(4, both.map { it.name.lowercase() }.toSet().size)
        // Names stored as they are keep them; a converted name that would meet one takes a free number.
        assertEquals("work shared", both[1].name)
        assertEquals("Work shared 2", both[3].name)
        assertEquals(listOf("Work shared 3", "Work shared 4"), listOf(both[0].name, both[2].name))
        // Alone, a converted name keeps its one-line form.
        assertEquals("Work shared", MountedFoldersStore.acceptable(listOf(entry("a", "Work\nshared"))).single().name)
        // The number keeps the name within 64 characters.
        val long = MountedFoldersStore.acceptable(listOf(entry("x", "y".repeat(30) + "\n" + "z".repeat(33)),
            entry("y", "y".repeat(30) + " " + "z".repeat(33))))
        assertEquals(2, long.size)
        assertTrue(long.all { it.name.length <= 64 })
        // A name that was not valid then is still left out.
        assertEquals(emptyList<String>(), MountedFoldersStore.acceptable(listOf(entry("three", " padded "))).map { it.name })
    }

    @Test fun entriesAndCallbackWaitForDiskCompletion() = runTest {
        val enteredWrite = CompletableDeferred<Unit>()
        val finishWrite = CompletableDeferred<Unit>()
        val store = store(listOf(entry()), write = { _, _ ->
            enteredWrite.complete(Unit)
            finishWrite.await()
        })
        var callbacks = 0
        store.onChange = { callbacks++ }
        val result = async { store.rename("fixed-id", "Renamed") }
        enteredWrite.await()
        assertEquals("Vault A", store.entries.value.single().name)
        assertEquals(0, callbacks)
        finishWrite.complete(Unit)
        assertTrue(result.await())
        assertEquals("Renamed", store.entries.value.single().name)
        assertEquals(1, callbacks)
    }

    @Test fun failedDiskWriteRetainsPublishedStateAndDoesNotNotifyConsumer() = runTest {
        val store = store(listOf(entry()), write = { _, _ -> error("disk full") })
        val seen = mutableListOf<String>()
        store.onChange = { seen += store.entries.value.single().name }
        val before = store.entries.value
        assertFalse(store.rename("fixed-id", "Renamed"))
        assertSame(before, store.entries.value)
        assertEquals("Vault A", store.entries.value.single().name)
        assertTrue(seen.isEmpty())
    }

    @Test fun validAbsentAndUnchangedRenameStillCommitButUnchangedToggleDoesNot() = runTest {
        var writes = 0
        val store = store(listOf(entry()), write = { _, _ -> writes++ })
        var callbacks = 0
        store.onChange = { callbacks++ }
        assertTrue(store.rename("missing", "Unused"))
        assertTrue(store.rename("fixed-id", "Vault A"))
        assertFalse(store.setUserAllowWrite("fixed-id", true))
        assertFalse(store.remove("missing"))
        store.refreshWritability()
        assertEquals(2, writes)
        assertEquals(2, callbacks)
    }

    @Test fun renameAndWriteIntentKeepTwoOrderedRuntimeCallbacks() = runTest {
        val store = store(listOf(entry()))
        val snapshots = mutableListOf<Pair<String, Boolean>>()
        store.onChange = { store.entries.value.single().let { snapshots += it.name to it.userAllowWrite } }
        assertTrue(store.rename("fixed-id", "New"))
        assertTrue(store.setUserAllowWrite("fixed-id", false))
        assertEquals(listOf("New" to true, "New" to false), snapshots)
    }

    @Test fun removeReleasesGrantAfterPersistenceAndPublication() = runTest {
        lateinit var store: MountedFoldersStore
        var released = false
        var persisted = false
        store = store(listOf(entry()), write = { file, text ->
            file.writeText(text)
            persisted = true
        }, release = {
            assertEquals(entry().treeUri, it)
            assertTrue(persisted)
            assertTrue(store.entries.value.isEmpty())
            released = true
        })
        store.onChange = { assertTrue(released); assertTrue(store.entries.value.isEmpty()) }
        assertTrue(store.remove("fixed-id"))
    }

    @Test fun cancellationAfterWriterCompletesPublishesCommittedStateBeforePropagating() = runTest {
        var persisted: String? = null
        val store = store(listOf(entry()), write = { file, text ->
            file.writeText(text)
            persisted = text
            currentCoroutineContext().cancel(CancellationException("cancelled after commit"))
        })
        var callbacks = 0
        store.onChange = { callbacks++ }
        try {
            store.rename("fixed-id", "Renamed")
            fail("Cancellation must propagate")
        } catch (_: CancellationException) {
            assertEquals("Renamed", json.decodeFromString<List<MountedFoldersStore.Entry>>(persisted!!).single().name)
            assertEquals("Renamed", store.entries.value.single().name)
            assertEquals(1, callbacks)
        }
    }

    @Test fun loadedNullPathsBecomeReadOnlyWithoutLosingIntent() = runTest {
        val old = entry("old " + "x".repeat(60), path = null)
        val store = store(listOf(old), probe = { error("null path must not be probed") })
        assertEquals(old, store.entries.value.single())
        store.refreshWritability()
        assertEquals(old.name, store.entries.value.single().name)
        assertFalse(store.entries.value.single().isWritable)
        assertTrue(store.entries.value.single().userAllowWrite)
    }

    @Test fun addUsesNormalizedCollisionAndCapacityBeforeResolvingProvider() = runTest {
        var resolutions = 0
        val existing = entry("x".repeat(64))
        val store = store(listOf(existing), resolve = { resolutions++; "/storage/Vault" })
        assertNull(store.add("content://provider/tree/new", "X".repeat(65)))
        assertEquals(0, resolutions)
        val full = store((1..10).map { entry("Vault $it").copy(id = "$it") },
            resolve = { resolutions++; "/storage/Vault" })
        assertNull(full.add("content://provider/tree/new", "New"))
        assertEquals(0, resolutions)
    }

    @Test fun addRejectsUnresolvedPathAndRetainsIntentWhenProbeIsReadOnly() = runTest {
        assertNull(store(resolve = { null }).add("content://provider/tree/new", "New"))
        val added = store(probe = { false }).add("content://provider/tree/new", " Vault A ", true)!!
        assertEquals("Vault A", added.name)
        assertEquals("Original", added.sourceDisplayName)
        assertFalse(added.isWritable)
        assertTrue(added.userAllowWrite)
    }

    // ── The store file is checked on load like an add or a rename ────────────

    private val external = "content://com.android.externalstorage.documents/tree/"

    @Test fun loadDropsEntriesWhoseNameCouldNotHaveBeenAdded() {
        val bad = listOf("a/b", "..", ".", "", "   ", "a\u0000b", "/", "../up")
        val stored = bad.mapIndexed { index, name -> entry(name).copy(id = "bad-$index") } +
            entry("Good").copy(id = "good")
        val loaded = store(stored).entries.value
        assertEquals(listOf("Good"), loaded.map { it.name })
        assertEquals("good", loaded.single().id)
    }

    @Test fun loadKeepsTheFirstOfTwoEntriesWithOneNameIgnoringCase() {
        val first = entry("Twin").copy(id = "first", userAllowWrite = false)
        val second = entry("TWIN").copy(id = "second", resolvedHostPath = "/storage/Other")
        val third = entry("twin").copy(id = "third")
        val other = entry("Other").copy(id = "other")
        val loaded = store(listOf(first, second, other, third)).entries.value
        assertEquals(listOf("first", "other"), loaded.map { it.id })
        assertFalse(loaded.first().effectiveWritable)
        assertEquals("/storage/Vault", loaded.first().resolvedHostPath)
    }

    @Test fun loadRejectsATreeAddressThatClimbsOrHasNoVolume() {
        val refused = listOf(
            "primary%3ADocs%2F..%2F..%2Fdata", "primary%3A..", "primary%3A..%2FDocs", "primary%3ADocs%2F..",
            "primary%3ADocs%2F%2E%2E%2Fx", "primary%3A%2e%2e", "%3ADocs", "%3A", "primary%3ADocs%2F%ZZ",
        )
        val accepted = listOf(
            "primary%3ADocs", "primary%3A", "primary", "1A2B-3C4D%3AMusic%2FLive", "primary%3Aa..b%2F...%2F..c",
            "primary%3ADocs%2FA+B",
        )
        val stored = (refused + accepted).mapIndexed { index, id ->
            entry("Folder $index").copy(id = id, treeUri = external + id)
        } + entry("Elsewhere").copy(id = "odd", treeUri = "not a tree address")
        val loaded = store(stored).entries.value
        assertEquals(accepted + "odd", loaded.map { it.id })
    }

    @Test fun addRefusesATreeAddressThatClimbsOrHasNoVolumeBeforeResolvingIt() = runTest {
        var resolutions = 0
        val store = store(resolve = { resolutions++; "/storage/Vault" })
        assertNull(store.add(external + "primary%3ADocs%2F..%2F..", "Climb"))
        assertNull(store.add(external + "%3ADocs", "NoVolume"))
        assertEquals(0, resolutions)
        assertNotNull(store.add(external + "primary%3ADocs", "Docs"))
        assertEquals(1, resolutions)
    }

    @Test fun aLoadThatDroppedEntriesDoesNotRewriteTheFileUntilTheNextChange() = runTest {
        var writes = 0
        val store = store(listOf(entry("a/b").copy(id = "bad"), entry("Good").copy(id = "good")), write = { _, _ -> writes++ })
        assertEquals(listOf("good"), store.entries.value.map { it.id })
        assertEquals(0, writes)
        assertTrue(store.rename("good", "Better"))
        assertEquals(1, writes)
        assertEquals(listOf("Better"), store.entries.value.map { it.name })
    }

    @Test fun loadKeepsOnlyNamesThatAnAddWouldHaveStoredAsTheyAre() {
        val stored = listOf(
            entry(" Padded").copy(id = "lead"), entry("Padded ").copy(id = "trail"), entry("\tTabbed").copy(id = "tab"),
            entry("x".repeat(65)).copy(id = "long"), entry("x".repeat(64)).copy(id = "longest"), entry("Plain").copy(id = "plain"),
        )
        assertEquals(listOf("longest", "plain"), store(stored).entries.value.map { it.id })
    }

    @Test fun loadKeepsNoMoreEntriesThanTheStoreAllows() {
        val stored = (1..MountedFoldersStore.MAX_MOUNTS + 3).map { entry("Vault $it", path = "/storage/$it").copy(id = "$it") }
        val loaded = store(stored).entries.value
        assertEquals((1..MountedFoldersStore.MAX_MOUNTS).map { "$it" }, loaded.map { it.id })
        // Entries that were dropped for another reason do not use up the room.
        val mixed = listOf(entry("a/b").copy(id = "bad")) + stored
        assertEquals((1..MountedFoldersStore.MAX_MOUNTS).map { "$it" }, store(mixed).entries.value.map { it.id })
    }

    @Test fun addRefusesAFolderThatIsAlreadyConnectedUnderAnotherName() = runTest {
        val real = temp.newFolder("Vault")
        val alias = File(temp.root, "alias")
        java.nio.file.Files.createSymbolicLink(alias.toPath(), real.toPath())
        var writes = 0
        val store = store(
            listOf(entry("First", path = real.path)),
            // The second address reaches the same folder by another spelling.
            resolve = { if (it.endsWith("same")) File(alias, "../alias/.").path else File(temp.root, "Else").path },
            write = { _, _ -> writes++ },
        )
        assertNull(store.lastAddRefusal)
        assertNull(store.add(external + "primary%3Asame", "Second"))
        assertEquals(MountedFoldersStore.AddRefusal.AlreadyConnected, store.lastAddRefusal)
        assertEquals(0, writes)
        assertEquals(listOf("First"), store.entries.value.map { it.name })
        // Another folder is fine, and clears the reason; other refusals are not this one.
        assertNotNull(store.add(external + "primary%3Aother", "Second"))
        assertNull(store.lastAddRefusal)
        assertNull(store.add(external + "primary%3Athird", "second"))
        assertEquals(MountedFoldersStore.AddRefusal.Other, store.lastAddRefusal)
    }

    @Test fun theWritabilityCheckProbesOnlyTheValidatedFolderNeverTheStoredPath() = runTest {
        val probed = mutableListOf<String>()
        val store = store(
            listOf(entry("Granted", path = "/stored/granted").copy(id = "granted"), entry("Revoked", path = "/stored/revoked").copy(id = "revoked", isWritable = true)),
            probe = { probed += it; true },
        )
        store.validatedPath = { if (it.id == "granted") "/validated/granted" else null }
        store.refreshWritability()
        // No grant: no probe file is created anywhere, and the folder reads as not writable.
        assertEquals(listOf("/validated/granted"), probed)
        assertEquals(listOf(true, false), store.entries.value.map { it.isWritable })
    }
}
