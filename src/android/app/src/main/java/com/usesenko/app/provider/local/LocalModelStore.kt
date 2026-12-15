package com.usesenko.app.provider.local

import android.content.Context
import android.util.Log
import com.usesenko.app.R
import com.usesenko.app.data.model.ProviderCredential
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.ProviderType
import com.usesenko.app.data.repository.ProviderRepository
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import okhttp3.OkHttpClient
import okhttp3.Request

/**
 * Downloads, cancels and deletes on-device models, and keeps the on-device
 * provider's model list in sync so installed models show up in the picker.
 * Mirrors iOS `LocalModelStore`. Downloads resume from the partial file, and a
 * file whose SHA-256 differs from the catalog is discarded.
 */
object LocalModelStore {
    private const val TAG = "LocalModelStore"

    sealed interface Status {
        data object NotInstalled : Status
        data class Downloading(val received: Long, val total: Long) : Status
        data object Verifying : Status
        data class Installed(val bytes: Long) : Status
        data class Failed(val message: String) : Status
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val jobs = mutableMapOf<String, Job>()
    private val _statuses = MutableStateFlow<Map<String, Status>>(emptyMap())
    val statuses: StateFlow<Map<String, Status>> = _statuses.asStateFlow()

    private val client by lazy {
        OkHttpClient.Builder().connectTimeout(30, TimeUnit.SECONDS).readTimeout(60, TimeUnit.SECONDS).build()
    }

    fun reload(context: Context): Unit = synchronized(jobs) {
        val next = _statuses.value.toMutableMap()
        for (spec in LocalModelCatalog.all) {
            if (spec.id in jobs) continue
            val file = LocalModelFiles.modelFile(context, spec)
            next[spec.id] = if (file.isFile) Status.Installed(file.length()) else Status.NotInstalled
        }
        _statuses.value = next
    }

    fun download(context: Context, spec: LocalModelSpec, repository: ProviderRepository): Unit = synchronized(jobs) {
        val app = context.applicationContext
        if (spec.id in jobs || LocalModelFiles.isInstalled(app, spec)) return
        set(spec, Status.Downloading(0, spec.bytes))
        jobs[spec.id] = scope.launch {
            val result = runCatching { fetch(app, spec) }
            synchronized(jobs) { jobs.remove(spec.id) }
            result.onSuccess {
                set(spec, Status.Installed(LocalModelFiles.modelFile(app, spec).length()))
                syncProviderModels(app, repository, ensureInstance = true)
            }.onFailure { error ->
                if (error is CancellationException) {
                    set(spec, Status.NotInstalled)
                } else {
                    Log.w(TAG, "Download failed for ${spec.id}", error)
                    // Network errors carry socket wording; only Senko's own
                    // messages are shown as written. Retry resumes the file.
                    val message = (error as? DownloadError)?.message ?: app.getString(R.string.local_models_download_failed)
                    set(spec, Status.Failed(message))
                }
            }
        }
    }

    /** Stops the download; the partial file stays so a later download resumes. */
    fun cancel(spec: LocalModelSpec) {
        synchronized(jobs) { jobs[spec.id] }?.cancel()
    }

    suspend fun delete(context: Context, spec: LocalModelSpec, repository: ProviderRepository) {
        val app = context.applicationContext
        cancel(spec)
        LocalModelRuntime.evict(spec)
        LocalModelFiles.modelFile(app, spec).delete()
        LocalModelFiles.partialFile(app, spec).delete()
        set(spec, Status.NotInstalled)
        syncProviderModels(app, repository, ensureInstance = false)
    }

    /**
     * Installed models are the on-device instance's models. Adds the instance
     * with the first download, like iOS adding the Apple provider.
     */
    fun syncProviderModels(context: Context, repository: ProviderRepository, ensureInstance: Boolean) {
        val models = LocalModelCatalog.all.filter { LocalModelFiles.isInstalled(context, it) }
            .map { it.llmModel(context.getString(R.string.local_models_model_label, it.displayName)) }
        val existing = repository.config.value.instances.firstOrNull { it.providerType == ProviderType.onDevice }
        val instance = existing ?: if (ensureInstance) {
            ProviderInstance(UUID.randomUUID().toString(), context.getString(R.string.local_models_provider_label),
                ProviderType.onDevice, ProviderCredential.apiKey).also(repository::addInstance)
        } else {
            return
        }
        repository.replaceEntries(instance.id, models)
    }

    private fun set(spec: LocalModelSpec, status: Status) = _statuses.update { it + (spec.id to status) }

    private suspend fun fetch(context: Context, spec: LocalModelSpec) {
        val root = LocalModelFiles.rootDirectory(context).apply { mkdirs() }
        val partial = LocalModelFiles.partialFile(context, spec)
        if (partial.length() > spec.bytes) partial.delete()
        if (root.usableSpace < spec.bytes - partial.length() + FREE_SPACE_MARGIN) {
            throw DownloadError(context.getString(R.string.local_models_error_space, spec.displayName))
        }
        // Dropped connections resume from the partial file a few times before
        // the user has to tap Retry.
        var attempt = 0
        while (partial.length() < spec.bytes) {
            try {
                transfer(context, spec, partial)
            } catch (e: IOException) {
                if (e is DownloadError || ++attempt >= RESUME_ATTEMPTS) throw e
                Log.w(TAG, "Download of ${spec.id} dropped; resuming (attempt $attempt)", e)
                kotlinx.coroutines.delay(attempt * 2_000L)
            }
        }
        set(spec, Status.Verifying)
        if (partial.length() != spec.bytes || sha256(partial) != spec.sha256) {
            partial.delete()
            throw DownloadError(context.getString(R.string.local_models_error_corrupt, spec.displayName))
        }
        val destination = LocalModelFiles.modelFile(context, spec)
        destination.delete()
        if (!partial.renameTo(destination)) throw DownloadError(context.getString(R.string.local_models_download_failed))
    }

    private suspend fun transfer(context: Context, spec: LocalModelSpec, partial: File) {
        val request = Request.Builder().url(spec.downloadUrl)
            .apply { if (partial.length() > 0) header("Range", "bytes=${partial.length()}-") }
            .build()
        client.newCall(request).execute().use { response ->
            if (!response.isSuccessful) {
                throw DownloadError(context.getString(R.string.local_models_error_http, response.code))
            }
            // A server that ignores Range sends the whole file again.
            val append = response.code == 206
            var received = if (append) partial.length() else 0L
            val body = response.body ?: throw DownloadError(context.getString(R.string.local_models_download_failed))
            FileOutputStream(partial, append).use { output ->
                body.byteStream().use { input ->
                    val buffer = ByteArray(1 shl 16)
                    var lastReport = 0L
                    while (true) {
                        kotlin.coroutines.coroutineContext.ensureActive()
                        val read = input.read(buffer)
                        if (read < 0) break
                        output.write(buffer, 0, read)
                        received += read
                        if (received - lastReport >= REPORT_EVERY || received == spec.bytes) {
                            lastReport = received
                            set(spec, Status.Downloading(received, spec.bytes))
                        }
                    }
                }
            }
        }
    }

    private suspend fun sha256(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input ->
            val buffer = ByteArray(1 shl 20)
            while (true) {
                kotlin.coroutines.coroutineContext.ensureActive()
                val read = input.read(buffer)
                if (read < 0) break
                digest.update(buffer, 0, read)
            }
        }
        return digest.digest().joinToString("") { "%02x".format(it) }
    }

    /** A failure explained in the user's language. */
    private class DownloadError(message: String) : IOException(message)

    private const val RESUME_ATTEMPTS = 5
    private const val REPORT_EVERY = 4L shl 20
    private const val FREE_SPACE_MARGIN = 200L shl 20
}
