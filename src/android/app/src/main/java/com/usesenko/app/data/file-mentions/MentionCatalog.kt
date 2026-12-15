package com.usesenko.app.data

import android.content.Context
import java.io.File
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

class FileMentionIndex(
    private val filesDir: File,
    private val mountsProvider: () -> List<MountEntry> = { emptyList() },
    private val cacheTtlMs: Long = DEFAULT_CACHE_TTL_MS,
    private val scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.IO),
    private val clock: () -> Long = System::currentTimeMillis,
) {
    constructor(context: Context) : this(File(context.filesDir, "senko-global"))

    enum class Scope(val displayLabel: String, val order: Int, val rankBoost: Int) {
        SKILLS("skills", 0, 600), ATTACHMENTS("attachments", 1, 500), MOUNT("mount", 2, 400),
        SHARED("shared", 3, 300), WORKSPACE("workspace", 4, 200), MEMORY("memory", 5, 100)
    }
    data class MountEntry(val name: String, val root: File)
    data class Entry(val linuxPath: String, val scope: Scope, val mountName: String?, val modifiedAt: Long, val isDirectory: Boolean) {
        val basename: String get() = linuxPath.substringAfterLast('/').ifEmpty { linuxPath }
        val displayPath: String get() = linuxPath.removePrefix("/var/senko/")
    }
    private val catalog = MutableStateFlow<List<Entry>>(emptyList())
    private val scanning = MutableStateFlow(false)
    val entries: StateFlow<List<Entry>> = catalog.asStateFlow()
    val isScanning: StateFlow<Boolean> = scanning.asStateFlow()
    private var active: Job? = null
    private var requestedSession: String? = null
    private var completedSession: String? = null
    private var completedAt = 0L
    private var revision = 0L

    fun refreshIfNeeded(sessionId: String) = begin(sessionId, false)
    fun refresh(sessionId: String) = begin(sessionId, true)
    fun matches(query: String, limit: Int = DEFAULT_MATCH_LIMIT): List<Entry> =
        FileMentionRanking.rank(catalog.value, query, limit, clock())

    @Synchronized private fun begin(sessionId: String, force: Boolean) {
        if (!force && requestedSession == sessionId && active?.isActive == true) return
        if (!force && requestedSession == sessionId && completedSession == sessionId && catalog.value.isNotEmpty() && clock() - completedAt < cacheTtlMs) return
        val ticket = ++revision
        active?.cancel()
        requestedSession = sessionId
        if (scope.coroutineContext[Job]?.isActive == false) { scanning.value = false; return }
        scanning.value = true
        val task = scope.launch(start = CoroutineStart.LAZY) {
            val context = currentCoroutineContext()
            val scanner = FileMentionScanner(GLOBAL_SCAN_BUDGET) { context.ensureActive() }
            val accumulated = linkedMapOf<String, Entry>()
            suspend fun publish(found: List<Entry>) {
                context.ensureActive()
                found.forEach { accumulated[it.linuxPath] = it }
                val snapshot = accumulated.values.sortedWith(
                    compareBy<Entry> { it.scope.order }
                        .thenByDescending { FileMentionRanking.isScopeRoot(it) }
                        .thenBy { it.isDirectory }
                        .thenByDescending { it.modifiedAt }
                )
                withContext(Dispatchers.Main) { if (ticket == revision) catalog.value = snapshot }
            }
            fun local(path: String, kind: Scope) = scanner.local(FileMentionScanner.Root(File(filesDir, path), "/var/senko/$path", kind))
            publish(local("workspace/$sessionId", Scope.WORKSPACE) + local("attachments/$sessionId", Scope.ATTACHMENTS))
            publish(local("shared", Scope.SHARED) + local("skills", Scope.SKILLS) + local("memory", Scope.MEMORY))
            for (mount in mountsProvider()) {
                context.ensureActive()
                publish(scanner.mount(FileMentionScanner.Root(mount.root, "/var/senko/mounts/${mount.name}", Scope.MOUNT, mount.name), MOUNT_SCAN_MAX_DEPTH))
            }
            withContext(Dispatchers.Main) { if (ticket == revision) { completedSession = sessionId; completedAt = clock() } }
        }
        active = task
        task.invokeOnCompletion { synchronized(this) { if (ticket == revision) scanning.value = false } }
        task.start()
    }
    companion object {
        const val DEFAULT_CACHE_TTL_MS = 600_000L
        const val DEFAULT_MATCH_LIMIT = 100
        const val GLOBAL_SCAN_BUDGET = 5000
        const val MOUNT_SCAN_MAX_DEPTH = 3
    }
}
