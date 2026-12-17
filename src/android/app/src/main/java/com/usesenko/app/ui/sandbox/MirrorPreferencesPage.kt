package com.usesenko.app.ui.sandbox

import com.usesenko.app.ui.components.SenkoCircleButton
import com.usesenko.app.ui.components.SenkoNavigationBar
import android.content.Context
import android.util.Log
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Bolt
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Inventory2
import androidx.compose.material.icons.filled.RadioButtonUnchecked
import androidx.compose.material.icons.filled.Terrain
import androidx.compose.material.icons.outlined.Javascript
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.snapshots.SnapshotStateMap
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.sandbox.SandboxKernel
import com.usesenko.app.ui.settings.kit.RowSwitch
import kotlinx.coroutines.*
import kotlinx.coroutines.channels.Channel
import okhttp3.OkHttpClient
import okhttp3.Request
import java.net.URI
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import com.usesenko.app.ui.components.SenkoBadge
import com.usesenko.app.ui.components.SenkoTone
import com.usesenko.app.ui.components.SenkoProgressBar
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoIconSize

/** Package-manager identity is shared by the catalog, saved settings and UI. */
enum class MirrorCategory(val key: String, val displayName: String, val configPath: String) {
    ALPINE("alpine", "Alpine APK", "etc/apk/repositories"),
    PIP("pip", "Python pip", "etc/pip/pip.conf"),
    NPM("npm", "Node.js npm", "root/.npmrc");

    val icon: ImageVector get() = when (this) {
        ALPINE -> Icons.Filled.Terrain
        PIP -> Icons.Filled.Inventory2
        NPM -> Icons.Outlined.Javascript
    }
}

data class MirrorEntry(
    val id: String, val name: String, val baseURL: String, val testURL: String,
    val category: MirrorCategory, val region: String, val isOfficial: Boolean = false,
)

data class MirrorTestResult(val mirror: MirrorEntry, val latencyMs: Int?, val error: String? = null) {
    val isSuccess: Boolean get() = latencyMs != null
}

/** Catalog data transcribed from the pinned public runtime observations. */
object MirrorCatalog {
    private fun entry(category: MirrorCategory, id: String, name: String, base: String, region: String, official: Boolean = false) =
        MirrorEntry(id, name, base, if (category == MirrorCategory.ALPINE) base + "v3.21/main/aarch64/APKINDEX.tar.gz" else base, category, region, official)
    val alpineMirrors = listOf(
        entry(MirrorCategory.ALPINE, "alpine.official", "Official CDN", "https://dl-cdn.alpinelinux.org/alpine/", "Global", true),
        entry(MirrorCategory.ALPINE, "alpine.tuna", "Tsinghua TUNA", "https://mirrors.tuna.tsinghua.edu.cn/alpine/", "China"),
        entry(MirrorCategory.ALPINE, "alpine.aliyun", "Alibaba", "https://mirrors.aliyun.com/alpine/", "China"),
        entry(MirrorCategory.ALPINE, "alpine.ustc", "USTC", "https://mirrors.ustc.edu.cn/alpine/", "China"),
        entry(MirrorCategory.ALPINE, "alpine.huawei", "Huawei", "https://repo.huaweicloud.com/alpine/", "China"),
        entry(MirrorCategory.ALPINE, "alpine.tencent", "Tencent", "https://mirrors.cloud.tencent.com/alpine/", "China"),
        entry(MirrorCategory.ALPINE, "alpine.leaseweb", "LEASEWEB UK", "https://mirror.leaseweb.com/alpine/", "Europe"),
        entry(MirrorCategory.ALPINE, "alpine.rwth", "RWTH Germany", "https://ftp.halifax.rwth-aachen.de/alpine/", "Europe"),
        entry(MirrorCategory.ALPINE, "alpine.jaist", "JAIST Japan", "https://ftp.jaist.ac.jp/pub/Linux/alpine/", "Asia"),
        entry(MirrorCategory.ALPINE, "alpine.kakao", "Kakao Korea", "https://mirror.kakao.com/alpine/", "Asia"),
    )
    val pipMirrors = listOf(
        entry(MirrorCategory.PIP, "pip.official", "Official PyPI", "https://pypi.org/simple/", "Global", true),
        entry(MirrorCategory.PIP, "pip.tuna", "Tsinghua TUNA", "https://pypi.tuna.tsinghua.edu.cn/simple/", "China"),
        entry(MirrorCategory.PIP, "pip.aliyun", "Alibaba", "https://mirrors.aliyun.com/pypi/simple/", "China"),
        entry(MirrorCategory.PIP, "pip.ustc", "USTC", "https://mirrors.ustc.edu.cn/pypi/web/simple/", "China"),
        entry(MirrorCategory.PIP, "pip.huawei", "Huawei", "https://repo.huaweicloud.com/repository/pypi/simple/", "China"),
        entry(MirrorCategory.PIP, "pip.tencent", "Tencent", "https://mirrors.cloud.tencent.com/pypi/simple/", "China"),
    )
    val npmMirrors = listOf(
        entry(MirrorCategory.NPM, "npm.official", "Official npm", "https://registry.npmjs.org/", "Global", true),
        entry(MirrorCategory.NPM, "npm.npmmirror", "npmmirror", "https://registry.npmmirror.com/", "China"),
        entry(MirrorCategory.NPM, "npm.huawei", "Huawei", "https://repo.huaweicloud.com/repository/npm/", "China"),
        entry(MirrorCategory.NPM, "npm.tencent", "Tencent", "https://mirrors.cloud.tencent.com/npm/", "China"),
    )
    val allMirrors: List<MirrorEntry> = alpineMirrors + pipMirrors + npmMirrors
    fun mirrors(category: MirrorCategory): List<MirrorEntry> = when (category) {
        MirrorCategory.ALPINE -> alpineMirrors
        MirrorCategory.PIP -> pipMirrors
        MirrorCategory.NPM -> npmMirrors
    }
    fun findByBaseURL(baseURL: String): MirrorEntry? = allMirrors.find { it.baseURL == baseURL }
    fun findById(id: String): MirrorEntry? = allMirrors.find { it.id == id }
    fun categoryFromKey(key: String): MirrorCategory? = MirrorCategory.entries.find { it.key == key }
}

/** Coordinates persisted choices, independent speed jobs and guest configuration. */
object MirrorSpeedTestViewModel {
    val results: SnapshotStateMap<MirrorCategory, List<MirrorTestResult>> = mutableStateMapOf()
    val selectedMirrorId: SnapshotStateMap<MirrorCategory, String> = mutableStateMapOf()
    val useCustomMirror: SnapshotStateMap<MirrorCategory, Boolean> = mutableStateMapOf()
    var isTesting by mutableStateOf(false)
        private set
    var testProgress by mutableStateOf(0f)
        private set
    private var preferencesLoaded = false
    private val jobs = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private var pendingTest: Job? = null
    private val requests = OkHttpClient.Builder().connectTimeout(5, TimeUnit.SECONDS)
        .readTimeout(5, TimeUnit.SECONDS).callTimeout(8, TimeUnit.SECONDS).build()
    private val configLock = Any()

    private fun preferences(context: Context) = context.getSharedPreferences("mirror_settings", Context.MODE_PRIVATE)

    @Synchronized
    fun ensureLoaded(context: Context) {
        if (preferencesLoaded) return
        val stored = preferences(context)
        for (category in MirrorCategory.entries) {
            stored.getString("mirror.selected.${category.key}", null)?.let(MirrorCatalog::findByBaseURL)
                ?.let { selectedMirrorId[category] = it.id }
            useCustomMirror[category] = stored.getBoolean("mirror.useCustom.${category.key}", false)
        }
        preferencesLoaded = true
    }

    fun selectedMirror(category: MirrorCategory): MirrorEntry? = selectedMirrorId[category]?.let(MirrorCatalog::findById)
    fun fastestResult(category: MirrorCategory): MirrorTestResult? = results[category]?.firstOrNull { it.isSuccess }
    fun isActive(category: MirrorCategory): Boolean = useCustomMirror[category] == true && selectedMirrorId[category] != null

    private fun persistChoice(context: Context, category: MirrorCategory) {
        val editor = preferences(context).edit().putBoolean("mirror.useCustom.${category.key}", useCustomMirror[category] == true)
        selectedMirror(category)?.let { editor.putString("mirror.selected.${category.key}", it.baseURL) }
        editor.apply()
    }

    fun selectMirror(context: Context, mirror: MirrorEntry) {
        selectedMirrorId[mirror.category] = mirror.id
        persistChoice(context, mirror.category)
        if (useCustomMirror[mirror.category] == true) writeConfiguration(context, mirror)
    }

    fun setUseCustom(context: Context, category: MirrorCategory, enabled: Boolean) {
        useCustomMirror[category] = enabled
        persistChoice(context, category)
        if (enabled) selectedMirror(category)?.let { writeConfiguration(context, it) }
        else restoreConfiguration(context, category)
    }

    fun applyAllActiveMirrors(context: Context) {
        ensureLoaded(context)
        for (category in MirrorCategory.entries) {
            if (isActive(category)) selectedMirror(category)?.let { writeConfiguration(context, it) }
        }
    }

    private fun configuration(mirror: MirrorEntry): String = when (mirror.category) {
        MirrorCategory.ALPINE -> mirror.baseURL + "v3.21/main\n" + mirror.baseURL + "v3.21/community\n"
        MirrorCategory.PIP -> "[global]\nbreak-system-packages = true\nindex-url = ${mirror.baseURL}\ntrusted-host = ${URI(mirror.baseURL).host}\n"
        MirrorCategory.NPM -> "registry=${mirror.baseURL}\n"
    }

    private fun writeConfiguration(context: Context, mirror: MirrorEntry) {
        runCatching {
            val guest = "/" + mirror.category.configPath
            SandboxKernel.withSessionFiles(context, null, writing = true) { files ->
                files.mkdir(guest.substringBeforeLast('/'), parents = true)
                val destination = files.path(guest, writing = true)
                val backup = "$guest.bak"
                val saved = runCatching { files.stat(backup) }.isSuccess
                if (!saved && destination.exists()) destination.copyTo(files.path(backup, writing = true), overwrite = false)
                destination.writeText(configuration(mirror))
            }
        }.onFailure { Log.w("MirrorPreferences", "Could not apply ${mirror.category.key} configuration", it) }
    }

    private fun restoreConfiguration(context: Context, category: MirrorCategory) {
        runCatching {
            val guest = "/" + category.configPath
            SandboxKernel.withSessionFiles(context, null, writing = true) { files ->
                val backup = "$guest.bak"
                if (runCatching { files.stat(backup) }.isSuccess) {
                    files.path(backup).copyTo(files.path(guest, writing = true), overwrite = true)
                }
            }
        }.onFailure { Log.w("MirrorPreferences", "Could not restore ${category.key} configuration", it) }
    }

    private fun probe(mirror: MirrorEntry): MirrorTestResult {
        return try {
            val start = System.nanoTime()
            requests.newCall(Request.Builder().url(mirror.testURL).head().build()).execute().use { response ->
                val elapsed = ((System.nanoTime() - start) / 1_000_000L).toInt()
                if (response.isSuccessful) MirrorTestResult(mirror, elapsed)
                else MirrorTestResult(mirror, null, "HTTP ${response.code}")
            }
        } catch (error: Exception) {
            MirrorTestResult(mirror, null, error.message)
        }
    }

    private fun beginBatch(entries: List<MirrorEntry>, allCategories: Boolean, finished: suspend () -> Unit = {}) {
        pendingTest?.cancel()
        isTesting = true
        testProgress = 0f
        if (allCategories) results.clear() else entries.firstOrNull()?.category?.let { results.remove(it) }
        pendingTest = jobs.launch {
            val completed = AtomicInteger()
            val measured = withContext(Dispatchers.IO) {
                entries.map { mirror ->
                    async {
                        val value = probe(mirror)
                        if (allCategories) withContext(Dispatchers.Main) {
                            testProgress = completed.incrementAndGet().toFloat() / entries.size
                        }
                        value
                    }
                }.awaitAll()
            }
            measured.groupBy { it.mirror.category }.forEach { (category, values) ->
                results[category] = values.sortedBy { it.latencyMs ?: Int.MAX_VALUE }
            }
            testProgress = 1f
            isTesting = false
            finished()
        }
    }

    fun runAllTests(context: Context) {
        ensureLoaded(context)
        beginBatch(MirrorCatalog.allMirrors, allCategories = true)
    }

    fun runTest(context: Context, category: MirrorCategory) {
        ensureLoaded(context)
        beginBatch(MirrorCatalog.mirrors(category), allCategories = false)
    }

    fun autoDetectOnceIfNeeded(context: Context) {
        ensureLoaded(context)
        val stored = preferences(context)
        if (!stored.getBoolean("rootfs.freshInstall", false)) return
        stored.edit().remove("rootfs.freshInstall").apply()
        beginBatch(MirrorCatalog.allMirrors, allCategories = true) {
            val changedConfigurations = mutableListOf<MirrorEntry>()
            for (category in MirrorCategory.entries) {
                val best = fastestResult(category)?.mirror ?: continue
                if (best.isOfficial && selectedMirrorId[category] != null) continue
                selectedMirrorId[category] = best.id
                useCustomMirror[category] = !best.isOfficial
                persistChoice(context, category)
                if (!best.isOfficial) changedConfigurations += best
            }
            withContext(Dispatchers.IO) {
                changedConfigurations.forEach { writeConfiguration(context, it) }
            }
        }
    }
}

/** A category or action glyph: ink on a `raised` circle, like every other settings icon (no identity colours). */
@Composable
private fun MirrorGlyph(icon: ImageVector) {
    Box(Modifier.size(26.dp).clip(CircleShape).background(MaterialTheme.colorScheme.surfaceContainerHigh), contentAlignment = Alignment.Center) {
        Icon(icon, contentDescription = null, tint = MaterialTheme.colorScheme.onSurface, modifier = Modifier.size(SenkoIconSize.inline))
    }
}

@Composable
private fun LatencyPill(result: MirrorTestResult) {
    val elapsed = result.latencyMs
    if (elapsed == null) {
        Text(stringResource(R.string.mirror_timeout_label), style = MaterialTheme.typography.labelSmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
        return
    }
    val tone = when {
        elapsed < 200 -> SenkoTone.Success
        elapsed < 500 -> SenkoTone.Warning
        else -> SenkoTone.Error
    }
    SenkoBadge("${elapsed}ms", tone)
}

@Composable
fun MirrorsSectionView(onNavigate: (MirrorCategory) -> Unit) {
    val context = LocalContext.current
    MirrorSpeedTestViewModel.ensureLoaded(context)
    Column {
        MirrorCategory.entries.forEachIndexed { index, category ->
            ListItem(
                headlineContent = { Text(category.displayName) },
                leadingContent = { MirrorGlyph(category.icon) },
                trailingContent = {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        if (MirrorSpeedTestViewModel.isActive(category)) {
                            MirrorSpeedTestViewModel.selectedMirror(category)?.let { selected ->
                                Text(selected.name, style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                Spacer(Modifier.width(6.dp))
                            }
                        }
                        MirrorSpeedTestViewModel.fastestResult(category)?.let { LatencyPill(it); Spacer(Modifier.width(4.dp)) }
                        Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, contentDescription = null,
                            tint = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.5f), modifier = Modifier.size(SenkoIconSize.large))
                    }
                },
                colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                modifier = Modifier.clickable { onNavigate(category) },
            )
            if (index < MirrorCategory.entries.lastIndex) HorizontalDivider(Modifier.padding(start = 56.dp))
        }
    }
}

@Composable
private fun MirrorHeading(label: String) {
    Text(label, style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.primary,
        modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp))
}

@Composable
private fun localizedRegion(region: String): String = when (region) {
    "Global" -> stringResource(R.string.mirror_region_global)
    "China" -> stringResource(R.string.mirror_region_china)
    "Europe" -> stringResource(R.string.mirror_region_europe)
    "Asia" -> stringResource(R.string.mirror_region_asia)
    else -> region
}

@Composable
private fun MirrorRepositoryRow(mirror: MirrorEntry, selected: Boolean, measured: MirrorTestResult?, select: () -> Unit) {
    Row(Modifier.fillMaxWidth().clickable(onClick = select).padding(horizontal = 16.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Icon(if (selected) Icons.Filled.CheckCircle else Icons.Filled.RadioButtonUnchecked,
            contentDescription = null, modifier = Modifier.size(SenkoIconSize.large),
            tint = if (selected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.5f))
        Spacer(Modifier.width(10.dp))
        Column(Modifier.weight(1f)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(mirror.name, style = MaterialTheme.typography.bodyMedium)
                if (mirror.isOfficial) SenkoBadge(stringResource(R.string.mirror_official_badge), SenkoTone.Neutral)
                Text(localizedRegion(mirror.region), style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.7f))
            }
            Text(mirror.baseURL, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        if (measured != null) LatencyPill(measured)
    }
}

/** Accepted taps outlive the detail composition and complete in enqueue order. */
private object MirrorSettingsWrites {
    private val pending = Channel<() -> Unit>(Channel.UNLIMITED)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    init {
        scope.launch {
            for (write in pending) {
                try { write() }
                catch (cancelled: CancellationException) { throw cancelled }
                catch (failure: Exception) { Log.w("MirrorPreferences", "Could not update mirror settings", failure) }
            }
        }
    }

    fun enqueue(write: () -> Unit) { check(pending.trySend(write).isSuccess) }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun MirrorCategoryDetailScreen(category: MirrorCategory, onBack: () -> Unit) {
    val context = LocalContext.current
    MirrorSpeedTestViewModel.ensureLoaded(context)
    val active = MirrorSpeedTestViewModel.isActive(category)
    val selected = MirrorSpeedTestViewModel.selectedMirror(category)
    val measured = MirrorSpeedTestViewModel.results[category].orEmpty()
    val testing = MirrorSpeedTestViewModel.isTesting
    Scaffold(topBar = {
        SenkoNavigationBar(title = { Text(category.displayName) }, navigationIcon = {
            SenkoCircleButton(Icons.AutoMirrored.Filled.ArrowBack, stringResource(R.string.mirror_back), onBack)
        })
    }) { inset ->
        Column(Modifier.fillMaxSize().padding(inset).verticalScroll(rememberScrollState())) {
            MirrorHeading(stringResource(R.string.mirror_current_section))
            ListItem(headlineContent = { Text(stringResource(R.string.mirror_use_mirror_toggle)) },
                trailingContent = { RowSwitch(checked = MirrorSpeedTestViewModel.useCustomMirror[category] == true,
                    onCheckedChange = { enabled -> MirrorSettingsWrites.enqueue { MirrorSpeedTestViewModel.setUseCustom(context, category, enabled) } }, enabled = selected != null) },
                colors = ListItemDefaults.colors(containerColor = Color.Transparent))
            HorizontalDivider(Modifier.padding(start = 16.dp))
            if (active && selected != null) {
                ListItem(headlineContent = { Text(selected.name, style = MaterialTheme.typography.bodyMedium) },
                    supportingContent = { Text(selected.baseURL, style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis) },
                    colors = ListItemDefaults.colors(containerColor = Color.Transparent))
            } else {
                ListItem(headlineContent = { Text(stringResource(R.string.mirror_official_default), color = MaterialTheme.colorScheme.onSurfaceVariant) },
                    colors = ListItemDefaults.colors(containerColor = Color.Transparent))
            }
            HorizontalDivider()
            MirrorHeading(stringResource(if (measured.isEmpty()) R.string.mirror_mirrors_section else R.string.mirror_speed_test_results_section))
            val displayed = if (measured.isEmpty()) MirrorCatalog.mirrors(category) else measured.map { it.mirror }
            displayed.forEachIndexed { index, mirror ->
                MirrorRepositoryRow(mirror, MirrorSpeedTestViewModel.selectedMirrorId[category] == mirror.id,
                    measured.firstOrNull { it.mirror.id == mirror.id }) { MirrorSettingsWrites.enqueue { MirrorSpeedTestViewModel.selectMirror(context, mirror) } }
                if (index < displayed.lastIndex) HorizontalDivider(Modifier.padding(start = 48.dp))
            }
            HorizontalDivider()
            ListItem(headlineContent = { Text(stringResource(if (testing) R.string.mirror_test_speed_testing else R.string.mirror_test_speed_label)) },
                leadingContent = { MirrorGlyph(Icons.Filled.Bolt) },
                colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                modifier = Modifier.clickable(enabled = !testing) { MirrorSpeedTestViewModel.runTest(context, category) })
            if (testing) SenkoProgressBar(progress = { MirrorSpeedTestViewModel.testProgress }, modifier = Modifier.padding(horizontal = SenkoSpace.s16, vertical = SenkoSpace.s4))
            Spacer(Modifier.height(24.dp))
        }
    }
}
