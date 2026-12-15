package com.usesenko.app.sandbox

import android.util.Log
import com.usesenko.app.data.MountedFoldersStore
import java.io.File
import java.util.Locale

/** What the connected-folder code asks of the device. JVM tests answer it themselves. */
internal interface FolderDevice {
    /** Host folder behind a tree address, or null when it cannot be reached. Never throws. */
    fun hostPath(treeUri: String): String?

    /** The tree addresses the app holds a persisted read grant for, read once. May throw. */
    fun grantedTreeAddresses(): Set<String>

    /** One line for the log on how the app may reach shared storage. May throw. */
    fun accessSummary(): String
}

/**
 * The connected-folder part of the bind mount table: which stored folders may be mounted right
 * now, and the snapshot that makes [table] match them. Only keys under [PREFIX] are touched.
 */
internal class ConnectedFolders(
    private val table: MutableMap<String, String>,
    private val folders: () -> List<MountedFoldersStore.Entry>?,
    private val log: (priority: Int, message: String) -> Unit,
) {
    /** A stored folder together with the host folder it resolved to. */
    data class Mounted(val folder: MountedFoldersStore.Entry, val hostPath: String)

    /** One snapshot at a time: an older one must not write its folders after a newer one removed them. */
    private val turn = Any()

    /** What a snapshot did. [grantsRead] is false when the grants could not be read and nothing was changed. */
    class Snapshot(val removed: List<String>, val grantsRead: Boolean)

    private class Granted(val folders: List<MountedFoldersStore.Entry>, val revoked: Int, val read: Boolean)

    /**
     * The stored folders the app may use right now, in list order. Of several entries with one
     * name (ignoring case) only the first counts, whether or not it can be used. A folder whose
     * grant was revoked in system settings is left out, and stays in the store so the user can
     * reconnect or remove it. The grants are read once; when that read fails no folder is
     * granted and [Granted.read] says so.
     */
    private fun granted(device: FolderDevice): Granted {
        val names = HashSet<String>()
        var revoked = 0
        val result = ArrayList<MountedFoldersStore.Entry>()
        val listed = folders().orEmpty()
        // With nothing listed there is nothing to ask the system about.
        if (listed.isEmpty()) return Granted(emptyList(), 0, read = true)
        val held = try {
            device.grantedTreeAddresses()
        } catch (_: Throwable) {
            return Granted(emptyList(), 0, read = false)
        }
        for (folder in listed) {
            if (!names.add(folder.name.lowercase(Locale.ROOT))) continue
            if (folder.treeUri in held) result += folder else revoked++
        }
        return Granted(result, revoked, read = true)
    }

    /** The stored folders that may be mounted right now with the host folder of each, in list order. */
    fun mountable(device: FolderDevice): List<Mounted> = resolved(granted(device).folders, device).first

    /** The host folder the entry with this id would be mounted from right now, or null. */
    fun hostPath(device: FolderDevice, entryId: String): String? =
        mountable(device).firstOrNull { it.folder.id == entryId }?.hostPath

    /**
     * Guest path to host path, for a new shell or file view. While the grants cannot be read this
     * is what the last snapshot that could read them mapped: with nothing mounted, the guest's
     * writes to a mount path would land in the guest's own folder for that shell's whole life.
     */
    fun mounts(device: FolderDevice): Map<String, String> {
        val granted = granted(device)
        if (!granted.read) return table.filterKeys { it.startsWith(PREFIX) }
        val result = LinkedHashMap<String, String>()
        for (mounted in resolved(granted.folders, device).first) result[PREFIX + mounted.folder.name] = mounted.hostPath
        return result
    }

    /**
     * The granted folders that resolve, and how many were skipped because an earlier entry in the
     * list already has the same host folder (by canonical path): the guest runtime refuses a
     * folder that is mounted twice, so the table must never hold both.
     */
    private fun resolved(granted: List<MountedFoldersStore.Entry>, device: FolderDevice): Pair<List<Mounted>, Int> {
        // Of several entries for one host folder the first is kept, unless a later one is
        // read-only and the first is not: then the first read-only one is kept in its place, so
        // the folder is never writable through one name while it is read-only under another.
        val kept = LinkedHashMap<String, Mounted>()
        var repeated = 0
        for (folder in granted) {
            val host = device.hostPath(folder.treeUri) ?: continue
            val key = MountedFoldersStore.sameFolderKey(host)
            val first = kept[key]
            if (first == null) { kept[key] = Mounted(folder, host); continue }
            repeated++
            if (first.folder.effectiveWritable && !folder.effectiveWritable) kept[key] = Mounted(folder, host)
        }
        return kept.values.toList() to repeated
    }

    /** Make the connected-folder keys of [table] match the store as it is now. */
    fun snapshot(device: FolderDevice): Snapshot = synchronized(turn) {
        // Read inside the turn, so the snapshot that runs last is also the one with the newest list.
        val listed = folders().orEmpty()
        val wanted = LinkedHashMap<String, String>()
        val granted = granted(device)
        if (!granted.read) {
            // One failed read must not unmap every folder: what is mapped stays, nothing is added,
            // and the next snapshot decides. New shells still get no connected folder meanwhile.
            log(Log.WARN, "Connected folders: the grants could not be read, ${listed.size} listed, mappings left as they are")
            return@synchronized Snapshot(emptyList(), grantsRead = false)
        }
        val (resolved, repeated) = resolved(granted.folders, device)
        for (mounted in resolved) wanted[PREFIX + mounted.folder.name] = mounted.hostPath
        val removed = ArrayList<String>()
        for (key in table.keys.toList()) {
            if (key.startsWith(PREFIX) && key !in wanted && table.remove(key) != null) removed += key
        }
        table.putAll(wanted)
        // The summary is only for the log; it must not undo a snapshot or stop app start.
        val summary = try {
            device.accessSummary()
        } catch (failure: Throwable) {
            "storage access unknown (${failure.javaClass.simpleName})"
        }
        log(Log.INFO, "Connected folders: ${listed.size} listed, ${wanted.size} mapped, ${removed.size} removed; $summary")
        if (wanted.size < listed.size) {
            log(Log.WARN, "Connected folders: ${listed.size - wanted.size} could not be mapped to a host folder")
        }
        // Counts only, here and above: which folders they are stays out of the log.
        if (repeated > 0) log(Log.WARN, "Connected folders: $repeated skipped, their host folder is already connected")
        if (granted.revoked > 0) log(Log.WARN, "Connected folders: ${granted.revoked} skipped, access is no longer granted")
        Snapshot(removed, granted.read)
    }

    companion object {
        const val PREFIX = "${GuestPaths.ROOT}/mounts/"
    }
}

/**
 * The host path of a folder a tree address resolved to, when it exists and can be read. The
 * folder is not listed: on a large one that is slow, and this runs on the caller's thread.
 */
internal fun reachableFolderPath(candidate: File, log: (priority: Int, message: String) -> Unit): String? {
    val exists = candidate.exists()
    val readable = candidate.canRead()
    if (!exists || !readable) {
        // What failed, never the folder's host path: its name is the user's.
        log(Log.WARN, "Connected folder unusable: exists=$exists readable=$readable")
        return null
    }
    return candidate.absolutePath
}

/**
 * [mounts] with every writable mount made read-only when the host folder of a read-only mount in
 * the list is inside it. Otherwise the guest could write the read-only folder's files through the
 * writable one that contains it. A writable folder inside a read-only one stays writable: the user
 * allowed writes to exactly that folder, and the read-only mount sees the changes. Sources are
 * canonical paths, as [SandboxKernel.runtimeMounts] builds them. Returns the list and how many
 * mounts were made read-only.
 */
internal fun readOnlyWhereNested(mounts: List<RustDirectoryMount>): Pair<List<RustDirectoryMount>, Int> {
    val readOnly = mounts.filter { it.readOnly }.map { it.source.trimEnd('/') }
    var changed = 0
    val result = mounts.map { mount ->
        val source = mount.source.trimEnd('/')
        // The same folder under two names counts too: read-only wins there as well.
        if (!mount.readOnly && readOnly.any { it == source || it.startsWith("$source/") }) {
            changed++
            mount.copy(readOnly = true)
        } else mount
    }
    return result to changed
}
