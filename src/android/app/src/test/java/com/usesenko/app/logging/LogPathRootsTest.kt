package com.usesenko.app.logging

import com.usesenko.app.util.SecretRedaction
import com.usesenko.app.util.SecretRedaction.PathRoot
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** A path under shared storage or a connected folder is logged relative to its root. Made-up values only. */
class LogPathRootsTest {
    private val roots = listOf(
        PathRoot("<shared-storage>", "/storage/emulated/0"),
        PathRoot("<shared-storage>", "/sdcard/"),
        PathRoot("<connected-folder>", "/storage/emulated/0/Documents/Made Up Taxes"),
        PathRoot("<connected-folder>", "/storage/1A2B-3C4D/made-up"),
    )
    private fun shown(text: String) = SecretRedaction.pathsUnderRoots(text, roots)

    @Test fun aPathUnderARootIsShownRelativeToItsLabel() {
        assertEquals("open <shared-storage>/Download/made-up.pdf failed", shown("open /storage/emulated/0/Download/made-up.pdf failed"))
        assertEquals("<shared-storage>/DCIM/a.jpg", shown("/sdcard/DCIM/a.jpg"))
        assertEquals("file://<shared-storage>/a.html?x=1", shown("file:///storage/emulated/0/a.html?x=1"))
        assertEquals("root=<shared-storage>", shown("root=/storage/emulated/0"))
        assertEquals("(<shared-storage>) and <shared-storage>/b", shown("(/storage/emulated/0) and /storage/emulated/0/b"))
    }

    @Test fun theLongestRootWinsSoAConnectedFolderKeepsItsOwnLabel() {
        assertEquals("<connected-folder>/2025/made-up.xlsx", shown("/storage/emulated/0/Documents/Made Up Taxes/2025/made-up.xlsx"))
        assertEquals("<connected-folder>/x and <shared-storage>/Documents/other", shown("/storage/1A2B-3C4D/made-up/x and /storage/emulated/0/Documents/other"))
    }

    @Test fun everythingElseStaysAsItIs() {
        for (plain in listOf(
            "", "no path here", "/data/user/0/com.usesenko.app/files/senko-global/SOUL.md", "/storage/emulated/01/x",
            "/storage/emulated/0-backup/x", "/storage/1A2B-3C4D/made-up.txt", "skills/made-up/SKILL.md", "/workspace/a.txt",
        )) assertEquals(plain, shown(plain))
        assertEquals("/storage/emulated/0/x", SecretRedaction.pathsUnderRoots("/storage/emulated/0/x", emptyList()))
        // A root that is empty or the file system's own root labels nothing.
        assertEquals("/a/b", SecretRedaction.pathsUnderRoots("/a/b", listOf(PathRoot("<x>", ""), PathRoot("<x>", "/"))))
    }

    @Test fun theLoggerLabelsEveryLineItWritesWithTheRootsItWasGiven() {
        val before = LogPathRoots.connectedFolders
        try {
            LogPathRoots.sharedStorage = { listOf("/storage/emulated/0") }
            LogPathRoots.connectedFolders = { listOf("/storage/emulated/0/Documents/Made Up Taxes", null).filterNotNull() }
            assertEquals(
                "saved <connected-folder>/a.txt next to <shared-storage>/b.txt",
                LogPathRoots.shown("saved /storage/emulated/0/Documents/Made Up Taxes/a.txt next to /storage/emulated/0/b.txt"),
            )
            // A provider that fails must not break logging: the shared-storage label still applies.
            LogPathRoots.connectedFolders = { error("made-up failure") }
            assertEquals("<shared-storage>/b.txt", LogPathRoots.shown("/storage/emulated/0/b.txt"))
        } finally {
            LogPathRoots.connectedFolders = before
            LogPathRoots.sharedStorage = LogPathRoots.defaultSharedStorage
        }
    }

    @Test fun theLoggersFourLevelsAndTheMediaLinesPassThroughTheLabels() {
        val logger = LogSources.text("logging/files/AppLogger.kt")
        for (level in listOf("info", "warning", "error", "debug")) {
            val line = logger.lines().first { it.trim().startsWith("fun $level(category: String, message: String)") }
            val body = if (level == "debug") logger.substringAfter(line).substringBefore("private val mutedDebugCategories") else line
            assertTrue("AppLogger.$level does not label paths", "LogPathRoots.shown(message)" in body)
        }
        val media = LogSources.logLines("ui/chat/MarkdownMediaViews.kt")
        assertTrue(media.none { ".absolutePath}" in it || "url=\$url" in it })
    }

    @Test fun aRootInsideAnotherPathOrAnAddressIsNotARoot() {
        for (plain in listOf("https://host.stub.invalid/sdcard/x", "https://host.stub.invalid/storage/emulated/0/x", "/data/made-up/sdcard/y", "made-up/storage/emulated/0"))
            assertEquals(plain, shown(plain))
        assertEquals("see=<shared-storage>/x, \"<shared-storage>/y\" and file://<shared-storage>/z", shown("see=/sdcard/x, \"/sdcard/y\" and file:///sdcard/z"))
    }

    private fun <T> withRoots(connected: () -> List<String>, shared: (() -> List<String>)? = null, work: () -> T): T {
        val before = LogPathRoots.connectedFolders
        try {
            if (shared != null) LogPathRoots.sharedStorage = shared
            LogPathRoots.connectedFolders = connected
            return work()
        } finally {
            LogPathRoots.connectedFolders = before
            LogPathRoots.sharedStorage = LogPathRoots.defaultSharedStorage
        }
    }

    @Test fun everyNameADeviceGivesItsSharedStorageIsLabelled() = withRoots({ emptyList() }) {
        for (alias in listOf("/storage/emulated/0", "/sdcard", "/mnt/sdcard", "/storage/self/primary", "/data/media/0", "/mnt/user/0/primary",
            "/mnt/runtime/default/emulated/0", "/mnt/runtime/full/emulated/0", "/mnt/pass_through/0/emulated/0")) {
            assertEquals(alias, "<shared-storage>/DCIM/made-up.jpg", LogPathRoots.shown("$alias/DCIM/made-up.jpg"))
        }
    }

    @Test fun aConnectedFolderReachedThroughAnotherNameOfSharedStorageKeepsItsLabel() =
        withRoots({ listOf("/storage/emulated/0/Documents/Made Up Taxes") }) {
            assertEquals("<connected-folder>/a.txt", LogPathRoots.shown("/sdcard/Documents/Made Up Taxes/a.txt"))
            assertEquals("<connected-folder>/a.txt", LogPathRoots.shown("/data/media/0/Documents/Made Up Taxes/a.txt"))
            assertEquals("<shared-storage>/Documents/other", LogPathRoots.shown("/sdcard/Documents/other"))
        }

    @Test fun theRootsArePreparedOnceAndAgainOnlyWhenTheFoldersChange() {
        var asked = 0
        var folders = listOf("/storage/emulated/0/Made Up A")
        withRoots({ asked++; folders }) {
            repeat(200) { assertEquals("<connected-folder>/x", LogPathRoots.shown("/storage/emulated/0/Made Up A/x")) }
            assertEquals("the folder list is read once, not once per line", 1, asked)
            folders = listOf("/storage/emulated/0/Made Up B")
            assertEquals("still the prepared roots", "<shared-storage>/Made Up B/x", LogPathRoots.shown("/storage/emulated/0/Made Up B/x"))
            LogPathRoots.invalidate()
            assertEquals("<connected-folder>/x", LogPathRoots.shown("/storage/emulated/0/Made Up B/x"))
            assertEquals(2, asked)
        }
    }

    @Test fun aSystemLogLineAndCapturedOutputAreLabelledWhereTheyEnterTheFile() = withRoots({ listOf("/storage/emulated/0/Made Up A") }) {
        assertEquals("[LOGCAT] 01-01 00:00:00.000 I/Made(1): open <connected-folder>/x\n",
            AppLogger.logcatLine("01-01 00:00:00.000 I/Made(1): open /storage/emulated/0/Made Up A/x"))
        // The real capture of standard output, pointed at a folder of this test.
        val type = AppLogger::class.java
        fun field(name: String) = type.getDeclaredField(name).apply { isAccessible = true }
        val update = type.getDeclaredMethod("updateCapture").apply { isAccessible = true }
        val folder = java.nio.file.Files.createTempDirectory("made-up-logs").toFile()
        val out = System.out
        try {
            field("directory").set(null, folder)
            field("enabled").set(null, true)
            update.invoke(AppLogger)
            System.out.println("made-up library wrote /storage/emulated/0/Made Up A/secret.txt and /sdcard/b.txt")
            System.err.println("made-up failure at /storage/emulated/0/c.txt")
        } finally {
            field("enabled").set(null, false)
            update.invoke(AppLogger)
            type.getDeclaredMethod("closeWriter").apply { isAccessible = true }.invoke(AppLogger)
            field("directory").set(null, null)
            System.setOut(out)
        }
        val lines = folder.listFiles().orEmpty().flatMap { it.readLines() }
        folder.deleteRecursively()
        assertTrue(lines.joinToString("\n"), lines.any { it.endsWith("[STDOUT] made-up library wrote <connected-folder>/secret.txt and <shared-storage>/b.txt") })
        assertTrue(lines.joinToString("\n"), lines.any { it.endsWith("[STDERR] made-up failure at <shared-storage>/c.txt") })
        assertEquals(emptyList<String>(), lines.filter { "/storage/emulated" in it || "/sdcard" in it || "Made Up A" in it })
    }

    @Test fun aFolderChangeWhileTheRootsArePreparedIsNotLostToStaleRoots() {
        var folders = listOf("/storage/emulated/0/Made Up A")
        var first = true
        withRoots({
            val now = folders
            if (first) {
                // The folders change, and say so, while this list is still being turned into roots.
                first = false
                folders = listOf("/storage/emulated/0/Made Up B")
                LogPathRoots.invalidate()
            }
            now
        }, { listOf("/storage/emulated/0") }) {
            LogPathRoots.shown("/storage/emulated/0/x")
            assertEquals("<connected-folder>/x", LogPathRoots.shown("/storage/emulated/0/Made Up B/x"))
        }
    }

    @Test fun theSharedStorageOfAnotherUserIsLabelledThroughEachOfItsNames() =
        withRoots({ emptyList() }, { LogPathRoots.sharedNames("/storage/emulated/10") }) {
            for (alias in listOf("/storage/emulated/10", "/data/media/10", "/mnt/user/10/primary", "/mnt/user/10/emulated/10",
                "/mnt/pass_through/10/emulated/10", "/mnt/runtime/full/emulated/10", "/sdcard", "/storage/self/primary")) {
                assertEquals(alias, "<shared-storage>/DCIM/made-up.jpg", LogPathRoots.shown("$alias/DCIM/made-up.jpg"))
            }
        }

    @Test fun aRootEndsAtASpaceOrAFullStopThatEndsASentence() {
        val roots = listOf(PathRoot("<connected-folder>", "/storage/emulated/0/Taxes"), PathRoot("<shared-storage>", "/storage/emulated/0"))
        fun shown(text: String) = SecretRedaction.pathsUnderRoots(text, roots)
        assertEquals("opened <connected-folder> (read-only)", shown("opened /storage/emulated/0/Taxes (read-only)"))
        assertEquals("could not open <connected-folder>.", shown("could not open /storage/emulated/0/Taxes."))
        assertEquals("open <connected-folder>. Next\nmore", shown("open /storage/emulated/0/Taxes. Next\nmore"))
        assertEquals("<connected-folder>.\nnext", shown("/storage/emulated/0/Taxes.\nnext"))
        // A sibling whose name begins like it is labelled as the folder: that hides more, never less.
        assertEquals("<connected-folder> 2023/a.txt", shown("/storage/emulated/0/Taxes 2023/a.txt"))
        // A name that only continues is not this folder.
        assertEquals("<shared-storage>/Taxes.old/a and <shared-storage>/Taxes-2/b", shown("/storage/emulated/0/Taxes.old/a and /storage/emulated/0/Taxes-2/b"))
    }

    @Test fun theKernelLinesAboutAConnectedFolderCarryNeitherItsTreeAddressNorItsPath() {
        // The kernel and the connected-folder snapshot it delegates to, which logs through the kernel's sink.
        val lines = listOf("sandbox/SandboxKernel.kt", "sandbox/ConnectedFolders.kt").flatMap { LogSources.text(it).lines() }
            .filter { ("Log." in it || "log(" in it) && "onnected folder" in it && '"' in it }
        assertTrue(lines.size >= 5)
        assertEquals(emptyList<String>(), lines.filter {
            "treeUri" in it || "absolutePath" in it || "documentId" in it || "hostPath" in it || "\${candidate" in it
        })
    }

    /**
     * Speech, voice output, voice correction and the voice input panel handle what the user said
     * and what is read aloud. Their log lines carry lengths, counts and kinds only: no recognised or
     * spoken text, prompt, vocabulary entry, configured voice, audio file or path, and no throwable
     * (its message can quote a provider's answer, which can quote the request).
     */
    @Test fun theVoiceLinesCarryLengthsAndKindsNotWhatWasSaid() {
        val root = java.io.File("src/main/java/com/usesenko/app")
        val files = listOf("speech", "provider/voice", "ui/chat/voice", "ui/voice")
            .flatMap { java.io.File(root, it).walkTopDown().filter { file -> file.isFile && file.name.endsWith(".kt") }.toList() }
        assertTrue(files.size > 20)
        val forbidden = Regex("(?i)^(text|transcript|recogni[sz]ed|spoken|prompt|input|request|voice|word|phrase|vocabulary|candidate|utterance|path|file|audio|error|failure|throwable|cause|e|t|it|corrupt)\\b")
        val kind = Regex("(\\.length|\\.size|\\.javaClass\\.simpleName|\\.count\\(\\))$")
        val interpolation = Regex("\\$\\{([^}]*)\\}|\\$([A-Za-z_][A-Za-z0-9_]*)")
        val throwableArgument = Regex(",\\s*(error|e|failure|corrupt|throwable|cause|t)\\s*\\)\\s*\\}?\\s*$")
        val offending = files.flatMap { file ->
            val relative = file.relativeTo(root).invariantSeparatorsPath
            LogSources.logLines(relative).filter { line ->
                val call = line.substringAfter("Log.").takeIf { it != line } ?: line.substringAfter("AppLogger.")
                throwableArgument.containsMatchIn(line) || interpolation.findAll(call).any { match ->
                    val expression = (match.groups[1] ?: match.groups[2])!!.value.trim()
                    !kind.containsMatchIn(expression) && forbidden.containsMatchIn(expression.substringAfterLast("?: ").trim())
                }
            }.map { "$relative: ${it.trim()}" }
        }
        assertEquals(emptyList<String>(), offending)
    }
}
