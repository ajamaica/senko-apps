package com.usesenko.app.ui.settings.backup

import android.app.Application
import android.net.Uri
import android.provider.DocumentsContract
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.usesenko.app.backup.*
import com.usesenko.app.R
import com.usesenko.app.i18n.LocaleWrap
import com.usesenko.app.data.db.AppDatabase
import com.usesenko.app.logging.AppLogger
import java.io.File
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

class BackupViewModel(app: Application) : AndroidViewModel(app) {
    private val preferences = app.getSharedPreferences("backup_ui", 0)
    private val chosen = MutableStateFlow(preferences.getString("selectedCategories", null)
        ?.split(',')?.mapNotNull(BackupCategory::fromKey)?.toSet()
        ?: BackupCategory.backupable.toSet())
    val selected: StateFlow<Set<BackupCategory>> = chosen.asStateFlow()
    private val busy = MutableStateFlow(false)
    val isRunning: StateFlow<Boolean> = busy.asStateFlow()
    private var exportJob: Job? = null
    val exportInProgress: Boolean get() = exportJob != null
    private val status = MutableStateFlow<String?>(null)
    val statusText: StateFlow<String?> = status.asStateFlow()
    private val error = MutableStateFlow<String?>(null)
    val errorText: StateFlow<String?> = error.asStateFlow()
    private val outcome = MutableStateFlow<RunResult?>(null)
    val lastResult: StateFlow<RunResult?> = outcome.asStateFlow()
    private val history = BackupHistory.get(app)
    private val records = MutableStateFlow(history.records())
    val historyRecords: StateFlow<List<BackupHistory.Record>> = records.asStateFlow()
    private val loaded = MutableStateFlow<PendingRestore?>(null)
    val pending: StateFlow<PendingRestore?> = loaded.asStateFlow()
    private val restored = MutableStateFlow<BackupImporter.Report?>(null)
    val report: StateFlow<BackupImporter.Report?> = restored.asStateFlow()
    private val progress = MutableStateFlow<BackupImporter.Progress?>(null)
    val restoreProgress: StateFlow<BackupImporter.Progress?> = progress.asStateFlow()
    private val _restoreSelected =MutableStateFlow<Set<BackupCategory>>(emptySet())
    val restoreSelected: StateFlow<Set<BackupCategory>> = _restoreSelected.asStateFlow()

    data class RunResult(
        val totalBytes: Long,
        val skippedFiles: Int,
        val destinations: List<BackupHistory.DestinationOutcome>,
        val localCopyRemoved: Boolean = false,
    ) {
        val allDelivered: Boolean get() = destinations.isNotEmpty() && destinations.all { it.succeeded }
    }
    data class PendingRestore(val extractedRoot: File, val manifest: BackupManifest, val availableCategories: Set<BackupCategory>)

    private fun text(id: Int, vararg arguments: Any): String = LocaleWrap.localized(getApplication<Application>()).getString(id, *arguments)

    fun toggleCategory(category: BackupCategory, on: Boolean) {
        chosen.value = if (on) chosen.value + category else chosen.value - category
        preferences.edit().putString("selectedCategories", chosen.value.map { it.key }.sorted().joinToString(",")).apply()
    }
    fun toggleRestoreCategory(category: BackupCategory, on: Boolean) {
        _restoreSelected.value = if (on) _restoreSelected.value + category else _restoreSelected.value - category
    }
    fun clearError() { error.value = null }
    fun clearSettledSuccess() { if (!busy.value) outcome.value = null }
    fun refreshHistory() { records.value = history.records() }
    fun stopExport() {
        val job = exportJob ?: return
        AppLogger.info("BackupViewModel", "[Backup] user requested stop")
        job.cancel()
    }

    fun startExport(destination: Uri, destinationName: String) {
        if (busy.value) return
        if (chosen.value.isEmpty()) {
            error.value = text(R.string.backup_needs_category)
            return
        }
        val categories = chosen.value.toSet()
        busy.value = true
        error.value = null
        outcome.value = null
        exportJob = viewModelScope.launch {
            var entry = BackupHistory.Record(backupId = "", startedAt = System.currentTimeMillis(),
                status = BackupHistory.Status.RUNNING, categories = categories.map { it.key }.sorted())
            fun save() { history.upsert(entry); refreshHistory() }
            fun log(message: String, problem: Boolean = false) {
                entry = entry.copy(log = entry.log + BackupHistory.LogEntry(System.currentTimeMillis(), message, problem))
                save()
            }
            save()
            try {
                val app = getApplication<Application>()
                val summary = withContext(Dispatchers.IO) {
                    BackupExporter(app, AppDatabase.getInstance(app)).export(
                        BackupExporter.Options(categories = categories, maxFileBytes = null,
                            includeCredentials = false, passphrase = null, snapshotAtMillis = System.currentTimeMillis())
                    ) { message -> status.value = message; log(message) }
                }
                entry = entry.copy(backupId = summary.backupId, totalBytes = summary.totalBytes,
                    skippedFiles = summary.skippedFiles,
                    skippedEntries = summary.skippedPaths.map { BackupHistory.SkippedEntry(it.path, it.size) },
                    packageName = summary.packageFile.name)
                val providerName = runCatching {
                    val provider = app.packageManager.resolveContentProvider(destination.authority.orEmpty(), 0)
                    provider?.loadLabel(app.packageManager)?.toString()
                }.getOrNull()?.takeIf { it.isNotBlank() } ?: destinationName
                suspend fun discardFailedDelivery() {
                    withContext(NonCancellable + Dispatchers.IO) {
                        runCatching { DocumentsContract.deleteDocument(app.contentResolver, destination) }
                    }
                }
                val delivery = try {
                    withContext(Dispatchers.IO) {
                        BackupDocumentWriter.write(summary.packageFile,
                            { app.contentResolver.openOutputStream(destination, "wt") ?: error(text(R.string.backup_error_open_for_writing)) },
                            { app.contentResolver.openInputStream(destination) ?: error(text(R.string.backup_error_verify)) })
                    }
                    log(text(R.string.backup_log_delivered, providerName))
                    BackupHistory.DestinationOutcome(providerName, true, kind = "document", path = destination.toString())
                } catch (cancelled: CancellationException) {
                    discardFailedDelivery()
                    throw cancelled
                } catch (failure: Exception) {
                    discardFailedDelivery()
                    val detail = if (failure is BackupRestoreLimits.NotEnoughSpaceException) text(R.string.backup_error_not_enough_space) else failure.message ?: failure.toString()
                    log(text(R.string.backup_log_delivery_failed, providerName, detail), true)
                    BackupHistory.DestinationOutcome(providerName, false, detail, "document", destination.toString())
                }
                val removed = delivery.succeeded && withContext(Dispatchers.IO) { summary.packageFile.delete() }
                if (removed) {
                    val text = text(R.string.backup_local_removed, humanBytes(summary.totalBytes))
                    log(text)
                    AppLogger.info("BackupViewModel", "[Backup] $text")
                } else log(text(R.string.backup_local_kept))
                outcome.value = RunResult(summary.totalBytes, summary.skippedFiles, listOf(delivery), removed)
                if (!delivery.succeeded) error.value = text(R.string.backup_error_delivery_failed_for, "$providerName: ${delivery.detail}")
                entry = entry.copy(finishedAt = System.currentTimeMillis(), destinations = listOf(delivery),
                    status = if (delivery.succeeded && summary.skippedFiles == 0) BackupHistory.Status.SUCCEEDED else BackupHistory.Status.COMPLETED_WITH_ISSUES)
                save()
            } catch (cancelled: CancellationException) {
                log(STOPPED_MARKER, true)
                entry = entry.copy(finishedAt = System.currentTimeMillis(), status = BackupHistory.Status.FAILED, errorMessage = STOPPED_MARKER)
                save()
                AppLogger.info("BackupViewModel", "[Backup] export cancelled by user")
                error.value = null
            } catch (failure: Exception) {
                val detail = if (failure is BackupRestoreLimits.NotEnoughSpaceException) text(R.string.backup_error_not_enough_space) else failure.message ?: failure.toString()
                error.value = detail
                log(detail, true)
                entry = entry.copy(finishedAt = System.currentTimeMillis(), status = BackupHistory.Status.FAILED, errorMessage = detail)
                save()
                AppLogger.error("BackupViewModel", "[Backup] export failed: $detail")
            } finally {
                status.value = null
                busy.value = false
                exportJob = null
            }
        }
    }

    fun loadPackage(uri: Uri) {
        restored.value = null
        viewModelScope.launch {
            busy.value = true
            var scratch: File? = null
            try {
                val app = getApplication<Application>()
                val prepared = withContext(Dispatchers.IO) {
                    val folder = File(app.cacheDir, "restore-${UUID.randomUUID()}").apply { mkdirs() }
                    scratch = folder
                    val archive = File(folder, "source.zip")
                    // The chosen file's size is not trusted either: the copy stops before the device's free space runs out.
                    val budget = BackupRestoreLimits.extractionBudget(folder)
                    app.contentResolver.openInputStream(uri)?.use { input -> archive.outputStream().use { output ->
                        try {
                            copyBackupBytes(input, ByteArray(BACKUP_ZIP_BUFFER_BYTES), budget) { bytes, count -> output.write(bytes, 0, count) }
                        } catch (_: BackupZip.ZipException) { throw BackupRestoreLimits.NotEnoughSpaceException() }
                    } } ?: error(text(R.string.backup_error_open_file))
                    val extracted = File(folder, "contents").apply { mkdirs() }
                    BackupZip.extract(archive, extracted)
                    archive.delete()
                    val root = BackupZip.packageRoot(extracted)
                    val manifest = BackupPackageReader(root).readManifest()
                    PendingRestore(root, manifest, manifest.categories.keys.mapNotNull(BackupCategory::fromKey).toSet())
                }
                loaded.value?.let(::discard)
                loaded.value = prepared
                _restoreSelected.value = prepared.availableCategories
            } catch (failure: Exception) {
                scratch?.deleteRecursively()
                val detail = if (failure is BackupRestoreLimits.NotEnoughSpaceException) text(R.string.backup_error_not_enough_space) else failure.message ?: failure.toString()
                error.value = detail
                AppLogger.error("BackupViewModel", "[Restore] load failed: $detail")
            } finally { busy.value = false; status.value = null }
        }
    }
    /** Deletes a loaded package's whole `restore-*` folder in the cache (the unpacked package sits inside it). */
    private fun discard(pending: PendingRestore) {
        val folder = generateSequence(pending.extractedRoot) { it.parentFile }.firstOrNull { it.name.startsWith("restore-") }
        (folder ?: pending.extractedRoot).deleteRecursively()
    }
    /** Leaving the page drops a package that was loaded and not restored, with what it holds. */
    override fun onCleared() {
        // A restore still reading the package deletes it when it ends instead.
        if (lease.close()) loaded.value?.let(::discard)
        super.onCleared()
    }
    private val lease = RestoreFolderLease()
    fun cancelRestore() {
        loaded.value?.let(::discard)
        loaded.value = null
        _restoreSelected.value = emptySet()
    }
    fun dismissReport() { restored.value = null }
    /**
     * Whether a restore of the loaded package can start with [passphrase]; when not, says why on the page. The page asks
     * its question only after this, so a confirmed restore never ends in a missing-category or passphrase message.
     */
    fun restoreCanStart(passphrase: String?): Boolean {
        val source = loaded.value ?: return false
        val refusal = restoreRefusal(_restoreSelected.value, source.manifest.encryption != null, passphrase)
        error.value = refusal?.let(::text)
        return refusal == null
    }

    fun startRestore(passphrase: String?) {
        val source = loaded.value ?: return
        if (busy.value) return
        if (!restoreCanStart(passphrase)) return
        val categories = _restoreSelected.value.toSet()
        busy.value = true
        error.value = null
        progress.value = null
        lease.begin()
        viewModelScope.launch {
            try {
                val app = getApplication<Application>()
                restored.value = withContext(Dispatchers.IO) {
                    BackupImporter(app, AppDatabase.getInstance(app)).import(source.extractedRoot,
                        BackupImporter.Options(categories = categories, skipIntegrityCheck = false, passphrase = passphrase),
                        { status.value = it }, { progress.value = it })
                }
                discard(source)
                loaded.value = null
                progress.value = null
            } catch (failure: Exception) {
                val detail = if (failure is BackupRestoreLimits.NotEnoughSpaceException) text(R.string.backup_error_not_enough_space) else failure.message ?: failure.toString()
                error.value = detail
                AppLogger.error("BackupViewModel", "[Restore] failed: $detail")
            } finally {
                busy.value = false; status.value = null
                if (lease.end()) discard(source)
            }
        }
    }
    companion object { const val STOPPED_MARKER = "stopped" }
}

/** Why a restore cannot start (a string resource), or null when it can. */
internal fun restoreRefusal(selected: Collection<*>, encrypted: Boolean, passphrase: String?): Int? = when {
    selected.isEmpty() -> R.string.backup_restore_needs_category
    encrypted && passphrase.isNullOrEmpty() -> R.string.backup_restore_needs_passphrase
    else -> null
}
