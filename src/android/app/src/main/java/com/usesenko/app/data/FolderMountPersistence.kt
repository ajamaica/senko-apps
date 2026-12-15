package com.usesenko.app.data

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.storage.StorageManager
import android.provider.DocumentsContract
import android.util.Log
import com.usesenko.app.shared.ModelAssetCopy
import java.io.File
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

class MountedFoldersStore internal constructor(
    private val storeFile: File,
    private val resolve: suspend (String) -> String?,
    private val sourceName: (String) -> String,
    private val probe: (String) -> Boolean,
    private val release: (String) -> Unit,
    private val write: suspend (File, String) -> Unit,
) {
    constructor(context: Context) : this(
        storeFile = File(context.filesDir, STORE_PATH).also {
            it.parentFile?.mkdirs()
        },
        resolve = { locate(Uri.parse(it), context) },
        sourceName = { displayName(Uri.parse(it)) },
        probe = { canCreateFile(it) },
        release = {
            context.contentResolver.releasePersistableUriPermission(
                Uri.parse(it),
                Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
            )
        },
        write = { destination, data ->
            ModelAssetCopy.replace(destination, data.byteInputStream(Charsets.UTF_8))
        },
    ) {
        validatedPath = { com.usesenko.app.sandbox.SandboxKernel.connectedFolderHostPath(context, it.id) }
    }

    @Serializable
    data class Entry(
        val id: String = UUID.randomUUID().toString(),
        var name: String,
        val sourceDisplayName: String,
        val treeUri: String,
        val createdAt: Long = System.currentTimeMillis(),
        var isWritable: Boolean = true,
        var userAllowWrite: Boolean = true,
        var resolvedHostPath: String? = null,
    ) {
        val effectiveWritable: Boolean get() = isWritable && userAllowWrite
    }

    private val codec = Json { ignoreUnknownKeys = true; encodeDefaults = true }
    private val mutations = Mutex()
    private val published = MutableStateFlow(load())
    val entries: StateFlow<List<Entry>> = published.asStateFlow()
    var onChange: (() -> Unit)? = null

    /**
     * The host folder an entry may be reached at right now (grant held, address resolved now), or
     * null. The real store asks the kernel; a store without this uses the path it has stored.
     */
    internal var validatedPath: ((Entry) -> String?)? = null

    suspend fun add(treeUri: Uri, customName: String, userAllowWrite: Boolean = true): Entry? =
        add(treeUri.toString(), customName, userAllowWrite)

    /** Why the last [add] returned null, for the message the screen shows; null after one that worked. */
    enum class AddRefusal { AlreadyConnected, Other }

    @Volatile
    var lastAddRefusal: AddRefusal? = null
        private set

    internal suspend fun add(treeUri: String, customName: String, userAllowWrite: Boolean = true): Entry? =
        mutations.withLock {
            lastAddRefusal = AddRefusal.Other
            val added = addLocked(treeUri, customName, userAllowWrite)
            if (added != null) lastAddRefusal = null
            added
        }

    private suspend fun addLocked(treeUri: String, customName: String, userAllowWrite: Boolean): Entry? {
        val current = published.value
        val name = checkedName(customName) ?: return null
        if (current.size >= MAX_MOUNTS || current.any { it.name.equals(name, ignoreCase = true) }) return null
        if (!isAcceptableTreeAddress(treeUri)) return null
        val path = resolve(treeUri) ?: return null
        // One host folder under two names: the guest runtime refuses a folder that is mounted twice.
        val connected = withContext(Dispatchers.IO) {
            val folder = sameFolderKey(path)
            current.any { other -> other.resolvedHostPath?.let(::sameFolderKey) == folder }
        }
        if (connected) {
            lastAddRefusal = AddRefusal.AlreadyConnected
            return null
        }
        val source = sourceName(treeUri)
        val writable = withContext(Dispatchers.IO) { probe(path) }
        val entry = Entry(name = name, sourceDisplayName = source, treeUri = treeUri,
            isWritable = writable, userAllowWrite = userAllowWrite, resolvedHostPath = path)
        return if (commit(current + entry)) entry else null
    }

    suspend fun remove(id: String): Boolean = mutations.withLock {
        val before = published.value
        val removed = before.filter { it.id == id }
        if (removed.isEmpty()) return@withLock false
        val after = before.filterNot { it.id == id }
        val retainedUris = after.mapTo(HashSet()) { it.treeUri }
        val abandoned = removed.map { it.treeUri }.distinct().filterNot { it in retainedUris }
        commit(after, abandoned)
    }

    suspend fun rename(id: String, newName: String): Boolean = mutations.withLock {
        val name = checkedName(newName) ?: return@withLock false
        val current = published.value
        if (current.any { it.id != id && it.name.equals(name, ignoreCase = true) }) return@withLock false
        commit(current.map { if (it.id == id) it.copy(name = name) else it })
    }

    suspend fun setUserAllowWrite(id: String, allow: Boolean): Boolean = mutations.withLock {
        val current = published.value
        if (current.none { it.id == id && it.userAllowWrite != allow }) return@withLock false
        commit(current.map { if (it.id == id) it.copy(userAllowWrite = allow) else it })
    }

    suspend fun refreshWritability() {
        mutations.withLock {
            val current = published.value
            val refreshed = withContext(Dispatchers.IO) {
                // The probe creates a file, so it goes only where the app may go right now.
                val usable = validatedPath ?: { entry: Entry -> entry.resolvedHostPath }
                current.map { it.copy(isWritable = usable(it)?.let(probe) ?: false) }
            }
            if (refreshed != current) commit(refreshed)
        }
    }

    suspend fun resolvePosixPath(treeUri: Uri, context: Context): String? = locate(treeUri, context)

    fun probeWritable(hostPath: String): Boolean = canCreateFile(hostPath)

    /**
     * The file is checked like an add or a rename, because it can differ from what this class
     * wrote (a restored backup, a debuggable build). Entries that fail are left out of the
     * published list; the file itself is rewritten only by the next change.
     */
    private fun load(): List<Entry> = try {
        acceptable(codec.decodeFromString<List<Entry>>(storeFile.readText()))
    } catch (cancelled: CancellationException) {
        throw cancelled
    } catch (_: Throwable) {
        emptyList()
    }

    private suspend fun commit(candidate: List<Entry>, abandoned: List<String> = emptyList()): Boolean {
        var saved = false
        var cancellation: CancellationException? = null
        try {
            withContext(Dispatchers.IO) {
                write(storeFile, codec.encodeToString(candidate))
                saved = true
            }
        } catch (cancelled: CancellationException) {
            if (!saved) throw cancelled
            // The write completed but return dispatch was cancelled. Publish the
            // committed file before propagating cancellation to the caller.
            cancellation = cancelled
        } catch (_: Throwable) {
            return false
        }
        published.value = candidate
        for (uri in abandoned) {
            try { release(uri) } catch (_: Throwable) { /* The removal is already durable. */ }
        }
        try {
            onChange?.invoke()
        } catch (failure: Throwable) {
            cancellation?.let { it.addSuppressed(failure); throw it }
            throw failure
        }
        cancellation?.let { throw it }
        return true
    }

    companion object {
        const val MAX_MOUNTS = 10
        private const val TAG = "MountedFoldersStore"

        /** The stored entries an add or a rename would have stored; the others are left out, counted in the log. */
        internal fun acceptable(stored: List<Entry>): List<Entry> {
            val kept = ArrayList<Entry>(stored.size)
            var badNames = 0
            var repeatedNames = 0
            var badAddresses = 0
            var overTheLimit = 0
            // Names stored exactly as an add stores them keep them; a converted name gives way to them.
            val storedNames = stored.map { it.name }.filter { normalizedMountName(it) == it }.map { it.lowercase() }.toSet()
            for (found in stored) {
                // An earlier build stored line breaks inside a name; such a folder keeps its grant under its one-line
                // name, with a free number when another folder already has that name.
                val oneLine = found.name.replace(MOUNT_NAME_LINE_BREAKS, " ")
                val entry = if (oneLine != found.name && normalizedMountName(found.name) == oneLine) {
                    found.copy(name = freeMountName(oneLine) { name ->
                        name.lowercase() in storedNames || kept.any { it.name.equals(name, ignoreCase = true) }
                    })
                } else found
                when {
                    // Only a name an add would have stored exactly so: valid, trimmed, within the length limit.
                    normalizedMountName(entry.name) != entry.name -> badNames++
                    // The first entry of a name wins, for the mount and for the read-only answer alike.
                    kept.any { it.name.equals(entry.name, ignoreCase = true) } -> repeatedNames++
                    !isAcceptableTreeAddress(entry.treeUri) -> badAddresses++
                    kept.size >= MAX_MOUNTS -> overTheLimit++
                    else -> kept += entry
                }
            }
            if (kept.size != stored.size) {
                // Counts only: names and addresses of folders stay out of the log.
                Log.w(
                    TAG,
                    "Left out ${stored.size - kept.size} stored folder(s): $badNames with an invalid name, " +
                        "$repeatedNames with a name already used, $badAddresses with an invalid address, " +
                        "$overTheLimit over the limit of $MAX_MOUNTS",
                )
            }
            return kept
        }

        /** Where the store keeps its entries, under the app's files folder. */
        const val STORE_PATH = "senko-config/mounted-folders.json"

        /**
         * The host paths the store has saved in [storeFile], read only, for a process that has no store of its own
         * (the crash reporter's): only for the log labels, never to mount anything. The entries are checked exactly
         * as [load] checks them ([acceptable]); of those, a path that is not a plain absolute one is left out; a
         * missing or unreadable file gives none.
         */
        internal fun savedHostPaths(storeFile: File): List<String> = try {
            acceptable(Json { ignoreUnknownKeys = true; encodeDefaults = true }.decodeFromString<List<Entry>>(storeFile.readText()))
                .mapNotNull { entry ->
                    entry.resolvedHostPath?.takeIf { path ->
                        path.startsWith('/') && path.none(Char::isISOControl) && path.split('/').none { it == "." || it == ".." }
                    }
                }
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Throwable) {
            emptyList()
        }

        /** The same for two spellings of one folder: links and `..` resolved where the folder can be read. */
        internal fun sameFolderKey(path: String): String = try {
            File(path).canonicalPath
        } catch (_: Exception) {
            File(path).absolutePath
        }

        private fun checkedName(value: String): String? {
            return normalizedMountName(value)
        }

        private fun displayName(uri: Uri): String {
            val document = try {
                DocumentsContract.getTreeDocumentId(uri)
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Throwable) {
                null
            }
            val fallback = uri.lastPathSegment.orEmpty()
            return (document ?: fallback).substringAfterLast(':').ifEmpty { "Folder" }
        }

        private suspend fun locate(uri: Uri, context: Context): String? = withContext(Dispatchers.IO) {
            if (uri.authority != "com.android.externalstorage.documents") return@withContext null
            val document = try {
                DocumentsContract.getTreeDocumentId(uri)
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Throwable) {
                return@withContext null
            }
            val volume = document.substringBefore(':')
            val relative = document.substringAfter(':', "")
            val root = if (volume.equals("primary", ignoreCase = true)) {
                Environment.getExternalStorageDirectory()
            } else {
                if (Build.VERSION.SDK_INT < 30) return@withContext null
                val manager = context.getSystemService(Context.STORAGE_SERVICE) as? StorageManager
                    ?: return@withContext null
                manager.storageVolumes.firstOrNull { it.uuid.equals(volume, ignoreCase = true) }?.directory
                    ?: return@withContext null
            }
            File(root, relative).takeIf { it.isDirectory }?.absolutePath
        }

        private fun canCreateFile(path: String): Boolean {
            val directory = File(path)
            if (!directory.isDirectory) return false
            return try {
                val temporary = File.createTempFile("senko-mount-", ".probe", directory)
                temporary.delete()
            } catch (_: Throwable) {
                false
            }
        }
    }
}

/**
 * The tree document id inside a tree address, percent-decoded, or null when the text has no
 * `/tree/<id>` path. Throws [IllegalArgumentException] for a broken percent escape.
 */
internal fun treeDocumentIdOf(treeUri: String): String? {
    val authority = treeUri.indexOf("://").takeIf { it >= 0 } ?: return null
    val path = treeUri.indexOf('/', authority + 3).takeIf { it >= 0 } ?: return null
    if (!treeUri.startsWith("/tree/", path)) return null
    val start = path + "/tree/".length
    val end = treeUri.indexOfAny(charArrayOf('/', '?', '#'), start).let { if (it < 0) treeUri.length else it }
    val raw = treeUri.substring(start, end)
    val bytes = java.io.ByteArrayOutputStream(raw.length)
    var index = 0
    while (index < raw.length) {
        val char = raw[index]
        if (char == '%') {
            require(index + 2 < raw.length) { "Broken escape" }
            val high = Character.digit(raw[index + 1], 16)
            val low = Character.digit(raw[index + 2], 16)
            require(high >= 0 && low >= 0) { "Broken escape" }
            bytes.write(high * 16 + low)
            index += 3
        } else {
            bytes.write(char.toString().toByteArray(Charsets.UTF_8))
            index++
        }
    }
    return bytes.toString("UTF-8")
}

/**
 * Whether a connected folder may use this tree address. A document id is `<volume>:<relative path>`.
 * One with no volume, or whose relative path has a `..` segment, would name a folder above the
 * one the user granted, so it is refused; the system folder picker never produces either.
 * Text that is not a tree address at all is let through here: it resolves to no folder.
 */
internal fun isAcceptableTreeAddress(treeUri: String): Boolean {
    val document = try {
        treeDocumentIdOf(treeUri) ?: return true
    } catch (_: IllegalArgumentException) {
        return false
    }
    return isAcceptableTreeDocumentId(document)
}

internal fun isAcceptableTreeDocumentId(document: String): Boolean {
    if (document.substringBefore(':').isEmpty()) return false
    return document.substringAfter(':', "").split('/').none { it == ".." }
}

fun normalizedMountName(value: String): String? {
    // A name is one line: a run of line breaks, with the white space around it, becomes one space.
    val trimmed = value.trim().replace(MOUNT_NAME_LINE_BREAKS, " ")
    if (trimmed.isEmpty() || trimmed == "." || trimmed == ".." || '/' in trimmed || '\u0000' in trimmed) return null
    return trimmed.take(64)
}

/** [name], or the first of "name 2", "name 3"… that [taken] does not hold, cut so it stays within 64 characters. */
private fun freeMountName(name: String, taken: (String) -> Boolean): String {
    if (!taken(name)) return name
    var number = 2
    while (true) {
        val suffix = " $number"
        val candidate = name.take(64 - suffix.length).trimEnd() + suffix
        if (!taken(candidate)) return candidate
        number++
    }
}

private val MOUNT_NAME_LINE_BREAKS = Regex("\\s*[\\r\\n]+\\s*")

object SafMountHelper {
    fun buildPickerIntent(): Intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).addFlags(
        Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
            Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION,
    )

    fun handlePickerResult(context: Context, uri: Uri): Boolean = try {
        context.contentResolver.takePersistableUriPermission(
            uri, Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
        )
        true
    } catch (_: Throwable) {
        false
    }

    fun treeDisplayPath(uri: Uri): String = DocumentsContract.getTreeDocumentId(uri)
}
