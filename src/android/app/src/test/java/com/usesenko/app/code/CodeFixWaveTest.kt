package com.usesenko.app.code

import com.usesenko.app.code.core.CodeAutosave
import com.usesenko.app.code.core.CodeFailure
import com.usesenko.app.code.core.CodeFailureException
import com.usesenko.app.code.core.CodeFailures
import com.usesenko.app.code.core.CodeLiveWorkspaces
import com.usesenko.app.code.core.CodeNative
import com.usesenko.app.code.core.CodeProjectId
import com.usesenko.app.code.core.CodeProjectLocation
import com.usesenko.app.code.core.CodeSearchError
import com.usesenko.app.code.core.CodeSearchModel
import com.usesenko.app.code.core.CodeSkipReason
import com.usesenko.app.code.core.CodeStore
import com.usesenko.app.office.core.OfficeDocumentId
import com.usesenko.app.office.sheets.ask.SheetsEditorHostTest
import java.io.File
import java.nio.file.Files
import java.util.UUID
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/**
 * The final-review fix wave's host-side rules, on the JVM: failures by the engine's stable code, the registry never
 * written over when unreadable, recovery copies, the trash purge, one workspace per project, and autosave keeping a
 * failed save pending. Engine-backed cases are in androidTest CodeFixWaveDeviceTest. iOS twin:
 * SenkoTests/Code/CodeFixWaveTests.swift.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class CodeFixWaveTest {
    private lateinit var base: File

    @Before
    fun setUp() {
        base = Files.createTempDirectory("CodeFixWaveTest").toFile().canonicalFile
        OfficeDocumentId.attributes = SheetsEditorHostTest.NioAttributes
    }

    @After
    fun tearDown() {
        OfficeDocumentId.attributes = OfficeDocumentId.OsAttributes
        base.deleteRecursively()
    }

    private fun store(movedAt: (File) -> Long = { it.lastModified() }) =
        CodeStore(File(base, "Library"), File(base, "AppData"), File(base, "Trash"), movedAt)

    private fun failure(status: Int, body: String): Exception =
        CodeFailure.from(CodeFailures.bridgeFailure(status, body.toByteArray(), 0))

    private fun Exception.failure(): CodeFailure? = (this as? CodeFailureException)?.failure

    @Test
    fun failuresMapByCodeNeverByText() {
        // The English says "already exists" but the code is what counts, and the other way round.
        assertEquals(CodeFailure.NameTaken, failure(CodeNative.INVALID, """{"code":"exists","message":"x"}""").failure())
        assertEquals(CodeFailure.ReadOnly, failure(CodeNative.INVALID, """{"code":"readOnly","message":"x"}""").failure())
        assertEquals(CodeFailure.Binary, failure(CodeNative.INVALID, """{"code":"binary","message":"x"}""").failure())
        assertEquals(CodeFailure.InvalidPath, failure(CodeNative.INVALID, """{"code":"escapes","message":"x"}""").failure())
        assertEquals(CodeFailure.InvalidPath, failure(CodeNative.INVALID, """{"code":"badPath","message":"x"}""").failure())
        assertEquals(CodeFailure.InvalidName, failure(CodeNative.INVALID, """{"code":"badName","message":"x"}""").failure())
        assertEquals(CodeFailure.Busy, failure(CodeNative.INVALID, """{"code":"busy","message":"x"}""").failure())
        assertNull(failure(CodeNative.INVALID, """{"code":"badRequest","message":"already exists"}""").failure())
        assertEquals(CodeFailure.Limit, failure(CodeNative.LIMIT, "").failure())
        // A status-only answer, and an unreadable body, carry no code.
        val bare = CodeFailures.bridgeFailure(CodeNative.INVALID, ByteArray(0), 3)
        assertNull(bare.code)
        assertEquals(3, bare.revision)
        assertNull(CodeFailures.bridgeFailure(CodeNative.INVALID, "not json".toByteArray(), 0).code)
        // The message never reaches the exception's own text (crash reports).
        assertFalse(CodeFailures.bridgeFailure(CodeNative.IO, """{"code":"io","message":"/secret/path"}""".toByteArray(), 0)
            .message!!.contains("secret"))
    }

    @Test
    fun searchErrorsAndSkipReasonsByCode() {
        assertEquals(CodeSearchError.BAD_FILTER, CodeSearchModel.errorOf(CodeNative.BridgeException(CodeNative.INVALID, "badGlob", "pattern", 0)))
        assertEquals(CodeSearchError.BAD_PATTERN, CodeSearchModel.errorOf(CodeNative.BridgeException(CodeNative.INVALID, "badPattern", "x", 0)))
        assertEquals(CodeSearchError.FAILED, CodeSearchModel.errorOf(CodeNative.BridgeException(CodeNative.INVALID, null, "pattern x", 0)))
        assertEquals(CodeSkipReason.READ_ONLY, CodeSkipReason.of(CodeFailureException(CodeFailure.Binary)))
        assertEquals(CodeSkipReason.FAILED, CodeSkipReason.of(CodeNative.BridgeException(CodeNative.INVALID, "not editable text", 0)))
    }

    /** I6: one unreadable read never empties the registry; it is kept aside and the library's folders come back. */
    @Test
    fun anUnreadableRegistryIsKeptAsideAndTheLibraryAdopted() {
        val store = store()
        val first = store.create("alpha")
        store.create("beta")
        val registry = File(base, "AppData/registry.json")
        registry.writeText("{\"recents\": [trunc")
        val recents = store.recents()
        val aside = File(base, "AppData").listFiles()!!.single { it.name.startsWith("registry-unreadable-") }
        assertTrue(aside.readText().startsWith("{\"recents\": [trunc"))
        assertEquals(setOf("alpha", "beta"), recents.map { it.title }.toSet())
        // Ids come from the folders' attributes: the same project, not a new one.
        assertTrue(recents.any { it.id == first.id })
        assertTrue(recents.all { it.location is CodeProjectLocation.Library })
    }

    @Test
    fun recoveryCopiesAreIndexedByPathAndGoWithForget() {
        val store = store()
        val id = store.create("demo").id
        val file = store.recoveryFile("src/a.kt", id)
        assertEquals(store.recoveryFolder(id), file.parentFile)
        assertEquals("the same file each time", file, store.recoveryFile("src/a.kt", id))
        assertTrue("written by the engine, not yet", store.recoveries(id).isEmpty())
        file.writeText("edits")
        assertEquals(mapOf("src/a.kt" to file), store.recoveries(id))
        store.removeRecovery("src/a.kt", id)
        assertFalse(file.exists())
        assertFalse("the empty folder goes", store.recoveryFolder(id).exists())
        store.recoveryFile("b.kt", id).writeText("x")
        File(base, "Trash/${id.raw}/demo").mkdirs()
        store.forget(id)
        assertTrue(store.recoveries(id).isEmpty())
        assertFalse("its trash goes with it", File(base, "Trash/${id.raw}").exists())
    }

    /** I7 twin: deleted entries older than 30 days go, younger stay; projects open now and unknown bins as stated. */
    @Test
    fun trashPurgeDropsOldEntriesOnly() {
        val now = 100L * 86_400_000L
        val moved = HashMap<String, Long>()
        val store = store(movedAt = { moved[it.name] ?: now })
        val kept = store.create("kept").id
        val open = store.create("open").id
        fun entry(id: CodeProjectId, name: String, age: Int) =
            File(base, "Trash/${id.raw}/proj/$name").apply { parentFile!!.mkdirs(); writeText(name) }.also { moved[name] = now - age * 86_400_000L }
        val old = entry(kept, "old.txt", 31)
        val young = entry(kept, "young.txt", 3)
        val openOld = entry(open, "openOld.txt", 40)
        val stray = File(base, "Trash/${UUID.randomUUID()}/x").apply { mkdirs() }
        File(base, "Trash/Projects/cut-short").mkdirs()
        store.purgeTrash(keeping = setOf(open), now = now)
        assertFalse(old.exists())
        assertTrue(young.exists())
        assertTrue("an open project's trash waits", openOld.exists())
        assertFalse("a bin of no recent goes", stray.exists())
        assertFalse(File(base, "Trash/Projects").exists())
    }

    @Test
    fun deletingAProjectRemovesItsFiles() {
        val store = store()
        val id = store.create("doomed").id
        File(base, "Library/doomed/a.txt").writeText("a")
        store.deleteProject(id)
        assertFalse(File(base, "Library/doomed").exists())
        assertTrue(File(base, "Trash/Projects").listFiles().orEmpty().isEmpty())
    }

    /** I9: one workspace per project. */
    @Test
    fun aSecondClaimOfALiveProjectIsRefused() {
        val id = CodeProjectId(UUID.randomUUID().toString())
        assertTrue(CodeLiveWorkspaces.claim(id))
        assertFalse(CodeLiveWorkspaces.claim(id))
        CodeLiveWorkspaces.release(id)
        assertTrue(CodeLiveWorkspaces.claim(id))
        CodeLiveWorkspaces.release(id)
    }

    /** A save that fails stays pending even when the flush that ran it was cancelled; a forced flush saves again. */
    @Test
    fun aFailedSaveStaysPendingForACancelledCaller() = runTest(StandardTestDispatcher()) {
        var fail = true
        var saves = 0
        val autosave = CodeAutosave(CoroutineScope(coroutineContext + Job()), 1_000) {
            saves += 1
            if (fail) throw CodeFailureException(CodeFailure.Storage("save failed"))
        }
        autosave.touched()
        val caller = launch { runCatching { autosave.flush() } }
        advanceUntilIdle()
        caller.cancel()
        assertTrue(autosave.hasPending)
        fail = false
        autosave.flush(force = true)
        assertFalse(autosave.hasPending)
        assertEquals(2, saves)
    }
}
