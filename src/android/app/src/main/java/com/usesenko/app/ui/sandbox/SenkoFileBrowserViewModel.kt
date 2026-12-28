package com.usesenko.app.ui.sandbox

import android.content.Context
import androidx.compose.runtime.Immutable
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.usesenko.app.sandbox.SandboxKernel
import com.usesenko.app.sandbox.ShellExecutor
import com.usesenko.app.ui.editor.SuiteFileIcon
import java.io.File
import java.nio.file.Files
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

enum class FileSortKey { NAME, MODIFIED, SIZE, KIND }

@Immutable
data class FileItem(
    val file: File,
    val name: String,
    val isDirectory: Boolean,
    val isSymlink: Boolean,
    val size: Long,
    val modifiedMs: Long = 0L,
    val guestPath: String? = null,
) {
    private val extension get() = file.extension.lowercase(Locale.ROOT)
    /** The file-type kind ([SuiteFileIcon]). */
    val iconRes: String get() = SuiteFileIcon.kind(name = file.name, directory = isDirectory)
    val formattedSize: String get() = ""
    val isPreviewable: Boolean get() = isTextFile || isImageFile
    val isTextFile: Boolean get() = extension.isEmpty() || extension in textTypes
    val isImageFile: Boolean get() = extension in imageTypes
    val isMarkdownFile: Boolean get() = extension in setOf("md", "markdown", "mdown", "mkd")
    val isHtmlFile: Boolean get() = extension in setOf("html", "htm", "xhtml")
    val isAudioFile: Boolean get() = extension in audioTypes
    val isVideoFile: Boolean get() = extension in videoTypes
    val isPdfFile: Boolean get() = extension == "pdf"
    val isCsvFile: Boolean get() = extension in setOf("csv", "tsv")
    val isJsonFile: Boolean get() = extension == "json"
    val isApkFile: Boolean get() = extension in setOf("apk", "apks", "xapk")
    val isArchiveFile: Boolean get() = extension in setOf("zip", "jar", "aar", "apk")
    val isOfficeFile: Boolean get() = extension in setOf("doc", "docx", "xls", "xlsx", "ppt", "pptx", "odt", "ods", "odp")

    fun formattedDate(yesterdayLabel: String): String {
        if (modifiedMs <= 0) return ""
        val date = Date(modifiedMs)
        val day = Calendar.getInstance().apply { timeInMillis = modifiedMs }
        val today = Calendar.getInstance()
        fun sameDay(other: Calendar) = day.get(Calendar.YEAR) == other.get(Calendar.YEAR) &&
            day.get(Calendar.DAY_OF_YEAR) == other.get(Calendar.DAY_OF_YEAR)
        if (sameDay(today)) return synchronized(timeFormatter) { timeFormatter.format(date) }
        val yesterday = (today.clone() as Calendar).apply { add(Calendar.DAY_OF_YEAR, -1) }
        if (sameDay(yesterday)) return yesterdayLabel
        val elapsedDays = (today.timeInMillis - modifiedMs) / 86_400_000L
        val formatter = if (elapsedDays in 0L..6L) weekdayFormatter else shortDateFormatter
        return synchronized(formatter) { formatter.format(date) }
    }

    companion object {
        private val imageTypes = SuiteFileIcon.imageTypes
        private val audioTypes = SuiteFileIcon.audioTypes
        private val videoTypes = SuiteFileIcon.videoTypes
        private val textTypes = SuiteFileIcon.textIcons + SuiteFileIcon.codeTypes + SuiteFileIcon.shellTypes + setOf("html", "css", "scss", "toml", "env", "gitignore", "dockerfile", "makefile")
        private val timeFormatter = SimpleDateFormat("h:mm a", Locale.getDefault())
        private val weekdayFormatter = SimpleDateFormat("EEEE", Locale.getDefault())
        private val shortDateFormatter = SimpleDateFormat("MMM d, yyyy", Locale.getDefault())

        fun from(file: File): FileItem? = runCatching {
            if (!file.exists()) return null
            FileItem(file, file.name, file.isDirectory, Files.isSymbolicLink(file.toPath()),
                if (file.isDirectory) 0 else file.length(), file.lastModified())
        }.getOrNull()
    }
}

data class FileBrowserUiState(
    val items: List<FileItem> = emptyList(),
    val pathComponents: List<String> = emptyList(),
    /** What the breadcrumb shows: label and the [FileBrowserViewModel.navigateToPathComponent] index it opens. */
    val breadcrumb: List<Pair<String, Int>> = emptyList(),
    val isLoading: Boolean = false,
    val isTransferring: Boolean = false,
    val pendingTransfer: List<FileItem> = emptyList(),
    val pendingMove: Boolean = false,
    val isEmpty: Boolean = false,
    val canGoBack: Boolean = false,
    val currentPath: String = "",
    val errorMessage: String? = null,
    val sortKey: FileSortKey = FileSortKey.NAME,
    val sortAscending: Boolean = true,
    val foldersFirst: Boolean = true,
    val showHidden: Boolean = false,
    val currentLinuxPath: String? = null,
    /** Counts the reads that replace the list, so each one starts at the top even if no spinner was drawn. */
    val listing: Int = 0,
)

class FileBrowserViewModel(
    private val rootPath: File,
    initialPath: File? = null,
    private val rootLabel: String = rootPath.name,
    private val linuxRootPath: String? = null,
    private val sessionId: String? = null,
    private val appContext: Context? = null,
    private val displayLinuxPrefix: String? = null,
    private val homeLabel: String = "Senko",
    private val listHost: (File) -> List<FileItem> = { it.listFiles().orEmpty().mapNotNull(FileItem::from) },
) : ViewModel() {
    private val state = MutableStateFlow(FileBrowserUiState())
    val uiState: StateFlow<FileBrowserUiState> = state.asStateFlow()
    private val initialRelativePath = initialPath?.let {
        val root = rootPath.absoluteFile.normalize().toPath()
        val target = it.absoluteFile.normalize().toPath()
        if (target.startsWith(root)) root.relativize(target).toString() else ""
    }.orEmpty()
    private var relativePath = initialRelativePath
    private var rawItems: List<FileItem> = emptyList()
    private var latestLoad = 0
    private val hostPath get() = if (relativePath.isEmpty()) rootPath else File(rootPath, relativePath)
    private fun guestPath(prefix: String?): String? = prefix?.let {
        val base = it.trimEnd('/')
        if (relativePath.isEmpty()) base.ifEmpty { "/" } else "$base/$relativePath"
    }

    init {
        val hidden = appContext?.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            ?.getBoolean(PREF_KEY_SHOW_HIDDEN, false) ?: false
        state.value = state.value.copy(showHidden = hidden)
        loadItems()
    }

    fun preview(item: FileItem, ready: (FileItem) -> Unit) {
        val guest = item.guestPath
        val context = appContext
        if (guest == null || context == null) { ready(item); return }
        viewModelScope.launch {
            val local = withContext(Dispatchers.IO) { SandboxKernel.cachedReadFile(context, sessionId, guest) }
            if (local == null) state.value = state.value.copy(errorMessage = "Could not open ${item.name}")
            else ready(item.copy(file = local))
        }
    }

    /** Publishes the choice, remembers it for later browsers, and lists the folder again. */
    fun setShowHidden(value: Boolean) {
        state.value = state.value.copy(showHidden = value)
        appContext?.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            ?.edit()?.putBoolean(PREF_KEY_SHOW_HIDDEN, value)?.apply()
        loadItems()
    }

    /** Enters a folder by name, one level below the current place. Anything else is ignored. */
    fun navigateTo(item: FileItem) {
        if (!item.isDirectory) return
        relativePath = if (relativePath.isEmpty()) item.name else "$relativePath/${item.name}"
        loadItems()
    }

    fun goBack(): Boolean {
        if (relativePath == initialRelativePath || relativePath.isEmpty()) return false
        val parent = relativePath.substringBeforeLast('/', "")
        if (!withinInitialPath(parent)) return false
        relativePath = parent
        loadItems()
        return true
    }

    fun navigateToPathComponent(index: Int) {
        val parts = relativePath.split('/').filter(String::isNotEmpty)
        val target = parts.take(index.coerceIn(0, parts.size)).joinToString("/")
        relativePath = if (withinInitialPath(target)) target else initialRelativePath
        loadItems()
    }

    private fun withinInitialPath(path: String) = initialRelativePath.isEmpty() || path == initialRelativePath ||
        path.startsWith("$initialRelativePath/")

    fun deleteItem(item: FileItem) {
        viewModelScope.launch {
            val failure = withContext(Dispatchers.IO) {
                runCatching {
                    if (item.guestPath != null && appContext != null) {
                        val recursive = if (item.isDirectory && !item.isSymlink) "-r " else ""
                        guestCommand("rm $recursive-- ${quote(item.guestPath)}")
                    } else {
                        val deleted = if (item.isDirectory && !item.isSymlink) com.usesenko.app.sandbox.GuestFolderFiles.deleteTree(item.file) else item.file.delete()
                        check(deleted) { "Could not delete ${item.name}" }
                    }
                }.exceptionOrNull()
            }
            if (failure != null) state.value = state.value.copy(errorMessage = failure.message) else drop(item)
            loadItems(inPlace = true)
        }
    }

    /** Takes a deleted item off the screen without waiting for the folder to be read again. */
    private fun drop(item: FileItem) {
        rawItems = rawItems.filterNot { it.file == item.file }
        val visible = state.value.items.filterNot { it.file == item.file }
        state.value = state.value.copy(items = visible, isEmpty = !state.value.isLoading && visible.isEmpty())
    }

    fun prepareTransfer(items: List<FileItem>, move: Boolean) {
        state.value = state.value.copy(pendingTransfer = items, pendingMove = move)
    }

    fun cancelTransfer() { state.value = state.value.copy(pendingTransfer = emptyList()) }

    fun pasteTransfer() {
        val selection = state.value.pendingTransfer
        if (selection.isEmpty() || state.value.isTransferring) return
        val move = state.value.pendingMove
        val destination = hostPath
        val guestDestination = guestPath(linuxRootPath)
        state.value = state.value.copy(isTransferring = true, errorMessage = null)
        viewModelScope.launch {
            var remaining = selection
            for (item in selection) {
                val failure = withContext(Dispatchers.IO) {
                    runCatching {
                        if (item.guestPath != null && guestDestination != null && appContext != null) {
                            guestCommand(FileTransfer.guestCommand(item.guestPath, guestDestination, move))
                        } else FileTransfer.transfer(item.file, destination, move)
                    }.exceptionOrNull()
                }
                if (failure != null) {
                    state.value = state.value.copy(errorMessage = "${item.name}: ${failure.message}")
                    break
                }
                remaining = remaining.drop(1)
            }
            state.value = state.value.copy(pendingTransfer = remaining, isTransferring = false)
            loadItems()
        }
    }

    fun dismissError() { state.value = state.value.copy(errorMessage = null) }

    fun setSort(key: FileSortKey = state.value.sortKey, ascending: Boolean = state.value.sortAscending,
        foldersFirst: Boolean = state.value.foldersFirst) {
        val next = state.value.copy(sortKey = key, sortAscending = ascending, foldersFirst = foldersFirst)
        state.value = next.copy(items = sorted(rawItems, next))
    }

    private val atSenkoHome get() = linuxRootPath == "/" && relativePath == SENKO_HOME

    /**
     * Senko's runtime home is `/var/senko`; it reads as "Senko" instead of a Unix path. A leading "…"
     * crumb reaches the levels above when this browser allows going there.
     */
    private fun breadcrumb(): List<Pair<String, Int>> {
        val parts = relativePath.split('/').filter(String::isNotEmpty)
        val all = (listOf(rootLabel) + parts).mapIndexed { index, label -> label to index }
        if (linuxRootPath != "/" || parts.size < 2 || parts.take(2).joinToString("/") != SENKO_HOME) return all
        val above = if (withinInitialPath("")) listOf("…" to 0) else emptyList()
        return above + listOf(homeLabel to 2) + all.drop(3)
    }

    private fun sorted(items: List<FileItem>, options: FileBrowserUiState): List<FileItem> {
        fun kind(item: FileItem) = if (item.isDirectory) "" else item.file.extension
        // Plumbing folders under Senko's home show only with hidden files.
        val hidePlumbing = !options.showHidden && atSenkoHome
        return items.filter { options.showHidden || !it.name.startsWith('.') }
            .filter { !(hidePlumbing && it.isDirectory && it.name in PLUMBING) }.sortedWith { a, b ->
            if (options.foldersFirst && a.isDirectory != b.isDirectory) {
                if (a.isDirectory) -1 else 1
            } else {
                val primary = when (options.sortKey) {
                    FileSortKey.NAME -> a.name.compareTo(b.name, ignoreCase = true)
                    FileSortKey.MODIFIED -> a.modifiedMs.compareTo(b.modifiedMs)
                    FileSortKey.SIZE -> a.size.compareTo(b.size)
                    FileSortKey.KIND -> kind(a).compareTo(kind(b), ignoreCase = true)
                }
                val order = if (primary == 0) a.name.compareTo(b.name, ignoreCase = true) else primary
                if (options.sortAscending) order else -order
            }
        }
    }

    /** [inPlace] reads the folder on screen again with its rows left up, so only what changed moves. */
    private fun loadItems(inPlace: Boolean = false) {
        val request = ++latestLoad
        val requestedPath = relativePath
        val host = hostPath
        val guest = guestPath(linuxRootPath)
        state.value = state.value.copy(isLoading = if (inPlace) state.value.isLoading else true, currentPath = host.absolutePath,
            listing = if (inPlace) state.value.listing else state.value.listing + 1,
            currentLinuxPath = guestPath(displayLinuxPrefix ?: linuxRootPath),
            pathComponents = listOf(rootLabel) + relativePath.split('/').filter(String::isNotEmpty),
            breadcrumb = breadcrumb(),
            canGoBack = relativePath != initialRelativePath && relativePath.isNotEmpty())
        viewModelScope.launch {
            val result = withContext(Dispatchers.IO) {
                runCatching {
                    val context = appContext
                    if (guest == null || context == null) listHost(host)
                    else SandboxKernel.withSessionFiles(context, sessionId) { files ->
                        files.list(guest).map { entry ->
                            val symlink = entry.mode and 0xf000 == 0xa000
                            val target = if (symlink) runCatching { files.stat(entry.path) }.getOrDefault(entry) else entry
                            val name = entry.path.substringAfterLast('/')
                            FileItem(File(host, name), name, target.isDirectory, symlink,
                                if (target.isDirectory) 0 else target.size,
                                target.modifiedSeconds * 1_000 + target.modifiedNanos / 1_000_000, entry.path)
                        }
                    }
                }
            }
            if (request != latestLoad || result.isSuccess && relativePath != requestedPath) return@launch
            rawItems = result.getOrDefault(emptyList())
            val visible = sorted(rawItems, state.value)
            state.value = state.value.copy(items = visible, isLoading = false, isEmpty = visible.isEmpty(),
                errorMessage = result.exceptionOrNull()?.message ?: state.value.errorMessage)
        }
    }

    private fun quote(value: String) = "'" + value.replace("'", "'\"'\"'") + "'"
    private suspend fun guestCommand(command: String) {
        val result = ShellExecutor.execute(checkNotNull(appContext), command, sessionId = sessionId)
        check(result.exitCode == 0) { result.output.trim().ifEmpty { "File operation failed (${result.exitCode})" } }
    }

    companion object {
        private const val SENKO_HOME = "var/senko"
        private val PLUMBING = setOf("mcp-servers", "offloads")
        val dateFormatter = SimpleDateFormat("MMM d, yyyy HH:mm", Locale.getDefault())
        const val PREFS_NAME = "file_browser_prefs"
        const val PREF_KEY_SHOW_HIDDEN = "file_browser_show_hidden"
        fun formatDate(timestamp: Long): String = if (timestamp <= 0) "—" else
            synchronized(dateFormatter) { dateFormatter.format(Date(timestamp)) }
    }
}
