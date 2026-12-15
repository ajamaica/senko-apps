package com.usesenko.app.office

import android.content.Context
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.offload.OffloadPermissionManager
import com.usesenko.app.offload.OffloadPermissionManager.PermissionLevel
import com.usesenko.app.office.editor.OfficeTestAssets
import com.usesenko.app.sandbox.NativeOffloadRequest
import com.usesenko.app.sandbox.NativeOffloadResult
import com.usesenko.app.sandbox.offload.DocsOffloadHandler
import com.usesenko.app.sandbox.SandboxKernel
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.nio.file.Files
import java.util.Collections
import java.util.UUID
import kotlin.concurrent.thread

/**
 * The `senko-docs` handler as the shell reaches it (SPEC.md "Agent tool and Draft with Senko"
 * B.2, B.7, B.11): writes ask for "Documents" one prompt at a time with a bounded wait, reads
 * never ask, and every file argument stays inside the guest's mounts. iOS mirror: the bridge
 * tests in OfficeEditorAgentTests.
 */
@RunWith(AndroidJUnit4::class)
class DocsOffloadHandlerTest {
    private val context: Context = InstrumentationRegistry.getInstrumentation().targetContext
    private val prefs = context.getSharedPreferences("offload_permissions", Context.MODE_PRIVATE)
    private var savedLevel: String? = null
    private lateinit var documents: File
    /** Documents as the handler finds it: a base the guest can't change, and the names below it. */
    private lateinit var docsBase: File
    private lateinit var docsRelative: String
    private lateinit var session: String
    private lateinit var workspace: File
    private val sessions = mutableListOf<String>()

    @Before fun setUp() {
        OffloadPermissionManager.init(context)
        savedLevel = prefs.getString("level_documents", null)
        File(context.cacheDir, "docs-handler-test").deleteRecursively()
        docsBase = context.cacheDir.canonicalFile
        docsRelative = "docs-handler-test/shared/Documents"
        documents = File(docsBase, docsRelative).apply { mkdirs() }
        session = newSession()
        workspace = File(context.filesDir, "senko-sessions/$session/workspace").apply { mkdirs() }
    }

    @After fun tearDown() {
        prefs.edit().apply { if (savedLevel == null) remove("level_documents") else putString("level_documents", savedLevel) }.commit()
        if (OffloadPermissionManager.pendingRequest.value != null) OffloadPermissionManager.respondToRequest(OffloadPermissionManager.Response.DENY_SESSION)
        for (id in sessions) {
            OffloadPermissionManager.clearSessionGrants(id)
            File(context.filesDir, "senko-sessions/$id").deleteRecursively()
        }
        File(context.cacheDir, "docs-handler-test").deleteRecursively()
    }

    /** A chat id as the app makes them (a UUID) with its folder: the handler accepts no other (review N2). */
    private fun newSession() = UUID.randomUUID().toString().also {
        sessions += it
        File(context.filesDir, "senko-sessions/$it").mkdirs()
    }

    /** The chat is injected from the request here (production derives it from the socket's peer). */
    private fun handler(
        timeoutMs: Long = 10_000,
        origin: (NativeOffloadRequest) -> com.usesenko.app.sandbox.offload.OffloadSession.Origin =
            { com.usesenko.app.sandbox.offload.OffloadSession.Origin.Shell(it.sessionId) },
    ) =
        DocsOffloadHandler(context, documents = { docsBase to docsRelative }, decisionTimeoutMs = timeoutMs, origin = origin)

    private fun request(vararg args: String, sessionId: String? = session) =
        NativeOffloadRequest(pid = 1, argv = listOf("senko-docs") + args, env = emptyMap(), cwd = "/root", sessionId = sessionId)

    private fun run(vararg args: String, sessionId: String? = session, timeoutMs: Long = 10_000): NativeOffloadResult =
        handler(timeoutMs).handle(request(*args, sessionId = sessionId))

    private fun json(result: NativeOffloadResult) = JSONObject(result.output)

    private fun level(level: PermissionLevel) = OffloadPermissionManager.setLevel("documents", level)

    private fun waitFor(timeoutMs: Long = 5_000, condition: () -> Boolean) {
        val until = System.currentTimeMillis() + timeoutMs
        while (!condition()) {
            check(System.currentTimeMillis() < until) { "timed out waiting" }
            Thread.sleep(20)
        }
    }

    private fun addDocument(name: String) = OfficeTestAssets.file("fixtures/01-plain.docx").copyTo(File(documents, name), overwrite = true)

    // Permission (ruling 5, SPEC B.11)

    /**
     * Final review minor 2, ruled: the 60 s Ask Once wait applies to every tool, not only "Documents".
     * A non-Office Ask Once check ("calendar") that nobody answers denies at the timeout, and its prompt goes.
     */
    @OptIn(ExperimentalCoroutinesApi::class)
    @Test fun aNonOfficeAskOnceCheckDeniesWhenNobodyAnswers() = runTest {
        val savedCalendar = prefs.getString("level_calendar", null)
        val chat = newSession()
        try {
            OffloadPermissionManager.setLevel("calendar", PermissionLevel.ASK_ONCE)
            val check = async { OffloadPermissionManager.checkPermission("calendar", "android-calendar", chat) }
            runCurrent()
            assertEquals("calendar", OffloadPermissionManager.pendingRequest.value?.toolName)
            advanceTimeBy(OffloadPermissionManager.PROMPT_TIMEOUT_MS - 1)
            runCurrent()
            assertFalse("still waiting just before the timeout", check.isCompleted)
            advanceTimeBy(2)
            runCurrent()
            assertTrue(check.isCompleted)
            assertFalse("denied at the timeout", check.await())
            assertNull("the prompt goes with it", OffloadPermissionManager.pendingRequest.value)
            assertEquals(60_000L, OffloadPermissionManager.PROMPT_TIMEOUT_MS)
        } finally {
            prefs.edit().apply { if (savedCalendar == null) remove("level_calendar") else putString("level_calendar", savedCalendar) }.commit()
        }
    }

    @Test fun theDocumentsEntryAsksOnceByDefault() {
        prefs.edit().remove("level_documents").commit()
        assertEquals(PermissionLevel.ASK_ONCE, OffloadPermissionManager.getLevel("documents"))
    }

    @Test fun readsNeverAsk() {
        addDocument("Plain.docx")
        level(PermissionLevel.NOT_ALLOWED)
        for (args in listOf(arrayOf("read", "Plain"), arrayOf("outline", "Plain"), arrayOf("--help"), arrayOf("read", "Plain", "--compact"))) {
            val result = run(*args)
            assertEquals(args.joinToString(" "), 0, result.exitCode)
        }
        level(PermissionLevel.ASK_ONCE)
        assertEquals(0, run("read", "Plain").exitCode)
        assertNull(OffloadPermissionManager.pendingRequest.value)
    }

    @Test fun aWriteAsksAndADenialWritesNothing() {
        level(PermissionLevel.ASK_ONCE)
        workspace.resolve("p.md").writeText("# Garden proposal")
        var result: NativeOffloadResult? = null
        val worker = thread { result = run("create", "Garden proposal", "--from-markdown", "/var/senko/workspace/p.md") }
        waitFor { OffloadPermissionManager.pendingRequest.value != null }
        val asked = OffloadPermissionManager.pendingRequest.value!!
        assertEquals("documents", asked.toolName)
        assertEquals("senko-docs", asked.toolTitle)
        assertEquals(session, asked.sessionId)
        OffloadPermissionManager.respondToRequest(OffloadPermissionManager.Response.DENY_SESSION)
        worker.join(10_000)
        assertEquals(126, result!!.exitCode)
        assertEquals("permission_denied", json(result!!).getString("error"))
        assertEquals(emptyList<String>(), documents.list()!!.toList())
        // Denied for the rest of this chat, without asking again.
        assertEquals(126, run("create", "Again").exitCode)
        assertNull(OffloadPermissionManager.pendingRequest.value)
    }

    @Test fun anAllowedWriteRunsAndPrintsTheCard() {
        level(PermissionLevel.ASK_ONCE)
        workspace.resolve("p.md").writeText("# Garden proposal\n\nRaised beds by the fence.")
        var result: NativeOffloadResult? = null
        val worker = thread { result = run("create", "Garden proposal", "--from-markdown=/var/senko/workspace/p.md") }
        waitFor { OffloadPermissionManager.pendingRequest.value != null }
        OffloadPermissionManager.respondToRequest(OffloadPermissionManager.Response.ALLOW_ONCE)
        worker.join(10_000)
        assertEquals(result!!.output, 0, result!!.exitCode)
        val data = json(result!!)
        assertEquals("/var/senko/shared/Documents/Garden proposal.docx", data.getString("path"))
        assertTrue(data.getString("card").startsWith("```document\n{\"v\":1,"))
        assertTrue(File(documents, "Garden proposal.docx").isFile)
    }

    @Test fun anUnansweredPromptTimesOutAndWritesNothing() {
        level(PermissionLevel.ASK_ONCE)
        val result = run("create", "Late", timeoutMs = 800)
        assertEquals(126, result.exitCode)
        assertEquals("permission_denied", json(result).getString("error"))
        assertTrue(json(result).getString("message").contains("timed out. Nothing was written."))
        assertNull("the prompt goes with it", OffloadPermissionManager.pendingRequest.value)
        assertEquals(emptyList<String>(), documents.list()!!.toList())
    }

    @Test fun promptsComeOneAtATimeAndAStaleQueuedCheckNeverShowsOne() {
        level(PermissionLevel.ASK_ONCE)
        val first = session
        val second = newSession()
        val seen = Collections.synchronizedList(mutableListOf<String>())
        val watching = thread {
            while (!Thread.currentThread().isInterrupted) {
                OffloadPermissionManager.pendingRequest.value?.let { if (seen.lastOrNull() != it.sessionId) seen += it.sessionId }
                try { Thread.sleep(5) } catch (e: InterruptedException) { break }
            }
        }
        var firstResult: NativeOffloadResult? = null
        val worker = thread { firstResult = run("create", "First", sessionId = first) }
        waitFor { OffloadPermissionManager.pendingRequest.value?.sessionId == first }
        // Queued behind the first prompt; its caller gives up before its turn.
        val queued = run("create", "Second", sessionId = second, timeoutMs = 700)
        assertEquals(126, queued.exitCode)
        assertTrue(json(queued).getString("message").contains("timed out"))
        assertEquals("the first prompt is still the one showing", first, OffloadPermissionManager.pendingRequest.value?.sessionId)
        OffloadPermissionManager.respondToRequest(OffloadPermissionManager.Response.ALLOW_ONCE)
        worker.join(10_000)
        watching.interrupt()
        watching.join()
        assertEquals(0, firstResult!!.exitCode)
        assertEquals(listOf(first), seen.toList())
        assertEquals(listOf("First.docx"), documents.list()!!.toList())
    }

    // Guest paths (iOS Task 3 fix rounds 1 and 2)

    @Test fun inputFilesResolveThroughTheChatsMountsInBothForms() {
        level(PermissionLevel.BYPASS)
        addDocument("Plain.docx")
        workspace.resolve("more.md").writeText("Added by Senko")
        workspace.resolve("ops.json").writeText("""[{"op":"insert_after","id":"start","markdown":"Top"}]""")
        assertEquals(0, run("append", "Plain", "--markdown", "/var/senko/workspace/more.md").exitCode)
        assertEquals(0, run("append", "Plain", "--markdown=/var/senko/workspace/./more.md").exitCode)
        assertEquals(0, run("edit", "Plain", "--ops=/var/senko/workspace//ops.json").exitCode)
        assertEquals(0, run("edit", "Plain", "--ops", "/var/senko/shared/../workspace/ops.json").exitCode)
        val content = json(run("read", "Plain")).getString("content")
        assertEquals(2, Regex("Added by Senko").findAll(content).count())
        assertEquals(2, Regex("Top").findAll(content).count())
    }

    @Test fun aHostPathOrALinkOutOfTheMountsCantBeRead() {
        level(PermissionLevel.BYPASS)
        addDocument("Plain.docx")
        val secret = File(context.filesDir, "docs-handler-secret.md").apply { writeText("secret") }
        try {
            Files.createSymbolicLink(workspace.resolve("leak.md").toPath(), secret.toPath())
            for (args in listOf(
                arrayOf("append", "Plain", "--markdown", secret.path),
                arrayOf("append", "Plain", "--markdown=${secret.path}"),
                arrayOf("append", "Plain", "--markdown", "/var/senko/workspace/leak.md"),
                arrayOf("edit", "Plain", "--ops", secret.path),
                arrayOf("create", "X", "--from-markdown", secret.path),
                arrayOf("append", "Plain", "--markdown", "more.md"),
            )) {
                val result = run(*args)
                assertEquals(args.joinToString(" "), "invalid_args", json(result).getString("error"))
            }
            assertFalse(json(run("read", "Plain")).getString("content").contains("secret"))
            // --out to the host path writes nothing there.
            val out = File(context.filesDir, "docs-handler-out.md")
            run("export", "Plain", "--to", "md", "--out", out.path)
            run("export", "Plain", "--to", "md", "--out=${out.path}")
            assertFalse(out.exists())
        } finally {
            secret.delete()
        }
    }

    @Test fun dotDotNeverReachesAnotherChat() {
        level(PermissionLevel.BYPASS)
        addDocument("Plain.docx")
        val other = newSession()
        val theirs = File(context.filesDir, "senko-sessions/$other/workspace").apply { mkdirs() }
        theirs.resolve("x.md").writeText("other chat")
        val read = run("append", "Plain", "--markdown", "/var/senko/workspace/../../$other/workspace/x.md")
        assertEquals("invalid_args", json(read).getString("error"))
        run("export", "Plain", "--to", "md", "--out", "/var/senko/workspace/../../$other/workspace/y.md")
        assertFalse(theirs.resolve("y.md").exists())
    }

    @Test fun exportDefaultsToThisChatsWorkspaceAndReplacesTheEarlierOne() {
        level(PermissionLevel.BYPASS)
        addDocument("Plain.docx")
        workspace.resolve("Plain.md").writeText("stale")
        repeat(2) {
            val result = run("export", "Plain", "--to", "md")
            assertEquals(result.output, 0, result.exitCode)
            val data = json(result)
            assertEquals("/var/senko/workspace/Plain.md", data.getString("out"))
            assertEquals("senko://workspace/Plain.md", data.getString("link"))
        }
        assertFalse(workspace.resolve("Plain.md").readText() == "stale")
        assertEquals(listOf("Plain.md"), workspace.list()!!.filter { !it.startsWith(".") }.sorted())
        val pdf = run("export", "Plain", "--to", "pdf", "--out=/var/senko/workspace/Plain copy.pdf")
        assertEquals(pdf.output, 0, pdf.exitCode)
        assertTrue(workspace.resolve("Plain copy.pdf").readBytes().decodeToString(0, 5) == "%PDF-")
    }

    @Test fun anExportIntoDocumentsIsRefusedHoweverItIsSpelled() {
        level(PermissionLevel.BYPASS)
        // Documents inside the chat's folders (as the real one is inside the shared mount), so the alias
        // passes the mount check and is refused by the Documents check itself (review M6).
        docsBase = context.filesDir.canonicalFile
        docsRelative = "senko-sessions/$session/workspace/RealDocuments"
        documents = File(docsBase, docsRelative).apply { mkdirs() }
        addDocument("Plain.docx")
        Files.createSymbolicLink(workspace.resolve("docs").toPath(), documents.toPath())
        for (out in listOf("/var/senko/shared/Documents/x.md", "/var/senko/workspace/../shared/Documents/x.md", "/var/senko/workspace/docs/x.md")) {
            for (result in listOf(run("export", "Plain", "--to", "md", "--out", out), run("export", "Plain", "--to", "md", "--out=$out"))) {
                assertEquals(out, "invalid_args", json(result).getString("error"))
                assertTrue(out, json(result).getString("message").contains("exports don't go in /var/senko/shared/Documents"))
            }
        }
        assertEquals(listOf("Plain.docx"), documents.list()!!.toList())
    }

    /** The output never escapes `/`, with Android's own org.json in the app (review, concern 1). */
    @Test fun theOutputNeverEscapesSlashes() {
        level(PermissionLevel.BYPASS)
        addDocument("My Plain.docx")
        for (args in listOf(arrayOf("export", "My Plain", "--to", "md"), arrayOf("export", "My Plain", "--to", "md", "--compact"),
                arrayOf("outline", "My Plain"), arrayOf("open", "../x"))) {
            val raw = run(*args).output
            assertFalse(args.joinToString(" ") + ": " + raw, raw.contains("\\/"))
        }
        val raw = run("export", "My Plain", "--to", "md").output
        assertTrue(raw, raw.contains("\"out\": \"/var/senko/workspace/My Plain.md\""))
        assertTrue(raw, raw.contains("\"link\": \"senko://workspace/My%20Plain.md\""))
        assertTrue(run("export", "My Plain", "--to", "md", "--compact").output.contains("\"link\":\"senko://workspace/My%20Plain.md\""))
        assertEquals("the quiet error is the code", "outside_documents", run("read", "../x", "-q").output.trim())
    }

    /** Review M1: only this chat's folders are reachable; without a chat, /var/senko/workspace is the root filesystem's. */
    @Test fun theLayoutReachesOnlyThisChat() {
        val other = newSession()
        val theirs = File(context.filesDir, "senko-sessions/$other/workspace").apply { mkdirs() }
        theirs.resolve("t.md").writeText("theirs")
        // Even with the other chat's folders in the shared bind-mount map (last chat booted wins).
        val saved = SandboxKernel.bindMounts["/var/senko/workspace"]
        SandboxKernel.addBindMount("/var/senko/workspace", theirs.path)
        try {
            Files.createSymbolicLink(workspace.resolve("theirs").toPath(), theirs.toPath())
            val mine = DocsOffloadHandler.layout(context, session)
            assertNull(DocsGuestPaths.hostFile("/var/senko/workspace/theirs/t.md", mine))
            assertEquals(workspace.resolve("x.md").canonicalFile, DocsGuestPaths.hostFile("/var/senko/workspace/x.md", mine))
            val terminal = DocsOffloadHandler.layout(context, null)
            val rootfs = com.usesenko.app.sandbox.RootfsManager.getInstance(context).rootfsDir
            assertEquals(File(rootfs, "var/senko/workspace/x.md").canonicalFile, DocsGuestPaths.hostFile("/var/senko/workspace/x.md", terminal))
            assertEquals(File(context.filesDir, "senko-global/shared/Documents/A.docx").canonicalFile,
                DocsGuestPaths.hostFile("/var/senko/shared/Documents/A.docx", mine))
        } finally {
            if (saved == null) SandboxKernel.removeBindMount("/var/senko/workspace") else SandboxKernel.addBindMount("/var/senko/workspace", saved)
        }
    }

    /** Review I1: a folder swapped for a link after the check is not read through: the opened descriptor is checked. */
    @Test fun aLinkSwappedInAfterTheCheckIsNotRead() {
        level(PermissionLevel.BYPASS)
        addDocument("Plain.docx")
        val dir = workspace.resolve("dir").apply { mkdirs() }
        dir.resolve("more.md").writeText("inside")
        val secretDir = File(context.filesDir, "docs-handler-secret-dir").apply { mkdirs() }
        secretDir.resolve("more.md").writeText("secret")
        DocsGuestPaths.afterCheck = {
            dir.renameTo(workspace.resolve("dir.bak"))
            Files.createSymbolicLink(dir.toPath(), secretDir.toPath())
        }
        try {
            val result = run("append", "Plain", "--markdown", "/var/senko/workspace/dir/more.md")
            assertEquals("invalid_args", json(result).getString("error"))
        } finally {
            DocsGuestPaths.afterCheck = null
            secretDir.deleteRecursively()
        }
        assertFalse(json(run("read", "Plain")).getString("content").contains("secret"))
    }

    @Test fun outputFlagsCountOnlyBeforeTheEndOfOptions() {
        level(PermissionLevel.BYPASS)
        addDocument("Plain.docx")
        assertEquals(1, run("read", "Plain", "--compact").output.trim().lines().size)
        assertTrue(run("read", "Plain").output.trim().lines().size > 1)
        val positional = run("read", "--", "--compact")
        assertEquals("not_found", json(positional).getString("error"))
    }
    /** Review M2: every Ask Once check gives up (denied) after its timeout, and its prompt goes. */
    @Test fun anyAskOnceCheckTimesOut() {
        level(PermissionLevel.ASK_ONCE)
        assertEquals(60_000L, OffloadPermissionManager.PROMPT_TIMEOUT_MS)
        val answer = kotlinx.coroutines.runBlocking { OffloadPermissionManager.ask("documents", "senko-docs", session, timeoutMs = 500) }
        assertNull(answer)
        assertNull(OffloadPermissionManager.pendingRequest.value)
        assertFalse(kotlinx.coroutines.runBlocking {
            kotlinx.coroutines.withTimeoutOrNull(5_000) { OffloadPermissionManager.ask("documents", "senko-docs", session, timeoutMs = 300) } ?: false
        })
    }
    /** Keeps swapping [folder] between itself and a link to [elsewhere] until [stop]. */
    private fun toggle(folder: File, elsewhere: File, stop: () -> Boolean): Thread = thread {
        val aside = File(folder.parentFile, folder.name + ".real")
        while (!stop()) {
            try {
                Files.move(folder.toPath(), aside.toPath())
                Files.createSymbolicLink(folder.toPath(), elsewhere.toPath())
                Thread.yield()
                Files.delete(folder.toPath())
                Files.move(aside.toPath(), folder.toPath())
                // Real for a moment, so some calls resolve it and then race the next swap.
                Thread.sleep(0, 500_000)
            } catch (e: Exception) {
                // A step lost a race with the handler; put things back and go on.
                if (Files.isSymbolicLink(folder.toPath())) runCatching { Files.delete(folder.toPath()) }
                if (!folder.exists() && aside.exists()) runCatching { Files.move(aside.toPath(), folder.toPath()) }
            }
        }
    }

    private fun outside(): File = File(context.filesDir, "docs-handler-outside").apply { deleteRecursively(); mkdirs() }

    /** Review N1: an export's folder toggled link → real → link while it is written never lets anything out. */
    @Test fun anExportFolderToggledDuringTheWriteWritesNothingOutside() {
        level(PermissionLevel.BYPASS)
        addDocument("Plain.docx")
        val out = workspace.resolve("out").apply { mkdirs() }
        val elsewhere = outside()
        elsewhere.resolve("x.md").writeText("secret")
        elsewhere.resolve("X.md").writeText("secret too")
        var done = false
        val toggler = toggle(out, elsewhere) { done }
        val codes = mutableListOf<String>()
        try {
            repeat(120) { i ->
                val args = if (i % 2 == 0) arrayOf("export", "Plain", "--to", "md", "--out", "/var/senko/workspace/out/x.md")
                else arrayOf("export", "Plain", "--to", "md", "--out=/var/senko/workspace/out/x.md")
                val result = run(*args)
                codes += if (result.exitCode == 0) "ok" else json(result).getString("error")
            }
        } finally {
            done = true
            toggler.join()
        }
        assertEquals("secret", elsewhere.resolve("x.md").readText())
        assertEquals("secret too", elsewhere.resolve("X.md").readText())
        assertEquals("nothing created or left outside", setOf("x.md", "X.md"), elsewhere.list()!!.toSet())
        assertTrue("only ok, io_error or invalid_args: $codes", codes.all { it in setOf("ok", "io_error", "invalid_args") })
        assertTrue("the write path ran: $codes", "ok" in codes)
        elsewhere.deleteRecursively()
    }

    /** Review N4: Documents toggled with a link while documents are created, edited and read never reaches outside. */
    @Test fun theDocumentsFolderToggledDuringWritesWritesNothingOutside() {
        level(PermissionLevel.BYPASS)
        addDocument("Plain.docx")
        workspace.resolve("more.md").writeText("Added")
        val elsewhere = outside()
        OfficeTestAssets.file("fixtures/01-plain.docx").copyTo(elsewhere.resolve("Plain.docx"))
        val before = elsewhere.resolve("Plain.docx").readBytes()
        var done = false
        val toggler = toggle(documents, elsewhere) { done }
        val reads = mutableListOf<String>()
        var writes = 0
        try {
            repeat(30) { i ->
                if (run("append", "Plain", "--markdown", "/var/senko/workspace/more.md").exitCode == 0) writes++
                if (run("create", "New $i").exitCode == 0) writes++
                reads += run("read", "Plain").output
            }
        } finally {
            done = true
            toggler.join()
        }
        assertTrue("the outside document is untouched", before.contentEquals(elsewhere.resolve("Plain.docx").readBytes()))
        assertEquals("nothing created outside", listOf("Plain.docx"), elsewhere.list()!!.toList())
        assertTrue("the write path ran: $writes writes", writes > 0)
        elsewhere.deleteRecursively()
    }

    /** A call without a runtime owner cannot choose a chat. */
    @Test fun aCallWithoutARuntimeOwnerHasNoChat() {
        level(PermissionLevel.BYPASS)
        addDocument("Plain.docx")
        workspace.resolve("more.md").writeText("Added")
        // Request fields alone do not establish an origin.
        val production = DocsOffloadHandler(context, documents = { docsBase to docsRelative })
        val result = production.handle(request("append", "Plain", "--markdown", "/var/senko/workspace/more.md"))
        assertEquals("the chat's workspace isn't reachable", "invalid_args", json(result).getString("error"))
    }

    /** Review N5: `shared` renamed away with a link in its place: Documents isn't followed there, nothing is written or created. */
    @Test fun aLinkInPlaceOfTheSharedFolderIsRefused() {
        level(PermissionLevel.BYPASS)
        addDocument("Plain.docx")
        workspace.resolve("more.md").writeText("Added")
        val shared = documents.parentFile!!
        val elsewhere = outside()
        elsewhere.resolve("Documents").mkdirs()
        OfficeTestAssets.file("fixtures/01-plain.docx").copyTo(elsewhere.resolve("Documents/Plain.docx"))
        val before = elsewhere.resolve("Documents/Plain.docx").readBytes()
        Files.move(shared.toPath(), File(shared.parentFile, "shared.real").toPath())
        Files.createSymbolicLink(shared.toPath(), elsewhere.toPath())
        try {
            for (args in listOf(arrayOf("create", "New"), arrayOf("append", "Plain", "--markdown", "/var/senko/workspace/more.md"),
                    arrayOf("read", "Plain"), arrayOf("outline", "Plain"))) {
                assertEquals(args.joinToString(" "), "io_error", json(run(*args)).getString("error"))
            }
            // Even with no Documents there to find, nothing is created through the link.
            elsewhere.resolve("Documents").deleteRecursively()
            assertEquals("io_error", json(run("create", "New")).getString("error"))
            assertEquals(emptyList<String>(), elsewhere.list()!!.toList())
        } finally {
            Files.delete(shared.toPath())
            Files.move(File(shared.parentFile, "shared.real").toPath(), shared.toPath())
            elsewhere.deleteRecursively()
        }
        assertTrue(before.isNotEmpty())
    }
    /** Review N1, deterministically: the folder swapped for a link after it was opened; the write stays in the folder opened. */
    @Test fun aFolderSwappedAfterItWasOpenedKeepsTheWrite() {
        level(PermissionLevel.BYPASS)
        addDocument("Plain.docx")
        val out = workspace.resolve("out").apply { mkdirs() }
        val aside = workspace.resolve("out.real")
        val elsewhere = outside()
        elsewhere.resolve("x.md").writeText("secret")
        com.usesenko.app.office.core.DocsCommand.beforeWrite = {
            Files.move(out.toPath(), aside.toPath())
            Files.createSymbolicLink(out.toPath(), elsewhere.toPath())
        }
        try {
            val result = run("export", "Plain", "--to", "md", "--out", "/var/senko/workspace/out/x.md")
            assertEquals(result.output, 0, result.exitCode)
        } finally {
            com.usesenko.app.office.core.DocsCommand.beforeWrite = null
        }
        assertEquals("secret", elsewhere.resolve("x.md").readText())
        assertEquals(listOf("x.md"), elsewhere.list()!!.toList())
        assertEquals("the export is in the folder that was opened", listOf("x.md"), aside.list()!!.toList())
        assertTrue(aside.resolve("x.md").readText().contains("Hello"))
        elsewhere.deleteRecursively()
    }
    /** Answers the next prompt with [response] once it shows, and returns the bucket it was asked in. */
    private fun answerNextPrompt(response: OffloadPermissionManager.Response): String {
        waitFor { OffloadPermissionManager.pendingRequest.value != null }
        val bucket = OffloadPermissionManager.pendingRequest.value!!.sessionId
        OffloadPermissionManager.respondToRequest(response)
        return bucket
    }

    /** Round 3 M2: an unknown caller asks every time, in a bucket of its own that keeps nothing. */
    @Test fun anUnknownCallerAlwaysAsksAndKeepsNoGrant() {
        level(PermissionLevel.ASK_ONCE)
        val unknown = handler(origin = { com.usesenko.app.sandbox.offload.OffloadSession.Origin.Unknown })
        val buckets = mutableListOf<String>()
        repeat(2) { i ->
            var result: NativeOffloadResult? = null
            val worker = thread { result = unknown.handle(request("create", "Unknown $i")) }
            buckets += answerNextPrompt(OffloadPermissionManager.Response.ALLOW_SESSION)
            worker.join(10_000)
            assertEquals(result!!.output, 0, result!!.exitCode)
        }
        assertEquals("asked both times, each in its own bucket", 2, buckets.toSet().size)
        assertTrue(buckets.all { it.startsWith(DocsOffloadHandler.UNKNOWN_GRANTS) })
        assertFalse("never the terminal's bucket", OffloadPermissionManager.OFFLOAD_GLOBAL_SESSION_ID in buckets)
    }

    /** Round 3 M2: a terminal shell (a real shell, no chat) keeps the terminal's bucket, as before. */
    @Test fun theTerminalKeepsItsBucket() {
        level(PermissionLevel.ASK_ONCE)
        val terminal = handler(origin = { com.usesenko.app.sandbox.offload.OffloadSession.Origin.Shell(null) })
        OffloadPermissionManager.clearSessionGrants(OffloadPermissionManager.OFFLOAD_GLOBAL_SESSION_ID)
        try {
            var result: NativeOffloadResult? = null
            val worker = thread { result = terminal.handle(request("create", "Terminal 1", sessionId = null)) }
            assertEquals(OffloadPermissionManager.OFFLOAD_GLOBAL_SESSION_ID, answerNextPrompt(OffloadPermissionManager.Response.ALLOW_SESSION))
            worker.join(10_000)
            assertEquals(0, result!!.exitCode)
            // Granted for the terminal: no second prompt.
            assertEquals(0, terminal.handle(request("create", "Terminal 2", sessionId = null)).exitCode)
            assertNull(OffloadPermissionManager.pendingRequest.value)
            // ...and an unknown caller still asks: it never borrows the terminal's grant.
            val unknown = handler(timeoutMs = 600, origin = { com.usesenko.app.sandbox.offload.OffloadSession.Origin.Unknown })
            assertEquals(126, unknown.handle(request("create", "Borrowed", sessionId = null)).exitCode)
            assertFalse(File(documents, "Borrowed.docx").exists())
        } finally {
            OffloadPermissionManager.clearSessionGrants(OffloadPermissionManager.OFFLOAD_GLOBAL_SESSION_ID)
        }
    }
}
