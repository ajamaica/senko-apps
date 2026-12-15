package com.usesenko.app.backup

import android.content.Context
import android.os.Build
import android.util.Base64
import com.usesenko.app.R
import com.usesenko.app.SenkoApp
import com.usesenko.app.data.db.*
import com.usesenko.app.data.model.ProviderConfig
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.sandbox.GuestFolderFiles
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.*
import java.io.File
import java.nio.file.Files
import java.nio.file.LinkOption
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.UUID

/** Assembles portable records and content-addressed files before authenticating the stored bytes. */
class BackupExporter(private val context: Context, private val db: AppDatabase) {
    data class Options(
        val categories: Set<BackupCategory> = BackupCategory.backupable.toSet(),
        val maxFileBytes: Long? = null,
        val includeCredentials: Boolean = true,
        val passphrase: String? = null,
        val snapshotAtMillis: Long = System.currentTimeMillis(),
    )
    data class Summary(
        val packageFile: File, val backupId: String, val totalBytes: Long,
        val categories: Map<String, BackupManifest.CategoryStat>, val skippedFiles: Int,
        val skippedBytes: Long, val skippedPaths: List<BackupBlobStore.SkippedPath>, val durationMillis: Long,
    )

    suspend fun export(options: Options = Options(), onProgress: ((String) -> Unit)? = null): Summary = mutex.withLock {
        val started = System.currentTimeMillis()
        val id = UUID.randomUUID().toString()
        val staging = File(context.cacheDir, "backup-export-$id")
        var keys: BackupCrypto.Keys? = null
        var destination: File? = null
        var succeeded = false
        try {
            check(staging.mkdirs()) { "Could not create backup staging directory" }
            val data = File(staging, "data").apply { mkdirs() }
            val blobs = BackupBlobStore(staging, options.maxFileBytes)
            val categories = linkedMapOf<String, BackupManifest.CategoryStat>()
            val app = context.applicationContext as? SenkoApp
            val global = File(context.filesDir, "senko-global")
            fun progress(resource: Int) { onProgress?.invoke(context.getString(resource)) }
            fun write(path: String, text: String): File = File(staging, path).apply { parentFile?.mkdirs(); writeText(text) }
            // The guest can write the memory and MCP folders too: links there are left out, never followed.
            var linksSkipped = 0
            BackupFileIndexWriter(File(staging, "files.index.jsonl")).use { index ->
                val trees = BackupFileTreeExporter(blobs, index, options.snapshotAtMillis)
                if (BackupCategory.CHATS in options.categories) {
                    progress(R.string.backup_progress_chats)
                    categories[BackupCategory.CHATS.key] = chats(data, trees, options.snapshotAtMillis)
                }
                if (BackupCategory.SHARED_FILES in options.categories) {
                    progress(R.string.backup_progress_shared_files)
                    val result = trees.export(File(global, "shared"), "shared", BackupCategory.SHARED_FILES)
                    categories[BackupCategory.SHARED_FILES.key] = BackupManifest.CategoryStat(result.filesIncluded, result.bytesIncluded)
                }
                if (BackupCategory.SKILLS in options.categories) {
                    progress(R.string.backup_progress_skills)
                    val root = File(global, "skills")
                    // Managed skills are reinstalled for entitled accounts and never travel in a backup.
                    val result = exportSkills(trees, root)
                    categories[BackupCategory.SKILLS.key] = BackupManifest.CategoryStat(skillCount(root), result.bytesIncluded, files = result.filesIncluded)
                }
                if (BackupCategory.MEMORY in options.categories) {
                    progress(R.string.backup_progress_memory)
                    var count = 0
                    var bytes = 0L
                    val root = File(global, "memory")
                    val entered = root.walkTopDown().onEnter { folder ->
                        (folder == root || !GuestFolderFiles.isLink(folder)).also { if (!it) linksSkipped++ }
                    }
                    entered.forEach { source ->
                        if (source == root) return@forEach
                        if (GuestFolderFiles.isLink(source)) { linksSkipped++; return@forEach }
                        if (!Files.isRegularFile(source.toPath(), LinkOption.NOFOLLOW_LINKS)) return@forEach
                        GuestFolderFiles.openInput(root, source)?.use { input ->
                            val target = File(data, "memory/${source.relativeTo(root).invariantSeparatorsPath}")
                            target.parentFile?.mkdirs()
                            bytes += target.outputStream().use { output -> input.copyTo(output) }
                            count++
                        }
                    }
                    categories[BackupCategory.MEMORY.key] = BackupManifest.CategoryStat(count, bytes)
                }
                if (BackupCategory.MCP_SERVERS in options.categories) {
                    progress(R.string.backup_progress_mcp)
                    val source = File(global, "mcp-servers/servers.json")
                    if (GuestFolderFiles.isLink(source)) linksSkipped++
                    GuestFolderFiles.readBytes(File(global, "mcp-servers"), source)?.let { bytes ->
                        val target = File(data, "mcp_servers.json").apply { parentFile?.mkdirs() }
                        target.writeBytes(bytes)
                        categories[BackupCategory.MCP_SERVERS.key] = BackupManifest.CategoryStat(mcpServerCount(target), target.length())
                    }
                }
                if (BackupCategory.PROVIDERS in options.categories) {
                    progress(R.string.backup_progress_providers)
                    val config = app?.providerRepositoryOrNull?.config?.value ?: ProviderConfig()
                    val file = write("data/provider_config.json", BackupFormat.json.encodeToString(ProviderConfig.serializer(), config))
                    val rules = ProviderDatabase.getInstance(context).providerConfigDao().loadAllThinkingRules()
                    var ruleBytes = 0L
                    BackupJsonlWriter(data, "thinking_rules").use { writer ->
                        for (row in rules) {
                            val record = BackupThinkingRuleRecord(row.id, row.providerInstanceId, row.sortOrder,
                                row.scopeKind, row.scopePattern, row.wireFormatJson ?: "{}", label = row.label)
                            writer.write("ThinkingRuleV1", payload = BackupFormat.json.encodeToJsonElement(BackupThinkingRuleRecord.serializer(), record))
                        }
                        ruleBytes = writer.totalBytes
                    }
                    categories[BackupCategory.PROVIDERS.key] = BackupManifest.CategoryStat(config.instances.size,
                        file.length() + ruleBytes, includesCredentials = options.includeCredentials, thinkingRules = rules.size.takeIf { it > 0 })
                }
                if (BackupCategory.ENVIRONMENT_VARIABLES in options.categories) {
                    progress(R.string.backup_progress_env_vars)
                    if (app != null && app.subsystemsReady()) {
                        val entries = app.envVarRepository.entries.value.map { BackupEnvVarMeta(it.id, it.key, it.note, it.createdAt) }
                        val file = write("data/env_vars.json", BackupFormat.json.encodeToString(ListSerializer(BackupEnvVarMeta.serializer()), entries))
                        categories[BackupCategory.ENVIRONMENT_VARIABLES.key] = BackupManifest.CategoryStat(entries.size, file.length())
                    }
                }
                linksSkipped += trees.linksSkipped
            }
            // A count only: which links, and where they point, stays out of the log.
            if (linksSkipped > 0) AppLogger.warning("Backup", "[Backup] $linksSkipped symbolic link(s) left out")
            if (options.includeCredentials) {
                progress(R.string.backup_progress_credentials)
                val providers = if (BackupCategory.PROVIDERS in options.categories) app?.providerRepositoryOrNull?.let { repository ->
                    repository.instances.mapNotNull(repository::collectBackupProviderSecret)
                }.orEmpty() else emptyList()
                val env = if (BackupCategory.ENVIRONMENT_VARIABLES in options.categories && app != null && app.subsystemsReady()) {
                    app.envVarRepository.allAsDict().map { (name, value) ->
                        BackupSecrets.EnvVarSecret(name, Base64.encodeToString(value.toByteArray(Charsets.UTF_8), Base64.NO_WRAP))
                    }
                } else emptyList()
                if (providers.isNotEmpty() || env.isNotEmpty()) write("secrets.json", BackupFormat.json.encodeToString(BackupSecrets.serializer(), BackupSecrets(providers = providers, envVars = env)))
            }
            write("blobs.index.jsonl", blobs.blobIndex.joinToString("") { BackupFormat.json.encodeToString(BackupBlobIndexEntry.serializer(), it) + "\n" })
            val encryption = options.passphrase?.takeIf { it.isNotEmpty() }?.let { passphrase ->
                progress(R.string.backup_progress_encrypting)
                val kdf = BackupCrypto.currentKDF(BackupCrypto.makeSalt())
                val material = BackupCrypto.deriveKeys(passphrase, kdf).also { keys = it }
                for (source in staging.walkTopDown().filter { it.isFile }.toList()) {
                    val logical = source.relativeTo(staging).invariantSeparatorsPath
                    BackupCrypto.encryptFile(source, File(source.parentFile, source.name + ".enc"),
                        if (logical == "secrets.json") material.secretsKey else material.dataKey, "$logical.enc")
                    check(source.delete()) { "Could not remove plaintext backup member" }
                }
                categories.replaceAll { _, stat -> stat.copy(encrypted = true) }
                BackupManifest.Encryption(BackupCrypto.SCHEME, kdf, material.verifier)
            }
            progress(R.string.backup_progress_manifest)
            val integrity = staging.walkTopDown().filter { it.isFile }.associate { it.relativeTo(staging).invariantSeparatorsPath to BackupBlobStore.sha256OfFile(it) }
            val packageInfo = context.packageManager.getPackageInfo(context.packageName, 0)
            val manifest = BackupManifest(createdAt = iso8601(started), snapshotAt = iso8601(options.snapshotAtMillis),
                app = BackupManifest.AppInfo("android", packageInfo.versionName ?: "?",
                    (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) packageInfo.longVersionCode else packageInfo.versionCode.toLong()).toString()),
                deviceName = "${Build.MANUFACTURER} ${Build.MODEL}", backupId = id, categories = categories,
                limits = BackupManifest.Limits(options.maxFileBytes, blobs.skippedFiles, blobs.skippedBytes), encryption = encryption, integrity = integrity)
            val manifestFile = write("manifest.json", BackupFormat.json.encodeToString(BackupManifest.serializer(), manifest))
            keys?.let { write("manifest.mac", BackupCrypto.manifestMac(manifestFile.readBytes(), it.macKey)) }
            onProgress?.invoke("Packaging…")
            destination = File(backupsDirectory(context).apply { mkdirs() }, "backup-${SimpleDateFormat("yyyyMMdd-HHmm", Locale.US).format(Date(started))}-${id.take(6)}.${BackupFormat.FILE_EXTENSION}")
            BackupZip.archive(staging, destination!!)
            succeeded = true
            Summary(destination!!, id, destination!!.length(), categories, blobs.skippedFiles, blobs.skippedBytes, blobs.skippedPaths, System.currentTimeMillis() - started)
        } finally {
            keys?.destroy()
            staging.deleteRecursively()
            if (!succeeded) destination?.delete()
        }
    }

    private suspend fun chats(data: File, trees: BackupFileTreeExporter, snapshot: Long): BackupManifest.CategoryStat {
        val dao = db.chatDao()
        var files = 0
        var fileBytes = 0L
        BackupJsonlWriter(data, "sessions").use { sessions ->
            BackupJsonlWriter(data, "messages").use { messages ->
                BackupJsonlWriter(data, "compact_markers").use { markers ->
                    BackupJsonlWriter(data, "folders").use { folders ->
                        for (session in dao.listSessions().filter { it.createdAt <= snapshot }) {
                            sessions.write("SessionV2", payload = sessionRecord(session))
                            for (message in dao.loadMessages(session.id).filter { it.createdAt <= snapshot }) messages.write("MessageV2", payload = messageRecord(message))
                            for (marker in dao.listCompactMarkers(session.id)) markers.write("CompactMarkerV2", payload = markerRecord(marker))
                            val result = trees.export(File(context.filesDir, "senko-sessions/${session.id}"), "chats/${session.id}", BackupCategory.CHATS, session.id)
                            files += result.filesIncluded; fileBytes += result.bytesIncluded
                        }
                        for (folder in dao.listFolders()) folders.write("FolderV2", payload = folderRecord(folder))
                        return BackupManifest.CategoryStat(messages.writtenRecords + files,
                            sessions.totalBytes + messages.totalBytes + markers.totalBytes + folders.totalBytes + fileBytes,
                            messages = messages.writtenRecords, files = files)
                    }
                }
            }
        }
    }
    private fun JsonObjectBuilder.string(key: String, value: String?) { put(key, value?.let(::JsonPrimitive) ?: JsonNull) }
    private fun JsonObjectBuilder.date(key: String, value: Long?) = string(key, value?.let(::iso8601))
    private fun sessionRecord(row: ChatSessionEntity) = buildJsonObject {
        put("id", row.id); string("title", row.title); string("category", row.category); put("modelId", row.modelId)
        date("createdAt", row.createdAt); date("updatedAt", row.updatedAt); string("lastMessage", row.lastMessage)
        string("source", row.source); date("pinnedAt", row.pinnedAt); string("folderId", row.folderId)
        put("memoryEnabled", row.memoryEnabled != 0); string("modelBinding", row.modelBinding); put("editCount", row.editCount); string("thinkingOverride", row.thinkingOverride)
        put("documentRef", DocumentRefBackup.encode(row.documentRef))
    }
    private fun parsed(value: String?): JsonElement = value?.let { runCatching { BackupFormat.json.parseToJsonElement(it) }.getOrNull() } ?: JsonNull
    private fun messageRecord(row: MessageEntity) = buildJsonObject {
        put("id", row.id); put("sessionId", row.sessionId); put("role", row.role); put("parts", parsed(row.partsJson))
        date("createdAt", row.createdAt); put("tokenUsage", parsed(row.tokenUsage)); string("reasoningContent", row.reasoningContent)
        put("streamInterruptCount", row.streamInterruptCount); put("sortOrder", row.sortOrder)
        row.modelId?.let { put("modelId", it) }; row.modelDisplayName?.let { put("modelDisplayName", it) }
        row.providerType?.let { put("providerType", it) }; row.providerInstanceId?.let { put("providerInstanceId", it) }
    }
    private fun markerRecord(row: CompactMarkerEntity) = buildJsonObject {
        put("id", row.id); put("sessionId", row.sessionId); put("summary", row.summary); put("firstKeptSortOrder", row.firstKeptSortOrder)
        put("compactedCount", row.compactedCount); date("createdAt", row.createdAt); put("uiBoundarySortOrder", row.uiBoundarySortOrder?.let(::JsonPrimitive) ?: JsonNull)
        string("boundaryMessageId", row.boundaryMessageId); string("firstKeptMessageId", row.firstKeptMessageId); string("lastCompactedMessageId", row.lastCompactedMessageId)
    }
    private fun folderRecord(row: FolderEntity) = buildJsonObject {
        put("id", row.id); put("name", row.name); string("icon", row.icon); string("color", row.color); put("origin", row.origin)
        put("sortIndex", row.sortIndex); date("pinnedAt", row.pinnedAt); string("description", row.description)
        date("createdAt", row.createdAt); date("updatedAt", row.updatedAt)
    }
    companion object {
        private val mutex = Mutex()
        fun backupsDirectory(context: Context): File = File(context.filesDir, "Backups")
        fun exportSkills(trees: BackupFileTreeExporter, root: File): BackupFileTreeExporter.Result =
            // A dot-prefixed folder is an import's workspace (a journal and copies of old files), never a skill.
            trees.export(root, "skills", BackupCategory.SKILLS, skipTopLevel = com.usesenko.app.data.repository.SkillRepository.SENKO_MANAGED_IDS,
                skipHiddenTopLevel = true)
        fun skillCount(skillsRoot: File): Int = skillsRoot.listFiles()?.count { it.isDirectory && !it.name.startsWith('.') && !com.usesenko.app.data.repository.SkillRepository.isSenkoManaged(it.name) } ?: 0
        fun mcpServerCount(source: File): Int = runCatching {
            (BackupFormat.json.parseToJsonElement(source.readText()).jsonObject["mcpServers"] as? JsonObject)?.size ?: 1
        }.getOrDefault(1)
        fun iso8601(millis: Long): String = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.US).apply {
            timeZone = TimeZone.getTimeZone("UTC")
        }.format(Date(millis))
    }
}
