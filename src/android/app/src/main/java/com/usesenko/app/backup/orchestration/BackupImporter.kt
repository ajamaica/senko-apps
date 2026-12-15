package com.usesenko.app.backup

import android.content.Context
import android.util.Base64
import com.usesenko.app.R
import com.usesenko.app.SenkoApp
import com.usesenko.app.data.db.*
import com.usesenko.app.data.model.ProviderConfig
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.ProviderType
import com.usesenko.app.data.repository.ChatRepository
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.sandbox.GuestFolderFiles
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.*
import java.io.File
import java.text.SimpleDateFormat
import java.util.Locale
import java.util.TimeZone
import java.util.UUID

/** Authenticates and materializes a package before applying its selected categories. */
class BackupImporter(private val context: Context, private val db: AppDatabase) {
    data class Options(val categories: Set<BackupCategory>? = null, val skipIntegrityCheck: Boolean = false, val passphrase: String? = null)
    data class CategoryReport(
        val category: String, var imported: Int = 0, var updated: Int = 0, var skipped: Int = 0,
        var unreadable: Int = 0, var filesWritten: Int = 0, var bytesWritten: Long = 0,
        var sizeSkippedInPackage: Int = 0, var notDownloadedInPackage: Int = 0,
        var missingBlobs: Int = 0, var rejectedPaths: Int = 0, var credentialsRestored: Int = 0,
        var credentialsKept: Int = 0, var failed: String? = null,
        /** Environment variables a restore did not bring back (not a secret by name, or the app's own). */
        var refused: Int = 0,
        /** The names (never the values) of the environment variables a restore added, shown on the result. */
        val addedNames: MutableList<String> = mutableListOf(),
    )
    data class Progress(val categoryKey: String, val done: Int = 0, val total: Int? = null)
    data class Report(
        val backupId: String, val createdAt: String?, val sourcePlatform: String?,
        val categories: MutableList<CategoryReport> = mutableListOf(), var integrityChecked: Int = 0,
        var integrityFailed: List<String> = emptyList(), var wasEncrypted: Boolean = false,
        val warnings: MutableList<String> = mutableListOf(), var durationMillis: Long = 0,
        /** Files of the package its manifest does not list (or, when encrypted, lists unencrypted): never read. */
        var ignoredMembers: Int = 0,
    ) {
        val totalImported: Int get() = categories.sumOf { it.imported }
        val totalUpdated: Int get() = categories.sumOf { it.updated }
        val totalSkipped: Int get() = categories.sumOf { it.skipped }
        val totalMissingBlobs: Int get() = categories.sumOf { it.missingBlobs }
    }

    suspend fun import(packageRoot: File, options: Options = Options(), onProgress: ((String) -> Unit)? = null, onCount: ((Progress) -> Unit)? = null): Report = mutex.withLock {
        val started = System.currentTimeMillis()
        val reader = BackupPackageReader(packageRoot)
        val manifest = reader.readManifest()
        reader.assertNoUndeclaredEncryption(manifest)
        val report = Report(manifest.backupId, manifest.createdAt.takeIf { it.isNotEmpty() }, manifest.app.platform, wasEncrypted = manifest.encryption != null)
        val scratch = File(context.cacheDir, "backup-import-${UUID.randomUUID()}")
        var keys: BackupCrypto.Keys? = null
        fun progress(resource: Int) { onProgress?.invoke(context.getString(resource)) }
        try {
            if (manifest.encryption != null) {
                val passphrase = options.passphrase?.takeIf { it.isNotEmpty() } ?: throw BackupException("This backup is encrypted. Enter its passphrase to restore.")
                progress(R.string.backup_progress_checking_passphrase)
                keys = reader.unlock(passphrase, manifest)
            }
            if (!options.skipIntegrityCheck) {
                progress(R.string.backup_progress_verifying)
                val failed = reader.verifyIntegrity(manifest)
                report.integrityChecked = manifest.integrity.size
                report.integrityFailed = failed
                if (failed.isNotEmpty()) throw BackupException(integrityFailure(failed))
            }
            if (keys != null) progress(R.string.backup_progress_decrypting)
            // Only what the manifest lists, as it lists it: nothing added to a package is restored.
            val authenticated = reader.authenticatedMembers(manifest, keys, scratch)
            val root = authenticated.root
            report.ignoredMembers = authenticated.ignored
            if (authenticated.ignored > 0) AppLogger.warning("Restore", "[Restore] ${authenticated.ignored} package file(s) not in the manifest were ignored")
            val indexFile = File(root, "files.index.jsonl")
            val secrets = runCatching { BackupFormat.json.decodeFromString(BackupSecrets.serializer(), document(File(root, "secrets.json"))!!) }.getOrDefault(BackupSecrets())
            var indexLinesCounted = false
            for ((category, label) in restoreOrder) {
                if (category.key !in manifest.categories || options.categories?.contains(category) == false) continue
                onProgress?.invoke(context.getString(R.string.backup_progress_restoring_category, context.getString(label)))
                val total = manifest.categories[category.key]?.entries?.takeIf { it > 0 }
                onCount?.invoke(Progress(category.key, total = total))
                val restored = try {
                    val result = CategoryReport(category.key)
                    when (category) {
                        BackupCategory.CHATS -> chats(root, result) { done -> onCount?.invoke(Progress(category.key, done, total)) }
                        BackupCategory.MEMORY -> memory(root, result)
                        BackupCategory.MCP_SERVERS -> mcp(root, result)
                        BackupCategory.PROVIDERS -> providers(root, secrets, result)
                        BackupCategory.ENVIRONMENT_VARIABLES -> environment(root, secrets, result)
                        else -> Unit
                    }
                    if (category.carriesFileTree) { files(root, indexFile, category, result, !indexLinesCounted); indexLinesCounted = true }
                    result
                } catch (error: Exception) { CategoryReport(category.key, failed = failureText(error, context.getString(R.string.backup_error_not_enough_space))) }
                report.categories += restored
            }
            if (report.totalMissingBlobs > 0) report.warnings += "${report.totalMissingBlobs} file(s) were listed in the backup but their content was missing from the package."
            report.durationMillis = System.currentTimeMillis() - started
            report
        } finally {
            keys?.destroy()
            scratch.deleteRecursively()
        }
    }

    /**
     * The records of [name]'s shards in order, handed to [block] and closed when it ends, however it ends. A line
     * that is too long, too deep or not a record is skipped and counted in [result]'s unreadable figure.
     */
    private inline fun <T> withRecords(root: File, name: String, result: CategoryReport, block: (Sequence<JsonObject>) -> T): T {
        val files = File(root, "data").listFiles().orEmpty().filter {
            it.isFile && (it.name == "$name.jsonl" || it.name.startsWith("$name-") && it.name.endsWith(".jsonl"))
        }.sortedBy { it.name }
        return BackupRestoreLimits.LineReader(files).use { reader -> block(recordsOf(reader) { result.unreadable++ }) }
    }
    /** A JSON document of the package as text; null when it is missing or over the document limit. */
    private fun document(file: File): String? = BackupRestoreLimits.readBounded(file, BackupRestoreLimits.MAX_DOCUMENT_BYTES)
        ?.toString(Charsets.UTF_8)?.let(BackupRestoreLimits::parsable)
    private fun JsonObject.text(key: String): String? = (get(key) as? JsonPrimitive)?.contentOrNull
    private fun JsonObject.integer(key: String): Int? = (get(key) as? JsonPrimitive)?.intOrNull
    private suspend fun chats(root: File, result: CategoryReport, count: (Int) -> Unit) {
        val dao = db.chatDao()
        val touched = linkedSetOf<String>()
        fun tick() {
            val done = result.imported + result.updated + result.skipped
            if (done > 0 && done % 200 == 0) count(done)
        }
        withRecords(root, "folders", result) { records -> for (data in records) {
            val id = data.text("id") ?: continue
            val remote = FolderEntity(id, data.text("name").orEmpty(), data.text("icon"), data.text("color"), data.text("origin") ?: "manual",
                data.integer("sortIndex") ?: 0, data.millis("pinnedAt"), data.text("description") ?: data.text("desc"), data.millis("createdAt") ?: 0, data.millis("updatedAt") ?: 0)
            val local = dao.getFolder(id)
            if (local == null || remote.updatedAt > local.updatedAt) {
                dao.insertFolder(remote)
                if (local == null) result.imported++ else result.updated++
            } else result.skipped++
            tick()
        } }
        withRecords(root, "sessions", result) { records -> for (record in records) {
            // iPhone backups nest the session under "session" with wrapper fields beside it; Android
            // writes everything flat. Merging lets one reader take both.
            val data = (record["session"] as? JsonObject)?.let { JsonObject(record.filterKeys { key -> key != "session" } + it) } ?: record
            val id = data.text("id")
            if (id == null) { result.unreadable++; continue }
            val updated = data.millis("updatedAt") ?: 0
            val remote = ChatSessionEntity(id, data.text("title"), data.text("modelId").orEmpty(), data.millis("createdAt") ?: updated, updated,
                data.text("category"), data.text("lastMessage"), data.text("modelBinding"), data.text("source"),
                if ((data["memoryEnabled"] as? JsonPrimitive)?.booleanOrNull == false) 0 else 1,
                data.millis("pinnedAt"), data.integer("editCount") ?: 0, data.text("thinkingOverride"), data.text("folderId"), DocumentRefBackup.decode(data["documentRef"]))
            val local = dao.getSession(id)
            if (local == null || remote.updatedAt > local.updatedAt) {
                if (local == null) dao.insertSession(remote) else dao.updateSession(remote)
                if (local == null) result.imported++ else result.updated++
            } else result.skipped++
            touched += id
            tick()
        } }
        withRecords(root, "messages", result) { records -> for (data in records) {
            val id = data.text("id"); val session = data.text("sessionId")
            if (id == null || session == null) { result.unreadable++; continue }
            if (dao.getSession(session) == null) { result.skipped++; tick(); continue }
            val created = data.millis("createdAt") ?: 0
            dao.insertMessage(MessageEntity(id, session, data.text("role") ?: "user", data["parts"]?.toString() ?: "[]", created,
                data["tokenUsage"]?.takeUnless { it == JsonNull }?.toString(), data.integer("sortOrder") ?: 0,
                data.text("reasoningContent"), data.integer("streamInterruptCount") ?: 0, created, null,
                data.text("modelId"), data.text("modelDisplayName"), data.text("providerType"), data.text("providerInstanceId")))
            result.imported++; touched += session; tick()
        } }
        withRecords(root, "compact_markers", result) { records -> for (data in records) {
            val id = data.text("id") ?: continue
            val session = data.text("sessionId") ?: continue
            if (dao.getSession(session) == null) { result.skipped++; tick(); continue }
            // Restoring the same backup twice must merge, so a marker that is already there is a skip.
            val inserted = runCatching { dao.insertCompactMarker(CompactMarkerEntity(id, session, data.text("summary").orEmpty(), data.integer("firstKeptSortOrder") ?: 0,
                data.integer("compactedCount") ?: 0, data.millis("createdAt") ?: 0, data.integer("uiBoundarySortOrder"),
                data.text("boundaryMessageId"), data.text("firstKeptMessageId"), data.text("lastCompactedMessageId"))) }.isSuccess
            if (inserted) { result.imported++; touched += session } else result.skipped++
            tick()
        } }
        for (session in touched) {
            val parts = dao.lastMessageParts(session) ?: continue
            val preview = ChatRepository.extractTextPreview(parts)
            if (preview?.isNotBlank() == true) dao.updateLastMessage(session, preview, dao.getSession(session)?.updatedAt ?: 0)
        }
    }
    /** Restores [category]'s files, reading the index again for it (its length is the package's to choose), closed however it ends. */
    private fun files(root: File, indexFile: File, category: BackupCategory, result: CategoryReport, countIndexLines: Boolean) {
        val target = File(context.filesDir, when (category) {
            BackupCategory.CHATS -> "senko-sessions"
            BackupCategory.SHARED_FILES -> "senko-global/shared"
            else -> "senko-global/skills"
        })
        val restored = BackupRestoreLimits.LineReader(listOfNotNull(indexFile.takeIf { it.isFile })).use { reader ->
            // The index is read once per file category; a line it cannot use is counted against the first only.
            val index = indexEntriesOf(reader) { if (countIndexLines) result.unreadable++ }.asIterable()
            BackupRestoreFiles.restore(root, index, category, target) { path -> restoredDestination(category, target, path) }
        }
        result.filesWritten += restored.written; result.bytesWritten += restored.bytes
        result.missingBlobs += restored.missingBlobs; result.rejectedPaths += restored.rejectedPaths
        result.sizeSkippedInPackage += restored.sizeSkippedInPackage; result.notDownloadedInPackage += restored.notDownloadedInPackage
    }
    private fun memory(root: File, result: CategoryReport) {
        val sourceRoot = File(root, "data/memory")
        val destinationRoot = File(context.filesDir, "senko-global/memory")
        for (source in sourceRoot.walkTopDown().filter { it.isFile }) {
            val bytes = BackupRestoreLimits.readBounded(source, BackupRestoreLimits.MAX_DOCUMENT_BYTES)
            if (bytes == null || !restoreMemoryFile(destinationRoot, source.relativeTo(sourceRoot).invariantSeparatorsPath, bytes)) {
                result.rejectedPaths++; continue
            }
            result.filesWritten++; result.bytesWritten += source.length()
        }
    }
    private fun mcp(root: File, result: CategoryReport) {
        val source = File(root, "data/mcp_servers.json")
        if (!source.isFile) return
        val bytes = BackupRestoreLimits.readBounded(source, BackupRestoreLimits.MAX_DOCUMENT_BYTES)
        if (bytes == null) { result.unreadable++; return }
        val folder = File(context.filesDir, "senko-global/mcp-servers").apply { mkdirs() }
        val merge = try { restoreMCPServers(folder, bytes) } catch (_: java.io.IOException) { null }
        if (merge == null) { result.rejectedPaths++; return }
        result.imported += merge.added; result.updated += merge.replaced; result.skipped += merge.kept
        result.unreadable += merge.unreadable; result.rejectedPaths += merge.refused
        if (merge.text != null) { result.filesWritten++; result.bytesWritten += merge.text.length }
        // Kept in the app's own database, not in the file the guest reads, until the user turns each one on.
        com.usesenko.app.data.repository.MCPRepository.storePending(context, merge.pending)
        if (merge.pending.isNotEmpty()) AppLogger.info("Restore", "[Restore] ${merge.pending.size} connected service(s) waiting for approval")
        (context.applicationContext as? SenkoApp)?.takeIf { it.subsystemsReady() }?.mcpRepository?.reloadFromDisk()
    }
    private fun providers(root: File, secrets: BackupSecrets, result: CategoryReport) {
        val repository = (context.applicationContext as? SenkoApp)?.providerRepositoryOrNull
        if (repository == null) { result.failed = "provider repository unavailable"; return }
        val file = File(root, "data/provider_config.json")
        if (file.isFile) {
            val decoded = runCatching { parseProviderConfigLeniently(document(file)!!) }.getOrNull()
            if (decoded == null) result.unreadable++ else {
                result.unreadable += decoded.droppedInstances
                val (before, after) = repository.mergeBackupProviderConfig(decoded.config)
                val added = after - before
                result.imported += added
                result.skipped += decoded.config.instances.size - added
            }
        }
        val rules = withRecords(root, "thinking_rules", result) { records -> records.mapNotNull { runCatching { BackupFormat.json.decodeFromJsonElement(BackupThinkingRuleRecord.serializer(), it) }.getOrNull() }.toList() }
        val (restored, skipped) = repository.restoreBackupThinkingRules(rules)
        result.imported += restored; result.skipped += skipped
        for (secret in secrets.providers) {
            if (repository.restoreBackupProviderSecret(secret)) result.credentialsRestored++ else result.credentialsKept++
        }
    }
    private fun environment(root: File, secrets: BackupSecrets, result: CategoryReport) {
        val app = context.applicationContext as? SenkoApp
        if (app == null || !app.subsystemsReady()) { result.failed = "env-var repository unavailable"; return }
        val source = File(root, "data/env_vars.json")
        if (!source.isFile) return
        val entries = runCatching { BackupFormat.json.decodeFromString(ListSerializer(BackupEnvVarMeta.serializer()), document(source)!!) }.getOrNull()
        if (entries == null) { result.unreadable++; return }
        val values = secrets.envVars.associate { it.name to it.value }
        for (entry in entries) {
            val value = runCatching { String(Base64.decode(values[entry.key].orEmpty(), Base64.DEFAULT), Charsets.UTF_8) }.getOrDefault("")
            when (environmentRestore(entry.key, value, app.envVarRepository.getValue(entry.key.trim().uppercase()))) {
                EnvRestore.REFUSE -> result.refused++
                EnvRestore.UNCHANGED -> result.skipped++
                EnvRestore.ADD -> if (app.envVarRepository.add(entry.key, value, entry.note)) {
                    result.imported++; result.addedNames += entry.key.trim().uppercase()
                } else result.skipped++
            }
        }
        // A count only: which names a package tried to set stays out of the log.
        if (result.refused > 0) AppLogger.warning("Restore", "[Restore] ${result.refused} environment variable(s) not restored (not a secret by name, or the app's own)")
    }
    internal enum class EnvRestore { ADD, UNCHANGED, REFUSE }

    companion object {
        /** A category's failure as shown: running out of room in the user's words ([notEnoughSpace]), else the error's text. */
        internal fun failureText(error: Exception, notEnoughSpace: String): String? =
            if (error is BackupRestoreLimits.NotEnoughSpaceException) notEnoughSpace else error.message

        /**
         * The records of [reader]'s lines: a line too long, too deep, not JSON or without a record object calls
         * [onUnreadable]; a blank line is no record and is passed over.
         */
        internal fun recordsOf(reader: BackupRestoreLimits.LineReader, onUnreadable: () -> Unit): Sequence<JsonObject> =
            reader.lines.mapNotNull { raw ->
                if (raw != null && raw.isBlank()) return@mapNotNull null
                val line = raw?.let(BackupRestoreLimits::parsable)
                val record = line?.let { runCatching { (BackupFormat.json.parseToJsonElement(it) as? JsonObject)?.get("d") as? JsonObject }.getOrNull() }
                record ?: run { onUnreadable(); null }
            }

        /** The file index's entries, counted as [recordsOf] counts records. */
        internal fun indexEntriesOf(reader: BackupRestoreLimits.LineReader, onUnreadable: () -> Unit): Sequence<BackupFileIndexEntry> =
            reader.lines.mapNotNull { raw ->
                if (raw != null && raw.isBlank()) return@mapNotNull null
                val entry = raw?.let(BackupRestoreLimits::parsable)?.let { runCatching { BackupFormat.json.decodeFromString(BackupFileIndexEntry.serializer(), it) }.getOrNull() }
                entry ?: run { onUnreadable(); null }
            }

        /** The integrity error: the count and the first three paths (a package can list thousands). */
        internal fun integrityFailure(failed: List<String>): String =
            "Integrity check failed for ${failed.size} file(s): " + failed.take(3).joinToString(", ") + if (failed.size > 3) ", …" else ""

        /**
         * Merges a backup's servers ([backup]) into `servers.json` in [folder] ([MCPRepository.mergeBackupServers]).
         * The device's file is read as the store reads it (never through a link, at most its limit) and written
         * as it writes it (a new file renamed over the name). A file that is there but was not read is never
         * written over: null. Throws IOException when the write fails.
         */
        internal fun restoreMCPServers(folder: File, backup: ByteArray): com.usesenko.app.data.repository.MCPRepository.BackupMerge? {
            val file = File(folder, "servers.json")
            val read = GuestFolderFiles.read(folder, file)
            if (read.blocksUpdate) return null
            val device = (read as? GuestFolderFiles.Read.Bytes)?.bytes?.toString(Charsets.UTF_8)
            if (device != null && !BackupRestoreLimits.nestingWithin(device)) return null
            val merge = com.usesenko.app.data.repository.MCPRepository.mergeBackupServers(device, backup.toString(Charsets.UTF_8))
            merge.text?.let { GuestFolderFiles.writeText(folder, file, it) }
            return merge
        }

        /**
         * What a restore does with the variable [name] = [value] from a package, [existing] being the device's
         * value for that name. A restore shows no names, so it brings back only what cannot change how programs
         * run: a name that is a secret by its shape ([EnvVarRepository.restorableFromBackup]) and not one the
         * app sets ([com.usesenko.app.sandbox.GuestEnvironment.isManagedName]). A name the device already has with
         * this value, or any other, is left as it is. Everything else is refused (counted, and the result page says so).
         */
        internal fun environmentRestore(name: String, value: String, existing: String?): EnvRestore = when {
            existing != null && existing == com.usesenko.app.data.repository.EnvVarRepository.storedForm(value) -> EnvRestore.UNCHANGED
            com.usesenko.app.sandbox.GuestEnvironment.isManagedName(name) -> EnvRestore.REFUSE
            !com.usesenko.app.data.repository.EnvVarRepository.restorableFromBackup(name) -> EnvRestore.REFUSE
            // The device's own value stays: a restore never replaces a variable.
            existing != null -> EnvRestore.UNCHANGED
            else -> EnvRestore.ADD
        }

        /**
         * Writes one restored memory file. The guest can write this folder: the folders on the way
         * must resolve inside it (by canonical path, checked before any is created), and a link at
         * the name itself is replaced by the restored file, never written through and never a
         * reason to drop the file. False when refused.
         */
        internal fun restoreMemoryFile(destinationRoot: File, relative: String, bytes: ByteArray): Boolean {
            if (relative.isEmpty() || relative.split('/').any { it.isEmpty() || it == "." || it == ".." }) return false
            val destination = File(destinationRoot, relative)
            val parent = destination.parentFile ?: return false
            return try {
                val root = destinationRoot.canonicalPath
                val folder = parent.canonicalPath
                if (folder != root && !folder.startsWith(root + File.separator)) return false
                parent.mkdirs()
                GuestFolderFiles.write(destinationRoot, destination, bytes)
                true
            } catch (_: java.io.IOException) {
                false
            }
        }

        /** Where a file of [category] at [path] in a package is restored under [target]; null when it is not restored. */
        internal fun restoredDestination(category: BackupCategory, target: File, path: String): File? {
            val prefix = when (category) { BackupCategory.CHATS -> "chats/"; BackupCategory.SHARED_FILES -> "shared/"; else -> "skills/" }
            if (!path.startsWith(prefix)) return null
            val relative = path.removePrefix(prefix)
            // An import's workspace that arrived in a package is never restored: its journal is from another moment.
            if (category == BackupCategory.SKILLS && relative.substringBefore('/').startsWith('.')) return null
            // A bundled or managed skill is the app's own (always on in managed sessions): a backup never writes into it.
            if (category == BackupCategory.SKILLS && relative.substringBefore('/').let {
                    com.usesenko.app.data.repository.SkillRepository.isReservedId(it) ||
                        com.usesenko.app.data.repository.SkillRepository.isReservedId(it.lowercase())
                }) return null
            return if (category == BackupCategory.CHATS && relative.split('/', limit = 2).size < 2) null else File(target, relative)
        }
        private val mutex = Mutex()
        private val restoreOrder = listOf(
            BackupCategory.CHATS to R.string.backup_category_chats,
            BackupCategory.SHARED_FILES to R.string.backup_category_shared_files,
            BackupCategory.SKILLS to R.string.backup_category_skills,
            BackupCategory.MEMORY to R.string.backup_category_memory,
            BackupCategory.MCP_SERVERS to R.string.backup_category_mcp,
            BackupCategory.PROVIDERS to R.string.backup_category_providers,
            BackupCategory.ENVIRONMENT_VARIABLES to R.string.backup_category_env_vars,
        )
        internal data class LenientProviderConfig(val config: ProviderConfig, val droppedInstances: Int)
        internal fun parseProviderConfigLeniently(text: String): LenientProviderConfig {
            val objectValue = BackupFormat.json.parseToJsonElement(text).jsonObject
            val instances = objectValue["instances"]
            if (instances !is JsonArray) return LenientProviderConfig(BackupFormat.json.decodeFromString(ProviderConfig.serializer(), text), 0)
            val kept = instances.mapNotNull { value -> runCatching {
                val fields = value.jsonObject
                val rawType = fields["providerType"]?.jsonPrimitive?.contentOrNull
                val normalized = if (rawType == null) fields else JsonObject(fields + ("providerType" to JsonPrimitive(ProviderType.decoded(rawType).name)))
                BackupFormat.json.decodeFromJsonElement(ProviderInstance.serializer(), normalized)
                normalized
            }.getOrNull() }
            val cleaned = JsonObject(objectValue + ("instances" to JsonArray(kept)))
            return LenientProviderConfig(BackupFormat.json.decodeFromJsonElement(ProviderConfig.serializer(), cleaned), instances.size - kept.size)
        }
        fun JsonObject.millis(key: String): Long? {
            val value = (get(key) as? JsonPrimitive)?.contentOrNull ?: return null
            value.toLongOrNull()?.let { return it }
            for (pattern in listOf("yyyy-MM-dd'T'HH:mm:ss.SSSXXX", "yyyy-MM-dd'T'HH:mm:ssXXX")) {
                val parsed = runCatching { SimpleDateFormat(pattern, Locale.US).apply { timeZone = TimeZone.getTimeZone("UTC") }.parse(value)?.time }.getOrNull()
                if (parsed != null) return parsed
            }
            return null
        }
    }
}
