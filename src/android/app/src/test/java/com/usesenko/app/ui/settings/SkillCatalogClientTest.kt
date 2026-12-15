package com.usesenko.app.ui.settings

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.currentCoroutineContext
import org.junit.Assert.*
import org.junit.Test
import java.io.IOException
import java.security.MessageDigest
import java.util.concurrent.Executors

class SkillCatalogClientTest {
    private val bytes = "archive fixture".toByteArray()
    private fun skill(id: String = "fixture", digest: String = hash(bytes)) =
        CatalogSkill(id, "Fixture", "", "", digest)
    private fun hash(value: ByteArray) = MessageDigest.getInstance("SHA-256").digest(value).joinToString("") { "%02x".format(it) }
    private suspend fun failure(body: suspend () -> Unit) {
        try { body(); fail("Expected failure") } catch (_: Exception) {}
    }

    @Test fun slugRejectedBeforeRequest() = runBlocking {
        var requested = false
        val client = SkillCatalogClient { _, _ -> requested = true; bytes }
        failure { client.install(skill("../escape")) { fail("Must not import"); true } }
        assertFalse(requested)
    }

    @Test fun digestMismatchAndUppercaseNeverImport() = runBlocking {
        val client = SkillCatalogClient { _, _ -> bytes }
        for (digest in listOf("bad", hash(bytes).uppercase())) {
            failure { client.install(skill(digest = digest)) { fail("Must not import"); true } }
        }
    }

    @Test fun successfulInstallUsesVerifiedBytesAndFalseImporterFails() = runBlocking {
        val client = SkillCatalogClient { path, limit ->
            assertEquals("/fixture/download", path)
            assertEquals(20 * 1024 * 1024, limit)
            bytes
        }
        var imported = false
        client.install(skill()) { assertArrayEquals(bytes, it.readBytes()); imported = true; true }
        assertTrue(imported)
        failure { client.install(skill()) { false } }
    }

    @Test fun injectedArchiveOverLimitNeverImports() = runBlocking {
        val client = SkillCatalogClient { _, limit -> ByteArray(limit + 1) }
        failure { client.install(skill()) { fail("Must not import"); true } }
    }

    @Test fun transportFailureAndCancellationPropagate() = runBlocking {
        failure { SkillCatalogClient { _, _ -> throw IOException("HTTP 503") }.install(skill()) { fail("Must not import"); true } }
        try {
            SkillCatalogClient { _, _ -> throw CancellationException("fixture") }.install(skill()) { fail("Must not import"); true }
            fail("Cancellation must propagate")
        } catch (_: CancellationException) {}
    }

    @Test fun cancellationAfterTransportCannotReachImporter() = runBlocking {
        val task = async {
            SkillCatalogClient { _, _ -> currentCoroutineContext().cancel(); bytes }
                .install(skill()) { fail("Cancelled task must not import"); true }
        }
        try { task.await(); fail("Cancellation must propagate") } catch (_: CancellationException) {}
    }

    @Test fun defaultsRunLoadAndInstallOffTheCallingThread() = runBlocking {
        val caller = Thread.currentThread()
        val threads = mutableListOf<Thread>()
        val catalog = """{"skills":[{"id":"fixture","name":"Fixture","description":"","sha256":"abc"}]}"""
        val client = SkillCatalogClient { path, _ ->
            threads += Thread.currentThread()
            if (path.isEmpty()) catalog.toByteArray() else bytes
        }
        assertEquals("fixture", client.load().single().id)
        client.install(skill()) { threads += Thread.currentThread(); true }
        assertEquals(3, threads.size)
        assertTrue(threads.none { it === caller })
    }

    @Test fun workUsesTheWorkerAndImportUsesTheImporter() = runBlocking {
        val workerPool = Executors.newSingleThreadExecutor { Thread(it, "fixture-worker") }
        val importPool = Executors.newSingleThreadExecutor { Thread(it, "fixture-import") }
        try {
            var fetched = ""
            var imported = ""
            val client = SkillCatalogClient(workerPool.asCoroutineDispatcher(), importPool.asCoroutineDispatcher()) { _, _ ->
                fetched = Thread.currentThread().name
                bytes
            }
            client.install(skill()) { imported = Thread.currentThread().name; true }
            assertTrue(fetched, fetched.startsWith("fixture-worker"))
            assertTrue(imported, imported.startsWith("fixture-import"))
        } finally {
            workerPool.shutdownNow()
            importPool.shutdownNow()
        }
    }

    @Test fun changedHashRaisesItsOwnError() = runBlocking {
        val client = SkillCatalogClient { _, _ -> bytes }
        try {
            client.install(skill(digest = "bad")) { fail("Must not import"); true }
            fail("Expected SkillCatalogChanged")
        } catch (_: SkillCatalogChanged) {}
    }
}
