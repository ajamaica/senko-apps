package com.usesenko.app.data.repository

import com.usesenko.app.data.repository.SkillRepository.*
import kotlinx.coroutines.*
import kotlin.coroutines.CoroutineContext
import org.junit.After
import org.junit.Assert.*
import org.junit.Test
import java.io.IOException

class SkillSyncTest {
    internal companion object {
        const val URL = "https://raw.githubusercontent.com/u/r/b/id/SKILL.md"
        fun skill(id: String = "id") = Skill(id, "Stored", "Stored description", "1.0", ImportSource.URL,
            false, 11, 12, "Stored body", URL, 17.0)
        fun content(name: String = "id", version: String = "2.0") =
            "---\nname: $name\ndescription: Downloaded description\nversion: $version\n---\nDownloaded body"
    }
    internal class QueueDispatcher : CoroutineDispatcher() {
        val tasks = ArrayDeque<Runnable>()
        override fun dispatch(context: CoroutineContext, block: Runnable) { tasks.addLast(block) }
        fun drain() { while(tasks.isNotEmpty()) tasks.removeFirst().run() }
    }
    private val scopes = mutableListOf<CoroutineScope>()
    @After fun cleanup() { scopes.forEach { it.cancel() } }

    private inner class Harness(initial: List<Skill> = emptyList()) {
        var state = initial
        var payload: String? = content()
        var invalidUrl = false
        var noLocation = false
        var rejectUpdate = false
        var rejectImport = false
        var failSql = false
        var failCompletion = false
        var failWrite = false
        var tick = 100L
        var fetchAction: (suspend () -> Unit)? = null
        var siblingsAction: (suspend () -> Unit)? = null
        var afterUpdate: (() -> Unit)? = null
        var afterCompletionSql: (() -> Unit)? = null
        var outcome = SiblingDownloadOutcome(1, 0, null)
        val events = mutableListOf<String>()
        val statements = mutableListOf<Pair<String, List<Any?>>>()
        val documents = mutableListOf<Skill>()
        val warnings = mutableListOf<String>()
        val failures = mutableListOf<Throwable>()
        val siblingInputs = mutableListOf<Pair<GitHubInfo, Skill>>()
        val queue = QueueDispatcher()
        val background = CoroutineScope(SupervisorJob() + queue + CoroutineExceptionHandler { _, error -> failures += error }).also(scopes::add)
        val snapshot: () -> List<Skill> = { events += "read"; state }
        val publish: (List<Skill>) -> Unit = { events += "publish"; state = it }
        val clock: () -> Long = { events += "clock"; tick++ }
        val mutations = SkillMutations(snapshot, publish, SkillMutationSql { sql, args ->
            events += "sql"; if(failSql) error("sql")
            statements += sql to args.toList()
        }, { events += "write"; if(failWrite) error("write"); documents += it }, {}, clock)
        val urls = object : SkillGitHubUrls() {
            override fun document(value: String) = if (invalidUrl) null else if (noLocation) value else super.document(value)
            override fun location(value: String) = if (invalidUrl || noLocation) null else super.location(value)
        }
        val fetch: suspend (String) -> String? = { events += "fetch:$it"; fetchAction?.invoke(); payload }
        val importContent: (String, String) -> Skill? = { text, url ->
            events += "import:$url"
            if(rejectImport) null else mutations.importContent(text, ImportSource.URL, url)
        }
        val updateDocument: (String, ParsedSkill) -> Boolean = { id, document ->
            events += "update:$id"
            if(rejectUpdate) false else mutations.updateDocument(id, document).also { afterUpdate?.invoke() }
        }
        val siblings: suspend (GitHubInfo, Skill) -> SiblingDownloadOutcome = { location, skill ->
            events += "siblings:${skill.id}"; siblingInputs += location to skill; siblingsAction?.invoke(); outcome
        }
        val persistCompletion: (String, Long) -> Unit = { id, time ->
            events += "completeSQL"; if(failCompletion) error("completion")
            statements += "UPDATE skills SET updated_at=? WHERE id=?" to listOf(time, id)
            afterCompletionSql?.invoke()
        }
        /** The user's skill an import of a document would replace: here, any stored skill of the same id. */
        val replaced: (String) -> String? = { text ->
            SkillDocumentCodec.decode(text)?.let { doc -> state.firstOrNull { it.id == SkillMutations.idForName(doc.name) }?.name }
        }
        val sync = SkillSync(snapshot, publish, urls, fetch, importContent, updateDocument, siblings,
            background, persistCompletion, clock, warnings::add, replaced = replaced)
        fun drain() = queue.drain()
    }

    @Test fun importRejectsInvalidUrlsNullDownloadsAndRejectedContentBeforeSchedulingWork() = runBlocking {
        for (case in 0..2) {
            val h = Harness(); h.invalidUrl = case == 0; if(case == 1) h.payload = null; h.rejectImport = case == 2
            assertNull(h.sync.importSkill(URL)); assertTrue(h.queue.tasks.isEmpty()); assertTrue(h.state.isEmpty())
            if(case == 0) assertTrue(h.events.isEmpty())
        }
    }

    @Test fun importPersistsBeforeReturningAndDefersSiblingsToTheRepositoryScope() = runBlocking {
        val h = Harness(); val imported = h.sync.importSkill(URL)!!
        assertEquals(listOf(imported), h.state); assertEquals(listOf(imported), h.documents)
        assertEquals(1, h.queue.tasks.size); assertTrue(h.siblingInputs.isEmpty())
        h.drain()
        assertEquals(imported.copy(updatedAt = 102), h.state.single())
        assertEquals(GitHubInfo("u", "r", "b", "id") to imported, h.siblingInputs.single())
        assertEquals(listOf(102L, imported.id), h.statements.last().second)
        assertTrue(h.warnings.isEmpty())
    }

    @Test fun successfulImportWithoutASiblingLocationDoesNotScheduleBackgroundWork() = runBlocking {
        val h = Harness(); h.noLocation = true
        assertNotNull(h.sync.importSkill("https://raw.githubusercontent.com/"))
        assertTrue(h.queue.tasks.isEmpty()); assertEquals(1, h.statements.size)
    }

    @Test fun cancellingTheImportCallerDoesNotCancelTheRepositoryDownload() = runBlocking {
        val h = Harness(); val caller = launch(start = CoroutineStart.UNDISPATCHED) {
            h.sync.importSkill(URL); awaitCancellation()
        }
        caller.cancelAndJoin(); assertTrue(h.background.isActive)
        h.drain(); assertEquals(1, h.siblingInputs.size); assertTrue("completeSQL" in h.events)
    }

    @Test fun backgroundCompletionPreservesEditsFlagsUsageAndSourceMadeDuringDownload() = runBlocking {
        val h = Harness(); val gate = CompletableDeferred<Unit>(); h.siblingsAction = { gate.await() }
        val imported = h.sync.importSkill(URL)!!; h.drain()
        val edited = imported.copy(name = "Edited", body = "Edited body", isEnabled = false, useCount = 80.0,
            version = "9.0", sourceURL = "new URL", importSource = ImportSource.FILE)
        h.state = listOf(edited); gate.complete(Unit); h.drain()
        assertEquals(edited.copy(updatedAt = 102), h.state.single())
    }

    @Test fun completionMergesIntoTheSnapshotAfterItsSqlWrite() = runBlocking {
        val h = Harness(); val imported = h.sync.importSkill(URL)!!
        val edited = imported.copy(name = "SQL-side edit", useCount = 90.0)
        h.afterCompletionSql = { h.state = listOf(edited) }
        h.drain(); assertEquals(edited.copy(updatedAt = 102), h.state.single())
    }

    @Test fun completionPreservesEachDuplicateIdsOwnMetadata() = runBlocking {
        val h = Harness(); val imported = h.sync.importSkill(URL)!!
        val first = imported.copy(name = "First"); val second = imported.copy(name = "Second", useCount = 40.0)
        h.state = listOf(first, skill("other"), second); h.drain()
        assertEquals(listOf(first.copy(updatedAt = 102), skill("other"), second.copy(updatedAt = 102)), h.state)
    }

    @Test fun deletedImportsAreNotReinsertedOnCompletion() = runBlocking {
        val h = Harness(); h.sync.importSkill(URL); h.state = emptyList(); h.drain()
        assertTrue(h.state.isEmpty()); assertTrue("completeSQL" in h.events)
    }

    @Test fun partialBackgroundDownloadsStillPersistCompletionAndReportTheReason() = runBlocking {
        for ((reason, expected) in listOf("rate limit" to "rate limit", null to "2 file(s) failed")) {
            val h = Harness(); h.outcome = SiblingDownloadOutcome(0, 2, reason)
            h.sync.importSkill(URL); h.drain()
            assertEquals(listOf("importFromGitHub partial for id: $expected"), h.warnings)
            assertEquals(102L, h.state.single().updatedAt)
        }
    }

    @Test fun failedBackgroundWorkDoesNotWriteCompletionOrDestroyTheSupervisorScope() = runBlocking {
        val h = Harness(); h.siblingsAction = { throw IOException("siblings") }
        h.sync.importSkill(URL); h.drain()
        assertEquals("siblings", h.failures.single().message); assertFalse("completeSQL" in h.events)
        assertTrue(h.background.isActive)
        h.siblingsAction = null; h.sync.importSkill(URL); h.drain(); assertTrue("completeSQL" in h.events)
    }

    @Test fun completionSqlFailureSuppressesPublicationAndPartialWarning() = runBlocking {
        val h = Harness(); val imported = h.sync.importSkill(URL)!!; h.failCompletion = true
        h.outcome = SiblingDownloadOutcome(0, 1, "partial"); h.drain()
        assertEquals(listOf(imported), h.state); assertEquals("completion", h.failures.single().message)
        assertEquals("completeSQL", h.events.last()); assertTrue(h.warnings.isEmpty())
    }

    @Test fun cancellingTheRepositoryScopePreventsPendingSiblingWork() = runBlocking {
        val h = Harness(); val imported = h.sync.importSkill(URL)!!
        h.background.cancel(); h.drain()
        assertEquals(listOf(imported), h.state); assertTrue(h.siblingInputs.isEmpty())
        assertFalse("completeSQL" in h.events)
    }

    @Test fun backgroundSiblingCancellationDoesNotRecordCompletion() = runBlocking {
        val h = Harness(); h.siblingsAction = { throw CancellationException("stop") }
        val imported = h.sync.importSkill(URL)!!; h.drain()
        assertEquals(listOf(imported), h.state); assertTrue(h.failures.isEmpty())
        assertFalse("completeSQL" in h.events); assertTrue(h.warnings.isEmpty())
    }

    @Test fun importFetchFailuresAndCancellationPropagateWithoutImporting() = runBlocking {
        for (error in listOf(IOException("network"), CancellationException("cancelled"))) {
            val h = Harness(); h.fetchAction = { throw error }
            assertSame(error, runCatching { h.sync.importSkill(URL) }.exceptionOrNull())
            assertTrue(h.documents.isEmpty()); assertTrue(h.queue.tasks.isEmpty())
        }
    }

    @Test fun updateValidatesTheExistingSkillAndSourceBeforeFetching() = runBlocking {
        for ((initial, reason) in listOf(emptyList<Skill>() to UpdateFailure.GONE,
            listOf(skill().copy(importSource = ImportSource.FILE)) to UpdateFailure.NO_ADDRESS)) {
            val h = Harness(initial)
            assertEquals(UpdateResult.Failure(reason), h.sync.updateSkill("id")); assertEquals(listOf("read"), h.events)
        }
    }

    @Test fun blankOrMissingStoredUrlsKeepTheExistingRecoveryMessage() = runBlocking {
        for (url in listOf(null, "", " \n")) {
            val h = Harness(listOf(skill().copy(sourceURL = url)))
            assertEquals(UpdateResult.Failure(UpdateFailure.NO_ADDRESS), h.sync.updateSkill("id"))
            assertEquals(listOf("read"), h.events)
        }
    }

    @Test fun aReasonOnScreenShowsTheAddressWithoutItsQueryValues() = runBlocking {
        val secret = "made-up-secret-7310"
        val typed = "$URL?token=$secret"
        val shownAddress = com.usesenko.app.util.SecretRedaction.address(typed)
        val invalid = Harness(listOf(skill().copy(sourceURL = typed))); invalid.invalidUrl = true
        assertEquals(UpdateResult.Failure(UpdateFailure.BAD_ADDRESS, shownAddress), invalid.sync.updateSkill("id"))
        val missing = Harness(listOf(skill().copy(sourceURL = typed))); missing.noLocation = true; missing.payload = null
        assertEquals(UpdateResult.Failure(UpdateFailure.REFUSED, shownAddress), missing.sync.updateSkill("id"))
        val failing = Harness(listOf(skill().copy(sourceURL = typed))); failing.fetchAction = { throw IOException("refused $typed") }
        val failure = failing.sync.updateSkill("id") as UpdateResult.Failure
        assertEquals(UpdateFailure.NETWORK, failure.reason)
        val detail = failure.detail.orEmpty()
        assertFalse(detail, detail.contains(secret))
        assertTrue(detail, detail.startsWith("refused "))
    }

    @Test fun invalidDownloadUrlNullBodyAndThrownNetworkErrorsKeepTheirFailureMessages() = runBlocking {
        val invalid = Harness(listOf(skill())); invalid.invalidUrl = true
        assertEquals(UpdateResult.Failure(UpdateFailure.BAD_ADDRESS, URL), invalid.sync.updateSkill("id"))
        val missing = Harness(listOf(skill())); missing.payload = null
        assertEquals(UpdateResult.Failure(UpdateFailure.REFUSED, URL), missing.sync.updateSkill("id"))
        for (message in listOf("network", null)) {
            val h = Harness(listOf(skill())); h.fetchAction = { throw IOException(message) }
            assertEquals(UpdateResult.Failure(UpdateFailure.NETWORK, message), h.sync.updateSkill("id"))
            assertTrue(h.documents.isEmpty())
        }
    }

    @Test fun theBackgroundFetchOfASkillCanBeCancelledAndANewImportOfTheSameSkillReplacesIt() = runBlocking {
        val h = Harness(); val gate = CompletableDeferred<Unit>(); var entered = 0; var finished = 0
        h.siblingsAction = { entered++; gate.await(); finished++ }
        val imported = h.sync.importSkill(URL)!!
        h.drain()
        assertEquals(1, entered); assertTrue(h.sync.isFetching(imported.id))
        // Deleting the skill stops the fetch of its files: nothing is completed for it afterwards.
        h.sync.cancel(imported.id)
        h.drain()
        assertFalse(h.sync.isFetching(imported.id)); assertEquals(0, finished); assertFalse("completeSQL" in h.events)
        // A second import of the same skill while the first still fetches takes its place.
        h.sync.importSkill(URL); h.drain(); assertEquals(2, entered)
        h.sync.importSkill(URL); h.drain(); assertEquals(3, entered)
        gate.complete(Unit); h.drain()
        assertEquals("only the latest fetch ran to its end", 1, finished)
        assertEquals(1, h.events.count { it == "completeSQL" })
        assertFalse(h.sync.isFetching(imported.id))
        assertTrue(h.failures.toString(), h.failures.isEmpty())
    }

    @Test fun aDownloadOverTheLimitFailsAnImportWithItsOwnErrorAndAnUpdateWithItsOwnReason() = runBlocking {
        val importing = Harness(); importing.fetchAction = { throw SkillDownloadTooLarge() }
        assertTrue(runCatching { importing.sync.importSkill(URL) }.exceptionOrNull() is SkillDownloadTooLarge)
        assertTrue(importing.documents.isEmpty()); assertTrue(importing.queue.tasks.isEmpty())
        val updating = Harness(listOf(skill())); updating.fetchAction = { throw SkillDownloadTooLarge() }
        assertTrue(runCatching { updating.sync.updateSkill("id") }.exceptionOrNull() is SkillDownloadTooLarge)
        assertTrue(updating.documents.isEmpty())
    }

    @Test fun updateCancellationPropagatesFromBothDocumentAndSiblingDownloads() = runBlocking {
        for (duringSiblings in listOf(false, true)) {
            val h = Harness(listOf(skill())); val stop = CancellationException("stop")
            if(duringSiblings) h.siblingsAction = { throw stop } else h.fetchAction = { throw stop }
            assertSame(stop, runCatching { h.sync.updateSkill("id") }.exceptionOrNull())
            assertTrue(h.queue.tasks.isEmpty())
        }
    }

    @Test fun invalidDownloadedDocumentsFailBeforeUpdating() = runBlocking {
        val h = Harness(listOf(skill())); h.payload = "invalid"
        assertEquals(UpdateResult.Failure(UpdateFailure.INVALID_DOCUMENT), h.sync.updateSkill("id"))
        assertTrue(h.documents.isEmpty()); assertTrue(h.siblingInputs.isEmpty())
    }

    @Test fun failedDocumentUpdatesDoNotStartSiblingDownloads() = runBlocking {
        val h = Harness(listOf(skill())); h.rejectUpdate = true
        assertEquals(UpdateResult.Failure(UpdateFailure.WRITE_FAILED), h.sync.updateSkill("id"))
        assertTrue(h.siblingInputs.isEmpty())
    }

    @Test fun downloadedVersionIsPersistedAlongWithOtherMetadataWithoutChangingIdOrSource() = runBlocking {
        val original = skill(); val h = Harness(listOf(original)); h.payload = content("Different Name", "9.0")
        val result = h.sync.updateSkill("id") as UpdateResult.Success
        val expected = original.copy(name = "Different Name", description = "Downloaded description", version = "9.0",
            body = "Downloaded body", updatedAt = 100)
        assertEquals(expected, result.skill); assertEquals(listOf(expected), h.documents); assertEquals(listOf(expected), h.state)
        assertEquals("9.0", h.statements.single().second[2]); assertEquals(expected, h.siblingInputs.single().second)
    }

    @Test fun updatesWaitForSiblingsAndReportTheLatestSnapshot() = runBlocking {
        val h = Harness(listOf(skill())); val gate = CompletableDeferred<Unit>(); h.siblingsAction = { gate.await() }
        val task = async(start = CoroutineStart.UNDISPATCHED) { h.sync.updateSkill("id") }
        assertFalse(task.isCompleted); assertEquals(1, h.documents.size)
        val latest = h.state.single().copy(isEnabled = true, useCount = 99.0); h.state = listOf(latest)
        gate.complete(Unit); assertEquals(UpdateResult.Success(latest), task.await()); assertTrue(h.queue.tasks.isEmpty())
    }

    @Test fun partialUpdatesUseExplicitOrCountBasedReasonsAndLatestMetadata() = runBlocking {
        for ((outcome, reason) in listOf(SiblingDownloadOutcome(1, 2, "reason") to "reason",
            SiblingDownloadOutcome(1, 2, null) to "2 sibling file(s) failed to download",
            SiblingDownloadOutcome(1, 0, "") to "")) {
            val h = Harness(listOf(skill())); h.outcome = outcome
            val result = h.sync.updateSkill("id")
            assertEquals(UpdateResult.PartialSuccess(h.state.single(), reason), result)
        }
    }

    @Test fun updatesWithoutASiblingLocationStillReturnTheUpdatedSkill() = runBlocking {
        val h = Harness(listOf(skill().copy(sourceURL = "https://raw.githubusercontent.com/"))); h.noLocation = true
        assertEquals(UpdateResult.Success(h.state.single().copy(name = "id", description = "Downloaded description", version = "2.0", body = "Downloaded body", updatedAt = 100)), h.sync.updateSkill("id"))
        assertTrue(h.siblingInputs.isEmpty())
    }

    @Test fun deletingASkillBeforeItsDocumentUpdateReturnsWriteFailure() = runBlocking {
        val h = Harness(listOf(skill())); h.fetchAction = { h.state = emptyList() }
        assertEquals(UpdateResult.Failure(UpdateFailure.WRITE_FAILED), h.sync.updateSkill("id"))
        assertTrue(h.documents.isEmpty()); assertTrue(h.siblingInputs.isEmpty())
    }

    @Test fun deletingASkillAfterDocumentUpdateReturnsFailureInsteadOfThrowing() = runBlocking {
        val h = Harness(listOf(skill())); h.afterUpdate = { h.state = emptyList() }
        assertEquals(UpdateResult.Failure(UpdateFailure.GONE), h.sync.updateSkill("id"))
        assertTrue(h.siblingInputs.isEmpty())
    }

    @Test fun deletingASkillDuringSiblingDownloadReturnsTheExistingDisappearanceFailure() = runBlocking {
        val h = Harness(listOf(skill())); h.siblingsAction = { h.state = emptyList() }
        assertEquals(UpdateResult.Failure(UpdateFailure.GONE), h.sync.updateSkill("id"))
    }

    @Test fun deletingASkillStopsTheFetchOfItsFilesStartedByAnUpdate() = runBlocking {
        val h = Harness(listOf(skill())); val started = CompletableDeferred<Unit>(); var finished = false
        h.siblingsAction = { started.complete(Unit); awaitCancellation() }
        val update = async { withTimeout(5_000) { h.sync.updateSkill("id") } }
        started.await()
        assertTrue(h.sync.isFetching("id"))
        // What deleting the skill does: it leaves the list and its fetch is cancelled.
        h.state = emptyList(); h.sync.cancel("id")
        assertEquals(UpdateResult.Failure(UpdateFailure.GONE), update.await())
        assertFalse(h.sync.isFetching("id"))
    }

    @Test fun updateStorageAndFileErrorsPropagateAfterTheFetchBoundary() = runBlocking {
        for (fileFailure in listOf(false, true)) {
            val h = Harness(listOf(skill())); h.failSql = !fileFailure; h.failWrite = fileFailure
            assertEquals(if(fileFailure) "write" else "sql", runCatching { h.sync.updateSkill("id") }.exceptionOrNull()?.message)
            assertEquals(listOf(skill()), h.state); assertTrue(h.siblingInputs.isEmpty())
        }
    }

    @Test fun siblingErrorsPropagateAfterTheUpdatedDocumentWasSaved() = runBlocking {
        val h = Harness(listOf(skill())); val failure = IOException("siblings")
        h.siblingsAction = { throw failure }
        assertSame(failure, runCatching { h.sync.updateSkill("id") }.exceptionOrNull())
        assertEquals("2.0", h.state.single().version); assertEquals(1, h.documents.size)
        assertTrue(h.queue.tasks.isEmpty())
    }

    @Test fun anImportThatWouldReplaceTheUsersSkillAsksAndADeclineWritesNothing() = runBlocking {
        val h = Harness(listOf(skill()))
        val asked = mutableListOf<String>()
        val declined = runCatching { h.sync.importSkill(URL) { name -> asked += name; false } }.exceptionOrNull()
        assertTrue(declined is SkillImportDeclined)
        assertEquals(listOf("Stored"), asked)
        assertTrue(h.documents.isEmpty()); assertTrue(h.queue.tasks.isEmpty())
        assertEquals(listOf(skill()), h.state)
        val replaced = h.sync.importSkill(URL) { true }
        assertEquals("id", replaced?.name)
        assertEquals(1, h.documents.size)
    }

    @Test fun anImportOfANewSkillAsksNothing() = runBlocking {
        val h = Harness()
        assertNotNull(h.sync.importSkill(URL) { fail("nothing to replace"); false })
    }
}
