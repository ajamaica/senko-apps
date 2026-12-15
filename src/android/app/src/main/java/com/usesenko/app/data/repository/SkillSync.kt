package com.usesenko.app.data.repository

import com.usesenko.app.data.repository.SkillRepository.GitHubInfo
import com.usesenko.app.data.repository.SkillRepository.ImportSource
import com.usesenko.app.data.repository.SkillRepository.ParsedSkill
import com.usesenko.app.data.repository.SkillRepository.SiblingDownloadOutcome
import com.usesenko.app.data.repository.SkillRepository.Skill
import com.usesenko.app.data.repository.SkillRepository.UpdateFailure
import com.usesenko.app.data.repository.SkillRepository.UpdateResult
import com.usesenko.app.util.SecretRedaction
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/** Import documents immediately, finish import resources in the repository scope, and await updates. */
internal class SkillSync(
    private val snapshot: () -> List<Skill>,
    private val publish: (List<Skill>) -> Unit,
    private val urls: SkillGitHubUrls,
    private val fetch: suspend (String) -> String?,
    private val importContent: (String, String) -> Skill?,
    private val updateDocument: (String, ParsedSkill) -> Boolean,
    private val siblings: suspend (GitHubInfo, Skill) -> SiblingDownloadOutcome,
    private val background: CoroutineScope,
    private val persistCompletion: (String, Long) -> Unit,
    private val clock: () -> Long = System::currentTimeMillis,
    private val warn: (String) -> Unit = {},
    /** Runs a read-change-publish step so that no other change of the skills can come between its parts. */
    private val atomically: (() -> Unit) -> Unit = { it() },
    /** The name of the user's own skill that importing a document would replace, or null. */
    private val replaced: (String) -> String? = { null },
) {
    suspend fun importSkill(url: String, mayReplace: suspend (String) -> Boolean = { true }): Skill? {
        val raw = urls.document(url) ?: return null
        val content = fetch(raw) ?: return null
        // Asked after the download, so the question names the skill the document really replaces.
        replaced(content)?.let { name -> if (!mayReplace(name)) throw SkillImportDeclined() }
        val imported = importContent(content, url) ?: return null
        val location = urls.location(url) ?: return imported
        val job = background.launch(start = CoroutineStart.LAZY) {
            val result = siblings(location, imported)
            atomically {
                val completedAt = clock()
                persistCompletion(imported.id, completedAt)
                // The user may have edited or disabled the skill while its resources downloaded.
                publish(snapshot().map { if (it.id == imported.id) it.copy(updatedAt = completedAt) else it })
            }
            if (!result.isComplete) {
                warn("importFromGitHub partial for ${imported.id}: ${result.reason ?: "${result.filesFailed} file(s) failed"}")
            }
        }
        // One fetch per skill: a new import of the same skill takes the place of one that still runs.
        fetching.put(imported.id, job)?.cancel()
        job.invokeOnCompletion { fetching.remove(imported.id, job) }
        job.start()
        return imported
    }

    /** The fetches of files beside a document that still run, by skill id. */
    private val fetching = java.util.concurrent.ConcurrentHashMap<String, Job>()

    /** Whether files beside the document of skill [id] are still being fetched. */
    fun isFetching(id: String): Boolean = fetching[id]?.isActive == true

    /** Stops fetching the files of skill [id]: called when the skill is deleted. What was already written stays. */
    fun cancel(id: String) { fetching.remove(id)?.cancel() }

    suspend fun updateSkill(id: String): UpdateResult {
        val existing = snapshot().firstOrNull { it.id == id } ?: return UpdateResult.Failure(UpdateFailure.GONE)
        if (existing.importSource != ImportSource.URL) return UpdateResult.Failure(UpdateFailure.NO_ADDRESS)
        val url = existing.sourceURL?.takeUnless(String::isBlank)
            ?: return UpdateResult.Failure(UpdateFailure.NO_ADDRESS)
        // A detail is shown on screen: an address in it never carries user-info or query values.
        val raw = urls.document(url) ?: return UpdateResult.Failure(UpdateFailure.BAD_ADDRESS, SecretRedaction.address(url))
        val content = try {
            fetch(raw)
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (tooLarge: SkillDownloadTooLarge) {
            // Its own error, so that the screen can say it in the user's language with the limit it has.
            throw tooLarge
        } catch (failure: Exception) {
            return UpdateResult.Failure(UpdateFailure.NETWORK, failure.message?.let { SecretRedaction.errorAnswer(it, 300) })
        } ?: return UpdateResult.Failure(UpdateFailure.REFUSED, SecretRedaction.address(raw))
        val parsed = SkillDocumentCodec.decode(content)
            ?: return UpdateResult.Failure(UpdateFailure.INVALID_DOCUMENT)
        if (!updateDocument(id, parsed)) return UpdateResult.Failure(UpdateFailure.WRITE_FAILED)

        val location = urls.location(url)
        val outcome = if (location == null) null else {
            val current = snapshot().firstOrNull { it.id == id } ?: return disappeared()
            fetchSiblings(id) { siblings(location, current) } ?: return disappeared()
        }
        val latest = snapshot().firstOrNull { it.id == id } ?: return disappeared()
        return if (outcome == null || outcome.isComplete) UpdateResult.Success(latest)
        else UpdateResult.PartialSuccess(latest, outcome.reason ?: "${outcome.filesFailed} sibling file(s) failed to download")
    }

    /**
     * Runs an update's fetch of the files beside the document as one of the fetches [cancel] stops, still in the
     * caller's coroutine. Null when it was stopped because the skill was deleted; any other cancellation is passed on.
     */
    private suspend fun fetchSiblings(id: String, fetch: suspend () -> SiblingDownloadOutcome): SiblingDownloadOutcome? {
        // The fetch's own result or failure, kept as it is (an await would hand back a copy of a failure).
        var result: Result<SiblingDownloadOutcome>? = null
        coroutineScope {
            val job = launch {
                try {
                    result = Result.success(fetch())
                } catch (failure: Throwable) {
                    result = Result.failure(failure)
                    if (failure is CancellationException) throw failure
                }
            }
            fetching.put(id, job)?.cancel()
            job.invokeOnCompletion { fetching.remove(id, job) }
            job.join()
        }
        val outcome = result ?: return null
        val failure = outcome.exceptionOrNull()
        if (failure is CancellationException && currentCoroutineContext().isActive && snapshot().none { it.id == id }) return null
        return outcome.getOrThrow()
    }

    private fun disappeared() = UpdateResult.Failure(UpdateFailure.GONE)
}
