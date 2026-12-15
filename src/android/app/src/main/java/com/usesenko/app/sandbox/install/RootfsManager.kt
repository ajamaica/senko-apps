package com.usesenko.app.sandbox

import android.content.Context
import android.net.ConnectivityManager
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.withContext
import java.io.File
import java.io.InputStream
import java.util.zip.GZIPInputStream

sealed class RootfsInstallState {
    object Idle : RootfsInstallState()
    object Preparing : RootfsInstallState()
    data class Extracting(val progress: Float) : RootfsInstallState()
    object Finalizing : RootfsInstallState()
    object Installed : RootfsInstallState()
    data class Failed(val error: String) : RootfsInstallState()
}

/** Installs the packaged Alpine seed; the kernel owns active runtime maintenance. */
class RootfsManager(private val context: Context) {
    val rootfsDir = File(context.filesDir, "alpine-rootfs")
    val isInstalled: Boolean get() = runCatching { File(rootfsDir, ".arch").readText().trim() == "aarch64" }.getOrDefault(false)
    private val changes = MutableStateFlow<RootfsInstallState>(if (isInstalled) RootfsInstallState.Installed else RootfsInstallState.Idle)
    val installState: StateFlow<RootfsInstallState> = changes.asStateFlow()

    suspend fun installIfNeeded() = withContext(Dispatchers.IO) {
        if (isInstalled) return@withContext
        changes.value = RootfsInstallState.Preparing
        try {
            check(!rootfsDir.exists()) { "Existing Alpine installation needs recovery; original files were retained" }
            rootfsDir.mkdirs()
            changes.value = RootfsInstallState.Extracting(0f)
            val asset = archiveName()
            val length = runCatching { context.assets.openFd(asset).use { it.length } }.getOrDefault(-1L)
            val source = context.assets.open(asset)
            var consumed = 0L
            fun advance(count: Long) {
                if (count <= 0 || length <= 0) return
                consumed += count
                val percent = ((consumed.toDouble() / length * 100).toInt()).coerceIn(0, 99)
                changes.value = RootfsInstallState.Extracting(percent / 100f)
            }
            val counted = object : InputStream() {
                override fun read(): Int = source.read().also { if (it >= 0) advance(1) }
                override fun read(buffer: ByteArray, offset: Int, size: Int): Int = source.read(buffer, offset, size).also { advance(it.toLong()) }
                override fun skip(count: Long): Long = source.skip(count).also(::advance)
                override fun close() = source.close()
            }
            (if (asset.endsWith(".gz")) GZIPInputStream(counted) else counted).use { extractTar(it, rootfsDir) }
            changes.value = RootfsInstallState.Finalizing
            for (path in listOf("opt/bin", "var/senko/attachments", "var/senko/offloads", "var/senko/workspace", "var/senko/memory", "var/senko/skills", "var/senko/shared", "var/senko/mounts")) File(rootfsDir, path).mkdirs()
            File(rootfsDir, ".arch").writeText("aarch64")
            context.getSharedPreferences("mirror_settings", Context.MODE_PRIVATE).edit().putBoolean("rootfs.freshInstall", true).apply()
            changes.value = RootfsInstallState.Installed
        } catch (failure: Throwable) {
            changes.value = RootfsInstallState.Failed(failure.message ?: "Unknown error")
            throw failure
        }
    }

    suspend fun reset(keepUserData: Boolean = false): File? = SandboxKernel.reset(context, keepUserData)
    suspend fun restoreUserData(backupDir: File) = SandboxKernel.restoreHome(context, backupDir)
    suspend fun getRootfsSize(): Long = withContext(Dispatchers.IO) {
        listOf(rootfsDir, File(context.filesDir, "senko-runtime")).sumOf { folder -> folder.walkTopDown().filter { it.isFile }.sumOf { it.length() } }
    }
    internal fun extractFreshRuntime(target: File) {
        check(!target.exists()) { "Fresh runtime source already exists" }
        target.mkdirs()
        val asset = archiveName()
        val input = context.assets.open(asset)
        (if (asset.endsWith(".gz")) GZIPInputStream(input) else input).use { extractTar(it, target) }
        File(target, ".arch").writeText("aarch64")
    }
    private fun archiveName(): String = try {
        context.assets.open("alpine-minirootfs.tar.gz").close()
        "alpine-minirootfs.tar.gz"
    } catch (_: Exception) { "alpine-minirootfs.tar" }

    fun ensureSessionDirs(sessionId: String) {
        for (name in listOf("attachments", "offloads", "workspace", "browser")) File(context.filesDir, "senko-sessions/$sessionId/$name").mkdirs()
    }
    internal fun dnsConfiguration(): String {
        val properties = try {
            val network = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            network?.activeNetwork?.let { network.getLinkProperties(it) }
        } catch (_: Throwable) { null }
        return buildString {
            properties?.domains?.takeUnless { it.isBlank() }?.let { append("search ").append(it).append('\n') }
            val servers = properties?.dnsServers.orEmpty().mapNotNull { it.hostAddress }.ifEmpty { listOf("8.8.8.8", "8.8.4.4") }
            for (server in servers) append("nameserver ").append(server).append('\n')
        }
    }
    fun refreshDns() {
        if (!SandboxKernel.isBooted) return
        try {
            SandboxKernel.withSessionFiles(context, null, writing = true) { files ->
                files.path("/etc/resolv.conf", writing = true).writeText(dnsConfiguration())
            }
        } catch (_: Throwable) { }
    }
    internal fun stageRuntimeAssets(target: File) {
        require(target.isDirectory && target.list().isNullOrEmpty()) { "Runtime asset staging must be empty" }
        fun copy(path: String, destination: File) {
            val names = context.assets.list(path).orEmpty()
            if (names.isNotEmpty()) {
                destination.mkdirs()
                names.forEach { copy("$path/$it", File(destination, it)) }
            } else {
                destination.parentFile?.mkdirs()
                context.assets.open(path).use { input -> destination.outputStream().use { input.copyTo(it) } }
                if (listOf("bin/", "sbin/", "usr/bin/", "usr/sbin/", "usr/local/bin/", "usr/local/sbin/").any { path.startsWith("default_mount/$it") }) destination.setExecutable(true, false)
            }
        }
        if (!context.assets.list("default_mount").isNullOrEmpty()) copy("default_mount", target)
        File(target, "etc").mkdirs()
        File(target, "etc/resolv.conf").writeText(dnsConfiguration())
    }

    /** Reads the trusted packaged TAR dialect, retaining its filesystem semantics. */
    internal fun extractTar(input: InputStream, targetDir: File) {
        val header = ByteArray(512)
        val buffer = ByteArray(8192)
        while (readFully(input, header) == header.size) {
            val name = extractString(header, 0, 100)
            if (name.isEmpty()) break
            val prefix = extractString(header, 345, 155)
            val path = if (prefix.isEmpty()) name else "$prefix/$name"
            val output = File(targetDir, path)
            val size = extractString(header, 124, 12).trim().toLongOrNull(8) ?: 0L
            val mode = extractString(header, 100, 8).trim().toIntOrNull(8) ?: 0
            when (header[156].toInt().toChar()) {
                '0', '\u0000' -> {
                    output.parentFile?.mkdirs()
                    output.outputStream().use { writer ->
                        var left = size
                        while (left > 0) {
                            val count = input.read(buffer, 0, minOf(left, buffer.size.toLong()).toInt())
                            if (count < 0) break
                            writer.write(buffer, 0, count)
                            left -= count
                        }
                    }
                    if (mode and 73 != 0) output.setExecutable(true, false)
                }
                '5' -> { output.mkdirs(); skipFully(input, size) }
                '1' -> {
                    output.parentFile?.mkdirs()
                    runCatching { File(targetDir, extractString(header, 157, 100)).copyTo(output, overwrite = true) }
                    skipFully(input, size)
                }
                '2' -> {
                    output.parentFile?.mkdirs()
                    runCatching { android.system.Os.symlink(extractString(header, 157, 100), output.path) }
                    skipFully(input, size)
                }
                else -> skipFully(input, size)
            }
            if (size % 512 != 0L) skipFully(input, 512 - size % 512)
        }
    }
    internal fun extractString(header: ByteArray, offset: Int, length: Int): String {
        var end = offset
        while (end < offset + length && end < header.size && header[end] != 0.toByte()) end++
        return String(header, offset, end - offset, Charsets.UTF_8)
    }
    internal fun readFully(input: InputStream, buf: ByteArray): Int {
        var count = 0
        while (count < buf.size) {
            val read = input.read(buf, count, buf.size - count)
            if (read < 0) break
            count += read
        }
        return count
    }
    internal fun skipFully(input: InputStream, count: Long) {
        var left = count
        while (left > 0) {
            val skipped = input.skip(left)
            if (skipped > 0) left -= skipped
            else if (input.read() >= 0) left-- else break
        }
    }
    companion object {
        @Volatile private var shared: RootfsManager? = null
        fun getInstance(context: Context): RootfsManager = shared ?: synchronized(this) {
            shared ?: RootfsManager(context.applicationContext).also { shared = it }
        }
    }
}
