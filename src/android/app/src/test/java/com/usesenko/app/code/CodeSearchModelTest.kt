package com.usesenko.app.code

import com.usesenko.app.code.core.CodeDiskStamp
import com.usesenko.app.code.core.CodeFailure
import com.usesenko.app.code.core.CodeFailureException
import com.usesenko.app.code.core.CodeNative
import com.usesenko.app.code.core.CodeOpenFile
import com.usesenko.app.code.core.CodeProjectId
import com.usesenko.app.code.core.CodeQuery
import com.usesenko.app.code.core.CodeReplaceReport
import com.usesenko.app.code.core.CodeReplaced
import com.usesenko.app.code.core.CodeSearchBackend
import com.usesenko.app.code.core.CodeSearchError
import com.usesenko.app.code.core.CodeSearchHost
import com.usesenko.app.code.core.CodeSearchMatch
import com.usesenko.app.code.core.CodeSearchModel
import com.usesenko.app.code.core.CodeSearchPage
import com.usesenko.app.code.core.CodeSkipReason
import com.usesenko.app.code.core.codeReplaceEach
import com.usesenko.app.code.ui.CodeKeys
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestCoroutineScheduler
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * [CodeSearchModel] on fakes of the engine and the workspace: dirty tabs flush before the search, a new query cancels
 * the old one and drops its pages, the truncated flag, a bad pattern's inline error, the replace preview's lines, and a
 * project replace that skips every file that moved on since the preview. The same paths on the real engine are in
 * androidTest CodeSearchTest. iOS twin: SenkoTests/Code/CodeSearchTests.swift.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class CodeSearchModelTest {
    private val project = CodeProjectId("p")

    private fun match(path: String, line: Int = 0, start: Int = 0, end: Int = 6, preview: String = "needle", replacement: String? = null) =
        CodeSearchMatch(path, line, start, end, preview, replacement)

    /** The workspace side: open tabs, the flush, and replaces in open files. */
    private class Host : CodeSearchHost {
        override val project = CodeProjectId("p")
        val events = mutableListOf<String>()
        var open = mutableMapOf<String, CodeOpenFile>()
        val replacedOpen = mutableListOf<List<String>>()
        /** Open files whose replace the engine refuses. */
        val refusing = mutableSetOf<String>()
        val reloaded = mutableListOf<List<String>>()
        override val openFiles: Map<String, CodeOpenFile> get() = open.toMap()
        override suspend fun flushForSearch() { events += "flush" }
        override fun replaceOpen(query: CodeQuery, replacement: String, files: List<String>): List<CodeReplaced> {
            if (files.any { it in refusing }) throw CodeFailureException(CodeFailure.ReadOnly)
            replacedOpen += files
            return files.map { CodeReplaced(it, 9, 1) }
        }
        override fun reloadReplaced(paths: List<String>) { reloaded += paths }
    }

    /** The engine side: each search answers what [answer] gives for its pattern. */
    private class Backend(val host: Host) : CodeSearchBackend {
        var answer: suspend (String) -> List<CodeSearchPage> = { emptyList() }
        var cancels = 0
        var disk = mutableMapOf<String, CodeDiskStamp>()
        val replacedClosed = mutableListOf<Map<String, CodeDiskStamp>>()
        override fun search(query: CodeQuery, replacement: String?, project: CodeProjectId): Flow<CodeSearchPage> = flow {
            host.events += "search ${query.pattern}"
            for (page in answer(query.pattern)) emit(page)
        }
        override suspend fun cancelSearch(project: CodeProjectId) { cancels += 1 }
        override suspend fun diskStamps(paths: List<String>, project: CodeProjectId) = paths.mapNotNull { p -> disk[p]?.let { p to it } }.toMap()
        override suspend fun replaceAll(query: CodeQuery, replacement: String, files: Map<String, CodeDiskStamp>, project: CodeProjectId,
                                        openNow: suspend (String) -> CodeOpenFile?): CodeReplaceReport {
            replacedClosed += files
            return CodeReplaceReport(files.keys.sorted(), emptyList())
        }
    }

    @Test
    fun projectSearchFlushesDirtyTabsFirst() = runTest(StandardTestDispatcher(TestCoroutineScheduler())) {
        val host = Host()
        val backend = Backend(host).apply { answer = { listOf(CodeSearchPage(listOf(match("a.txt")), false)) } }
        val search = CodeSearchModel(host, backend, backgroundScope)
        search.query = CodeQuery("needle")
        search.run()
        runCurrent()
        assertEquals(listOf("flush", "search needle"), host.events)
        assertEquals(listOf("a.txt"), search.results.map { it.path })
        assertFalse(search.running)
    }

    @Test
    fun newQueryCancelsOld() = runTest(StandardTestDispatcher(TestCoroutineScheduler())) {
        val host = Host()
        val late = CompletableDeferred<Unit>()
        val backend = Backend(host).apply {
            answer = { pattern ->
                if (pattern == "needle") {
                    late.await()
                    listOf(CodeSearchPage(listOf(match("old.txt")), false))
                } else listOf(CodeSearchPage(listOf(match("new.txt")), false))
            }
        }
        val search = CodeSearchModel(host, backend, backgroundScope)
        search.query = CodeQuery("needle")
        search.run()
        runCurrent()
        assertTrue(search.running)
        search.query = CodeQuery("other")
        search.run()
        runCurrent()
        assertEquals(1, backend.cancels)
        assertEquals(listOf("new.txt"), search.results.map { it.path })
        late.complete(Unit)
        runCurrent()
        assertEquals("no page of the old query shows", listOf("new.txt"), search.results.map { it.path })
        assertFalse(search.running)
    }

    @Test
    fun truncatedNotice() = runTest(StandardTestDispatcher(TestCoroutineScheduler())) {
        val host = Host()
        val backend = Backend(host).apply {
            answer = { listOf(CodeSearchPage(listOf(match("a.txt"), match("a.txt", line = 1)), false), CodeSearchPage(listOf(match("b.txt")), true)) }
        }
        val search = CodeSearchModel(host, backend, backgroundScope)
        search.query = CodeQuery("a")
        search.run()
        runCurrent()
        assertTrue(search.truncated)
        assertEquals(3, search.matchCount)
        assertEquals(listOf(2, 1), search.results.map { it.matches.size })
    }

    @Test
    fun badRegexShowsInlineError() = runTest(StandardTestDispatcher(TestCoroutineScheduler())) {
        val host = Host()
        val backend = Backend(host).apply {
            answer = { throw CodeNative.BridgeException(CodeNative.INVALID, "badPattern", "regex parse error", 0) }
        }
        val search = CodeSearchModel(host, backend, backgroundScope)
        search.query = CodeQuery("x(", regex = true)
        search.run()
        runCurrent()
        assertEquals(CodeSearchError.BAD_PATTERN, search.error)
        assertTrue(search.results.isEmpty())
        backend.answer = { throw CodeFailureException(CodeFailure.Storage("io")) }
        search.run()
        runCurrent()
        assertEquals(CodeSearchError.FAILED, search.error)
        backend.answer = { listOf(CodeSearchPage(listOf(match("a.txt")), false)) }
        search.query = CodeQuery("x(")
        search.run()
        runCurrent()
        assertNull(search.error)
    }

    @Test
    fun replacePreviewShowsBeforeAndAfter() = runTest(StandardTestDispatcher(TestCoroutineScheduler())) {
        val host = Host()
        val line = "😀 fetchNotes(fetchTask)"
        val backend = Backend(host).apply {
            answer = {
                listOf(CodeSearchPage(listOf(match("a.ts", start = 3, end = 13, preview = line, replacement = "loadNotes"),
                    match("a.ts", start = 14, end = 23, preview = line, replacement = "loadTask")), false))
            }
        }
        val search = CodeSearchModel(host, backend, backgroundScope)
        search.query = CodeQuery("fetch(\\w+)", regex = true)
        search.run()
        runCurrent()
        val lines = search.previewLines("a.ts", "load$1")
        assertEquals(listOf(line), lines.map { it.before })
        assertEquals(listOf("😀 loadNotes(loadTask)"), lines.map { it.after })
        assertEquals(listOf(3 until 12, 13 until 21), lines.single().afterRanges)
        assertEquals(listOf(3 until 13, 14 until 23), lines.single().beforeRanges)
    }

    @Test
    fun literalPreviewPutsTheReplacementAsTyped() = runTest(StandardTestDispatcher(TestCoroutineScheduler())) {
        val host = Host()
        val line = "😀 fetchNotes(fetchTask)"
        val backend = Backend(host).apply {
            answer = { listOf(CodeSearchPage(listOf(match("a.ts", start = 3, end = 8, preview = line), match("a.ts", start = 14, end = 19, preview = line)), false)) }
        }
        val search = CodeSearchModel(host, backend, backgroundScope)
        search.query = CodeQuery("fetch")
        search.run()
        runCurrent()
        assertEquals("😀 x$1Notes(x$1Task)", search.previewLines("a.ts", "x$1").single().after)
    }

    @Test
    fun previewUsesTheQueryTheResultsCameFrom() = runTest(StandardTestDispatcher(TestCoroutineScheduler())) {
        val host = Host()
        val backend = Backend(host).apply { disk["a.txt"] = CodeDiskStamp(1, 1); answer = { listOf(CodeSearchPage(listOf(match("a.txt")), false, disk.toMap())) } }
        val search = CodeSearchModel(host, backend, backgroundScope)
        search.query = CodeQuery("needle")
        search.run()
        runCurrent()
        assertTrue(search.canPreview("pin"))
        search.query = search.query.copy(pattern = "other")
        assertFalse("the results are for another query", search.canPreview("pin"))
        search.query = search.query.copy(pattern = "needle", regex = true)
        assertFalse(search.canPreview("pin"))
        assertEquals(CodeQuery("needle"), search.preview("pin").query.copy(include = emptyList(), exclude = emptyList()))
        // A change waiting for its search keeps Preview off too.
        search.query = CodeQuery("needle")
        search.changed()
        assertFalse(search.canPreview("pin"))
    }

    @Test
    fun replaceSkipsRefusedFilesAndNeverFailsTheBatch() = runTest(StandardTestDispatcher(TestCoroutineScheduler())) {
        val host = Host()
        host.open["a.txt"] = CodeOpenFile(revision = 1, dirty = false)
        host.open["ro.txt"] = CodeOpenFile(revision = 1, dirty = false)
        host.refusing += "ro.txt"
        val backend = object : CodeSearchBackend by Backend(host) {
            val inner = Backend(host).apply {
                disk["b.txt"] = CodeDiskStamp(1, 1); disk["long.txt"] = CodeDiskStamp(1, 1)
                answer = { listOf(CodeSearchPage(listOf("a.txt", "b.txt", "long.txt", "ro.txt").map { match(it) }, false, disk.toMap())) }
            }
            override fun search(query: CodeQuery, replacement: String?, project: CodeProjectId) = inner.search(query, replacement, project)
            override suspend fun diskStamps(paths: List<String>, project: CodeProjectId) = inner.diskStamps(paths, project)
            // The coordinator lists the read-only closed file as skipped.
            override suspend fun replaceAll(query: CodeQuery, replacement: String, files: Map<String, CodeDiskStamp>, project: CodeProjectId,
                                            openNow: suspend (String) -> CodeOpenFile?) =
                CodeReplaceReport(files.keys.filter { it != "long.txt" }.sorted(), files.keys.filter { it == "long.txt" },
                    mapOf("long.txt" to CodeSkipReason.READ_ONLY))
        }
        val search = CodeSearchModel(host, backend, backgroundScope)
        search.query = CodeQuery("needle")
        search.run()
        runCurrent()
        val report = search.apply(search.preview("pin"))
        assertEquals(CodeReplaceReport(listOf("a.txt", "b.txt"), listOf("long.txt", "ro.txt"),
            // The coordinator's reason is kept; the open file the engine refused as not editable text is read-only too.
            mapOf("long.txt" to CodeSkipReason.READ_ONLY, "ro.txt" to CodeSkipReason.READ_ONLY)), report)
        assertEquals("the replaced closed files are taken by any tab opened meanwhile", listOf(listOf("b.txt")), host.reloaded)
    }

    @Test
    fun truncatedResultsCannotBeReplaced() = runTest(StandardTestDispatcher(TestCoroutineScheduler())) {
        val host = Host()
        val backend = Backend(host).apply { disk["a.txt"] = CodeDiskStamp(1, 1); answer = { listOf(CodeSearchPage(listOf(match("a.txt")), true, disk.toMap())) } }
        val search = CodeSearchModel(host, backend, backgroundScope)
        search.query = CodeQuery("a")
        search.run()
        runCurrent()
        val plan = search.preview("b")
        assertTrue(plan.truncated)
        assertTrue(runCatching { search.apply(plan) }.isFailure)
        assertTrue(backend.replacedClosed.isEmpty())
    }

    @Test
    fun replaceSkipsFilesChangedSincePreview() = runTest(StandardTestDispatcher(TestCoroutineScheduler())) {
        val host = Host()
        host.open["A.txt"] = CodeOpenFile(revision = 5, dirty = false)
        val backend = Backend(host).apply {
            for (name in listOf("B.txt", "C.txt", "D.txt")) disk[name] = CodeDiskStamp(modified = 100, size = 9)
            answer = { listOf(CodeSearchPage(listOf("A.txt", "B.txt", "C.txt", "D.txt").map { match(it) }, false, disk.toMap())) }
        }
        val search = CodeSearchModel(host, backend, backgroundScope)
        search.query = CodeQuery("needle")
        search.run()
        runCurrent()
        val plan = search.preview("pin")
        assertEquals(5L, plan.files["A.txt"]?.revision)
        assertNotNull(plan.files["B.txt"]?.disk)
        // After the preview: A is typed in, C rewritten on disk, D deleted.
        host.open["A.txt"] = CodeOpenFile(revision = 6, dirty = true)
        backend.disk["C.txt"] = CodeDiskStamp(modified = 101, size = 20)
        backend.disk.remove("D.txt")
        val report = search.apply(plan)
        assertEquals(listOf("B.txt"), report.replaced)
        assertEquals(listOf("A.txt", "C.txt", "D.txt"), report.skipped)
        // Each skipped file says why (Task 12): typed in and rewritten are changed, deleted is gone.
        assertEquals(listOf("A.txt", "C.txt"), report.skipped(CodeSkipReason.CHANGED))
        assertEquals(listOf("D.txt"), report.skipped(CodeSkipReason.GONE))
        assertEquals("nothing open changed", listOf<List<String>>(), host.replacedOpen.filter { it.isNotEmpty() })
        assertEquals(listOf(setOf("B.txt")), backend.replacedClosed.map { it.keys })
    }

    @Test
    fun replaceInOpenFileIsOneUndo() = runTest(StandardTestDispatcher(TestCoroutineScheduler())) {
        // The model's side: an open file goes to the workspace's replace (one SE_REPLACE_ALL, one undo step there);
        // an unchecked file goes nowhere. The engine side is androidTest CodeSearchTest.replaceInOpenFileIsOneUndo.
        val host = Host()
        host.open["a.txt"] = CodeOpenFile(revision = 3, dirty = false)
        val backend = Backend(host).apply {
            disk["b.txt"] = CodeDiskStamp(1, 1)
            answer = { listOf(CodeSearchPage(listOf(match("a.txt"), match("b.txt")), false, disk.toMap())) }
        }
        val search = CodeSearchModel(host, backend, backgroundScope)
        search.query = CodeQuery("needle")
        search.run()
        runCurrent()
        val report = search.apply(search.preview("pin").including(setOf("a.txt")))
        assertEquals(CodeReplaceReport(listOf("a.txt"), emptyList()), report)
        assertEquals(listOf(listOf("a.txt")), host.replacedOpen)
        assertTrue(backend.replacedClosed.all { it.isEmpty() })
    }

    @Test
    fun altGrCharactersAreNotShortcuts() {
        // Ctrl+Alt+F is Replace; where right Alt types a character on the layout (AltGr), the key types it instead.
        assertTrue(CodeKeys.altGrTypes(base = 'f'.code, withAlt = 'đ'.code))
        assertFalse(CodeKeys.altGrTypes(base = 'f'.code, withAlt = 0))
        assertFalse(CodeKeys.altGrTypes(base = 'f'.code, withAlt = 'f'.code))
        assertFalse(CodeKeys.altGrTypes(base = 'f'.code, withAlt = '\n'.code))
    }

    @Test
    fun closedFilesAreCheckedRightBeforeEachWriteAndOneFailureNeverStopsTheRest() = runTest(StandardTestDispatcher(TestCoroutineScheduler())) {
        val events = mutableListOf<String>()
        val then = CodeDiskStamp(1, 1)
        val report = codeReplaceEach(listOf("a.txt", "b.txt", "c.txt", "d.txt").associateWith { then },
            stamp = { path -> events += "stat $path"; if (path == "c.txt") CodeDiskStamp(2, 1) else then },
            openNow = { null },
            replace = { path ->
                events += "write $path"
                // Not an engine refusal: an unreadable answer after the file was written.
                if (path == "b.txt") throw IllegalStateException("unreadable answer")
                listOf(CodeReplaced(path, 0))
            })
        assertEquals(listOf("stat a.txt", "write a.txt", "stat b.txt", "write b.txt", "stat c.txt", "stat d.txt", "write d.txt"), events)
        assertEquals(CodeReplaceReport(listOf("a.txt", "d.txt"), listOf("b.txt", "c.txt"),
            mapOf("b.txt" to CodeSkipReason.FAILED, "c.txt" to CodeSkipReason.CHANGED)), report)
    }

    @Test
    fun aClosedFileOpenedAndEditedMeanwhileIsSkipped() = runTest(StandardTestDispatcher(TestCoroutineScheduler())) {
        val then = CodeDiskStamp(1, 1)
        val written = mutableListOf<String>()
        val report = codeReplaceEach(mapOf("a.txt" to then, "b.txt" to then, "c.txt" to then), stamp = { then },
            openNow = { path ->
                when (path) {
                    "a.txt" -> CodeOpenFile(revision = 4, dirty = true)
                    "b.txt" -> CodeOpenFile(revision = 1, dirty = false)
                    else -> null
                }
            },
            replace = { path -> written += path; listOf(CodeReplaced(path, 2, 7)) })
        assertEquals("a clean tab with the same file on disk takes the replace in its buffer", listOf("b.txt", "c.txt"), written)
        assertEquals(CodeReplaceReport(listOf("b.txt", "c.txt"), listOf("a.txt"), mapOf("a.txt" to CodeSkipReason.CHANGED)), report)
    }

    /** Task 12: a read-only tab, a file the engine refuses as read-only and one deleted before its turn are skipped for
     *  those reasons, never as "changed since the preview". */
    @Test
    fun skippedFilesSayWhy() = runTest(StandardTestDispatcher(TestCoroutineScheduler())) {
        val then = CodeDiskStamp(1, 1)
        val report = codeReplaceEach(listOf("ro-tab.txt", "long.txt", "gone.txt", "ok.txt").associateWith { then },
            stamp = { path -> if (path == "gone.txt") null else then },
            openNow = { path -> if (path == "ro-tab.txt") CodeOpenFile(revision = 1, dirty = false, editable = false) else null },
            replace = { path ->
                if (path == "long.txt") throw CodeFailureException(CodeFailure.ReadOnly)
                listOf(CodeReplaced(path, 0))
            })
        assertEquals(listOf("ok.txt"), report.replaced)
        assertEquals(listOf("long.txt", "ro-tab.txt"), report.skipped(CodeSkipReason.READ_ONLY))
        assertEquals(listOf("gone.txt"), report.skipped(CodeSkipReason.GONE))
        assertEquals(emptyList<String>(), report.skipped(CodeSkipReason.CHANGED))
    }
}
