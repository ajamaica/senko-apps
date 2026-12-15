package com.usesenko.app.ui.sandbox

import android.content.Context
import android.content.ContextWrapper
import androidx.lifecycle.ViewModelStore
import androidx.lifecycle.viewModelScope
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.sandbox.RootfsManager
import com.usesenko.app.sandbox.RustRuntimeKernel
import com.usesenko.app.sandbox.RustOffloadScope
import com.usesenko.app.sandbox.OneShotProcess
import com.usesenko.app.sandbox.SandboxKernel
import kotlinx.coroutines.Job
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.After
import org.junit.Rule
import org.junit.rules.TestName
import org.junit.Before
import org.junit.Test
import java.io.File
import java.nio.file.Files
import java.util.Calendar
import java.util.Locale
import java.util.TimeZone
import java.util.UUID

/** Public observations only: original implementation bodies are not inspected. */
class FileBrowserContractTest {
    private val instrumentation get() = InstrumentationRegistry.getInstrumentation()
    private val arguments get() = InstrumentationRegistry.getArguments()
    private fun main(action: () -> Unit) = instrumentation.runOnMainSync(action)

    @get:Rule val testName = TestName()
    private val observedNames = linkedSetOf<String>()

    @After fun writeInventory() {
        val runId = arguments.getString("fileBrowserRunId") ?: return
        require(runId.matches(Regex("[a-f0-9-]{36}")))
        val record = JSONObject().put("test", "${javaClass.name}#${testName.methodName}")
            .put("names", JSONArray(observedNames.toList()))
        File(instrumentation.targetContext.filesDir, "file-browser-inventory-$runId.jsonl")
            .appendText(record.toString() + "\n")
    }

    @Before fun isolatedPackage() {
        val isolated = instrumentation.targetContext.packageName == "com.usesenko.app.filebrowserchecks"
        if (arguments.getString("fileBrowserIsolated") == "true") assertTrue(isolated)
        else org.junit.Assume.assumeTrue(isolated)
        val marker = try { Class.forName("com.usesenko.app.ui.sandbox.FileBrowserOriginalBuild", false, javaClass.classLoader) }
            catch (_: ClassNotFoundException) { null }
        assertEquals(arguments.getString("fileBrowserOriginal") == "true", marker != null)
        marker?.let { assertEquals("6f82b6b3f67b858e75ed5f7d9d2bad932cc2212667e293da0a358f3a2a455ad2", it.getField("SHA").get(null)) }
    }

    private fun observe(name: String, value: JSONObject) {
        check(observedNames.add(name)) { "Duplicate native observation: $name" }
        val prefix = "${arguments.getString("fileBrowserRunId")}|$name|"
        val bytes = value.toString().toByteArray(Charsets.UTF_8)
        if (bytes.size <= 2_500) android.util.Log.i("SenkoFileBrowserCheck", prefix + value)
        else {
            val chunks = bytes.asList().chunked(1_800)
            chunks.forEachIndexed { index, chunk ->
                android.util.Log.i("SenkoFileBrowserCheck", prefix + "chunk:$index/${chunks.size}|" +
                    android.util.Base64.encodeToString(chunk.toByteArray(), android.util.Base64.NO_WRAP))
            }
        }
        if (arguments.getString("fileBrowserRecord") == "true") return
        val expected = instrumentation.context.assets.open("file-browser.json").bufferedReader().use {
            JSONObject(it.readText()).getJSONObject(name)
        }
        assertEquals(name, expected.toString(), value.toString())
    }

    private fun item(value: FileItem): JSONObject = JSONObject().put("name", value.name)
        .put("directory", value.isDirectory).put("symlink", value.isSymlink).put("size", value.size)
        .put("icon", value.iconRes).put("formattedSize", value.formattedSize)
        .put("previewable", value.isPreviewable).put("text", value.isTextFile)
        .put("image", value.isImageFile).put("markdown", value.isMarkdownFile).put("html", value.isHtmlFile)
        .put("audio", value.isAudioFile).put("video", value.isVideoFile).put("pdf", value.isPdfFile)
        .put("csv", value.isCsvFile).put("json", value.isJsonFile).put("apk", value.isApkFile)
        .put("archive", value.isArchiveFile).put("office", value.isOfficeFile)

    private fun locale(action: () -> Unit) {
        val prior = Locale.getDefault()
        val display = Locale.getDefault(Locale.Category.DISPLAY)
        val format = Locale.getDefault(Locale.Category.FORMAT)
        val zone = TimeZone.getDefault()
        try { Locale.setDefault(Locale.US); TimeZone.setDefault(TimeZone.getTimeZone("UTC")); action() }
        finally {
            Locale.setDefault(prior); Locale.setDefault(Locale.Category.DISPLAY, display)
            Locale.setDefault(Locale.Category.FORMAT, format); TimeZone.setDefault(zone)
        }
    }

    @Test fun fileKinds() = locale {
        val names = listOf("plain", ".hidden", ".env", "Dockerfile", "Makefile", "README", "LICENSE", "UPPER.TXT",
            "a.txt", "a.md", "a.markdown", "a.mdx", "a.html", "a.htm", "a.xhtml", "a.css", "a.scss",
            "a.js", "a.jsx", "a.ts", "a.tsx", "a.json", "a.jsonl", "a.ndjson", "a.yaml", "a.yml", "a.toml", "a.xml",
            "a.csv", "a.tsv", "a.py", "a.rb", "a.go", "a.rs", "a.c", "a.cpp", "a.h", "a.java", "a.kt", "a.swift",
            "a.sh", "a.bash", "a.zsh", "a.sql", "a.log", "a.ini", "a.conf", "a.cfg", "a.rtf", "a.tex",
            "a.png", "a.jpg", "a.jpeg", "a.gif", "a.webp", "a.bmp", "a.svg", "a.ico", "a.heic", "a.avif", "a.tiff",
            "a.mp3", "a.wav", "a.m4a", "a.aac", "a.ogg", "a.flac", "a.opus", "a.mid", "a.mp4", "a.mov", "a.mkv",
            "a.webm", "a.avi", "a.m4v", "a.pdf", "a.apk", "a.APK", "a.apks", "a.xapk", "a.aab", "a.zip",
            "a.tar", "a.gz", "a.tgz", "a.tar.gz", "a.bz2", "a.xz", "a.7z", "a.rar", "a.doc", "a.docx", "a.xls",
            "a.xlsx", "a.ppt", "a.pptx", "a.odt", "a.ods", "a.odp", "a.pages", "a.numbers", "a.key", "a.bin", "a.")
        for ((index, name) in names.withIndex()) {
            observe("kind-$index", item(FileItem(File(name), name, false, false, 1_234)))
        }
        for (directory in listOf(false, true)) for (symlink in listOf(false, true)) {
            observe("attributes-$directory-$symlink", item(FileItem(File("archive.zip"), "archive.zip", directory, symlink, 8_192)))
        }
        for (size in listOf(-1L, 0L, 1L, 999L, 1_000L, 1_023L, 1_024L, 1_500L, 999_999L, 1_000_000L,
            1_048_576L, 1_073_741_824L, Long.MAX_VALUE)) {
            observe("size-$size", item(FileItem(File("size"), "size", false, false, size)))
        }
    }

    @Test fun dateFormatting() = locale {
        observe("public-date-formatter", JSONObject().put("pattern", FileBrowserViewModel.dateFormatter.toPattern())
            .put("lenient", FileBrowserViewModel.dateFormatter.isLenient).put("zone", FileBrowserViewModel.dateFormatter.timeZone.id))
        for (hour in listOf(1, 13)) {
            val calendar = Calendar.getInstance().apply {
                set(Calendar.HOUR_OF_DAY, hour); set(Calendar.MINUTE, 2); set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
            }
            observe("date-hour-$hour", JSONObject().put("value", FileItem(File("date"), "date", false, false, 0,
                calendar.timeInMillis).formattedDate("Yesterday fixture")))
        }
        for (timestamp in listOf(-1L, 0L, 1L, 1_577_934_245_000L, 1_704_164_645_000L)) {
            val value = FileItem(File("date.txt"), "date.txt", false, false, 0, timestamp)
            observe("date-$timestamp", JSONObject().put("item", value.formattedDate("Yesterday fixture"))
                .put("model", FileBrowserViewModel.formatDate(timestamp)))
        }
        for (daysAgo in 0..1) {
            val calendar = Calendar.getInstance().apply {
                add(Calendar.DAY_OF_YEAR, -daysAgo); set(Calendar.HOUR_OF_DAY, 11); set(Calendar.MINUTE, 22)
                set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
            }
            val value = FileItem(File("date.txt"), "date.txt", false, false, 0, calendar.timeInMillis)
            observe("relative-date-$daysAgo", JSONObject().put("item", value.formattedDate("Yesterday fixture")))
        }
    }

    private data class Fixture(val root: File, val context: Context,
        val preferences: MutableMap<String, android.content.SharedPreferences>)
    private fun fixture(action: (Fixture) -> Unit) {
        val base = instrumentation.targetContext
        val identity = "file-browser-${UUID.randomUUID()}"
        val root = File(base.cacheDir, identity).apply { mkdirs() }
        val names = java.util.concurrent.CopyOnWriteArraySet<String>()
        val preferences = java.util.concurrent.ConcurrentHashMap<String, android.content.SharedPreferences>()
        val context = object : ContextWrapper(base) {
            override fun getApplicationContext(): Context = this
            override fun getFilesDir() = File(root, "private-files").apply { mkdirs() }
            override fun getCacheDir() = File(root, "private-cache").apply { mkdirs() }
            override fun getSharedPreferences(name: String, mode: Int) =
                super.getSharedPreferences("$identity-$name", mode).also { names += "$identity-$name"; preferences[name] = it }
        }
        try { action(Fixture(root, context, preferences)) }
        finally { names.forEach(base::deleteSharedPreferences); root.deleteRecursively() }
    }

    private fun settle(vm: FileBrowserViewModel) {
        runBlocking { withTimeout(10_000) {
            repeat(20) {
                var children = emptyList<Job>()
                main { children = vm.viewModelScope.coroutineContext[Job]!!.children.toList() }
                if (children.isEmpty()) return@withTimeout
                children.forEach { it.join() }
            }
            error("File-browser operations did not settle")
        } }
        instrumentation.waitForIdleSync()
    }

    private fun model(root: File, context: Context?, initial: File? = null, label: String = "Files", prefix: String? = null,
        linux: String? = null, session: String? = null,
        action: (FileBrowserViewModel) -> Unit) {
        val owner = ViewModelStore()
        lateinit var vm: FileBrowserViewModel
        main { vm = FileBrowserViewModel(root, initial, label, linuxRootPath = linux, sessionId = session,
            appContext = context, displayLinuxPrefix = prefix); owner.put("fixture", vm) }
        try { settle(vm); action(vm) }
        finally {
            val job = vm.viewModelScope.coroutineContext[Job]
            main { owner.clear() }
            runBlocking { withTimeout(10_000) { job?.join() } }
        }
    }

    private fun snapshot(vm: FileBrowserViewModel, root: File): JSONObject {
        lateinit var result: JSONObject
        main {
            val s = vm.uiState.value
            fun path(value: String?) = value?.replace(root.path, "<root>") ?: JSONObject.NULL
            result = JSONObject().put("items", JSONArray(s.items.map { item(it).put("modified", if (it.modifiedMs in 1_600_000_000_000L..1_600_000_050_000L) it.modifiedMs else if (it.modifiedMs == 0L) 0 else "runtime")
                .put("path", path(it.file.path)).put("guest", path(it.guestPath)) }))
                .put("components", JSONArray(s.pathComponents)).put("loading", s.isLoading).put("transferring", s.isTransferring)
                .put("pending", JSONArray(s.pendingTransfer.map { it.name })).put("move", s.pendingMove)
                .put("empty", s.isEmpty).put("back", s.canGoBack).put("path", path(s.currentPath))
                .put("linux", path(s.currentLinuxPath)).put("error", path(s.errorMessage))
                .put("sort", s.sortKey.name).put("ascending", s.sortAscending).put("foldersFirst", s.foldersFirst).put("hidden", s.showHidden)
        }
        return result
    }

    private fun seed(root: File) {
        File(root, "Alpha").mkdirs(); File(root, "beta").mkdirs()
        for ((index, name) in listOf("z.txt", "A.md", "b.txt", ".hidden.txt", "é.json", "space name.txt").withIndex()) {
            File(root, name).apply { writeText("x".repeat(index + 1)); setLastModified(1_600_000_000_000L + index * 10_000L) }
        }
        File(root, "Alpha/child.txt").apply { writeText("child"); setLastModified(1_600_000_000_000L) }
        listOf("Alpha", "beta").forEach { File(root, it).setLastModified(1_600_000_000_000L) }
    }

    @Test fun fileSystemMetadata() = locale { fixture { (root, _) ->
        val text = File(root, "file.txt").apply { writeText("hello"); setLastModified(1_600_000_000_000L) }
        val dir = File(root, "folder").apply { mkdirs(); setLastModified(1_600_000_000_000L) }
        Files.createSymbolicLink(File(root, "file-link").toPath(), text.toPath())
        Files.createSymbolicLink(File(root, "directory-link").toPath(), dir.toPath())
        Files.createSymbolicLink(File(root, "broken-link").toPath(), File(root, "absent").toPath())
        for (name in listOf("file.txt", "folder", "file-link", "directory-link", "broken-link", "absent")) {
            val value = FileItem.from(File(root, name))
            observe("from-$name", JSONObject().put("item", value?.let(::item) ?: JSONObject.NULL))
        }
    } }

    @Test fun sortingAndVisibility() = locale { fixture { (root, context) ->
        seed(root)
        model(root, context) { vm ->
            observe("listing-initial", snapshot(vm, root))
            for (key in FileSortKey.entries) for (ascending in listOf(true, false)) for (foldersFirst in listOf(true, false)) {
                main { vm.setSort(key, ascending, foldersFirst) }; settle(vm)
                observe("sort-$key-$ascending-$foldersFirst", snapshot(vm, root))
            }
            main { vm.setShowHidden(true) }; settle(vm)
            observe("show-hidden", snapshot(vm, root))
            main { vm.setSort() }; settle(vm)
            observe("sort-default-arguments", snapshot(vm, root))
        }
        model(root, context) { vm -> observe("restored-preferences", snapshot(vm, root)); main { vm.setShowHidden(false) }; settle(vm) }
        model(root, context) { vm -> observe("restored-hidden-false", snapshot(vm, root)) }
    } }

    @Test fun navigationAndPreview() = locale { fixture { (container, context) ->
        val root = File(container, "browser").apply { mkdirs() }
        val outside = File(container, "outside").apply { mkdirs() }
        seed(root)
        model(root, context, prefix = "/var/senko") { vm ->
            observe("prefix-root", snapshot(vm, container))
            main { vm.navigateTo(vm.uiState.value.items.first { it.name == "Alpha" }) }; settle(vm)
            observe("entered-directory", snapshot(vm, container))
            val child = vm.uiState.value.items.single()
            main { vm.navigateTo(child) }; settle(vm)
            observe("navigate-file", snapshot(vm, container))
            var preview: FileItem? = null
            main { vm.preview(child) { preview = it } }; settle(vm)
            observe("host-preview", JSONObject().put("item", preview?.let(::item) ?: JSONObject.NULL)
                .put("sameFile", preview?.file == child.file))
            var back = false
            main { back = vm.goBack() }; settle(vm)
            observe("back-to-root", snapshot(vm, container).put("returned", back))
            main { back = vm.goBack() }; settle(vm)
            observe("back-at-root", snapshot(vm, container).put("returned", back))
            main { vm.navigateToPathComponent(-1) }; settle(vm)
            observe("negative-component", snapshot(vm, container))
            main { vm.navigateToPathComponent(100) }; settle(vm)
            observe("excess-component", snapshot(vm, container))
        }
        for ((index, initial) in listOf(File(root, "Alpha"), File(root, "A.md"), File(root, "missing"), outside).withIndex()) {
            model(root, context, initial, "Custom root") { vm -> observe("initial-path-$index", snapshot(vm, container)) }
        }
    } }

    @Test fun hostTransfersAndDelete() = locale { fixture { (root, context) ->
        seed(root)
        model(root, context) { vm ->
            val source = vm.uiState.value.items.first { it.name == "z.txt" }
            main { vm.prepareTransfer(listOf(source), false) }; settle(vm)
            observe("copy-prepared", snapshot(vm, root))
            main { vm.navigateTo(vm.uiState.value.items.first { it.name == "beta" }) }; settle(vm)
            main { vm.pasteTransfer() }; settle(vm)
            observe("copy-complete", snapshot(vm, root).put("sourceExists", source.file.exists()))
            val copied = vm.uiState.value.items.first { it.name == "z.txt" }
            main { vm.prepareTransfer(listOf(copied), true); vm.cancelTransfer() }; settle(vm)
            observe("move-cancelled", snapshot(vm, root))
            main { vm.prepareTransfer(listOf(copied), true); vm.goBack() }; settle(vm)
            main { vm.pasteTransfer() }; settle(vm)
            observe("move-conflict", snapshot(vm, root).put("sourceExists", copied.file.exists()))
            main { vm.dismissError(); vm.navigateTo(vm.uiState.value.items.first { it.name == "Alpha" }) }; settle(vm)
            main { vm.pasteTransfer() }; settle(vm)
            observe("move-complete", snapshot(vm, root).put("sourceExists", copied.file.exists()))
            main { vm.goBack() }; settle(vm)
            main { vm.deleteItem(vm.uiState.value.items.first { it.name == "Alpha" }) }; settle(vm)
            observe("delete-folder", snapshot(vm, root))
            main { vm.deleteItem(FileItem(File(root, "absent"), "absent", false, false, 0)) }; settle(vm)
            observe("delete-missing", snapshot(vm, root))
            main { vm.dismissError(); vm.cancelTransfer() }; settle(vm)
            observe("error-dismissed", snapshot(vm, root))
            main { vm.pasteTransfer() }; settle(vm)
            observe("empty-transfer", snapshot(vm, root))
        }
    } }

    @Test fun emptyAndMissingRoots() = locale { fixture { (root, context) ->
        for (name in listOf("empty", "missing", "file")) {
            val target = File(root, name)
            if (name == "empty") target.mkdirs()
            if (name == "file") target.writeText("content")
            model(target, context) { vm -> observe("root-$name", snapshot(vm, root)) }
        }
    } }

    @Test fun transferFailureState() = locale { fixture { (root, context) ->
        seed(root)
        model(root, context) { vm ->
            val folder = vm.uiState.value.items.first { it.name == "Alpha" }
            val text = vm.uiState.value.items.first { it.name == "z.txt" }
            val missing = FileItem(File(root, "absent.txt"), "absent.txt", false, false, 0)
            main { vm.prepareTransfer(listOf(text, missing, folder), false) }; settle(vm)
            observe("multi-prepared", snapshot(vm, root))
            main { vm.navigateTo(vm.uiState.value.items.first { it.name == "beta" }) }; settle(vm)
            main { vm.pasteTransfer() }; settle(vm)
            observe("multi-partial-failure", snapshot(vm, root).put("copiedFolderContents",
                File(root, "beta/Alpha/child.txt").takeIf { it.exists() }?.readText() ?: JSONObject.NULL))
            main { vm.dismissError(); vm.cancelTransfer(); vm.goBack() }; settle(vm)
            main { vm.prepareTransfer(listOf(folder), false); vm.navigateTo(folder) }; settle(vm)
            main { vm.pasteTransfer() }; settle(vm)
            observe("copy-into-self", snapshot(vm, root))
            main { vm.dismissError(); vm.prepareTransfer(emptyList(), false); vm.pasteTransfer() }; settle(vm)
            observe("empty-selection-transfer", snapshot(vm, root))
        }
    } }

    private fun guest(fixture: Fixture, action: (RustRuntimeKernel, (String) -> String) -> Unit) {
        val (root, context) = fixture
        val seed = File(root, "guest-seed")
        val kernel = RustRuntimeKernel(context, File(root, "guest-store"), seed)
        val fields = listOf("runtime", "isBooted", "applicationContext").map {
            SandboxKernel::class.java.getDeclaredField(it).apply { isAccessible = true }
        }
        val previous = fields.map { it.get(null) }
        check(previous[1] == false) { "Guest fixture requires an unbooted isolated app" }
        val mounts = SandboxKernel.bindMounts.toMap()
        val environment = SandboxKernel.customEnvironment.toMap()
        try {
            runBlocking {
                RootfsManager.getInstance(context).extractFreshRuntime(seed)
                kernel.boot()
            }
            fields[0].set(null, kernel); fields[1].setBoolean(null, true); fields[2].set(null, context)
            SandboxKernel.customEnvironment.putAll(RustRuntimeKernel.defaultEnvironment())
            fun command(script: String): String {
                val process = kernel.startProcess(listOf("/bin/sh", "-c", script),
                    scope = { RustOffloadScope("file-browser-fixture", "file-browser-run") })
                val result = OneShotProcess.run(process, 120_000, killTree = { process.destroyForcibly() })
                assertEquals(result.output, 0, result.exitCode)
                return result.output.trim()
            }
            action(kernel, ::command)
        } finally {
            try { kernel.quiesce() } finally {
                fields.zip(previous).forEach { (field, value) -> field.set(null, value) }
                SandboxKernel.bindMounts.clear(); SandboxKernel.bindMounts.putAll(mounts)
                SandboxKernel.customEnvironment.clear(); SandboxKernel.customEnvironment.putAll(environment)
            }
        }
    }

    @Test fun guestRuntimeOperations() = locale { fixture { fixture -> guest(fixture) { kernel, command ->
        val (root, context) = fixture
        val placeholder = File(root, "host-placeholder").apply { mkdirs() }
        val oddName = "quote' ; $" + "value.txt"
        kernel.withFiles(writing = true) { files ->
            files.mkdir("/root/browser/Alpha"); files.mkdir("/root/browser/beta")
            for ((name, content) in listOf("file.txt" to "guest content", ".hidden" to "hidden",
                oddName to "quoted", "Alpha/child.txt" to "nested")) {
                files.path("/root/browser/$name", true).apply { writeText(content); setLastModified(1_600_000_000_000L) }
            }
        }
        command("ln -s Alpha /root/browser/directory-link; ln -s file.txt /root/browser/file-link; ln -s absent /root/browser/broken-link")
        model(placeholder, context, linux = "/root/browser") { vm ->
            observe("guest-root", snapshot(vm, root))
            main { vm.setShowHidden(true) }; settle(vm)
            observe("guest-hidden", snapshot(vm, root))
            val original = vm.uiState.value.items.first { it.name == "file.txt" }
            val cached = SandboxKernel.cachedReadFile(context, null, "/root/browser/file.txt")
            val direct = runCatching { kernel.withFiles { it.path("/root/browser/file.txt").readText() } }
            observe("guest-read-boundary", JSONObject().put("cached", cached?.takeIf { it.isFile }?.readText() ?: JSONObject.NULL)
                .put("direct", direct.getOrNull() ?: JSONObject.NULL).put("error", direct.exceptionOrNull()?.message?.replace(root.path, "<root>") ?: JSONObject.NULL))
            var preview: FileItem? = null
            main { vm.preview(original) { preview = it } }; settle(vm)
            observe("guest-preview", JSONObject().put("item", preview?.let(::item) ?: JSONObject.NULL)
                .put("content", preview?.file?.takeIf { it.isFile }?.readText() ?: JSONObject.NULL)
                .put("sameFile", preview?.file == original.file).put("error", vm.uiState.value.errorMessage ?: JSONObject.NULL))
            main { vm.prepareTransfer(listOf(original), false); vm.navigateTo(vm.uiState.value.items.first { it.name == "beta" }) }; settle(vm)
            main { vm.pasteTransfer() }; settle(vm)
            observe("guest-copy", snapshot(vm, root).put("copied", command("cat /root/browser/beta/file.txt")))
            val copied = vm.uiState.value.items.first { it.name == "file.txt" }
            main { vm.prepareTransfer(listOf(copied), true); vm.goBack() }; settle(vm)
            main { vm.pasteTransfer() }; settle(vm)
            observe("guest-move-conflict", snapshot(vm, root))
            main { vm.dismissError(); vm.navigateTo(vm.uiState.value.items.first { it.name == "Alpha" }) }; settle(vm)
            main { vm.pasteTransfer() }; settle(vm)
            observe("guest-move", snapshot(vm, root).put("sourceExists", command("if test -e /root/browser/beta/file.txt; then echo yes; else echo no; fi")))
            main { vm.goBack() }; settle(vm)
            main { vm.deleteItem(vm.uiState.value.items.first { it.name == oddName }) }; settle(vm)
            observe("guest-delete-quoted", snapshot(vm, root))
            main { vm.deleteItem(vm.uiState.value.items.first { it.name == "directory-link" }) }; settle(vm)
            observe("guest-delete-symlink", snapshot(vm, root).put("targetExists", command("test -d /root/browser/Alpha && echo yes")))
            main { vm.deleteItem(vm.uiState.value.items.first { it.name == "Alpha" }) }; settle(vm)
            observe("guest-delete-folder", snapshot(vm, root))
            val missing = FileItem(File(root, "missing"), "missing", false, false, 0, guestPath = "/root/browser/missing")
            var missingPreview = false
            main { vm.preview(missing) { missingPreview = true } }; settle(vm)
            observe("guest-preview-missing", snapshot(vm, root).put("callback", missingPreview))
            main { vm.dismissError(); vm.deleteItem(missing) }; settle(vm)
            observe("guest-delete-missing", snapshot(vm, root))
        }
        model(placeholder, context, linux = "/root/browser/missing") { vm -> observe("guest-missing-root", snapshot(vm, root)) }
        model(placeholder, context, linux = "/root/browser/file.txt") { vm -> observe("guest-file-root", snapshot(vm, root)) }
        model(placeholder, context, linux = "/root/browser", prefix = "/display/path") { vm ->
            observe("guest-display-prefix", snapshot(vm, root))
        }
        for (session in listOf("first", "second")) {
            val workspace = File(context.filesDir, "senko-sessions/$session/workspace").apply { mkdirs() }
            File(workspace, "$session.txt").apply { writeText(session); setLastModified(1_600_000_000_000L) }
            model(placeholder, context, linux = "/var/senko/workspace", session = session) { vm ->
                observe("guest-session-$session", snapshot(vm, root))
                var preview: FileItem? = null
                main { vm.preview(vm.uiState.value.items.single()) { preview = it } }; settle(vm)
                observe("guest-session-preview-$session", JSONObject().put("content", preview?.file?.takeIf { it.isFile }?.readText() ?: JSONObject.NULL)
                    .put("item", preview?.let(::item) ?: JSONObject.NULL).put("error", vm.uiState.value.errorMessage ?: JSONObject.NULL)
                    .put("path", preview?.file?.path?.replace(root.path, "<root>") ?: JSONObject.NULL)
                    .put("guest", preview?.guestPath ?: JSONObject.NULL)
                    .put("modified", preview?.modifiedMs ?: JSONObject.NULL))
            }
        }
        val shared = File(context.filesDir, "senko-global/shared").apply { mkdirs() }
        File(shared, "shared.txt").apply { writeText("shared"); setLastModified(1_600_000_000_000L) }
        SandboxKernel.addBindMount("/var/senko/shared", shared.path)
        model(placeholder, context, linux = "/var/senko/shared", session = "first") { vm ->
            observe("guest-shared-mount", snapshot(vm, root))
        }
    } } }

    @Test fun preferenceKeysAndAdditionalKinds() = locale { fixture { fixture ->
        val (root, context, preferences) = fixture
        model(root, context) { vm ->
            main { vm.setShowHidden(true) }; settle(vm)
            observe("preference-storage", JSONObject(preferences.mapValues { (_, prefs) -> JSONObject(prefs.all) }))
        }
        for ((index, pair) in listOf("plain" to "renamed.jpg", "file.jpg" to "plain", "fake.txt" to "document.pdf",
            "file.zip" to "different.apk", ".env" to ".env.local").withIndex()) {
            observe("independent-name-$index", item(FileItem(File(root, pair.first), pair.second, false, false, 1, guestPath = "/other/guest.md")))
        }
        for (name in listOf("a.env", ".gitignore", ".bashrc", "a.vue", "a.svelte", "a.lua", "a.php", "a.dart", "a.kts",
            "a.cxx", "a.cc", "a.hpp", "a.cs", "a.ktm", "a.ps1", "a.bat", "a.properties", "a.gradle", "a.lock", "a.jpeg2000",
            "a.tif", "a.aiff", "a.aif", "a.wma", "a.wmv", "a.mpeg", "a.mpg", "a.oga", "a.ogv", "a.ipa", "a.jar", "a.gzip",
            "a.apkm", "a.aar", "a.war", "a.ear", "a.docm", "a.xlsm", "a.pptm", "a.text", "a.rst", "a.r", "a.R",
            "a.pl", "a.ex", "a.exs", "a.hs", "a.m", "a.mm", "a.s", "a.asm", "a.f90", "a.f", "a.coffee", "a.less",
            "a.sass", "a.fish", "a.fasta", "a.ipynb", "a.svgz", "a.cbz", "a.epub", "a.torrent", "a.pem", "a.crt")) {
            observe("additional-kind-$name", item(FileItem(File(root, name), name, false, false, 1)))
        }
        for (tag in listOf("en-US", "tr-TR")) {
            Locale.setDefault(Locale.forLanguageTag(tag))
            for (name in listOf("a.INI", "a.İNI", "a.JSON", "a.GIF")) {
                observe("kind-locale-$tag-$name", item(FileItem(File(root, name), name, false, false, 1)))
            }
        }
    } }

    @Test fun navigationRefreshAndLinks() = locale { fixture { (container, context) ->
        val root = File(container, "browser").apply { mkdirs() }
        seed(root)
        File(root, "Alpha/deep").mkdirs()
        File(root, "Alpha").setLastModified(1_600_000_000_000L)
        model(root, context, initial = File(root, "Alpha")) { vm ->
            var back = true
            main { back = vm.goBack() }; settle(vm)
            observe("initial-floor-back", snapshot(vm, container).put("returned", back))
            main { vm.navigateTo(vm.uiState.value.items.first { it.name == "deep" }) }; settle(vm)
            observe("initial-floor-nested", snapshot(vm, container))
            main { vm.navigateToPathComponent(1) }; settle(vm)
            observe("initial-floor-crumb-one", snapshot(vm, container))
            main { vm.navigateToPathComponent(0) }; settle(vm)
            observe("initial-floor-crumb-root", snapshot(vm, container))
        }
        model(root, null) { vm ->
            File(root, "new.txt").apply { writeText("fresh"); setLastModified(1_600_000_000_000L) }
            main { vm.setSort(FileSortKey.NAME) }; settle(vm)
            observe("sort-with-external-change", snapshot(vm, container))
            main { vm.setShowHidden(true) }; settle(vm)
            observe("hidden-with-external-change", snapshot(vm, container))
            main { vm.setShowHidden(false) }; settle(vm)
            observe("hidden-without-context", snapshot(vm, container))
        }
        Files.createSymbolicLink(File(root, "folder-link").toPath(), File(root, "Alpha").toPath())
        model(root, context) { vm ->
            main { vm.deleteItem(vm.uiState.value.items.first { it.name == "folder-link" }) }; settle(vm)
            observe("host-delete-directory-link", snapshot(vm, container)
                .put("targetExists", File(root, "Alpha/child.txt").exists()))
        }
    } }

    @Test fun recentDateBoundaries() = locale {
        val now = System.currentTimeMillis()
        for (hoursAgo in listOf(-36, 60, 156, 180, 204)) {
            val calendar = Calendar.getInstance().apply { timeInMillis = now - hoursAgo * 3_600_000L }
            val value = FileItem(File("date"), "date", false, false, 0, calendar.timeInMillis).formattedDate("Yesterday fixture")
            val shapes = listOf("EEEE", "EEE", "MMM d, yyyy", "MMM d", "h:mm a").associate {
                java.text.SimpleDateFormat(it, Locale.US).format(calendar.time) to "<$it>"
            }
            observe("date-elapsed-hours-$hoursAgo", JSONObject().put("shape", shapes[value] ?: value))
        }
    }

    @Test fun sortingTiesAndFolderExtensions() = locale { fixture { (root, context) ->
        for (name in listOf("z.txt", "a.zzz")) File(root, name).apply { mkdirs(); setLastModified(1_600_000_000_000L) }
        for (name in listOf("plain", "A.TXT", "a.txt", "İ.ini", "I.ini", "ı.ini", "i.ini")) {
            File(root, name).apply { writeText("x"); setLastModified(1_600_000_000_000L) }
        }
        val inputOrder = root.listFiles()!!.map { it.name }
        val tieGroups = listOf(setOf("A.TXT", "a.txt"), setOf("İ.ini", "I.ini", "ı.ini", "i.ini"))
        for (tag in listOf("en-US", "tr-TR")) {
            Locale.setDefault(Locale.forLanguageTag(tag))
            model(root, context) { vm ->
                for (key in FileSortKey.entries) for (ascending in listOf(true, false)) for (foldersFirst in listOf(true, false)) {
                    main { vm.setSort(key, ascending, foldersFirst) }; settle(vm)
                    val names = vm.uiState.value.items.map { it.name }
                    val groups = mutableListOf<MutableList<String>>()
                    for (name in names) {
                        if (groups.lastOrNull()?.first()?.equals(name, ignoreCase = true) == true) groups.last().add(name)
                        else groups.add(mutableListOf(name))
                    }
                    val tiesPreserved = tieGroups.all { group -> names.filter { it in group } == inputOrder.filter { it in group } }
                    observe("sort-edge-$tag-$key-$ascending-$foldersFirst", JSONObject()
                        .put("names", JSONArray(groups.flatMap { it.sorted() })).put("tiesPreserved", tiesPreserved))
                }
            }
        }
    } }

    @Test fun reviewFileKinds() = locale {
        for (extension in listOf("mdown", "mkd", "dockerfile", "makefile", "db", "sqlite", "sqlite3", "so", "dylib",
            "dll", "a", "lib", "o", "deb", "rpm", "pkg", "dmg", "msi", "exe", "wasm", "bin")) {
            val name = "fixture.$extension"
            observe("review-kind-$extension", item(FileItem(File(name), name, false, false, 1)))
        }
    }

    @Test fun leadingBreadcrumbsClampToInitialFolder() = locale { fixture { (root, context) ->
        val initial = File(root, "var/senko").apply { mkdirs() }
        File(initial, "child").mkdirs()
        File(initial, "child/value.txt").apply { writeText("child"); setLastModified(1_600_000_000_000L) }
        for (index in listOf(-1, 0, 1, 2, 3, 99)) {
            model(root, context, initial, label = "/") { vm ->
                main { vm.navigateTo(vm.uiState.value.items.single()) }; settle(vm)
                main { vm.navigateToPathComponent(index) }; settle(vm)
                observe("leading-crumb-$index", snapshot(vm, root))
            }
        }
    } }

    @Test fun staleGuestListings() = locale { fixture { fixture -> guest(fixture) { kernel, _ ->
        val (root, context) = fixture
        val placeholder = File(root, "race-placeholder").apply { mkdirs() }
        kernel.withFiles(writing = true) { files ->
            files.mkdir("/root/race/child")
            files.path("/root/race/parent.txt", true).apply { writeText("parent"); setLastModified(1_600_000_000_000L) }
            files.path("/root/race/child/child.txt", true).apply { writeText("child"); setLastModified(1_600_000_000_000L) }
        }
        for (fail in listOf(false, true)) {
            val armed = java.util.concurrent.atomic.AtomicBoolean(false)
            val entered = java.util.concurrent.CountDownLatch(1)
            val release = java.util.concurrent.CountDownLatch(1)
            val delayed = object : ContextWrapper(context) {
                override fun getApplicationContext(): Context = this
                override fun getFilesDir(): File {
                    if (armed.compareAndSet(true, false)) {
                        entered.countDown()
                        check(release.await(10, java.util.concurrent.TimeUnit.SECONDS)) { "Delayed listing was not released" }
                        if (fail) throw java.io.IOException("Deferred listing failed")
                    }
                    return context.filesDir
                }
            }
            model(placeholder, delayed, linux = "/root/race", session = "race-fixture") { vm ->
                try {
                    armed.set(true)
                    main { vm.navigateTo(vm.uiState.value.items.first { it.name == "child" }) }
                    assertTrue("Child listing reached the public context boundary", entered.await(10, java.util.concurrent.TimeUnit.SECONDS))
                    main { assertTrue(vm.goBack()) }
                    val deadline = android.os.SystemClock.elapsedRealtime() + 10_000
                    var parentReady = false
                    while (!parentReady && android.os.SystemClock.elapsedRealtime() < deadline) {
                        main { parentReady = !vm.uiState.value.isLoading && vm.uiState.value.items.any { it.name == "parent.txt" } }
                        if (!parentReady) Thread.sleep(20)
                    }
                    assertTrue("Parent listing completed before the child was released", parentReady)
                    release.countDown(); settle(vm)
                    observe("stale-listing-$fail", snapshot(vm, root))
                } finally { release.countDown() }
            }
        }
    } } }
}
