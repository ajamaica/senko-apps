package com.usesenko.app.code

import com.usesenko.app.code.core.CodeProjectId
import com.usesenko.app.code.senko.CodeProjectSettingsStore
import java.io.File
import java.nio.file.Files
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Phase 4 final fix wave, part B (Android), the JVM-checkable items of ruling 17: a project's `senko.json` written from
 * several stores at once loses no update and is never torn; Code's app data stays out of Auto Backup; Settings ›
 * Integrations reads no GitHub token with Code off.
 */
class CodeFixWaveBTest {
    private val folder: File = Files.createTempDirectory("fixB").toFile()

    @After fun tearDown() { folder.deleteRecursively() }

    /**
     * The Git tab, the Run tab and the coordinator each make their own store for the same file: their writes are
     * serialized per file (one lock for the process), each through its own temporary file, so none is lost.
     */
    @Test fun testSettingsWritesFromSeparateStoresNeverLoseAnUpdate() {
        val project = CodeProjectId(UUID.randomUUID().toString())
        val threads = 8
        val each = 40
        val pool = Executors.newFixedThreadPool(threads)
        val start = CountDownLatch(1)
        try {
            repeat(threads) { t ->
                pool.execute {
                    // A new store per write, as CodeEditorHost.projectSettings makes one on every get.
                    start.await()
                    repeat(each) { i ->
                        CodeProjectSettingsStore(folder).update(project) { it.copy(remotes = it.remotes + ("r$t-$i" to "https://h/$t/$i.git")) }
                    }
                }
            }
            start.countDown()
            pool.shutdown()
            assertTrue(pool.awaitTermination(60, TimeUnit.SECONDS))
        } finally {
            pool.shutdownNow()
        }
        assertEquals("every update is there", threads * each, CodeProjectSettingsStore(folder).settings(project).remotes.size)
        val left = File(folder, project.raw).listFiles().orEmpty().map { it.name }.filter { it != "senko.json" }
        assertEquals("no temporary file is left behind", emptyList<String>(), left)
    }

    /** Ruling 17: build machines, their last results and each project's settings are not backed up (no restore says "Connected"). */
    @Test fun testCodeAppDataIsExcludedFromBackup() {
        val res = appFile("src/main/res/xml")
        val manifest = appFile("src/main/AndroidManifest.xml").readText()
        assertTrue(manifest.contains("android:fullBackupContent=\"@xml/backup_rules\""))
        assertTrue(manifest.contains("android:dataExtractionRules=\"@xml/data_extraction_rules\""))
        val full = File(res, "backup_rules.xml").readText()
        assertTrue(full, full.contains("<exclude domain=\"file\" path=\"code/\" />"))
        val extraction = File(res, "data_extraction_rules.xml").readText()
        assertEquals("cloud backup and device transfer both leave Code's app data out", 2,
            Regex("<exclude domain=\"file\" path=\"code/\" />").findAll(extraction).count())
    }

    /** Ruling 17: with Code off the Integrations list reads (decrypts) no GitHub token for Code's notice. */
    @Test fun testIntegrationsReadNoTokenForCodeWhileOff() {
        val screen = appFile("src/main/java/com/usesenko/app/ui/settings/IntegrationsScreen.kt").readText()
        val notice = screen.substringAfter("if (integration.id == \"github\"").substringBefore("CodeGitHubIntegrationNotice(")
        assertTrue("the GitHub notice is gated on Code at the call site", notice.startsWith(" && com.usesenko.app.code.core.CodeFeature.isEnabled)"))
        assertFalse("the token itself is never passed to the notice", screen.contains("CodeGitHubIntegrationNotice(key?.let(environment::getValue))"))
    }

    /**
     * Ruling 9 (I1): only closing the project cancels a tapped fetch, pull or push. The tab has no dispose-time cancel, and
     * the model's cancel is private, called only by close().
     */
    @Test fun testOnlyClosingTheProjectStopsAJob() {
        val tab = appFile("src/main/java/com/usesenko/app/code/git/CodeGitTab.kt").readText()
        assertFalse("leaving the tab stops nothing", tab.contains("cancelJobs") || tab.contains("DisposableEffect"))
        val model = appFile("src/main/java/com/usesenko/app/code/git/CodeGitModel.kt").readText()
        assertTrue(model.contains("private fun cancelJobs()"))
        assertEquals("only close() calls it", 1, Regex("\\bcancelJobs\\(\\)").findAll(model).count() - 1)
        for (pane in listOf("CodePhoneTabs.kt", "CodeWidePanes.kt")) {
            assertFalse(pane, appFile("src/main/java/com/usesenko/app/code/ui/$pane").readText().contains("cancelJobs"))
        }
    }

    private fun appFile(path: String): File {
        val candidates = listOf(File(path), File("app/$path"), File("src/android/app/$path"))
        return candidates.firstOrNull { it.exists() } ?: throw AssertionError("no $path from ${File(".").absolutePath}")
    }
}
