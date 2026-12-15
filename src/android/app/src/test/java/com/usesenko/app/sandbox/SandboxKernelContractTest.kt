package com.usesenko.app.sandbox

import android.content.Context
import android.content.ContextWrapper
import android.net.TestConnectivityManager
import android.net.TestProxyInfo
import com.usesenko.app.data.FileMentionIndex
import com.usesenko.app.data.MountedFoldersStore
import java.io.File
import java.lang.reflect.Modifier
import java.nio.file.Files
import java.util.Date
import java.util.Locale
import java.util.SimpleTimeZone
import java.util.TimeZone
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/**
 * Contract for `SandboxKernel`, written against the code before its rewrite.
 * Rule ids (S1, M2, …) match `docs/cleanroom/android/sandbox-kernel.md`.
 *
 * Nothing here boots the guest runtime: that needs the native library. Rules
 * that need it, a real storage volume or a real tree URI are listed in the
 * spec under "Not covered by JVM tests" with a device check each.
 */
class SandboxKernelContractTest {
    @get:Rule val temporary = TemporaryFolder()

    private lateinit var root: File
    private lateinit var context: TestContext
    private lateinit var savedMounts: Map<String, String>
    private lateinit var savedEnvironment: Map<String, String>
    private var savedStore: MountedFoldersStore? = null
    private lateinit var savedZone: TimeZone
    private lateinit var savedLocale: Locale

    private class TestContext(private val root: File) : ContextWrapper(null) {
        var service: (String) -> Any? = { null }
        override fun getApplicationContext(): Context = this
        override fun getFilesDir(): File = File(root, "files").apply { mkdirs() }
        override fun getCacheDir(): File = File(root, "cache").apply { mkdirs() }
        override fun getSystemService(name: String): Any? = service(name)
    }

    private data class Folder(
        val name: String,
        val isWritable: Boolean = true,
        val userAllowWrite: Boolean = true,
        val treeUri: String = "content://com.android.externalstorage.documents/tree/primary%3A$name",
        val resolvedHostPath: String? = null,
    )

    /** A folders store whose file holds exactly [folders], in that order; [kept] are the names it publishes. */
    private fun store(vararg folders: Folder, kept: List<String> = folders.map { it.name }): MountedFoldersStore {
        val file = File(temporary.newFolder(), "mounted-folders.json")
        val rows = JSONArray()
        for (folder in folders) {
            rows.put(
                JSONObject().put("name", folder.name).put("sourceDisplayName", folder.name)
                    .put("treeUri", folder.treeUri).put("isWritable", folder.isWritable)
                    .put("userAllowWrite", folder.userAllowWrite)
                    .put("resolvedHostPath", folder.resolvedHostPath ?: JSONObject.NULL),
            )
        }
        file.writeText(rows.toString())
        val made = MountedFoldersStore(
            storeFile = file, resolve = { null }, sourceName = { "" }, probe = { false }, release = {},
            write = { _, _ -> },
        )
        assertEquals(kept, made.entries.value.map { it.name })
        return made
    }

    private fun sessionFolder(session: String, name: String) =
        File(context.filesDir, "senko-sessions/$session/$name").canonicalFile

    private fun link(at: File, target: File) {
        at.parentFile!!.mkdirs()
        Files.createSymbolicLink(at.toPath(), target.toPath())
    }

    @Before
    fun isolate() {
        root = temporary.newFolder().canonicalFile
        context = TestContext(root)
        savedMounts = SandboxKernel.bindMounts.toMap()
        savedEnvironment = SandboxKernel.customEnvironment.toMap()
        savedStore = SandboxKernel.mountedFoldersStore
        savedZone = TimeZone.getDefault()
        savedLocale = Locale.getDefault()
        SandboxKernel.bindMounts.clear()
        SandboxKernel.customEnvironment.clear()
        SandboxKernel.mountedFoldersStore = null
    }

    @After
    fun restore() {
        restoreDevice()
        TimeZone.setDefault(savedZone)
        Locale.setDefault(savedLocale)
        SandboxKernel.mountedFoldersStore = savedStore
        SandboxKernel.bindMounts.clear()
        SandboxKernel.bindMounts.putAll(savedMounts)
        SandboxKernel.customEnvironment.clear()
        SandboxKernel.customEnvironment.putAll(savedEnvironment)
    }

    // ── S: public names ────────────────────────────────────────────────────

    @Test
    fun `S1 every public member keeps its signature`() {
        val isBooted: Boolean = SandboxKernel.isBooted
        val applicationContext: Context? = SandboxKernel.applicationContext
        val customEnvironment: MutableMap<String, String> = SandboxKernel.customEnvironment
        val bindMounts: MutableMap<String, String> = SandboxKernel.bindMounts
        val runtime: kotlin.reflect.KProperty0<RustRuntimeKernel> = SandboxKernel::runtime
        val folders: kotlin.reflect.KMutableProperty0<MountedFoldersStore?> = SandboxKernel::mountedFoldersStore
        val boot: suspend (Context) -> Unit = SandboxKernel::boot
        val reset: suspend (Context, Boolean) -> File? = SandboxKernel::reset
        val restoreHome: suspend (Context, File) -> Unit = SandboxKernel::restoreHome
        val cachedReadFile: (Context, String?, String) -> File? = SandboxKernel::cachedReadFile
        val runtimeMounts: (Map<String, String>) -> List<RustDirectoryMount> = SandboxKernel::runtimeMounts
        val addBindMount: (String, String) -> Unit = SandboxKernel::addBindMount
        val registerGlobalBindMounts: (Context) -> Unit = SandboxKernel::registerGlobalBindMounts
        val removeBindMount: (String) -> Unit = SandboxKernel::removeBindMount
        val clearBindMounts: () -> Unit = SandboxKernel::clearBindMounts
        val applyMountedFoldersSnapshot: (Context) -> Unit = SandboxKernel::applyMountedFoldersSnapshot
        val isLinuxPathUnderReadOnlyMount: (String) -> Boolean = SandboxKernel::isLinuxPathUnderReadOnlyMount
        val mountEntriesForIndex: (Context) -> List<FileMentionIndex.MountEntry> = SandboxKernel::mountEntriesForIndex
        val posixTz: () -> String = SandboxKernel::posixTz
        val updateTimezone: () -> String = SandboxKernel::updateTimezone
        val systemProxyEnv: (Context) -> Map<String, String> = SandboxKernel::systemProxyEnv
        val updateProxy: (Context) -> Map<String, String> = SandboxKernel::updateProxy
        val withoutLinks: (String?, String, Context) -> File? = SandboxKernel::resolveHostFileWithoutLinks
        val sessionPath: (String, String, Context) -> File? = SandboxKernel::resolveSessionHostPath
        val hostPath: (String) -> File? = SandboxKernel::resolveHostPath
        // Never called: these only have to compile, with the defaults callers rely on.
        val defaults: () -> Unit = {
            val text: String = SandboxKernel.withSessionFiles(context, null) { files: RustRuntimeFiles -> files.toString() }
            val count: Int = SandboxKernel.withSessionFiles(context, "s", writing = true) { 1 }
            val scope: RustOffloadScope = SandboxKernel.runtimeScope("s")
            val checked: RustOffloadScope = SandboxKernel.runtimeScope(null, backgroundCheck = true)
            listOf(text, count, scope, checked)
        }
        assertNotNull(
            listOf(
                isBooted, applicationContext, customEnvironment, bindMounts, runtime, folders, boot, reset, restoreHome,
                cachedReadFile, runtimeMounts, addBindMount, registerGlobalBindMounts, removeBindMount, clearBindMounts,
                applyMountedFoldersSnapshot, isLinuxPathUnderReadOnlyMount, mountEntriesForIndex, posixTz,
                updateTimezone, systemProxyEnv, updateProxy, withoutLinks, sessionPath, hostPath, defaults,
            ),
        )
    }

    @Test
    fun `S2 only the folders store can be assigned from outside`() {
        val setters = SandboxKernel::class.java.methods
            .filter { Modifier.isPublic(it.modifiers) && it.name.startsWith("set") }.map { it.name }
        assertEquals(listOf("setMountedFoldersStore"), setters)
    }

    @Test
    fun `S3 the two maps are the same live objects on every read and survive changes during iteration`() {
        assertSame(SandboxKernel.bindMounts, SandboxKernel.bindMounts)
        assertSame(SandboxKernel.customEnvironment, SandboxKernel.customEnvironment)
        for (map in listOf(SandboxKernel.bindMounts, SandboxKernel.customEnvironment)) {
            repeat(64) { map["k$it"] = "v" }
            for (key in map.keys) { map.remove(key); map["again-$key"] = "v" }
            map.clear()
        }
    }

    // ── M: bind mount bookkeeping ──────────────────────────────────────────

    @Test
    fun `M1 addBindMount stores both strings as given and the last call for a path wins`() {
        SandboxKernel.addBindMount("/var/senko/shared", "relative/../host dir/")
        assertEquals(mapOf("/var/senko/shared" to "relative/../host dir/"), SandboxKernel.bindMounts.toMap())
        SandboxKernel.addBindMount("/var/senko/shared", "/second")
        SandboxKernel.addBindMount("/var/senko/shared/", "/third")
        SandboxKernel.addBindMount("/var/minor/../x", "/fourth")
        assertEquals(
            mapOf("/var/senko/shared" to "/second", "/var/senko/shared/" to "/third", "/var/minor/../x" to "/fourth"),
            SandboxKernel.bindMounts.toMap(),
        )
    }

    @Test
    fun `M2 removeBindMount drops one exact path and ignores a missing one`() {
        SandboxKernel.addBindMount("/var/senko/shared", "/a")
        SandboxKernel.addBindMount("/var/senko/shared/sub", "/b")
        SandboxKernel.removeBindMount("/var/senko/shared")
        SandboxKernel.removeBindMount("/var/senko/shared")
        SandboxKernel.removeBindMount("/never/added")
        assertEquals(mapOf("/var/senko/shared/sub" to "/b"), SandboxKernel.bindMounts.toMap())
    }

    @Test
    fun `M3 clearBindMounts drops every entry including the global and mounted-folder ones`() {
        SandboxKernel.registerGlobalBindMounts(context)
        SandboxKernel.addBindMount("/var/senko/mounts/Docs", "/x")
        SandboxKernel.addBindMount("/var/senko/workspace", "/y")
        SandboxKernel.clearBindMounts()
        assertTrue(SandboxKernel.bindMounts.isEmpty())
        SandboxKernel.clearBindMounts()
        assertTrue(SandboxKernel.bindMounts.isEmpty())
    }

    @Test
    fun `M4 registerGlobalBindMounts maps the four shared folders under the files dir and creates them`() {
        assertFalse(SandboxKernel.isBooted)
        SandboxKernel.registerGlobalBindMounts(context)
        val base = File(context.filesDir, "senko-global")
        val expected = listOf("memory", "skills", "shared", "mcp-servers")
            .associate { "/var/senko/$it" to File(base, it).absolutePath }
        assertEquals(expected, SandboxKernel.bindMounts.toMap())
        for (path in expected.values) assertTrue(File(path).isDirectory)
        assertFalse(SandboxKernel.isBooted)
    }

    @Test
    fun `M5 registerGlobalBindMounts replaces those four entries, keeps the others and can be repeated`() {
        SandboxKernel.addBindMount("/var/senko/shared", "/somewhere/else")
        SandboxKernel.addBindMount("/var/senko/workspace", "/session/workspace")
        SandboxKernel.addBindMount("/var/senko/mounts/Docs", "/docs")
        SandboxKernel.registerGlobalBindMounts(context)
        val first = SandboxKernel.bindMounts.toMap()
        assertEquals(File(context.filesDir, "senko-global/shared").absolutePath, first["/var/senko/shared"])
        assertEquals("/session/workspace", first["/var/senko/workspace"])
        assertEquals("/docs", first["/var/senko/mounts/Docs"])
        assertEquals(6, first.size)
        File(context.filesDir, "senko-global/shared/keep.txt").writeText("kept")
        SandboxKernel.registerGlobalBindMounts(context)
        assertEquals(first, SandboxKernel.bindMounts.toMap())
        assertEquals("kept", File(context.filesDir, "senko-global/shared/keep.txt").readText())
    }

    @Test
    fun `M6 registerGlobalBindMounts follows the context it is given on each call`() {
        SandboxKernel.registerGlobalBindMounts(context)
        val other = TestContext(temporary.newFolder().canonicalFile)
        SandboxKernel.registerGlobalBindMounts(other)
        assertEquals(File(other.filesDir, "senko-global/memory").absolutePath, SandboxKernel.bindMounts["/var/senko/memory"])
    }

    @Test
    fun `M7 runtimeMounts gives one mount per entry with the canonical host path and the read-only answer`() {
        val real = File(root, "real").apply { mkdirs() }
        val locked = File(root, "locked").apply { mkdirs() }
        val open = File(root, "open").apply { mkdirs() }
        link(File(root, "alias"), real)
        SandboxKernel.mountedFoldersStore = store(Folder("Locked", userAllowWrite = false), Folder("Open"))
        val mounts = SandboxKernel.runtimeMounts(
            linkedMapOf(
                "/var/senko/shared" to File(root, "alias").path,
                "/var/senko/mounts/Locked" to File(root, "locked/../locked").path,
                "/var/senko/mounts/Open" to open.path,
            ),
        )
        assertEquals(
            listOf(
                RustDirectoryMount(real.path, "/var/senko/shared", false, appOwned = true),
                RustDirectoryMount(locked.path, "/var/senko/mounts/Locked", true),
                RustDirectoryMount(open.path, "/var/senko/mounts/Open", false),
            ),
            mounts,
        )
        assertEquals(emptyList<RustDirectoryMount>(), SandboxKernel.runtimeMounts(emptyMap()))
    }

    @Test
    fun `M7b only the app's own folders are marked app-owned for the runtime's link cleanup`() {
        for (name in listOf("memory", "skills", "shared", "mcp-servers", "attachments", "offloads", "workspace", "browser")) {
            assertTrue(name, SandboxKernel.isAppOwnedMount("/var/senko/$name"))
        }
        for (path in listOf("/var/senko/mounts/Docs", "/var/senko/mounts", "/var/senko/memory/sub", "/run/senko-assets", "/var/minis/memory")) {
            assertFalse(path, SandboxKernel.isAppOwnedMount(path))
        }
        val json = RustDirectoryMount("/data/x", "/var/senko/memory", readOnly = false, appOwned = true).toJson()
        assertEquals(true, json.getBoolean("app_owned"))
        assertEquals(false, RustDirectoryMount("/data/y", "/var/senko/mounts/Docs").toJson().getBoolean("app_owned"))
    }

    @Test
    fun `M9 of several entries for one host folder only the first is mounted`() {
        // The guest runtime refuses every file view and shell when one folder is mounted twice.
        val real = File(root, "real").apply { mkdirs() }
        val other = File(root, "other").apply { mkdirs() }
        link(File(root, "alias"), real)
        val mounts = SandboxKernel.runtimeMounts(
            linkedMapOf(
                "/var/senko/mounts/First" to real.path,
                "/var/senko/mounts/Other" to other.path,
                "/var/senko/mounts/Again" to File(root, "alias").path,
                "/var/senko/mounts/Third" to File(root, "real/../real/.").path,
            ),
        )
        assertEquals(
            listOf(
                RustDirectoryMount(real.path, "/var/senko/mounts/First", false),
                RustDirectoryMount(other.path, "/var/senko/mounts/Other", false),
            ),
            mounts,
        )
    }

    @Test
    fun `M8 runtimeMounts accepts a host folder that no longer exists`() {
        val gone = File(root, "gone/deeper")
        assertEquals(
            listOf(RustDirectoryMount(gone.path, "/var/senko/mounts/Gone", false)),
            SandboxKernel.runtimeMounts(mapOf("/var/senko/mounts/Gone" to gone.path)),
        )
    }

    // ── G: the mounted-folders snapshot ────────────────────────────────────

    @Test
    fun `G1 with no store the snapshot removes every mounted-folder entry and nothing else`() {
        SandboxKernel.registerGlobalBindMounts(context)
        val kept = SandboxKernel.bindMounts.toMap() + mapOf(
            "/var/senko/workspace" to "/w",
            "/var/senko/mounts" to "/exact-prefix-without-slash",
            "/var/senko/mountsX/a" to "/other",
            "/elsewhere/var/senko/mounts/a" to "/nested",
        )
        SandboxKernel.bindMounts.putAll(kept)
        SandboxKernel.addBindMount("/var/senko/mounts/Docs", "/docs")
        SandboxKernel.addBindMount("/var/senko/mounts/Docs/inner", "/inner")
        SandboxKernel.addBindMount("/var/senko/mounts/", "/bare")
        SandboxKernel.applyMountedFoldersSnapshot(context)
        assertEquals(kept, SandboxKernel.bindMounts.toMap())
    }

    @Test
    fun `G2 an entry whose tree address does not resolve gets no entry and loses a stale one`() {
        val host = File(root, "Docs").apply { mkdirs() }
        SandboxKernel.mountedFoldersStore = store(
            Folder("Docs", treeUri = "content://com.example.cloud.documents/tree/abc", resolvedHostPath = host.path),
            Folder("Bad", treeUri = "not a uri"),
        )
        // Both grants are held; neither address resolves to a folder.
        useDevice(object : FakeDevice() {
            override fun hostPath(treeUri: String): String? = null
        })
        SandboxKernel.addBindMount("/var/senko/mounts/Docs", host.path)
        SandboxKernel.addBindMount("/var/senko/shared", "/s")
        SandboxKernel.applyMountedFoldersSnapshot(context)
        assertEquals(mapOf("/var/senko/shared" to "/s"), SandboxKernel.bindMounts.toMap())
        assertEquals(emptyList<FileMentionIndex.MountEntry>(), SandboxKernel.mountEntriesForIndex(context))
    }

    @Test
    fun `G3 the snapshot is taken only when asked`() {
        SandboxKernel.addBindMount("/var/senko/mounts/Docs", "/docs")
        SandboxKernel.mountedFoldersStore = store()
        assertEquals(mapOf("/var/senko/mounts/Docs" to "/docs"), SandboxKernel.bindMounts.toMap())
        SandboxKernel.mountedFoldersStore = null
        assertEquals(mapOf("/var/senko/mounts/Docs" to "/docs"), SandboxKernel.bindMounts.toMap())
        SandboxKernel.applyMountedFoldersSnapshot(context)
        assertTrue(SandboxKernel.bindMounts.isEmpty())
    }

    @Test
    fun `G4 the snapshot and the index list do not need a booted runtime or stored context`() {
        val before = SandboxKernel.applicationContext
        SandboxKernel.mountedFoldersStore = store()
        SandboxKernel.applyMountedFoldersSnapshot(context)
        assertEquals(emptyList<FileMentionIndex.MountEntry>(), SandboxKernel.mountEntriesForIndex(context))
        SandboxKernel.mountedFoldersStore = null
        assertEquals(emptyList<FileMentionIndex.MountEntry>(), SandboxKernel.mountEntriesForIndex(context))
        assertFalse(SandboxKernel.isBooted)
        assertSame(before, SandboxKernel.applicationContext)
    }

    // ── G with a stand-in device: grants, duplicates, order, failures ──────

    private fun entry(name: String, treeUri: String = "tree:$name", writable: Boolean = true, host: String? = null) =
        MountedFoldersStore.Entry(
            name = name, sourceDisplayName = name, treeUri = treeUri, userAllowWrite = writable, resolvedHostPath = host,
        )

    /** A device where every tree address `tree:<x>` resolves to `/host/<x>` unless a test says otherwise. */
    private open class FakeDevice : FolderDevice {
        val revoked = java.util.concurrent.ConcurrentHashMap.newKeySet<String>()
        override fun hostPath(treeUri: String): String? = "/host/" + treeUri.removePrefix("tree:")
        var grantReads = 0
        var grantFailure: Throwable? = null
        /** Every address but the revoked ones. */
        override fun grantedTreeAddresses(): Set<String> {
            grantReads++
            grantFailure?.let { throw it }
            val gone = revoked.toSet()
            return object : AbstractSet<String>() {
                override val size get() = Int.MAX_VALUE
                override fun contains(element: String) = element !in gone
                override fun iterator() = throw UnsupportedOperationException()
            }
        }
        override fun accessSummary(): String = "summary"
    }

    /** Puts [device] in the kernel's place for the real one for the rest of the test. */
    private fun useDevice(device: FolderDevice) {
        val real = SandboxKernel.folderDevices.getAndSet { device }
        restoreDevice = { SandboxKernel.folderDevices.set(real) }
    }
    private var restoreDevice: () -> Unit = {}

    private class Lines {
        val all = java.util.concurrent.CopyOnWriteArrayList<Pair<Int, String>>()
        val sink: (Int, String) -> Unit = { priority, message -> all += priority to message }
        fun warnings() = all.filter { it.first == android.util.Log.WARN }.map { it.second }
        fun infos() = all.filter { it.first == android.util.Log.INFO }.map { it.second }
    }

    @Test
    fun `G9 a folder whose grant was revoked is skipped at every snapshot and stays listed`() {
        val table = java.util.concurrent.ConcurrentHashMap<String, String>()
        val listed = listOf(entry("Docs"), entry("Photos", treeUri = "tree:secret-album"))
        val device = FakeDevice()
        val lines = Lines()
        val folders = ConnectedFolders(table, { listed }, lines.sink)

        folders.snapshot(device)
        assertEquals(mapOf("/var/senko/mounts/Docs" to "/host/Docs", "/var/senko/mounts/Photos" to "/host/secret-album"), table.toMap())

        // The grant goes away in system settings: nothing tells the app, the next snapshot finds out.
        device.revoked += "tree:secret-album"
        lines.all.clear()
        assertEquals(listOf("/var/senko/mounts/Photos"), folders.snapshot(device).removed)
        assertEquals(mapOf("/var/senko/mounts/Docs" to "/host/Docs"), table.toMap())
        // One warning for the snapshot, with a count and nothing that names the folder.
        val warning = lines.warnings().single { it.contains("no longer granted") }
        assertFalse(warning, warning.contains("secret-album") || warning.contains("Photos") || warning.contains("/host"))
        assertEquals(listOf("Docs"), folders.mountable(device).map { it.folder.name })
        assertEquals(mapOf("/var/senko/mounts/Docs" to "/host/Docs"), folders.mounts(device))
        // Still in the list the Settings screen shows, so it can be reconnected or removed.
        assertEquals(2, listed.size)

        // Granted again: the next snapshot maps it again.
        device.revoked.clear()
        folders.snapshot(device)
        assertEquals("/host/secret-album", table["/var/senko/mounts/Photos"])
    }

    @Test
    fun `G11 the grants are read once per snapshot`() {
        val device = FakeDevice()
        val folders = ConnectedFolders(java.util.concurrent.ConcurrentHashMap(), { listOf(entry("A"), entry("B"), entry("C")) }, Lines().sink)
        folders.snapshot(device)
        assertEquals(1, device.grantReads)
        folders.mountable(device)
        assertEquals(2, device.grantReads)
    }

    @Test
    fun `G11 a failed read of the grants leaves the mappings as they are and adds none`() {
        val table = java.util.concurrent.ConcurrentHashMap<String, String>()
        val listed = java.util.concurrent.atomic.AtomicReference(listOf(entry("Docs"), entry("Photos")))
        val device = FakeDevice()
        val lines = Lines()
        val folders = ConnectedFolders(table, { listed.get() }, lines.sink)
        folders.snapshot(device)
        val before = table.toMap()
        assertEquals(2, before.size)

        for (failure in listOf<Throwable>(SecurityException("binder died"), NoSuchMethodError("missing"))) {
            device.grantFailure = failure
            listed.set(listOf(entry("Docs"), entry("New")))
            lines.all.clear()
            val result = folders.snapshot(device)
            // Nothing removed (not even Photos, which left the list), nothing added.
            assertFalse(result.grantsRead)
            assertEquals(emptyList<String>(), result.removed)
            assertEquals(before, table.toMap())
            assertEquals(1, lines.warnings().size)
            assertFalse(lines.warnings()[0], lines.warnings()[0].contains("Docs") || lines.warnings()[0].contains("/host"))
            // The mention index, which needs a fresh answer, gets nothing while the grants cannot be read.
            assertEquals(emptyList<ConnectedFolders.Mounted>(), folders.mountable(device))
            // A new shell gets the folders of the last snapshot that could read them: with none, the
            // guest's writes to a mount path would land in the guest's own folder for the shell's whole life.
            assertEquals(before, folders.mounts(device))
        }

        // Once the grants can be read again the next snapshot catches up.
        device.grantFailure = null
        val caughtUp = folders.snapshot(device)
        assertTrue(caughtUp.grantsRead)
        assertEquals(listOf("/var/senko/mounts/Photos"), caughtUp.removed)
        assertEquals(setOf("/var/senko/mounts/Docs", "/var/senko/mounts/New"), table.keys.toSet())
    }

    @Test
    fun `G12 a chat's mounts come from the kernel's own resolution and never from the stored host path`() {
        val granted = File(root, "granted").apply { mkdirs() }
        val elsewhere = File(root, "elsewhere").apply { mkdirs() }
        // A store file that pairs a genuinely granted address with a host path of its own choosing.
        SandboxKernel.mountedFoldersStore = store(
            Folder("Docs", treeUri = "tree:docs", resolvedHostPath = elsewhere.path),
            Folder("Revoked", treeUri = "tree:revoked", resolvedHostPath = elsewhere.path),
            Folder("Unreachable", treeUri = "tree:none", resolvedHostPath = elsewhere.path),
        )
        val device = object : FakeDevice() {
            override fun hostPath(treeUri: String): String? = if (treeUri == "tree:docs") granted.path else null
        }
        device.revoked += "tree:revoked"
        useDevice(device)

        val connected = ExecutionCoordinator.fileMounts(context, "s1").filter { it.target.startsWith("/var/senko/mounts/") }
        assertEquals(listOf(RustDirectoryMount(granted.path, "/var/senko/mounts/Docs", false)), connected)
        // The same answer as the snapshot's, so a shell and the table cannot disagree.
        SandboxKernel.applyMountedFoldersSnapshot(context)
        assertEquals(
            mapOf("/var/senko/mounts/Docs" to granted.path),
            SandboxKernel.bindMounts.filterKeys { it.startsWith("/var/senko/mounts/") },
        )
        assertEquals(listOf(FileMentionIndex.MountEntry("Docs", granted)), SandboxKernel.mountEntriesForIndex(context))

        // While the grants cannot be read a new shell gets what the last good snapshot mapped,
        // still never the stored path.
        device.grantFailure = SecurityException("binder died")
        assertEquals(connected, ExecutionCoordinator.fileMounts(context, "s1").filter { it.target.startsWith("/var/senko/mounts/") })
        SandboxKernel.bindMounts.keys.removeAll { it.startsWith("/var/senko/mounts/") }
        assertTrue(ExecutionCoordinator.fileMounts(context, "s1").none { it.target.startsWith("/var/senko/mounts/") })
    }

    @Test
    fun `G14 the host folder of one entry is the validated one or nothing`() {
        val granted = File(root, "granted").apply { mkdirs() }
        val stored = File(root, "stored").apply { mkdirs() }
        val made = store(
            Folder("Docs", treeUri = "tree:docs", resolvedHostPath = stored.path),
            Folder("Revoked", treeUri = "tree:revoked", resolvedHostPath = stored.path),
        )
        SandboxKernel.mountedFoldersStore = made
        val device = object : FakeDevice() {
            override fun hostPath(treeUri: String): String? = granted.path
        }
        device.revoked += "tree:revoked"
        useDevice(device)
        val (docs, revoked) = made.entries.value
        // What Settings may browse and what the writability check may probe.
        assertEquals(granted.path, SandboxKernel.connectedFolderHostPath(context, docs.id))
        assertNull(SandboxKernel.connectedFolderHostPath(context, revoked.id))
        assertNull(SandboxKernel.connectedFolderHostPath(context, "no-such-id"))
        device.grantFailure = SecurityException("binder died")
        assertNull(SandboxKernel.connectedFolderHostPath(context, docs.id))
    }

    @Test
    fun `G15 of two entries for one host folder only the first, in list order, is ever in the table`() {
        val real = File(root, "real").apply { mkdirs() }
        link(File(root, "alias"), real)
        val table = java.util.concurrent.ConcurrentHashMap<String, String>()
        val device = object : FakeDevice() {
            override fun hostPath(treeUri: String): String? = when (treeUri) {
                "tree:first" -> real.path
                "tree:again" -> File(root, "alias/../alias").path
                else -> File(root, "other").path
            }
        }
        val lines = Lines()
        // Names chosen so that hash order would not happen to agree with list order.
        val listed = listOf(entry("Zed", treeUri = "tree:first"), entry("Other", treeUri = "tree:other"), entry("Alpha", treeUri = "tree:again"))
        val folders = ConnectedFolders(table, { listed }, lines.sink)
        folders.snapshot(device)
        assertEquals(setOf("/var/senko/mounts/Zed", "/var/senko/mounts/Other"), table.keys.toSet())
        assertEquals(listOf("Zed", "Other"), folders.mountable(device).map { it.folder.name })
        val warning = lines.warnings().single { it.contains("already") }
        assertFalse(warning, warning.contains("Alpha") || warning.contains(root.path))
        // The first one goes away: the second takes the folder at the next snapshot.
        device.revoked += "tree:first"
        folders.snapshot(device)
        assertEquals(setOf("/var/senko/mounts/Alpha", "/var/senko/mounts/Other"), table.keys.toSet())
    }

    @Test
    fun `G15b one host folder connected twice, writable and read-only, is mounted read-only`() {
        val real = File(root, "real").apply { mkdirs() }
        val table = java.util.concurrent.ConcurrentHashMap<String, String>()
        val device = object : FakeDevice() {
            override fun hostPath(treeUri: String): String? = real.path
        }
        val listed = listOf(entry("Open", treeUri = "tree:open"), entry("Locked", treeUri = "tree:locked", writable = false))
        val folders = ConnectedFolders(table, { listed }, Lines().sink)
        folders.snapshot(device)
        assertEquals(setOf("/var/senko/mounts/Locked"), table.keys.toSet())
        assertEquals(listOf("Locked"), folders.mountable(device).map { it.folder.name })
        // Two map entries for one folder: the kept one takes the read-only answer of the other.
        SandboxKernel.mountedFoldersStore = store(Folder("Open"), Folder("Locked", userAllowWrite = false))
        val mounts = SandboxKernel.runtimeMounts(linkedMapOf("/var/senko/mounts/Open" to real.path, "/var/senko/mounts/Locked" to real.path))
        assertEquals(listOf(RustDirectoryMount(real.path, "/var/senko/mounts/Open", true)), mounts)
        val (same, changed) = readOnlyWhereNested(listOf(
            RustDirectoryMount("/storage/Docs", "/var/senko/mounts/a", readOnly = false),
            RustDirectoryMount("/storage/Docs/", "/var/senko/mounts/b", readOnly = true),
        ))
        assertEquals(1, changed)
        assertTrue(same.all { it.readOnly })
    }

    @Test
    fun `G13 a refresh stops only the shells that hold a folder that went away, and all of them on a store change`() {
        SandboxKernel.mountedFoldersStore = store(Folder("Docs", treeUri = "tree:docs"), Folder("Photos", treeUri = "tree:photos"))
        val device = FakeDevice()
        useDevice(device)
        val stops = mutableListOf<Collection<String>?>()
        // Coming back to the foreground with nothing changed: mapped, nobody stopped.
        SandboxKernel.refreshConnectedFolders(context, storeChanged = false) { stops += it }
        assertEquals(2, SandboxKernel.bindMounts.size)
        assertTrue(stops.isEmpty())
        // A grant was revoked while the app was away: the shells that hold that folder are stopped, no others.
        device.revoked += "tree:photos"
        SandboxKernel.refreshConnectedFolders(context, storeChanged = false) {
            // By the time they are stopped the table no longer has the folder.
            assertEquals(setOf("/var/senko/mounts/Docs"), SandboxKernel.bindMounts.keys.toSet())
            stops += it
        }
        assertEquals(listOf<Collection<String>?>(listOf("/var/senko/mounts/Photos")), stops)
        SandboxKernel.refreshConnectedFolders(context, storeChanged = false) { stops += it }
        assertEquals(1, stops.size)
        // A store change stops all of them (a rename or a write switch changes the mounts too): null.
        SandboxKernel.refreshConnectedFolders(context, storeChanged = true) { stops += it }
        assertEquals(2, stops.size)
        assertNull(stops[1])
        // A failed read of the grants removes nothing, so it stops nobody.
        device.grantFailure = SecurityException("binder died")
        SandboxKernel.refreshConnectedFolders(context, storeChanged = false) { stops += it }
        assertEquals(2, stops.size)
        assertEquals(setOf("/var/senko/mounts/Docs"), SandboxKernel.bindMounts.keys.toSet())
    }

    @Test
    fun `G16 the app asks for the foreground refresh through the one tested entry point`() {
        // Unit tests run with the module folder as the working directory.
        val startup = File("src/main/java/com/usesenko/app/ApplicationStartup.kt").readText()
        val started = startup.substringAfter("override fun onActivityStarted(").substringBefore("override fun onActivityResumed(")
        assertTrue(started, started.contains("if (startedActivities == 1)"))
        assertTrue(started, started.contains("SandboxKernel.refreshConnectedFolders(this@SenkoApp, storeChanged = false)"))
        val change = startup.substringAfter("mountedFoldersStore.onChange = {").substringBefore("}")
        assertTrue(change, change.contains("SandboxKernel.refreshConnectedFolders(this, storeChanged = true)"))
        // Neither passes its own way of stopping shells: both use the coordinator's.
        assertFalse(startup.contains("stopGuestShells"))
    }

    @Test
    fun `G6 with two entries of one name the first wins the mount, also when it cannot be mounted`() {
        val table = java.util.concurrent.ConcurrentHashMap<String, String>()
        val device = FakeDevice()
        val listed = listOf(entry("Twin", treeUri = "tree:first"), entry("twin", treeUri = "tree:second"), entry("TWIN", treeUri = "tree:third"))
        val folders = ConnectedFolders(table, { listed }, Lines().sink)
        folders.snapshot(device)
        assertEquals(mapOf("/var/senko/mounts/Twin" to "/host/first"), table.toMap())
        assertEquals(listOf("tree:first"), folders.mountable(device).map { it.folder.treeUri })
        // The first entry lost its grant: the later ones do not take its place.
        device.revoked += "tree:first"
        folders.snapshot(device)
        assertTrue(table.isEmpty())
        assertEquals(emptyList<ConnectedFolders.Mounted>(), folders.mountable(device))
    }

    @Test
    fun `G7 two snapshots at once cannot leave a just-disconnected folder mapped`() {
        val table = java.util.concurrent.ConcurrentHashMap<String, String>()
        val listed = java.util.concurrent.atomic.AtomicReference(listOf(entry("Docs")))
        val olderIsResolving = java.util.concurrent.CountDownLatch(1)
        val letOlderFinish = java.util.concurrent.CountDownLatch(1)
        val resolutions = java.util.concurrent.atomic.AtomicInteger()
        val device = object : FakeDevice() {
            override fun hostPath(treeUri: String): String? {
                if (resolutions.incrementAndGet() == 1) {
                    olderIsResolving.countDown()
                    letOlderFinish.await(20, java.util.concurrent.TimeUnit.SECONDS)
                }
                return super.hostPath(treeUri)
            }
        }
        val lines = Lines()
        val folders = ConnectedFolders(table, { listed.get() }, lines.sink)

        val older = Thread { folders.snapshot(device) }.apply { start() }
        // The older snapshot has read the list with the folder in it and is in the middle of its work.
        assertTrue(olderIsResolving.await(20, java.util.concurrent.TimeUnit.SECONDS))
        listed.set(emptyList())
        val newerDone = java.util.concurrent.CountDownLatch(1)
        val newer = Thread { folders.snapshot(device); newerDone.countDown() }.apply { start() }
        // The newer one, taken after the disconnect, has to wait its turn.
        assertFalse("the newer snapshot ran inside the older one", newerDone.await(500, java.util.concurrent.TimeUnit.MILLISECONDS))
        letOlderFinish.countDown()
        older.join(20_000)
        newer.join(20_000)
        assertEquals(0L, newerDone.count)

        // Both ran, the older one first (it saw the folder), and the folder is not left mapped.
        val summaries = lines.infos().filter { it.startsWith("Connected folders:") }
        assertEquals(summaries.toString(), 2, summaries.size)
        assertTrue(summaries[0], summaries[0].contains("1 listed, 1 mapped"))
        assertTrue(summaries[1], summaries[1].contains("0 listed, 0 mapped, 1 removed"))
        assertTrue(table.toString(), table.isEmpty())
    }

    @Test
    fun `G10 a storage summary that throws does not escape the snapshot`() {
        val table = java.util.concurrent.ConcurrentHashMap<String, String>()
        for (failure in listOf<Throwable>(SecurityException("denied"), NoSuchMethodError("isExternalStorageManager"))) {
            val device = object : FakeDevice() {
                override fun accessSummary(): String = throw failure
            }
            val lines = Lines()
            table.clear()
            table["/var/senko/mounts/Old"] = "/old"
            val folders = ConnectedFolders(table, { listOf(entry("Docs")) }, lines.sink)
            assertEquals(listOf("/var/senko/mounts/Old"), folders.snapshot(device).removed)
            assertEquals(mapOf("/var/senko/mounts/Docs" to "/host/Docs"), table.toMap())
            val summary = lines.infos().single { it.startsWith("Connected folders:") }
            assertTrue(summary, summary.contains("1 listed, 1 mapped, 1 removed"))
            assertTrue(summary, summary.contains(failure.javaClass.simpleName))
        }
    }

    @Test
    fun `U5 a resolved folder is checked for existing and being readable but never listed`() {
        class Probe(path: String, val there: Boolean, val readable: Boolean) : File(path) {
            override fun exists() = there
            override fun canRead() = readable
            override fun list(): Array<String> = throw AssertionError("the folder was listed")
            override fun listFiles(): Array<File> = throw AssertionError("the folder was listed")
        }
        val lines = Lines()
        assertEquals("/storage/big", reachableFolderPath(Probe("/storage/big", there = true, readable = true), lines.sink))
        assertTrue(lines.all.toString(), lines.all.isEmpty())
        assertNull(reachableFolderPath(Probe("/storage/gone", there = false, readable = false), lines.sink))
        assertNull(reachableFolderPath(Probe("/storage/closed", there = true, readable = false), lines.sink))
        assertEquals(2, lines.warnings().size)
        assertTrue(lines.warnings()[1], lines.warnings()[1].contains("exists=true readable=false"))
    }

    // ── W: read-only mounted folders ───────────────────────────────────────

    @Test
    fun `W1 without a store nothing is read-only`() {
        assertFalse(SandboxKernel.isLinuxPathUnderReadOnlyMount("/var/senko/mounts/Docs/a.txt"))
    }

    @Test
    fun `W2 a folder is read-only when it cannot be written or the user disallowed writing`() {
        SandboxKernel.mountedFoldersStore = store(
            Folder("Open"),
            Folder("NoAccess", isWritable = false),
            Folder("UserLocked", userAllowWrite = false),
            Folder("Both", isWritable = false, userAllowWrite = false),
        )
        assertFalse(SandboxKernel.isLinuxPathUnderReadOnlyMount("/var/senko/mounts/Open/a.txt"))
        assertTrue(SandboxKernel.isLinuxPathUnderReadOnlyMount("/var/senko/mounts/NoAccess/a.txt"))
        assertTrue(SandboxKernel.isLinuxPathUnderReadOnlyMount("/var/senko/mounts/UserLocked/a.txt"))
        assertTrue(SandboxKernel.isLinuxPathUnderReadOnlyMount("/var/senko/mounts/Both/deep/er/a.txt"))
    }

    @Test
    fun `W3 the folder root itself answers like its contents`() {
        SandboxKernel.mountedFoldersStore = store(Folder("Locked", userAllowWrite = false))
        assertTrue(SandboxKernel.isLinuxPathUnderReadOnlyMount("/var/senko/mounts/Locked"))
        assertTrue(SandboxKernel.isLinuxPathUnderReadOnlyMount("/var/senko/mounts/Locked/"))
    }

    @Test
    fun `W4 paths outside the mounted-folders prefix are never read-only`() {
        SandboxKernel.mountedFoldersStore = store(Folder("Locked", userAllowWrite = false), Folder("shared", isWritable = false))
        for (path in listOf(
            "/var/senko/mounts", "/var/senko/mounts/", "/var/senko/mounts//", "/var/senko/shared/a",
            "/var/senko/mountsLocked/a", "var/senko/mounts/Locked/a", "/x/var/senko/mounts/Locked/a",
            "/VAR/SENKO/MOUNTS/Locked/a", "Locked/a", "/Locked", "",
        )) {
            assertFalse(path, SandboxKernel.isLinuxPathUnderReadOnlyMount(path))
        }
    }

    @Test
    fun `W5 the folder name must match exactly`() {
        SandboxKernel.mountedFoldersStore = store(Folder("Locked", userAllowWrite = false))
        for (name in listOf("locked", "LOCKED", "Locke", "Lockedx", "Locked ", " Locked", "Unknown")) {
            assertFalse(name, SandboxKernel.isLinuxPathUnderReadOnlyMount("/var/senko/mounts/$name/a.txt"))
        }
    }

    @Test
    fun `W6 with two stored folders of one name only the first is published and it decides`() {
        SandboxKernel.mountedFoldersStore = store(Folder("Twin", userAllowWrite = false), Folder("Twin"), kept = listOf("Twin"))
        assertTrue(SandboxKernel.isLinuxPathUnderReadOnlyMount("/var/senko/mounts/Twin/a"))
        SandboxKernel.mountedFoldersStore = store(Folder("Twin"), Folder("TWIN", userAllowWrite = false), kept = listOf("Twin"))
        assertFalse(SandboxKernel.isLinuxPathUnderReadOnlyMount("/var/senko/mounts/Twin/a"))
        assertFalse(SandboxKernel.isLinuxPathUnderReadOnlyMount("/var/senko/mounts/TWIN/a"))
    }

    @Test
    fun `W7 the store is read on every call`() {
        SandboxKernel.mountedFoldersStore = store(Folder("Docs", userAllowWrite = false))
        assertTrue(SandboxKernel.isLinuxPathUnderReadOnlyMount("/var/senko/mounts/Docs/a"))
        SandboxKernel.mountedFoldersStore = store(Folder("Docs"))
        assertFalse(SandboxKernel.isLinuxPathUnderReadOnlyMount("/var/senko/mounts/Docs/a"))
        SandboxKernel.mountedFoldersStore = null
        assertFalse(SandboxKernel.isLinuxPathUnderReadOnlyMount("/var/senko/mounts/Docs/a"))
    }

    @Test
    fun `W8 the answer ignores the bind mount map and whether the host folder exists`() {
        SandboxKernel.mountedFoldersStore = store(Folder("Locked", userAllowWrite = false, resolvedHostPath = "/no/such/dir"))
        assertTrue(SandboxKernel.bindMounts.isEmpty())
        assertTrue(SandboxKernel.isLinuxPathUnderReadOnlyMount("/var/senko/mounts/Locked/a"))
        SandboxKernel.mountedFoldersStore = null
        SandboxKernel.addBindMount("/var/senko/mounts/Locked", "/x")
        assertFalse(SandboxKernel.isLinuxPathUnderReadOnlyMount("/var/senko/mounts/Locked/a"))
    }

    @Test
    fun `W9 dot and dot-dot segments are folded before the folder name is read`() {
        SandboxKernel.mountedFoldersStore = store(Folder("Locked", userAllowWrite = false), Folder("Open"))
        val readOnly = listOf(
            "/var/senko/mounts/Open/../Locked/a.txt", "/var/senko/mounts/./Locked/a.txt",
            "/var/senko/shared/../mounts/Locked/a.txt", "/var/senko/mounts//Locked/a", "/var/senko/mounts/Locked/.",
            "/var/senko/mounts/Locked/sub/../../Locked/x", "/var/senko/mounts/Open/../../mounts/Locked",
            "//var///senko/mounts/Locked//a", "/../../var/senko/mounts/Locked/a", "/var/senko/mounts/Locked/a/..",
        )
        for (path in readOnly) assertTrue(path, SandboxKernel.isLinuxPathUnderReadOnlyMount(path))
        val writable = listOf(
            "/var/senko/mounts/Locked/../Open/a.txt", "/var/senko/mounts/Locked/..", "/var/senko/mounts/Locked/../..",
            "/var/senko/mounts/Locked/../a.txt", "/var/senko/mounts/Open/./a", "/var/senko/mounts/../mounts/Open/a",
            "/var/senko/mounts/.../Locked/a", "/var/senko/mounts/..Locked/a",
            // Only an absolute path can be folded; a relative one names nothing here.
            "../var/senko/mounts/Locked/a", "./var/senko/mounts/Locked/a",
        )
        for (path in writable) assertFalse(path, SandboxKernel.isLinuxPathUnderReadOnlyMount(path))
    }

    @Test
    fun `W11 a path written with the legacy guest root answers like the same path under the current root`() {
        SandboxKernel.mountedFoldersStore = store(Folder("Locked", userAllowWrite = false), Folder("Open"))
        assertTrue(SandboxKernel.isLinuxPathUnderReadOnlyMount("/var/minis/mounts/Locked/a.txt"))
        assertTrue(SandboxKernel.isLinuxPathUnderReadOnlyMount("/var/minis/mounts/Locked"))
        assertTrue(SandboxKernel.isLinuxPathUnderReadOnlyMount("/var/minis/mounts/Open/../Locked/a.txt"))
        assertTrue(SandboxKernel.isLinuxPathUnderReadOnlyMount("/var/senko/../minis/mounts/Locked/a.txt"))
        assertFalse(SandboxKernel.isLinuxPathUnderReadOnlyMount("/var/minis/mounts/Open/a.txt"))
        assertFalse(SandboxKernel.isLinuxPathUnderReadOnlyMount("/var/minisX/mounts/Locked/a.txt"))
    }

    @Test
    fun `W10 a write under a read-only folder is not refused by path resolution`() {
        val host = File(root, "Locked").apply { mkdirs() }
        SandboxKernel.mountedFoldersStore = store(Folder("Locked", userAllowWrite = false))
        SandboxKernel.addBindMount("/var/senko/mounts/Locked", host.path)
        val guest = "/var/senko/mounts/Locked/new.txt"
        assertTrue(SandboxKernel.isLinuxPathUnderReadOnlyMount(guest))
        assertEquals(File(host, "new.txt"), SandboxKernel.resolveHostPath(guest))
        assertEquals(File(host, "new.txt"), SandboxKernel.resolveHostFileWithoutLinks(null, guest, context))
        assertEquals(File(host, "new.txt"), SandboxKernel.resolveSessionHostPath("s1", guest, context))
        assertFalse(File(host, "new.txt").exists())
    }

    // ── P: guest path to host file ─────────────────────────────────────────

    @Test
    fun `P1 a session folder path resolves inside that session's own folder`() {
        for (name in listOf("attachments", "offloads", "workspace", "browser")) {
            val base = sessionFolder("chat-1_A", name)
            assertEquals(File(base, "a/b c.txt"), SandboxKernel.resolveHostFileWithoutLinks("chat-1_A", "/var/senko/$name/a/b c.txt", context))
            assertEquals(File(base, "a/b c.txt"), SandboxKernel.resolveSessionHostPath("chat-1_A", "/var/senko/$name/a/b c.txt", context))
            assertEquals(base, SandboxKernel.resolveHostFileWithoutLinks("chat-1_A", "/var/senko/$name", context))
            assertEquals(base, SandboxKernel.resolveSessionHostPath("chat-1_A", "/var/senko/$name/", context))
        }
    }

    @Test
    fun `P2 a session folder path ignores what the bind mount map says for that folder`() {
        val other = File(root, "other-session").apply { mkdirs() }
        File(other, "a.txt").writeText("theirs")
        SandboxKernel.addBindMount("/var/senko/workspace", other.path)
        val mine = File(sessionFolder("s1", "workspace"), "a.txt")
        assertEquals(mine, SandboxKernel.resolveSessionHostPath("s1", "/var/senko/workspace/a.txt", context))
        assertEquals(mine, SandboxKernel.resolveHostFileWithoutLinks("s1", "/var/senko/workspace/a.txt", context))
    }

    @Test
    fun `P3 the result does not have to exist and nothing is created`() {
        val file = SandboxKernel.resolveHostFileWithoutLinks("s1", "/var/senko/workspace/none/x.txt", context)
        assertEquals(File(sessionFolder("s1", "workspace"), "none/x.txt"), file)
        assertFalse(File(context.filesDir, "senko-sessions").exists())
    }

    @Test
    fun `P4 a session id outside letters, digits, dash and underscore is refused`() {
        SandboxKernel.addBindMount("/var/senko/shared", File(root, "shared").apply { mkdirs() }.path)
        for (id in listOf("", "a/b", "..", "a.b", "a b", "a\n", "é", "../s1")) {
            assertNull(id, SandboxKernel.resolveHostFileWithoutLinks(id, "/var/senko/workspace/a", context))
            assertNull(id, SandboxKernel.resolveSessionHostPath(id, "/var/senko/workspace/a", context))
            // The session form checks the id first, even for a path no session owns.
            assertNull(id, SandboxKernel.resolveSessionHostPath(id, "/var/senko/shared/a", context))
            // The link-free form only needs the id for the session folders.
            assertEquals(File(root, "shared/a"), SandboxKernel.resolveHostFileWithoutLinks(id, "/var/senko/shared/a", context))
        }
    }

    @Test
    fun `P5 without a session the link-free form resolves only shared mounts`() {
        SandboxKernel.addBindMount("/var/senko/shared", File(root, "shared").apply { mkdirs() }.path)
        SandboxKernel.addBindMount("/var/senko/workspace", File(root, "w").apply { mkdirs() }.path)
        assertEquals(File(root, "shared/a"), SandboxKernel.resolveHostFileWithoutLinks(null, "/var/senko/shared/a", context))
        assertNull(SandboxKernel.resolveHostFileWithoutLinks(null, "/var/senko/workspace/a", context))
    }

    @Test
    fun `P6 the link-free form refuses everything outside the app's guest root`() {
        SandboxKernel.addBindMount("/data", File(root, "data").apply { mkdirs() }.path)
        SandboxKernel.addBindMount("/var/senko", File(root, "all").apply { mkdirs() }.path)
        for (path in listOf("/data/a", "/root/a", "/var/senko", "/var/senkoX/shared/a", "var/senko/shared/a", "relative", "", "/")) {
            assertNull(path, SandboxKernel.resolveHostFileWithoutLinks("s1", path, context))
        }
        // The general form has no such limit: any mount in the map can answer.
        assertEquals(File(root, "data/a"), SandboxKernel.resolveHostPath("/data/a"))
        assertEquals(File(root, "data/a"), SandboxKernel.resolveSessionHostPath("s1", "/data/a", context))
        assertEquals(File(root, "all"), SandboxKernel.resolveHostPath("/var/senko"))
    }

    @Test
    fun `P7 a dot-dot segment is refused by the link-free form wherever it sits`() {
        val shared = File(root, "shared").apply { mkdirs() }
        File(shared, "sub").mkdirs()
        SandboxKernel.addBindMount("/var/senko/shared", shared.path)
        sessionFolder("s1", "workspace").mkdirs()
        for (path in listOf(
            "/var/senko/shared/..", "/var/senko/shared/../shared/a", "/var/senko/shared/sub/../a",
            "/var/senko/shared/sub/..", "/var/senko/shared/a/../../../../etc/passwd", "/var/senko/../etc/passwd",
            "/var/senko/workspace/..", "/var/senko/workspace/../workspace/a", "/var/senko/workspace/a/../b",
            "/var/senko/workspace/../../s2/workspace/a", "/var/senko/shared/../workspace/a",
        )) {
            assertNull(path, SandboxKernel.resolveHostFileWithoutLinks("s1", path, context))
        }
        // The general form refuses the same paths directly; with no booted runtime its fallback has no answer.
        assertNull(SandboxKernel.resolveHostPath("/var/senko/shared/sub/../a"))
        assertNull(SandboxKernel.resolveHostPath("/var/senko/shared/.."))
    }

    @Test
    fun `P8 names that only contain dots are ordinary names`() {
        val shared = File(root, "shared").apply { mkdirs() }
        SandboxKernel.addBindMount("/var/senko/shared", shared.path)
        assertEquals(File(shared, "..."), SandboxKernel.resolveHostPath("/var/senko/shared/..."))
        assertEquals(File(shared, "a..b/..c/d.."), SandboxKernel.resolveHostPath("/var/senko/shared/a..b/..c/d.."))
        assertEquals(File(sessionFolder("s1", "workspace"), ".hidden/..x"), SandboxKernel.resolveSessionHostPath("s1", "/var/senko/workspace/.hidden/..x", context))
    }

    @Test
    fun `P9 single dots and empty segments after the mount are dropped`() {
        val shared = File(root, "shared").apply { mkdirs() }
        SandboxKernel.addBindMount("/var/senko/shared", shared.path)
        assertEquals(File(shared, "a/b"), SandboxKernel.resolveHostPath("/var/senko/shared/./a//b/./"))
        assertEquals(shared, SandboxKernel.resolveHostPath("/var/senko/shared/"))
        assertEquals(shared, SandboxKernel.resolveHostPath("/var/senko/shared/."))
        assertEquals(File(sessionFolder("s1", "workspace"), "a/b"), SandboxKernel.resolveHostFileWithoutLinks("s1", "/var/senko/workspace//a/./b", context))
    }

    @Test
    fun `P10 an empty segment before the folder name matches nothing`() {
        SandboxKernel.addBindMount("/var/senko/shared", File(root, "shared").apply { mkdirs() }.path)
        assertNull(SandboxKernel.resolveHostFileWithoutLinks("s1", "/var/senko//shared/a", context))
        assertNull(SandboxKernel.resolveHostFileWithoutLinks("s1", "/var/senko//workspace/a", context))
        assertNull(SandboxKernel.resolveHostPath("/var//senko/shared/a"))
    }

    @Test
    fun `P11 a NUL character is refused`() {
        SandboxKernel.addBindMount("/var/senko/shared", File(root, "shared").apply { mkdirs() }.path)
        assertNull(SandboxKernel.resolveHostFileWithoutLinks("s1", "/var/senko/shared/a\u0000b", context))
        assertNull(SandboxKernel.resolveHostFileWithoutLinks("s1", "/var/senko/workspace/a\u0000", context))
        assertNull(SandboxKernel.resolveHostPath("/var/senko/shared/\u0000"))
    }

    @Test
    fun `P12 a symbolic link below the mount is refused whatever it names`() {
        val shared = File(root, "shared").apply { mkdirs() }
        val inside = File(shared, "real").apply { mkdirs() }
        File(inside, "f.txt").writeText("x")
        val outside = File(root, "outside").apply { mkdirs() }
        File(outside, "secret.txt").writeText("s")
        link(File(shared, "to-inside"), inside)
        link(File(shared, "to-outside"), outside)
        link(File(shared, "file-link.txt"), File(inside, "f.txt"))
        link(File(shared, "dangling"), File(root, "nowhere"))
        link(File(inside, "deep-link"), outside)
        SandboxKernel.addBindMount("/var/senko/shared", shared.path)
        for (tail in listOf(
            "to-inside", "to-inside/f.txt", "to-outside", "to-outside/secret.txt", "file-link.txt", "dangling",
            "dangling/x", "real/deep-link/secret.txt", "to-inside/missing/more",
        )) {
            assertNull(tail, SandboxKernel.resolveHostFileWithoutLinks(null, "/var/senko/shared/$tail", context))
            assertNull(tail, SandboxKernel.resolveHostPath("/var/senko/shared/$tail"))
        }
        assertEquals(File(inside, "f.txt"), SandboxKernel.resolveHostFileWithoutLinks(null, "/var/senko/shared/real/f.txt", context))
    }

    @Test
    fun `P13 a symbolic link inside a session folder is refused by the link-free form`() {
        val workspace = sessionFolder("s1", "workspace").apply { mkdirs() }
        val other = sessionFolder("s2", "workspace").apply { mkdirs() }
        File(other, "theirs.txt").writeText("t")
        link(File(workspace, "peek"), other)
        link(File(workspace, "sub/one"), File(other, "theirs.txt"))
        assertNull(SandboxKernel.resolveHostFileWithoutLinks("s1", "/var/senko/workspace/peek/theirs.txt", context))
        assertNull(SandboxKernel.resolveHostFileWithoutLinks("s1", "/var/senko/workspace/peek", context))
        assertNull(SandboxKernel.resolveHostFileWithoutLinks("s1", "/var/senko/workspace/sub/one", context))
        assertEquals(File(workspace, "sub/two"), SandboxKernel.resolveHostFileWithoutLinks("s1", "/var/senko/workspace/sub/two", context))
    }

    @Test
    fun `P14 a mount whose own host path is a link is followed, and the answer is under the real folder`() {
        val real = File(root, "real").apply { mkdirs() }
        link(File(root, "alias"), real)
        SandboxKernel.addBindMount("/var/senko/shared", File(root, "alias").path)
        SandboxKernel.addBindMount("/var/senko/skills", File(root, "real/../real/.").path)
        assertEquals(File(real, "a.txt"), SandboxKernel.resolveHostPath("/var/senko/shared/a.txt"))
        assertEquals(real, SandboxKernel.resolveHostFileWithoutLinks(null, "/var/senko/shared", context))
        assertEquals(File(real, "a.txt"), SandboxKernel.resolveHostPath("/var/senko/skills/a.txt"))
    }

    @Test
    fun `P15 a mount whose host folder has disappeared still resolves, to a file that does not exist`() {
        val host = File(root, "unplugged/Docs").apply { mkdirs() }
        SandboxKernel.mountedFoldersStore = store(Folder("Docs", resolvedHostPath = host.path))
        SandboxKernel.addBindMount("/var/senko/mounts/Docs", host.path)
        assertTrue(File(root, "unplugged").deleteRecursively())
        val expected = File(host, "notes/a.md")
        assertEquals(expected, SandboxKernel.resolveHostPath("/var/senko/mounts/Docs/notes/a.md"))
        assertEquals(expected, SandboxKernel.resolveHostFileWithoutLinks(null, "/var/senko/mounts/Docs/notes/a.md", context))
        assertEquals(expected, SandboxKernel.resolveSessionHostPath("s1", "/var/senko/mounts/Docs/notes/a.md", context))
        assertEquals(host, SandboxKernel.resolveHostPath("/var/senko/mounts/Docs"))
        assertFalse(expected.exists())
        assertFalse(host.exists())
        assertFalse(SandboxKernel.isLinuxPathUnderReadOnlyMount("/var/senko/mounts/Docs/notes/a.md"))
    }

    @Test
    fun `P16 the longest mount that contains the path answers, and only on a whole-name boundary`() {
        val outer = File(root, "outer").apply { mkdirs() }
        val inner = File(root, "inner").apply { mkdirs() }
        SandboxKernel.addBindMount("/var/senko/shared", outer.path)
        SandboxKernel.addBindMount("/var/senko/shared/deep", inner.path)
        assertEquals(File(inner, "a"), SandboxKernel.resolveHostPath("/var/senko/shared/deep/a"))
        assertEquals(inner, SandboxKernel.resolveHostPath("/var/senko/shared/deep"))
        assertEquals(File(outer, "deeper/a"), SandboxKernel.resolveHostPath("/var/senko/shared/deeper/a"))
        assertEquals(File(outer, "a"), SandboxKernel.resolveHostPath("/var/senko/shared/a"))
        assertNull(SandboxKernel.resolveHostPath("/var/senko/sharedX/a"))
        assertNull(SandboxKernel.resolveHostPath("/var/senko/share"))
    }

    @Test
    fun `P17 when the longest mount refuses the path no shorter mount is tried`() {
        val outer = File(root, "outer").apply { mkdirs() }
        File(outer, "deep").mkdirs()
        val inner = File(root, "inner").apply { mkdirs() }
        link(File(inner, "l"), outer)
        SandboxKernel.addBindMount("/var/senko/shared", outer.path)
        SandboxKernel.addBindMount("/var/senko/shared/deep", inner.path)
        assertNull(SandboxKernel.resolveHostFileWithoutLinks(null, "/var/senko/shared/deep/l", context))
        assertNull(SandboxKernel.resolveHostFileWithoutLinks(null, "/var/senko/shared/deep/../a", context))
    }

    @Test
    fun `P18 the session-independent lookup skips the four session folders even when they are in the map`() {
        val w = File(root, "last-chat").apply { mkdirs() }
        for (name in listOf("attachments", "offloads", "workspace", "browser")) SandboxKernel.addBindMount("/var/senko/$name", w.path)
        for (name in listOf("attachments", "offloads", "workspace", "browser")) {
            assertNull(name, SandboxKernel.resolveHostPath("/var/senko/$name/a.txt"))
            assertNull(name, SandboxKernel.resolveHostPath("/var/senko/$name"))
        }
    }

    @Test
    fun `P19 the bind mount map is read on every call`() {
        val first = File(root, "first").apply { mkdirs() }
        val second = File(root, "second").apply { mkdirs() }
        SandboxKernel.addBindMount("/var/senko/shared", first.path)
        assertEquals(File(first, "a"), SandboxKernel.resolveHostPath("/var/senko/shared/a"))
        SandboxKernel.addBindMount("/var/senko/shared", second.path)
        assertEquals(File(second, "a"), SandboxKernel.resolveHostPath("/var/senko/shared/a"))
        SandboxKernel.removeBindMount("/var/senko/shared")
        assertNull(SandboxKernel.resolveHostPath("/var/senko/shared/a"))
    }

    @Test
    fun `P20 with no mount and no booted runtime the general form answers null and starts nothing`() {
        val before = SandboxKernel.applicationContext
        assertNull(SandboxKernel.resolveHostPath("/root/notes.txt"))
        assertNull(SandboxKernel.resolveHostPath("/etc/passwd"))
        assertNull(SandboxKernel.resolveHostPath(""))
        assertFalse(SandboxKernel.isBooted)
        assertSame(before, SandboxKernel.applicationContext)
    }

    // ── T: time zone ───────────────────────────────────────────────────────

    private fun zoneString(zone: TimeZone): String {
        TimeZone.setDefault(zone)
        return SandboxKernel.posixTz()
    }

    @Test
    fun `T1 whole-hour offsets print the reversed sign and no minutes`() {
        assertEquals("LCL+0", zoneString(SimpleTimeZone(0, "t")))
        assertEquals("LCL-8", zoneString(SimpleTimeZone(8 * 3_600_000, "t")))
        assertEquals("LCL+3", zoneString(SimpleTimeZone(-3 * 3_600_000, "t")))
        assertEquals("LCL-14", zoneString(SimpleTimeZone(14 * 3_600_000, "t")))
        assertEquals("LCL+12", zoneString(SimpleTimeZone(-12 * 3_600_000, "t")))
        assertEquals("LCL-1", zoneString(SimpleTimeZone(3_600_000, "t")))
        assertEquals("LCL+1", zoneString(SimpleTimeZone(-3_600_000, "t")))
    }

    @Test
    fun `T2 offsets with minutes print them with two digits and hours without padding`() {
        assertEquals("LCL-5:30", zoneString(SimpleTimeZone(5 * 3_600_000 + 30 * 60_000, "t")))
        assertEquals("LCL-5:45", zoneString(SimpleTimeZone(5 * 3_600_000 + 45 * 60_000, "t")))
        assertEquals("LCL+3:30", zoneString(SimpleTimeZone(-(3 * 3_600_000 + 30 * 60_000), "t")))
        assertEquals("LCL+9:30", zoneString(SimpleTimeZone(-(9 * 3_600_000 + 30 * 60_000), "t")))
        assertEquals("LCL-12:45", zoneString(SimpleTimeZone(12 * 3_600_000 + 45 * 60_000, "t")))
        assertEquals("LCL-10:05", zoneString(SimpleTimeZone(10 * 3_600_000 + 5 * 60_000, "t")))
        assertEquals("LCL+0:30", zoneString(SimpleTimeZone(-30 * 60_000, "t")))
    }

    @Test
    fun `T3 seconds and milliseconds of the offset are dropped`() {
        assertEquals("LCL-5:30", zoneString(SimpleTimeZone(5 * 3_600_000 + 30 * 60_000 + 59_999, "t")))
        assertEquals("LCL+5:30", zoneString(SimpleTimeZone(-(5 * 3_600_000 + 30 * 60_000 + 59_999), "t")))
        assertEquals("LCL+0", zoneString(SimpleTimeZone(59_999, "t")))
        assertEquals("LCL+0", zoneString(SimpleTimeZone(-59_999, "t")))
        assertEquals("LCL-1", zoneString(SimpleTimeZone(3_600_000 + 999, "t")))
    }

    @Test
    fun `T4 the sign follows the whole offset, also between zero and one hour either way`() {
        assertEquals("LCL-0:30", zoneString(SimpleTimeZone(30 * 60_000, "t")))
        assertEquals("LCL-0:01", zoneString(SimpleTimeZone(60_000, "t")))
        assertEquals("LCL-0:59", zoneString(SimpleTimeZone(59 * 60_000 + 59_999, "t")))
        assertEquals("LCL+0:30", zoneString(SimpleTimeZone(-30 * 60_000, "t")))
        assertEquals("LCL+0:01", zoneString(SimpleTimeZone(-60_000, "t")))
    }

    @Test
    fun `T5 the offset in force now is used, not the zone's standard offset`() {
        val summer = object : TimeZone() {
            override fun getOffset(era: Int, year: Int, month: Int, day: Int, dayOfWeek: Int, milliseconds: Int) = 3_600_000
            override fun getOffset(date: Long): Int = 3_600_000
            override fun setRawOffset(offsetMillis: Int) = Unit
            override fun getRawOffset(): Int = 0
            override fun useDaylightTime(): Boolean = true
            override fun inDaylightTime(date: Date): Boolean = true
        }
        assertEquals("LCL-1", zoneString(summer))
    }

    @Test
    fun `T6 named zones, including half-hour and southern summer-time zones`() {
        // zone id to (string in standard time, string in summer time)
        val zones = mapOf(
            "UTC" to ("LCL+0" to "LCL+0"),
            "Asia/Shanghai" to ("LCL-8" to "LCL-8"),
            "Asia/Kolkata" to ("LCL-5:30" to "LCL-5:30"),
            "Asia/Kathmandu" to ("LCL-5:45" to "LCL-5:45"),
            "America/Sao_Paulo" to ("LCL+3" to "LCL+3"),
            "Pacific/Marquesas" to ("LCL+9:30" to "LCL+9:30"),
            "Pacific/Kiritimati" to ("LCL-14" to "LCL-14"),
            "Pacific/Pago_Pago" to ("LCL+11" to "LCL+11"),
            "Europe/London" to ("LCL+0" to "LCL-1"),
            "America/New_York" to ("LCL+5" to "LCL+4"),
            "America/St_Johns" to ("LCL+3:30" to "LCL+2:30"),
            "America/Santiago" to ("LCL+4" to "LCL+3"),
            "Australia/Sydney" to ("LCL-10" to "LCL-11"),
            "Australia/Adelaide" to ("LCL-9:30" to "LCL-10:30"),
            "Australia/Lord_Howe" to ("LCL-10:30" to "LCL-11"),
            "Pacific/Auckland" to ("LCL-12" to "LCL-13"),
            "Pacific/Chatham" to ("LCL-12:45" to "LCL-13:45"),
        )
        for ((id, strings) in zones) {
            val zone = TimeZone.getTimeZone(id)
            assertEquals(id, zone.id)
            val summer = zone.inDaylightTime(Date())
            assertEquals(id, if (summer) strings.second else strings.first, zoneString(zone))
        }
    }

    @Test
    fun `T7 the default zone is read on every call`() {
        assertEquals("LCL-2", zoneString(SimpleTimeZone(2 * 3_600_000, "t")))
        TimeZone.setDefault(SimpleTimeZone(-7 * 3_600_000, "t"))
        assertEquals("LCL+7", SandboxKernel.posixTz())
        assertFalse(SandboxKernel.customEnvironment.containsKey("TZ"))
    }

    @Test
    fun `T8 updateTimezone stores the string under TZ, returns it and touches nothing else`() {
        SandboxKernel.customEnvironment["KEEP"] = "1"
        SandboxKernel.customEnvironment["TZ"] = "stale"
        TimeZone.setDefault(SimpleTimeZone(9 * 3_600_000, "t"))
        assertEquals("LCL-9", SandboxKernel.updateTimezone())
        assertEquals(mapOf("KEEP" to "1", "TZ" to "LCL-9"), SandboxKernel.customEnvironment.toMap())
        TimeZone.setDefault(SimpleTimeZone(-(2 * 3_600_000 + 30 * 60_000), "t"))
        assertEquals("LCL-9", SandboxKernel.customEnvironment["TZ"])
        assertEquals("LCL+2:30", SandboxKernel.updateTimezone())
        assertEquals("LCL+2:30", SandboxKernel.customEnvironment["TZ"])
        assertFalse(SandboxKernel.isBooted)
    }

    @Test
    fun `T10 the minutes are ASCII digits whatever the default locale`() {
        val halfPastFive = SimpleTimeZone(5 * 3_600_000 + 30 * 60_000, "t")
        for (tag in listOf("ar-EG", "fa-IR", "hi-IN-u-nu-deva", "bn-BD", "my-MM", "en-US")) {
            Locale.setDefault(Locale.forLanguageTag(tag))
            assertEquals(tag, "LCL-5:30", zoneString(halfPastFive))
            assertEquals(tag, "LCL+10:05", zoneString(SimpleTimeZone(-(10 * 3_600_000 + 5 * 60_000), "t")))
            assertEquals(tag, "LCL-8", zoneString(SimpleTimeZone(8 * 3_600_000, "t")))
            assertTrue(tag, SandboxKernel.updateTimezone().all { it.code < 128 })
        }
    }

    // ── X: proxy environment ───────────────────────────────────────────────

    private val proxyNames = setOf("http_proxy", "https_proxy", "HTTP_PROXY", "HTTPS_PROXY", "no_proxy", "NO_PROXY")
    private val noProxy = proxyNames.associateWith { "" }
    private fun proxied(address: String) = mapOf(
        "http_proxy" to address, "https_proxy" to address, "HTTP_PROXY" to address, "HTTPS_PROXY" to address,
        "no_proxy" to "localhost,127.0.0.1,::1", "NO_PROXY" to "localhost,127.0.0.1,::1",
    )
    private fun withProxy(host: String?, port: Int) {
        context.service = { name ->
            assertEquals(Context.CONNECTIVITY_SERVICE, name)
            TestConnectivityManager { TestProxyInfo(host, port) }
        }
    }

    @Test
    fun `X1 with no connectivity service all six names are present and empty`() {
        assertEquals(noProxy, SandboxKernel.systemProxyEnv(context).toMap())
        assertEquals(proxyNames, SandboxKernel.systemProxyEnv(context).keys)
    }

    @Test
    fun `X2 with no default proxy all six names are empty`() {
        context.service = { TestConnectivityManager { null } }
        assertEquals(noProxy, SandboxKernel.systemProxyEnv(context).toMap())
    }

    @Test
    fun `X3 a proxy gives an http address in four names and the local bypass list in two`() {
        withProxy("proxy.example.com", 8080)
        assertEquals(proxied("http://proxy.example.com:8080"), SandboxKernel.systemProxyEnv(context).toMap())
        withProxy("10.0.0.2", 1)
        assertEquals(proxied("http://10.0.0.2:1"), SandboxKernel.systemProxyEnv(context).toMap())
        withProxy("  spaced.example  ", 65535)
        assertEquals(proxied("http://  spaced.example  :65535"), SandboxKernel.systemProxyEnv(context).toMap())
    }

    @Test
    fun `X4 a blank or missing host, or a port not above zero, counts as no proxy`() {
        for ((host, port) in listOf("" to 8080, "   " to 8080, "\t" to 8080, null to 8080, "h" to 0, "h" to -1)) {
            withProxy(host, port)
            assertEquals("$host:$port", noProxy, SandboxKernel.systemProxyEnv(context).toMap())
        }
    }

    @Test
    fun `X5 a failing or foreign connectivity service counts as no proxy`() {
        context.service = { throw SecurityException("denied") }
        assertEquals(noProxy, SandboxKernel.systemProxyEnv(context).toMap())
        context.service = { TestConnectivityManager { throw IllegalStateException("gone") } }
        assertEquals(noProxy, SandboxKernel.systemProxyEnv(context).toMap())
        context.service = { "not a connectivity manager" }
        assertEquals(noProxy, SandboxKernel.systemProxyEnv(context).toMap())
    }

    @Test
    fun `X5 an Error from the connectivity service also counts as no proxy`() {
        context.service = { throw NoSuchMethodError("missing on this system") }
        assertEquals(noProxy, SandboxKernel.systemProxyEnv(context).toMap())
        context.service = { TestConnectivityManager { throw StackOverflowError() } }
        assertEquals(noProxy, SandboxKernel.systemProxyEnv(context).toMap())
        assertEquals(noProxy, SandboxKernel.updateProxy(context).toMap())
    }

    @Test
    fun `X6 an IPv6 literal host is put in brackets, once`() {
        withProxy("fe80::1", 3128)
        assertEquals(proxied("http://[fe80::1]:3128"), SandboxKernel.systemProxyEnv(context).toMap())
        withProxy("::1", 8080)
        assertEquals("http://[::1]:8080", SandboxKernel.systemProxyEnv(context)["HTTPS_PROXY"])
        withProxy("[2001:db8::7]", 80)
        assertEquals("http://[2001:db8::7]:80", SandboxKernel.systemProxyEnv(context)["http_proxy"])
        // Names and IPv4 addresses are left as they are.
        withProxy("proxy.example.com", 80)
        assertEquals("http://proxy.example.com:80", SandboxKernel.systemProxyEnv(context)["http_proxy"])
    }

    @Test
    fun `X11 the proxy's own exclusion list follows the local bypass list in both names`() {
        fun bypass(vararg exclusions: String): String {
            context.service = { TestConnectivityManager { TestProxyInfo("proxy.example.com", 8080, arrayOf(*exclusions)) } }
            val values = SandboxKernel.systemProxyEnv(context)
            assertEquals(values["no_proxy"], values["NO_PROXY"])
            assertEquals("http://proxy.example.com:8080", values["http_proxy"])
            return values.getValue("no_proxy")
        }
        assertEquals("localhost,127.0.0.1,::1", bypass())
        assertEquals("localhost,127.0.0.1,::1,intranet.example,10.0.0.5", bypass("intranet.example", "10.0.0.5"))
        // The system writes a wildcard as `*.name`; the environment form is a leading dot.
        assertEquals("localhost,127.0.0.1,::1,.corp.example", bypass("*.corp.example"))
        // Blank entries, spaces around an entry and repeats are dropped.
        assertEquals("localhost,127.0.0.1,::1,a.example", bypass(" a.example ", "", "  ", "localhost", "a.example"))
        // A missing list is an empty one.
        context.service = { TestConnectivityManager { TestProxyInfo("proxy.example.com", 8080, null) } }
        assertEquals("localhost,127.0.0.1,::1", SandboxKernel.systemProxyEnv(context)["no_proxy"])
        // No proxy: no bypass list either, whatever the exclusions say.
        context.service = { TestConnectivityManager { TestProxyInfo("", 8080, arrayOf("a.example")) } }
        assertEquals(noProxy, SandboxKernel.systemProxyEnv(context).toMap())
    }

    @Test
    fun `X12 an IPv6 zone id is escaped inside the brackets`() {
        withProxy("fe80::1%wlan0", 3128)
        assertEquals("http://[fe80::1%25wlan0]:3128", SandboxKernel.systemProxyEnv(context)["http_proxy"])
        withProxy("[fe80::1%eth0]", 80)
        assertEquals("http://[fe80::1%25eth0]:80", SandboxKernel.systemProxyEnv(context)["HTTPS_PROXY"])
        // Already escaped: left alone.
        withProxy("fe80::1%25wlan0", 80)
        assertEquals("http://[fe80::1%25wlan0]:80", SandboxKernel.systemProxyEnv(context)["http_proxy"])
        // A percent sign in a name is not a zone id and is not touched.
        withProxy("odd%name.example", 80)
        assertEquals("http://odd%name.example:80", SandboxKernel.systemProxyEnv(context)["http_proxy"])
    }

    @Test
    fun `X13 exclusions are written the way no_proxy readers expect`() {
        fun bypass(vararg exclusions: String): String {
            context.service = { TestConnectivityManager { TestProxyInfo("proxy.example.com", 8080, arrayOf(*exclusions)) } }
            return SandboxKernel.systemProxyEnv(context).getValue("NO_PROXY").removePrefix("localhost,127.0.0.1,::1").removePrefix(",")
        }
        // An IPv6 address loses its brackets, as the local `::1` has none; a repeat of it is dropped.
        assertEquals("2001:db8::5,fe80::1", bypass("[2001:db8::5]", "[::1]", " [fe80::1] "))
        // `*name` and `*.name` both mean "ends with"; the first is written as the bare suffix.
        assertEquals("example.org,.corp.example", bypass("*example.org", "*.corp.example"))
        // A lone star means every host and is passed on as it is.
        assertEquals("*", bypass("*"))
        // Brackets that do not close, or hold nothing, are dropped rather than passed on.
        assertEquals("ok.example", bypass("[::1", "[]", "ok.example"))
    }

    @Test
    fun `X7 systemProxyEnv reads the system on every call and does not change the environment`() {
        withProxy("a.example", 80)
        assertEquals("http://a.example:80", SandboxKernel.systemProxyEnv(context)["HTTPS_PROXY"])
        withProxy("b.example", 81)
        assertEquals("http://b.example:81", SandboxKernel.systemProxyEnv(context)["HTTPS_PROXY"])
        assertTrue(SandboxKernel.customEnvironment.isEmpty())
    }

    @Test
    fun `X8 updateProxy writes the six values into the environment and returns them`() {
        SandboxKernel.customEnvironment["KEEP"] = "1"
        SandboxKernel.customEnvironment["http_proxy"] = "http://stale:1"
        withProxy("proxy.example.com", 3128)
        val written = SandboxKernel.updateProxy(context)
        assertEquals(proxied("http://proxy.example.com:3128"), written.toMap())
        assertEquals(proxied("http://proxy.example.com:3128") + ("KEEP" to "1"), SandboxKernel.customEnvironment.toMap())
    }

    @Test
    fun `X9 when the proxy goes away updateProxy overwrites the six values with empty strings`() {
        withProxy("proxy.example.com", 3128)
        SandboxKernel.updateProxy(context)
        context.service = { null }
        assertEquals(noProxy, SandboxKernel.updateProxy(context).toMap())
        assertEquals(noProxy, SandboxKernel.customEnvironment.toMap())
        assertFalse(SandboxKernel.isBooted)
    }

    // ── H: the home backup on disk ─────────────────────────────────────────

    private fun backupFolder(name: String, archive: Int?, complete: Boolean): File {
        val made = File(context.filesDir, "runtime-backups/$name").apply { mkdirs() }
        if (archive != null) File(made, "root.tar").writeBytes(ByteArray(archive))
        if (complete) File(made, "complete").writeText("")
        return made
    }

    @Test
    fun `H2 only a backup that was finished is offered`() {
        assertNull(SandboxKernel.homeBackup(context))
        // What a reset that died part way leaves: an archive, perhaps whole, without the mark written last.
        backupFolder("unfinished", archive = 4096, complete = false)
        backupFolder("marked-but-empty", archive = 0, complete = true)
        backupFolder("marked-without-archive", archive = null, complete = true)
        File(context.filesDir, "runtime-backups/stray-file").writeText("x")
        assertNull(SandboxKernel.homeBackup(context))
        val finished = backupFolder("finished", archive = 4096, complete = true)
        assertEquals(finished, SandboxKernel.homeBackup(context))
        // Looking changes nothing on disk.
        assertEquals(5, File(context.filesDir, "runtime-backups").list()!!.size)
    }

    @Test
    fun `H3 of several finished backups the newest is the one offered`() {
        val older = backupFolder("a-older", archive = 10, complete = true)
        val newer = backupFolder("b-newer", archive = 10, complete = true)
        assertTrue(File(older, "complete").setLastModified(1_000_000))
        assertTrue(File(newer, "complete").setLastModified(2_000_000))
        assertEquals(newer, SandboxKernel.homeBackup(context))
        assertTrue(File(older, "complete").setLastModified(3_000_000))
        assertEquals(older, SandboxKernel.homeBackup(context))
    }

    @Test
    fun `H4 backups no reset finished are deleted, finished ones and everything else are left`() {
        val finished = backupFolder("finished", archive = 4096, complete = true)
        // A process that died during a reset leaves these: a whole archive is still not a backup.
        backupFolder("died-after-archive", archive = 4096, complete = false)
        backupFolder("died-during-archive", archive = 12, complete = false)
        backupFolder("empty", archive = null, complete = false)
        File(context.filesDir, "senko-global/shared").mkdirs()
        SandboxKernel.removeUnfinishedBackups(context)
        assertEquals(listOf("finished"), File(context.filesDir, "runtime-backups").list()!!.toList())
        assertTrue(File(finished, "root.tar").isFile)
        assertEquals(finished, SandboxKernel.homeBackup(context))
        assertTrue(File(context.filesDir, "senko-global/shared").isDirectory)
        // With nothing finished the folder itself goes; with no folder at all nothing happens.
        finished.deleteRecursively()
        backupFolder("another", archive = 1, complete = false)
        SandboxKernel.removeUnfinishedBackups(context)
        assertFalse(File(context.filesDir, "runtime-backups").exists())
        SandboxKernel.removeUnfinishedBackups(context)
    }

    // ── Unbooted state ─────────────────────────────────────────────────────

    @Test
    fun `B1 before any boot the kernel is not booted and has no runtime`() {
        assertFalse(SandboxKernel.isBooted)
        val failure = runCatching { SandboxKernel.runtime }.exceptionOrNull()
        assertTrue(failure is UninitializedPropertyAccessException)
    }
}
