package com.usesenko.app.ui.settings

import androidx.annotation.StringRes
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Download
import androidx.compose.material.icons.outlined.Extension
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.usesenko.app.BuildConfig
import com.usesenko.app.R
import com.usesenko.app.data.repository.SkillRepository
import com.usesenko.app.ui.components.SenkoSectionEmpty
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.kit.SettingsItem
import com.usesenko.app.ui.settings.kit.SettingsPage
import com.usesenko.app.ui.settings.kit.SettingsPageText
import kotlin.coroutines.CoroutineContext
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.ByteArrayInputStream
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.components.SenkoSearchField
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.settings.kit.settingsGutter
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.theme.SenkoType

private const val CATALOG_LIMIT = 2 * 1024 * 1024
private const val ARCHIVE_LIMIT = 20 * 1024 * 1024
private val CatalogSlug = Regex("[a-z0-9-]+")

internal data class CatalogSkill(
    val id: String, val name: String, val description: String, val compatibility: String, val sha256: String,
)

internal class SkillCatalogChanged : IllegalStateException()

/**
 * Settings owns transport validation; the repository owns archive interpretation and installation.
 * Safe to call from Main: parsing and hashing run on [worker], the archive import on [importer].
 */
internal class SkillCatalogClient(
    private val worker: CoroutineContext = Dispatchers.Default,
    private val importer: CoroutineContext = Dispatchers.IO,
    private val request: suspend (String, Int) -> ByteArray = ::skillRequest,
) {
    suspend fun load(): List<CatalogSkill> = withContext(worker) {
        decodeCatalog(fetch("", CATALOG_LIMIT))
    }

    suspend fun install(skill: CatalogSkill, importArchive: (InputStream) -> Boolean) {
        require(skill.id.matches(CatalogSlug))
        val archive = withContext(worker) { verifiedArchive(skill) }
        currentCoroutineContext().ensureActive()
        withContext(importer) { check(ByteArrayInputStream(archive).use(importArchive)) }
    }

    private suspend fun verifiedArchive(skill: CatalogSkill): ByteArray {
        val archive = fetch("/${skill.id}/download", ARCHIVE_LIMIT)
        val digest = MessageDigest.getInstance("SHA-256").digest(archive)
        if (digest.joinToString("") { "%02x".format(it) } != skill.sha256) throw SkillCatalogChanged()
        return archive
    }

    private suspend fun fetch(path: String, limit: Int): ByteArray =
        request(path, limit).also { if (it.size > limit) throw SkillInputTooLarge() }
}

internal fun decodeCatalog(body: ByteArray): List<CatalogSkill> {
    val entries = JSONObject(body.toString(Charsets.UTF_8)).getJSONArray("skills")
    return List(entries.length()) { index ->
        val entry = entries.getJSONObject(index)
        val id = entry.getString("id")
        require(id.matches(CatalogSlug))
        CatalogSkill(id, entry.getString("name"), entry.getString("description"),
            entry.optString("compatibility"), entry.getString("sha256"))
    }.filterNot { isIosOnly(it.compatibility) }
}

/** "iOS only…" / "iOS-only…" / "Senko iOS…": the catalog's free-text mark for skills Android can't run. */
private val IosOnly = Regex("""^\s*(?:iOS[\s-]+only\b|Senko\s+iOS\b)""", RegexOption.IGNORE_CASE)

internal fun isIosOnly(compatibility: String): Boolean = IosOnly.containsMatchIn(compatibility)

private suspend fun skillRequest(path: String, maxBytes: Int): ByteArray = withContext(Dispatchers.IO) {
    val connection = URL(BuildConfig.SENKO_API_BASE_URL.trimEnd('/') + "/v1/skills" + path)
        .openConnection() as HttpURLConnection
    try {
        connection.connectTimeout = 15_000
        connection.readTimeout = 30_000
        connection.instanceFollowRedirects = false
        check(connection.responseCode == 200)
        connection.inputStream.use { it.readSkillBytes(maxBytes) }
    } finally {
        connection.disconnect()
    }
}

private sealed interface CatalogLoad {
    data object Loading : CatalogLoad
    data class Ready(val skills: List<CatalogSkill>) : CatalogLoad
    data object Failed : CatalogLoad
}

internal sealed interface CatalogInstall {
    data object Idle : CatalogInstall
    data object Running : CatalogInstall
    data class Failed(@param:StringRes val message: Int) : CatalogInstall
}

/**
 * One install at a time, in [scope]. [start] flips to Running before anything else happens, so a
 * double tap cannot start a second one. When the scope is cancelled nothing is written any more:
 * a blocking import already running still finishes, and the skill list picks it up.
 */
internal class SkillInstallFlow(
    private val scope: CoroutineScope,
    private val install: suspend (CatalogSkill) -> Unit,
) {
    var state by mutableStateOf<CatalogInstall>(CatalogInstall.Idle)
        private set
    val isRunning: Boolean get() = state is CatalogInstall.Running

    fun clearFailure() {
        if (!isRunning) state = CatalogInstall.Idle
    }

    fun start(skill: CatalogSkill, onInstalled: suspend () -> Unit) {
        if (isRunning) return
        state = CatalogInstall.Running
        scope.launch {
            state = attempt(skill)
            if (state == CatalogInstall.Idle) onInstalled()
        }
    }

    private suspend fun attempt(skill: CatalogSkill): CatalogInstall = try {
        install(skill)
        CatalogInstall.Idle
    } catch (stop: CancellationException) {
        // Only a stray cancellation reaches this with the flow alive; don't lock the dialog.
        if (currentCoroutineContext().isActive) state = CatalogInstall.Idle
        throw stop
    } catch (_: SkillCatalogChanged) {
        CatalogInstall.Failed(R.string.skill_settings_catalog_changed)
    } catch (_: Exception) {
        CatalogInstall.Failed(R.string.skills_browser_install_failed)
    }
}

@Composable
private fun rememberSkillInstallFlow(client: SkillCatalogClient, skillRepository: SkillRepository): SkillInstallFlow {
    val scope = rememberCoroutineScope()
    return remember(client, skillRepository, scope) {
        SkillInstallFlow(scope) { skill ->
            // A catalog install replaces a skill of the same name, as before (a reinstall is how a catalog skill is updated).
            client.install(skill) { skillRepository.importFromArchive(it, replaceAllowed = true) != null }
        }
    }
}

/**
 * Senko's skill catalog: search, browse and install. Installing verifies the
 * download against the catalog hash; an installed skill shows a check and
 * can be reinstalled.
 */
@Composable
fun SenkoSkillsBrowserScreen(skillRepository: SkillRepository, onBack: () -> Unit) {
    val client = remember { SkillCatalogClient() }
    SkillCatalogContent(skillRepository, onBack, client)
}

@Composable
internal fun SkillCatalogContent(skillRepository: SkillRepository, onBack: () -> Unit, client: SkillCatalogClient) {
    val installed by skillRepository.skills.collectAsState()
    var query by remember { mutableStateOf("") }
    var load by remember(client) { mutableStateOf<CatalogLoad>(CatalogLoad.Loading) }
    var selected by remember { mutableStateOf<CatalogSkill?>(null) }
    var retry by remember { mutableIntStateOf(0) }
    val installer = rememberSkillInstallFlow(client, skillRepository)
    val focusManager = LocalFocusManager.current
    val snackbar = remember { SnackbarHostState() }
    val context = LocalContext.current

    LaunchedEffect(client, retry) {
        load = CatalogLoad.Loading
        load = try {
            CatalogLoad.Ready(client.load())
        } catch (stop: CancellationException) {
            throw stop
        } catch (_: Exception) {
            CatalogLoad.Failed
        }
    }

    Box(Modifier.fillMaxSize()) {
        SettingsPage(title = stringResource(R.string.skills_browse), onBack = onBack) {
            SenkoSearchField(
                text = query,
                onChange = { query = it },
                placeholder = stringResource(R.string.skills_search_placeholder),
                modifier = Modifier.settingsGutter().padding(top = SenkoSpace.s12),
            )
            when (val state = load) {
                CatalogLoad.Loading -> Box(
                    Modifier.fillMaxWidth().padding(vertical = 48.dp),
                    contentAlignment = Alignment.Center,
                ) { SenkoSpinner() }
                CatalogLoad.Failed -> SenkoSectionEmpty(
                    title = stringResource(R.string.skills_browser_load_failed),
                    action = {
                        SenkoActionButton(stringResource(R.string.skills_browser_try_again), Icons.Outlined.Refresh, onClick = { retry++ })
                    },
                )
                is CatalogLoad.Ready -> CatalogResults(
                    skills = state.skills.filter {
                        it.name.contains(query, true) || it.description.contains(query, true)
                    },
                    isInstalled = { skill -> installed.any { it.id == skill.id } },
                    enabled = !installer.isRunning,
                    onSelect = { skill ->
                        focusManager.clearFocus()
                        installer.clearFailure()
                        selected = skill
                    },
                )
            }
        }
        SnackbarHost(snackbar, Modifier.align(Alignment.BottomCenter).navigationBarsPadding())
    }

    selected?.let { skill ->
        SkillInstallPrompt(
            skill = skill,
            exists = installed.any { it.id == skill.id },
            installing = installer.isRunning,
            installError = (installer.state as? CatalogInstall.Failed)?.let { stringResource(it.message) },
            onInstall = {
                installer.start(skill) {
                    selected = null
                    snackbar.showSnackbar(context.getString(R.string.skills_browser_installed_snackbar, skill.name))
                }
            },
            onDismiss = { selected = null },
        )
    }
}

@Composable
private fun CatalogResults(
    skills: List<CatalogSkill>,
    isInstalled: (CatalogSkill) -> Boolean,
    enabled: Boolean,
    onSelect: (CatalogSkill) -> Unit,
) {
    SettingsPageText(stringResource(R.string.skills_browser_intro))
    SettingsGroup(footer = stringResource(R.string.skills_browser_attribution)) {
        if (skills.isEmpty()) SenkoSectionEmpty(title = stringResource(R.string.skills_browser_no_results))
        skills.forEach { skill ->
            CatalogRow(
                skill = skill,
                isInstalled = isInstalled(skill),
                enabled = enabled,
                onClick = { onSelect(skill) },
            )
        }
    }
}

@Composable
private fun CatalogRow(skill: CatalogSkill, isInstalled: Boolean, enabled: Boolean, onClick: () -> Unit) {
    SettingsItem(
        title = skill.name,
        userContent = true,
        enabled = enabled,
        subtitle = skill.description,
        icon = Icons.Outlined.Extension,
        onClick = onClick,
        trailing = if (isInstalled) {
            {
                Icon(
                    Icons.Outlined.Check,
                    contentDescription = stringResource(R.string.skills_browser_installed),
                    tint = MaterialTheme.colorScheme.primary,
                )
            }
        } else {
            null
        },
    )
}

/** Details and Install/Reinstall for one catalog skill, in a [SenkoDialog]. Can't be dismissed mid-install. */
@Composable
private fun SkillInstallPrompt(
    skill: CatalogSkill,
    exists: Boolean,
    installing: Boolean,
    installError: String?,
    onInstall: () -> Unit,
    onDismiss: () -> Unit,
) {
    val confirm = stringResource(
        when {
            installing -> R.string.skills_browser_installing
            exists -> R.string.skills_browser_reinstall
            else -> R.string.skills_browser_install
        },
    )
    SenkoDialog(
        title = skill.name,
        text = null,
        actions = listOf(
            SenkoDialogAction(stringResource(R.string.common_cancel), Icons.Outlined.Close, enabled = !installing, onClick = onDismiss),
            SenkoDialogAction(confirm, Icons.Outlined.Download, SenkoActionKind.Primary, enabled = !installing, onClick = onInstall),
        ),
        onDismiss = { if (!installing) onDismiss() },
    ) {
        Column(
            Modifier.heightIn(max = 340.dp).verticalScroll(rememberScrollState()),
            verticalArrangement = Arrangement.spacedBy(SenkoSpace.s16),
        ) {
            Text(skill.description, style = SenkoType.body, color = MaterialTheme.colorScheme.onSurfaceVariant)
            installError?.let { Text(it, style = SenkoType.body, color = MaterialTheme.colorScheme.error) }
            if (skill.compatibility.isNotBlank()) {
                Text(stringResource(R.string.skills_browser_requires, skill.compatibility), style = SenkoType.body, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            if (exists) Text(stringResource(R.string.skills_browser_reinstall_note), style = SenkoType.body, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}
