package com.usesenko.app.ui.settings

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.ContextWrapper
import android.os.Environment
import android.os.ParcelFileDescriptor
import android.view.KeyEvent
import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.Column
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.isRoot
import androidx.compose.ui.test.junit4.StateRestorationTester
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onFirst
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextReplacement
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.LifecycleRegistry
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.filters.SdkSuppress
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.R
import com.usesenko.app.SenkoApp
import com.usesenko.app.data.MountedFoldersStore
import com.usesenko.app.data.repository.EnvVarRepository
import com.usesenko.app.data.repository.MCPRepository
import com.usesenko.app.data.repository.MCPRepository.MCPServerConfig
import com.usesenko.app.mcp.oauth.MCPOAuthConfig
import com.usesenko.app.mcp.oauth.MCPOAuthController
import com.usesenko.app.mcp.oauth.MCPOAuthStore
import com.usesenko.app.offload.OffloadPermissionManager
import com.usesenko.app.offload.OffloadPermissionManager.PermissionCategory
import com.usesenko.app.offload.OffloadPermissionManager.PermissionLevel
import com.usesenko.app.offload.ShizukuBackend
import com.usesenko.app.offload.ShizukuManager
import com.usesenko.app.ui.settings.permissions.LocalPermissionSettingsOwner
import com.usesenko.app.ui.settings.permissions.PermissionSettingsOwner
import com.usesenko.app.ui.theme.SenkoTheme
import java.io.File
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.util.UUID
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Drives the holes described in
 * docs/cleanroom/android/settings-folders-services-holes.md on a device, with
 * the app's real stores in private directories and made-up data. Nothing here
 * reaches a network: no service is connected, authorized or tested.
 *
 * hole1_... grants this app "all files access" through the shell and cannot
 * take it back without the system stopping the app, so before every run:
 * `adb shell appops set --uid com.usesenko.app MANAGE_EXTERNAL_STORAGE default`.
 */
@RunWith(AndroidJUnit4::class)
class SettingsFoldersServicesHolesUiTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()

    private val activity get() = compose.activity
    private fun string(id: Int, vararg args: Any) = activity.getString(id, *args)
    private fun text(value: String) = compose.onNodeWithText(value)
    private fun count(value: String) = compose.onAllNodesWithText(value).fetchSemanticsNodes().size
    private fun fields() = compose.onAllNodes(hasSetTextAction())
    private fun fieldCount() = fields().fetchSemanticsNodes().size
    private fun inDialog(value: String) = compose.onNode(hasText(value) and hasAnyAncestor(isDialog()))
    private fun unique(prefix: String) = "$prefix-${UUID.randomUUID().toString().take(8)}"

    /** The text a field holds, whatever the keyboard has marked in it and whether or not it is masked. */
    private fun fieldText(value: String) = SemanticsMatcher("field text is '$value'") {
        (it.config.getOrNull(SemanticsProperties.InputText) ?: it.config.getOrNull(SemanticsProperties.EditableText))?.text == value
    }

    /**
     * What the masked fields on screen draw, one entry per field: a password field that draws nothing but dots.
     * A password field stays one to the system while its eye shows the text, so the drawn text is what tells.
     */
    private fun maskedFields(): List<String> = everyNode()
        .filter { it.config.contains(SemanticsProperties.Password) }
        .map { it.config.getOrNull(SemanticsProperties.EditableText)?.text.orEmpty() }
        .filter { drawn -> drawn.isNotEmpty() && drawn.all { it == '\u2022' } }

    private fun isShownNowhere(secret: String) = everyNode().none { node -> spoken(node).any { it.contains(secret) } }

    private fun eye(show: Boolean) =
        compose.onNodeWithContentDescription(string(if (show) R.string.env_var_show_value else R.string.env_var_hide_value))

    private fun SemanticsNodeInteraction.holds(value: String) = assert(fieldText(value))

    /** System Back, sent as a key so that it goes to the window in front (a dialog, a sheet). */
    private fun pressBack() {
        compose.waitForIdle()
        InstrumentationRegistry.getInstrumentation().sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
        compose.waitForIdle()
    }

    private fun SemanticsNodeInteraction.top() = getUnclippedBoundsInRoot().top.value

    /** A sheet's window can outlive its dismissal by a frame or two; wait for it, then fail if it stays. */
    private fun awaitGone(value: String) {
        compose.waitUntil(5_000) { count(value) == 0 }
        compose.waitForIdle()
    }

    private fun everyNode(): List<SemanticsNode> {
        val found = mutableListOf<SemanticsNode>()
        fun walk(node: SemanticsNode) { found += node; node.children.forEach(::walk) }
        compose.onAllNodes(isRoot(), useUnmergedTree = true).fetchSemanticsNodes().forEach(::walk)
        return found
    }

    /** What a node shows or says: its text, its field text, its description, its tag and its state. */
    private fun spoken(node: SemanticsNode): List<String> = listOfNotNull(
        node.config.getOrNull(SemanticsProperties.Text)?.joinToString("\n") { it.text },
        node.config.getOrNull(SemanticsProperties.EditableText)?.text,
        node.config.getOrNull(SemanticsProperties.ContentDescription)?.joinToString("\n"),
        node.config.getOrNull(SemanticsProperties.TestTag),
        node.config.getOrNull(SemanticsProperties.StateDescription),
    )

    private val scratch by lazy { File(activity.cacheDir, unique("holes5")).apply { mkdirs() } }
    private val oauthIds = mutableListOf<String>()

    @After fun cleanUp() {
        oauthIds.forEach { MCPOAuthStore.purge(activity, it) }
        scratch.deleteRecursively()
    }

    // Folders

    private fun folders(vararg more: MountedFoldersStore.Entry): MountedFoldersStore {
        val file = File(scratch, unique("folders") + ".json")
        file.writeText(Json.encodeToString(listOf(
            MountedFoldersStore.Entry(id = "vault", name = "Vault A", sourceDisplayName = "Original",
                treeUri = "content://made-up/Vault", resolvedHostPath = "/made-up/Vault"),
            MountedFoldersStore.Entry(id = "other", name = "Other", sourceDisplayName = "Other",
                treeUri = "content://made-up/Other", resolvedHostPath = "/made-up/Other", userAllowWrite = false),
        ) + more))
        return MountedFoldersStore(file, { "/made-up" }, { "Original" }, { true }, {}, { target, data -> target.writeText(data) })
    }

    private class Resumable : LifecycleOwner {
        val registry = LifecycleRegistry(this)
        override val lifecycle: Lifecycle get() = registry
    }

    private fun shell(command: String) {
        val output = InstrumentationRegistry.getInstrumentation().uiAutomation.executeShellCommand(command)
        ParcelFileDescriptor.AutoCloseInputStream(output).use { it.readBytes() }
    }

    // Hole 1: all-files access is read when the page opens and again on every resume

    // All-files access exists from Android 11; older versions use the storage permission instead.
    @SdkSuppress(minSdkVersion = 30)
    @Test fun hole1_theWarningFollowsAllFilesAccessOnlyWhenThePageResumes() {
        assertFalse(
            "All files access is already granted, so the change cannot be shown. Run " +
                "`adb shell appops set --uid ${activity.packageName} MANAGE_EXTERNAL_STORAGE default` and run again.",
            Environment.isExternalStorageManager(),
        )
        val store = folders()
        lateinit var owner: Resumable
        compose.runOnUiThread {
            owner = Resumable()
            owner.registry.currentState = Lifecycle.State.RESUMED
        }
        var shown by mutableStateOf(false)
        compose.setContent {
            CompositionLocalProvider(LocalLifecycleOwner provides owner) {
                SenkoTheme { if (shown) MountedFoldersScreen(store, onBack = {}, onMountClick = {}) }
            }
        }
        val before = compose.runOnUiThread<Int> { owner.registry.observerCount }
        shown = true
        val warning = string(R.string.mount_all_files_access_required)
        text(warning).assertExists()
        assertTrue(compose.runOnUiThread<Int> { owner.registry.observerCount } > before)

        shell("appops set --uid ${activity.packageName} MANAGE_EXTERNAL_STORAGE allow")
        compose.waitUntil(5_000) { Environment.isExternalStorageManager() }
        compose.waitForIdle()
        text(warning).assertExists()
        compose.runOnUiThread { owner.registry.handleLifecycleEvent(Lifecycle.Event.ON_PAUSE) }
        compose.waitForIdle()
        text(warning).assertExists()
        compose.runOnUiThread { owner.registry.handleLifecycleEvent(Lifecycle.Event.ON_RESUME) }
        compose.waitForIdle()
        assertEquals(0, count(warning))

        shown = false
        compose.waitForIdle()
        assertEquals(before, compose.runOnUiThread<Int> { owner.registry.observerCount })
    }

    // Hole 2: the missing-folder exit and the form state of the folder page

    @Test fun hole2_theFormStartsFromTheStoredFolderAndSaveIsOff() {
        var id by mutableStateOf("vault")
        val store = folders()
        compose.setContent { SenkoTheme { MountDetailScreen(store, id, onBack = {}, onBrowseFiles = {}) } }
        fields()[0].holds("Vault A")
        text(string(R.string.mount_add_allow_writes)).performScrollTo().assertIsOn()
        text(string(R.string.save)).assertIsNotEnabled()
        assertEquals(0, compose.onAllNodes(isDialog()).fetchSemanticsNodes().size)
        id = "other"
        compose.waitForIdle()
        fields()[0].holds("Other")
        text(string(R.string.mount_add_allow_writes)).performScrollTo().assertIsOff()
        text(string(R.string.save)).assertIsNotEnabled()
    }

    @Test fun hole2_theDraftBelongsToOneFolder() {
        var id by mutableStateOf("vault")
        val store = folders()
        compose.setContent { SenkoTheme { MountDetailScreen(store, id, onBack = {}, onBrowseFiles = {}) } }
        fields()[0].performTextReplacement("typed")
        text(string(R.string.mount_add_allow_writes)).performScrollTo().performClick().assertIsOff()
        text(string(R.string.save)).assertIsEnabled()
        id = "other"
        compose.waitForIdle()
        fields()[0].holds("Other")
        id = "vault"
        compose.waitForIdle()
        fields()[0].holds("Vault A")
        text(string(R.string.mount_add_allow_writes)).performScrollTo().assertIsOn()
        text(string(R.string.save)).assertIsNotEnabled()
    }

    @Test fun hole2_theSwitchWritesNothingUntilSaveAndThenOnce() {
        val store = folders()
        var changes = 0
        var exits = 0
        store.onChange = { changes++ }
        compose.setContent { SenkoTheme { MountDetailScreen(store, "vault", onBack = { exits++ }, onBrowseFiles = {}) } }
        text(string(R.string.mount_add_allow_writes)).performScrollTo().performClick().assertIsOff()
        compose.runOnIdle {
            assertEquals(0, changes)
            assertTrue(store.entries.value.first { it.id == "vault" }.userAllowWrite)
        }
        val save = text(string(R.string.save)).assertIsEnabled()
        save.performClick()
        save.performClick()
        compose.waitUntil(5_000) { exits >= 1 }
        compose.waitForIdle()
        compose.runOnIdle {
            assertEquals(1, exits)
            assertEquals(1, changes)
            val saved = store.entries.value.first { it.id == "vault" }
            assertFalse(saved.userAllowWrite)
            assertEquals("Vault A", saved.name)
        }
    }

    @Test fun hole2_theDisconnectQuestionClosesWithoutActing() {
        val store = folders()
        var exits = 0
        compose.setContent { SenkoTheme { MountDetailScreen(store, "vault", onBack = { exits++ }, onBrowseFiles = {}) } }
        val disconnect = string(R.string.mount_unmount_confirm)
        text(disconnect).performScrollTo().performClick()
        text(string(R.string.mount_unmount_title)).assertExists()
        inDialog(string(R.string.cancel)).performClick()
        awaitGone(string(R.string.mount_unmount_title))
        compose.runOnIdle {
            assertEquals(0, exits)
            assertEquals(2, store.entries.value.size)
        }
        text(disconnect).performScrollTo().performClick()
        pressBack()
        awaitGone(string(R.string.mount_unmount_title))
        compose.runOnIdle {
            assertEquals(0, exits)
            assertEquals(2, store.entries.value.size)
        }
    }

    @Test fun fix3_theDisconnectQuestionBelongsToOneFolder() {
        var id by mutableStateOf("vault")
        val store = folders()
        compose.setContent { SenkoTheme { MountDetailScreen(store, id, onBack = {}, onBrowseFiles = {}) } }
        text(string(R.string.mount_unmount_confirm)).performScrollTo().performClick()
        text(string(R.string.mount_unmount_title)).assertExists()
        // The page is given another folder: the question asked about the first one does not follow it.
        id = "other"
        compose.waitForIdle()
        assertEquals(0, count(string(R.string.mount_unmount_title)))
        fields()[0].holds("Other")
    }

    @Test fun hole2_recreationDropsTheDraftAndTheQuestion() {
        val store = folders()
        val restoration = StateRestorationTester(compose)
        restoration.setContent { SenkoTheme { MountDetailScreen(store, "vault", onBack = {}, onBrowseFiles = {}) } }
        fields()[0].performTextReplacement("typed and not saved")
        text(string(R.string.mount_unmount_confirm)).performScrollTo().performClick()
        text(string(R.string.mount_unmount_title)).assertExists()
        restoration.emulateSavedInstanceStateRestore()
        compose.waitForIdle()
        assertEquals(0, count(string(R.string.mount_unmount_title)))
        fields()[0].holds("Vault A")
        compose.runOnIdle { assertEquals("Vault A", store.entries.value.first { it.id == "vault" }.name) }
    }

    @Test fun hole2_anUnknownFolderDrawsNothingAndLeavesOnce() {
        val store = folders()
        var exits = 0
        compose.setContent { SenkoTheme { MountDetailScreen(store, "made-up-missing", onBack = { exits++ }, onBrowseFiles = {}) } }
        compose.waitUntil(5_000) { exits >= 1 }
        assertEquals(0, count(string(R.string.mount_detail_title)))
        assertEquals(0, fieldCount())
        runBlocking { store.rename("other", "Renamed elsewhere") }
        compose.waitForIdle()
        compose.runOnIdle { assertEquals(1, exits) }
    }

    // Hole 3: the fixed folders

    @Test fun hole3_threeRowsInOrderEachOpeningItsFolder() {
        val opened = mutableListOf<String>()
        compose.setContent { SenkoTheme { SharedFoldersScreen(onBack = {}, onFolderClick = { opened += it }) } }
        val names = listOf(R.string.shared_folder_name_shared, R.string.shared_folder_name_skills,
            R.string.shared_folder_name_memory).map { string(it) }
        val paths = listOf("/var/senko/shared", "/var/senko/skills", "/var/senko/memory")
        paths.forEach { text(it).assertExists() }
        val tops = paths.map { text(it).top() }
        assertEquals(tops.sorted(), tops)
        assertEquals(1, count(string(R.string.mount_badge_rw)))
        assertEquals(2, count(string(R.string.shared_folder_readonly)))
        names.forEach { compose.onAllNodesWithText(it).onFirst().performClick() }
        compose.runOnIdle { assertEquals(listOf("shared", "skills", "memory"), opened) }
    }

    // Connected services: the app's repository over a private files directory

    private class PrivateFiles(base: Context, private val directory: File) : ContextWrapper(base) {
        override fun getFilesDir(): File = directory
        override fun getDatabasePath(name: String): File = File(directory, name)
    }

    private fun services(vararg stored: MCPServerConfig): MCPRepository {
        val repository = MCPRepository(PrivateFiles(activity.applicationContext, File(scratch, unique("files"))))
        stored.forEach { assertTrue(repository.add(it)) }
        return repository
    }

    private fun service(id: String, oauth: MCPOAuthConfig? = null) = MCPServerConfig(
        id = id, url = "http://10.0.2.2:9", headers = mapOf("X-Made-Up" to "made-up-header-000"), oauth = oauth,
        createdAt = 5L,
    )

    private val madeUpOauth = MCPOAuthConfig(
        clientId = "made-up-client", authorizationEndpoint = "http://10.0.2.2:9/a", tokenEndpoint = "http://10.0.2.2:9/t",
    )

    private fun openServices(repository: MCPRepository) {
        compose.setContent { SenkoTheme { MCPIntegrationsScreen(repository, onBack = {}) } }
    }

    private fun openAdd() {
        compose.onNodeWithContentDescription(string(R.string.mcp_add)).performClick()
        compose.waitForIdle()
    }

    // Hole 5: the add and edit sheet

    @Test fun hole5_addShowsTheFormUnderTwoTabsAndTheImportTabReplacesIt() {
        openServices(services())
        assertEquals(0, count(string(R.string.mcp_add)))
        openAdd()
        assertEquals(1, count(string(R.string.mcp_add)))
        assertEquals(0, count(string(R.string.mcp_edit)))
        compose.onNodeWithContentDescription(string(R.string.common_close)).assertExists()
        text(string(R.string.mcp_tab_form)).assertExists()
        text(string(R.string.mcp_transport_stdio)).assertExists()
        assertEquals(0, count(string(R.string.mcp_import_instruction)))
        fields()[0].performTextReplacement("typed name")

        text(string(R.string.mcp_tab_import)).performClick()
        compose.waitForIdle()
        text(string(R.string.mcp_import_instruction)).assertExists()
        assertEquals(0, count(string(R.string.mcp_transport_stdio)))
        assertEquals(1, fieldCount())
        text(string(R.string.mcp_import_submit)).assertIsNotEnabled()

        fields()[0].performTextReplacement("{\"mcpServers\": {}}")

        text(string(R.string.mcp_tab_form)).performClick()
        compose.waitForIdle()
        text(string(R.string.mcp_transport_stdio)).assertExists()
        // The sheet holds both tabs' text, so what was typed in either is still there.
        fields()[0].holds("typed name")
        text(string(R.string.mcp_tab_import)).performClick()
        compose.waitForIdle()
        fields()[0].holds("{\"mcpServers\": {}}")
    }

    @Test fun hole5_theCloseButtonAndCancelLeaveWithoutSaving() {
        val repository = services()
        openServices(repository)
        openAdd()
        // An untouched sheet closes at once.
        compose.onNodeWithContentDescription(string(R.string.common_close)).performClick()
        awaitGone(string(R.string.mcp_tab_import))
        openAdd()
        fields()[0].performTextReplacement("made-up")
        fields()[1].performTextReplacement("http://10.0.2.2:9")
        // A sheet with unsaved text asks first; keeping on editing keeps the text.
        compose.onNodeWithContentDescription(string(R.string.common_close)).performClick()
        inDialog(string(R.string.mcp_discard_cancel)).performClick()
        awaitGone(string(R.string.mcp_discard_title))
        fields()[0].holds("made-up")
        text(string(R.string.cancel)).performScrollTo().performClick()
        inDialog(string(R.string.mcp_discard_confirm)).performClick()
        awaitGone(string(R.string.mcp_tab_import))
        assertEquals(0, fieldCount())
        openAdd()
        fields()[0].holds("")
        compose.runOnIdle { assertTrue(repository.servers.value.isEmpty()) }
    }

    @Test fun fix8_backOnASheetWithUnsavedTextAsksAndOnlyDiscardCloses() {
        openServices(services())
        openAdd()
        fields()[0].performTextReplacement("made-up")
        pressBack()
        // With a keyboard up, the first Back only closes the keyboard.
        if (count(string(R.string.mcp_discard_title)) == 0) pressBack()
        text(string(R.string.mcp_discard_title)).assertExists()
        pressBack()
        awaitGone(string(R.string.mcp_discard_title))
        fields()[0].holds("made-up")
        pressBack()
        if (count(string(R.string.mcp_discard_title)) == 0) pressBack()
        inDialog(string(R.string.mcp_discard_confirm)).performClick()
        awaitGone(string(R.string.mcp_tab_import))
    }

    @Test fun hole5_saveAddsTheTrimmedServiceOnceAndAnEmptyNameIsRefused() {
        val repository = services()
        openServices(repository)
        openAdd()
        text(string(R.string.mcp_form_save)).performScrollTo().performClick()
        text(string(R.string.mcp_form_error_no_name)).assertExists()
        compose.runOnIdle { assertTrue(repository.servers.value.isEmpty()) }
        fields()[0].performScrollTo().performTextReplacement("  made-up one \n")
        assertEquals(0, count(string(R.string.mcp_form_error_no_name)))
        text(string(R.string.mcp_form_save)).performScrollTo().performClick()
        text(string(R.string.mcp_form_error_no_transport)).assertExists()
        fields()[1].performScrollTo().performTextReplacement(" http://10.0.2.2:9 ")
        fields()[2].performScrollTo().performTextReplacement("X-Made-Up:  made-up-header-000 ")
        text(string(R.string.mcp_form_save)).performScrollTo().performClick()
        awaitGone(string(R.string.mcp_tab_import))
        compose.runOnIdle {
            val saved = repository.servers.value.single()
            assertEquals("made-up one", saved.id)
            assertEquals("http://10.0.2.2:9", saved.url)
            assertEquals(mapOf("X-Made-Up" to "made-up-header-000"), saved.headers)
            assertTrue(saved.enabled)
        }
        text("made-up one").assertExists()
    }

    @Test fun fix5_aNewServiceWithASavedNameIsRefusedAndTheSavedOneIsKept() {
        val id = unique("made-up")
        val repository = services(service(id))
        openServices(repository)
        openAdd()
        fields()[0].performTextReplacement(" $id ")
        fields()[1].performTextReplacement("http://10.0.2.2:10")
        text(string(R.string.mcp_form_save)).performScrollTo().performClick()
        text(string(R.string.mcp_form_error_name_taken)).assertExists()
        compose.runOnIdle { assertEquals("http://10.0.2.2:9", repository.servers.value.single().url) }
    }

    @Test fun hole5_aRowOpensTheFilledFormWithoutTabsAndWithALockedName() {
        val id = unique("made-up")
        openServices(services(service(id)))
        text(id).performClick()
        compose.waitForIdle()
        assertEquals(1, count(string(R.string.mcp_edit)))
        assertEquals(0, count(string(R.string.mcp_add)))
        assertEquals(0, count(string(R.string.mcp_tab_import)))
        assertEquals(0, count(string(R.string.mcp_tab_form)))
        compose.onNode(fieldText(id)).assertIsNotEnabled()
        // The name cannot be typed into, so the first field that can is the address.
        fields()[0].holds("http://10.0.2.2:9")
        fields()[1].holds("X-Made-Up: made-up-header-000")
        text(string(R.string.delete)).performScrollTo().assertExists()
    }

    @Test fun hole5_deleteAsksOnTheListAndOnlyDeleteRemoves() {
        val id = unique("made-up")
        val repository = services(service(id))
        openServices(repository)
        val question = string(R.string.mcp_delete_title, id)

        text(id).performClick()
        fields()[0].performTextReplacement("http://10.0.2.2:10")
        text(string(R.string.delete)).performScrollTo().performClick()
        text(question).assertExists()
        // The question takes the sheet's place.
        assertEquals(0, count(string(R.string.mcp_edit)))
        inDialog(string(R.string.cancel)).performClick()
        awaitGone(question)
        // Not deleting returns to the sheet, with what was typed before Delete.
        text(string(R.string.mcp_edit)).assertExists()
        fields()[0].holds("http://10.0.2.2:10")
        compose.runOnIdle { assertEquals(1, repository.servers.value.size) }

        text(string(R.string.delete)).performScrollTo().performClick()
        pressBack()
        awaitGone(question)
        text(string(R.string.mcp_edit)).assertExists()
        compose.runOnIdle { assertEquals(1, repository.servers.value.size) }

        text(string(R.string.delete)).performScrollTo().performClick()
        inDialog(string(R.string.delete)).performClick()
        awaitGone(question)
        compose.runOnIdle { assertTrue(repository.servers.value.isEmpty()) }
        text(string(R.string.mcp_empty_title)).assertExists()
    }

    // Holes 5 and 6: secrets in the edit form

    @Test fun hole5_theClientSecretAndTheHeaderValuesAreMaskedUntilShown() {
        val id = unique("made-up")
        val secret = "made-up-secret-${UUID.randomUUID()}"
        val headers = "X-Made-Up: made-up-header-000"
        oauthIds += id
        MCPOAuthStore.setClientSecret(activity, id, secret)
        openServices(services(service(id, madeUpOauth)))
        text(id).performClick()
        compose.waitForIdle()
        text(string(R.string.mcp_form_oauth_client_secret)).performScrollTo().assertExists()

        // The stored header values and the client secret open masked: one dot for each character.
        assertEquals(listOf(headers.length, secret.length), maskedFields().map { it.length })
        assertTrue("the secret is in no text, description, tag or state", isShownNowhere(secret))
        assertTrue("a header value is in no text, description, tag or state", isShownNowhere("made-up-header-000"))
        // The masked field still holds the stored text, so saving without a change keeps it.
        fields()[1].holds(headers)

        // The eye shows the header field and hides it again; the client secret has no eye and stays masked.
        eye(show = true).performScrollTo().performClick()
        compose.waitForIdle()
        assertEquals(listOf(secret.length), maskedFields().map { it.length })
        assertTrue(everyNode().any { it.config.getOrNull(SemanticsProperties.EditableText)?.text == headers })
        assertTrue(isShownNowhere(secret))
        eye(show = false).performClick()
        compose.waitForIdle()
        assertEquals(2, maskedFields().size)
        assertTrue(isShownNowhere("made-up-header-000"))
    }

    @Test fun hole5_headerValuesAreMaskedWhileTheyAreTypedIntoANewService() {
        openServices(services())
        openAdd()
        fields()[2].performScrollTo().performTextReplacement("X-Made-Up: made-up-header-111")
        compose.waitForIdle()
        assertEquals(listOf("X-Made-Up: made-up-header-111".length), maskedFields().map { it.length })
        assertTrue(isShownNowhere("made-up-header-111"))
        fields()[2].holds("X-Made-Up: made-up-header-111")
    }

    @Test fun hole5_aCommandServicesEnvironmentValuesAreMaskedUntilShown() {
        val id = unique("made-up")
        val stored = MCPServerConfig(id = id, command = "made-up-command", args = listOf("--one"),
            env = mapOf("MADE_UP" to "made-up-env-000"), createdAt = 5L)
        openServices(services(stored))
        text(id).performClick()
        compose.waitForIdle()
        assertEquals(listOf("MADE_UP=made-up-env-000".length), maskedFields().map { it.length })
        assertTrue(isShownNowhere("made-up-env-000"))
        eye(show = true).performScrollTo().performClick()
        compose.waitForIdle()
        assertTrue(maskedFields().isEmpty())
        assertTrue(everyNode().any { it.config.getOrNull(SemanticsProperties.EditableText)?.text == "MADE_UP=made-up-env-000" })
    }

    // Hole 6: the OAuth header row

    @Test fun hole6_theSectionOpensAndClosesAndStartsOpenOnlyForAStoredOAuthService() {
        val plain = unique("made-up-plain")
        val oauth = unique("made-up-oauth")
        openServices(services(service(plain), service(oauth, madeUpOauth)))
        val section = string(R.string.mcp_form_oauth_section)

        openAdd()
        assertEquals(0, count(string(R.string.mcp_form_oauth_authorize)))
        assertEquals(4, fieldCount())
        text(section).performScrollTo().performClick()
        compose.waitForIdle()
        assertEquals(9, fieldCount())
        text(string(R.string.mcp_form_oauth_authorize)).performScrollTo().assertExists()
        assertEquals(0, count(string(R.string.mcp_form_oauth_authorized)))
        text(section).performScrollTo().performClick()
        compose.waitForIdle()
        assertEquals(4, fieldCount())
        compose.onNodeWithContentDescription(string(R.string.common_close)).performScrollTo().performClick()
        awaitGone(section)

        text(plain).performClick()
        compose.waitForIdle()
        assertEquals(3, fieldCount())
        compose.onNodeWithContentDescription(string(R.string.common_close)).performClick()
        awaitGone(section)

        text(oauth).performClick()
        compose.waitForIdle()
        assertEquals(8, fieldCount())
        fields()[2].holds("made-up-client")
    }

    @Test fun hole6_authorizedShowsInTheRowUntilSignOut() {
        val id = unique("made-up")
        oauthIds += id
        MCPOAuthStore.setTokens(activity, id, MCPOAuthStore.StoredTokens("made-up-access-token", null, 0))
        openServices(services(service(id, madeUpOauth)))
        text(id).performClick()
        compose.waitForIdle()
        val authorized = string(R.string.mcp_form_oauth_authorized)
        assertEquals(1, count(authorized))
        val section = text(string(R.string.mcp_form_oauth_section)).performScrollTo()
        // The label sits in the section's row, also while the section is closed.
        section.performClick()
        compose.waitForIdle()
        assertEquals(3, fieldCount())
        assertEquals(1, count(authorized))
        assertTrue(everyNode().none { node -> spoken(node).any { it.contains("made-up-access-token") } })
        section.performClick()
        compose.waitForIdle()
        text(string(R.string.mcp_form_oauth_reauthorize)).performScrollTo().assertExists()
        text(string(R.string.mcp_form_oauth_sign_out)).performScrollTo().performClick()
        compose.waitForIdle()
        assertEquals(0, count(authorized))
        assertEquals(0, count(string(R.string.mcp_form_oauth_sign_out)))
        text(string(R.string.mcp_form_oauth_authorize)).performScrollTo().assertExists()
        compose.runOnIdle { assertFalse(MCPOAuthStore.isAuthorized(activity, id)) }
    }

    @Test fun review_aNewFormWithASavedServicesNameShowsNoSignInOfThatService() {
        val id = unique("made-up")
        oauthIds += id
        MCPOAuthStore.setTokens(activity, id, MCPOAuthStore.StoredTokens("made-up-access-token", null, 0))
        openServices(services(service(id, madeUpOauth)))
        openAdd()
        fields()[0].performTextReplacement(id)
        // A trip to Import JSON and back keeps the typed name; it must not borrow the saved service's sign-in.
        text(string(R.string.mcp_tab_import)).performClick()
        compose.waitForIdle()
        text(string(R.string.mcp_tab_form)).performClick()
        compose.waitForIdle()
        fields()[0].holds(id)
        text(string(R.string.mcp_form_oauth_section)).performScrollTo().performClick()
        compose.waitForIdle()
        assertEquals(0, count(string(R.string.mcp_form_oauth_authorized)))
        assertEquals(0, count(string(R.string.mcp_form_oauth_sign_out)))
        text(string(R.string.mcp_form_oauth_authorize)).performScrollTo().assertExists()
        compose.runOnIdle { assertNotNull(MCPOAuthStore.tokens(activity, id)) }
    }

    // Hole 7: the state of the import tab

    @Test fun hole7_thePreviewRunsOncePerTextAndNeverForBlankText() {
        val previewed = mutableListOf<String>()
        var done = 0
        compose.setContent {
            SenkoTheme {
                Column {
                    MCPImportTab(
                        preview = { previewed += it; if (it == "two") 2 else 0 },
                        commit = { emptyList() },
                        onDone = { done++ },
                    )
                }
            }
        }
        val submit = text(string(R.string.mcp_import_submit))
        submit.assertIsNotEnabled()
        assertEquals(0, compose.onAllNodes(hasText("server(s)", substring = true)).fetchSemanticsNodes().size)
        compose.runOnIdle { assertTrue(previewed.isEmpty()) }

        fields()[0].performTextReplacement("two")
        text(string(R.string.mcp_import_found, 2)).assertExists()
        submit.assertIsEnabled().performClick()
        // Nothing was imported: the message shows, the tab stays, and the same text is not counted again.
        text(string(R.string.mcp_import_none)).assertExists()
        compose.runOnIdle {
            assertEquals(listOf("two"), previewed)
            assertEquals(0, done)
        }
        fields()[0].holds("two")

        fields()[0].performTextReplacement("other")
        assertEquals(0, count(string(R.string.mcp_import_none)))
        text(string(R.string.mcp_import_found, 0)).assertExists()
        submit.assertIsNotEnabled()

        fields()[0].performTextReplacement(" \n ")
        assertEquals(0, compose.onAllNodes(hasText("server(s)", substring = true)).fetchSemanticsNodes().size)
        submit.assertIsNotEnabled()
        compose.runOnIdle { assertEquals(listOf("two", "other"), previewed) }
    }

    @Test fun hole7_recreationEmptiesTheTab() {
        val restoration = StateRestorationTester(compose)
        restoration.setContent {
            SenkoTheme { Column { MCPImportTab(preview = { 1 }, commit = { emptyList() }, onDone = {}) } }
        }
        fields()[0].performTextReplacement("typed and not imported")
        text(string(R.string.mcp_import_submit)).performClick()
        text(string(R.string.mcp_import_none)).assertExists()
        restoration.emulateSavedInstanceStateRestore()
        compose.waitForIdle()
        fields()[0].holds("")
        assertEquals(0, count(string(R.string.mcp_import_none)))
    }

    // Hole 8: the variable form

    private class FormProbe {
        val checkedNames = mutableListOf<String>()
        val duplicateChecks = mutableListOf<Pair<String, String?>>()
        val saved = mutableListOf<EnvVarDraft>()
        var dismissals = 0
        var valid: (String) -> Boolean = { Regex("[A-Za-z][A-Za-z0-9_]*").matches(it) }
        var duplicate: (String) -> Boolean = { false }
        var accept = true
    }

    private fun openForm(probe: FormProbe, initial: () -> EnvVarDraft) {
        compose.setContent {
            SenkoTheme {
                EnvVarFormSheet(
                    initial = initial(),
                    validKey = { probe.checkedNames += it; probe.valid(it) },
                    duplicateKey = { name, id -> probe.duplicateChecks += name to id; probe.duplicate(name) },
                    save = { probe.saved += it; probe.accept },
                    onDismiss = { probe.dismissals++ },
                )
            }
        }
    }

    @Test fun hole8_addAndEditHaveTheirOwnTitleAndButton() {
        var initial by mutableStateOf(EnvVarDraft())
        openForm(FormProbe()) { initial }
        text(string(R.string.env_var_form_add_title)).assertExists()
        text(string(R.string.env_var_add)).assertIsNotEnabled()
        text(string(R.string.common_cancel)).assertIsEnabled()
        assertEquals(3, fieldCount())
        initial = EnvVarDraft(entryId = "stored", key = "MADE_UP", value = "made-up value", note = "n")
        compose.waitForIdle()
        text(string(R.string.env_var_form_edit_title)).assertExists()
        assertEquals(0, count(string(R.string.env_var_form_add_title)))
        text(string(R.string.common_save)).assertIsEnabled()
        fields()[0].holds("MADE_UP")
        fields()[1].holds("made-up value")
        fields()[2].holds("n")
    }

    @Test fun hole8_saveNeedsANameAndNothingElse() {
        val probe = FormProbe()
        openForm(probe) { EnvVarDraft() }
        val add = text(string(R.string.env_var_add))
        fields()[1].performTextReplacement("made-up value")
        fields()[2].performTextReplacement("note")
        add.assertIsNotEnabled()
        fields()[0].performTextReplacement("  \n ")
        add.assertIsNotEnabled()
        compose.runOnIdle {
            assertTrue("a blank name is not checked", probe.checkedNames.isEmpty())
            assertTrue(probe.duplicateChecks.isEmpty())
        }
        fields()[0].performTextReplacement("x")
        add.assertIsEnabled()
        fields()[1].performTextReplacement("")
        fields()[2].performTextReplacement("")
        add.assertIsEnabled()
        fields()[0].performTextReplacement("x".repeat(3_000))
        add.assertIsEnabled()
        compose.runOnIdle { assertTrue(probe.saved.isEmpty()) }
    }

    @Test fun hole8_theNameIsUpperCasedAsTypedAndCheckedWithoutItsEnds() {
        val probe = FormProbe()
        openForm(probe) { EnvVarDraft(entryId = "stored", key = "OLD") }
        fields()[0].performTextReplacement("\n made_up \t")
        // White space is dropped as it is typed (fixed after the rewrite, quirk 13).
        fields()[0].holds("MADE_UP")
        text(string(R.string.common_save)).assertIsEnabled()
        compose.runOnIdle {
            assertEquals("MADE_UP", probe.checkedNames.last())
            assertEquals("MADE_UP" to "stored", probe.duplicateChecks.last())
        }
        text(string(R.string.common_save)).performClick()
        compose.runOnIdle {
            assertEquals(listOf(EnvVarDraft("stored", "MADE_UP", "", "")), probe.saved)
            assertEquals(1, probe.dismissals)
        }
    }

    @Test fun hole8_anInvalidOrTakenNameShowsItsMessageAndBlocksSave() {
        val probe = FormProbe()
        probe.duplicate = { it == "TAKEN" || it == "1TAKEN" }
        openForm(probe) { EnvVarDraft() }
        val add = text(string(R.string.env_var_add))
        val invalid = string(R.string.env_var_error_invalid_key)
        val taken = string(R.string.env_var_error_duplicate)
        fields()[0].performTextReplacement("made-up")
        text(invalid).assertExists()
        add.assertIsNotEnabled()
        fields()[0].performTextReplacement("two.dots")
        text(invalid).assertExists()
        fields()[0].performTextReplacement("taken")
        text(taken).assertExists()
        assertEquals(0, count(invalid))
        add.assertIsNotEnabled()
        // Both at once: the invalid message wins.
        fields()[0].performTextReplacement("1taken")
        text(invalid).assertExists()
        assertEquals(0, count(taken))
        add.assertIsNotEnabled()
        fields()[0].performTextReplacement("free")
        assertEquals(0, count(invalid))
        assertEquals(0, count(taken))
        add.assertIsEnabled()
        compose.runOnIdle { assertTrue(probe.saved.isEmpty()) }
    }

    @Test fun hole8_theValueIsMaskedUntilShownAndIsHeldAsTyped() {
        val value = "made-up value ${UUID.randomUUID()}"
        openForm(FormProbe()) { EnvVarDraft(entryId = "stored", key = "MADE_UP", value = value) }
        // Only the value is a password field; the stored value opens as one dot for each character.
        assertEquals(listOf(value.length), maskedFields().map { it.length })
        assertTrue("the value is in no text, description, tag or state", isShownNowhere(value))
        fields()[1].holds(value)

        eye(show = true).performClick()
        compose.waitForIdle()
        assertTrue(maskedFields().isEmpty())
        assertTrue(everyNode().any { it.config.getOrNull(SemanticsProperties.EditableText)?.text == value })
        eye(show = false).performClick()
        compose.waitForIdle()
        assertEquals(1, maskedFields().size)
        assertTrue(isShownNowhere(value))

        // A new value is masked while it is typed, and kept as typed.
        fields()[1].performTextReplacement(" spaced \n second line ")
        compose.waitForIdle()
        assertEquals(listOf(" spaced \n second line ".length), maskedFields().map { it.length })
        assertTrue(isShownNowhere("second line"))
        fields()[1].holds(" spaced \n second line ")
        // A line break cannot be stored: the form says so and Save waits (fixed after the rewrite, quirk 13).
        text(string(R.string.env_var_error_value_chars)).assertExists()
        text(string(R.string.common_save)).assertIsNotEnabled()
        fields()[1].performTextReplacement(" spaced\tone line ")
        assertEquals(0, count(string(R.string.env_var_error_value_chars)))
        text(string(R.string.common_save)).assertIsEnabled()
    }

    @Test fun hole8_aFormReusedForAnotherVariableIsMaskedAgain() {
        var initial by mutableStateOf(EnvVarDraft(entryId = "first", key = "MADE_UP_ONE", value = "made-up-value-one"))
        openForm(FormProbe()) { initial }
        eye(show = true).performClick()
        compose.waitForIdle()
        assertTrue(maskedFields().isEmpty())
        // The same sheet now edits another variable: its value must not open readable because the last one was shown.
        initial = EnvVarDraft(entryId = "second", key = "MADE_UP_TWO", value = "made-up-value-two")
        compose.waitForIdle()
        assertEquals(listOf("made-up-value-two".length), maskedFields().map { it.length })
        assertTrue(isShownNowhere("made-up-value-two"))
    }

    @Test fun hole8_everyTapOnAFailingSaveAsksAgainAndTheSheetStays() {
        val probe = FormProbe()
        probe.accept = false
        openForm(probe) { EnvVarDraft(key = "MADE_UP", value = "v") }
        val add = text(string(R.string.env_var_add))
        add.performClick()
        // A refused save says so (fixed after the rewrite, quirk 12); a tap after it tries again.
        text(string(R.string.env_var_save_failed)).assertExists()
        add.performClick()
        compose.runOnIdle {
            assertEquals(2, probe.saved.size)
            assertEquals(0, probe.dismissals)
        }
        text(string(R.string.common_cancel)).performClick()
        compose.runOnIdle {
            assertEquals(2, probe.saved.size)
            assertEquals(1, probe.dismissals)
        }
    }

    @Test fun hole8_recreationReturnsToTheGivenDraft() {
        val probe = FormProbe()
        val restoration = StateRestorationTester(compose)
        restoration.setContent {
            SenkoTheme {
                EnvVarFormSheet(
                    initial = EnvVarDraft(entryId = "stored", key = "MADE_UP", value = "stored value"),
                    validKey = { true }, duplicateKey = { _, _ -> false },
                    save = { probe.saved += it; true }, onDismiss = { probe.dismissals++ },
                )
            }
        }
        fields()[1].performTextReplacement("typed and not saved")
        fields()[2].performTextReplacement("typed note")
        restoration.emulateSavedInstanceStateRestore()
        compose.waitForIdle()
        fields()[1].holds("stored value")
        fields()[2].holds("")
        compose.runOnIdle { assertTrue(probe.saved.isEmpty()) }
    }

    // Permission screens: a stand-in for the owner the screens read

    private class Owner : PermissionSettingsOwner {
        val events = mutableListOf<String>()
        override val levelChanges =
            MutableStateFlow(OffloadPermissionManager.toolRegistry.associate { it.toolName to PermissionLevel.ASK_ONCE })
        override val configEnabled = MutableStateFlow(true)
        override val privileged = MutableStateFlow(ShizukuManager.Snapshot(ShizukuManager.State.NOT_INSTALLED))
        override fun levels() = levelChanges.value
        override fun setLevel(tool: String, level: PermissionLevel) { events += "level:$tool:$level" }
        override fun resetLevels() { events += "reset" }
        override fun setConfigEnabled(enabled: Boolean) { events += "config:$enabled" }
        override fun logReset() { events += "log" }
        override fun openOffloadAppInfo() { events += "app-info" }
        override fun openDefaultApps() { events += "default-apps" }
        override fun correctionEnabled() = false
        override fun setCorrectionEnabled(enabled: Boolean) { events += "voice:$enabled" }
        override fun markCorrectionPrompted() { events += "prompted" }
        override fun clearCorrection() { events += "clear" }
        override fun showCorrectionCleared() { events += "cleared" }
        override fun refreshPrivileged() { events += "refresh" }
        override fun requestPrivilegedPermission() { events += "authorize" }
        override fun openPrivilegedManager() { events += "manager" }
        override fun openInstallPage(url: String) { events += "install:$url" }
    }

    private fun openBackendPage(owner: Owner) {
        compose.setContent {
            CompositionLocalProvider(LocalPermissionSettingsOwner provides owner) {
                SenkoTheme { ShizukuPermissionScreen(onBack = {}) }
            }
        }
    }

    private fun show(owner: Owner, state: ShizukuManager.State, sui: Boolean = false) {
        owner.privileged.value = ShizukuManager.Snapshot(state, version = 13, uid = 2000, isSui = sui)
        compose.waitForIdle()
    }

    // Hole 9: title, explanation and badge of each state

    @Test fun hole9_everyStateShowsItsTitleExplanationAndBadge() {
        val owner = Owner()
        openBackendPage(owner)
        val rows = listOf(
            Triple(ShizukuManager.State.NOT_INSTALLED, R.string.shizuku_state_not_installed, R.string.shizuku_badge_not_installed) to
                R.string.shizuku_state_not_installed_subtitle,
            Triple(ShizukuManager.State.NOT_RUNNING, R.string.shizuku_state_not_running, R.string.shizuku_badge_not_running) to
                R.string.shizuku_state_not_running_subtitle,
            Triple(ShizukuManager.State.NEED_PERMISSION, R.string.shizuku_state_need_permission, R.string.shizuku_badge_need_permission) to
                R.string.shizuku_state_need_permission_subtitle,
        )
        for ((row, explanation) in rows) {
            show(owner, row.first)
            val title = text(string(row.second)).assertExists()
            val badge = text(string(row.third)).assertExists()
            val detail = text(string(explanation)).assertExists()
            assertTrue(title.top() < detail.top())
            assertTrue(badge.getUnclippedBoundsInRoot().left > title.getUnclippedBoundsInRoot().left)
        }
        show(owner, ShizukuManager.State.READY)
        // Title and badge may be the same word; both are on the page.
        val readyTitle = string(R.string.shizuku_state_ready)
        val readyBadge = string(R.string.shizuku_badge_ready)
        assertEquals(if (readyTitle == readyBadge) 2 else 1, count(readyTitle))
        assertEquals(if (readyTitle == readyBadge) 2 else 1, count(readyBadge))
        text(string(R.string.shizuku_ready_subtitle, 13, 2000)).assertExists()
        show(owner, ShizukuManager.State.READY, sui = true)
        text(string(R.string.shizuku_ready_subtitle_sui, 13, 2000)).assertExists()
        assertEquals(0, count(string(R.string.shizuku_ready_subtitle, 13, 2000)))
    }

    @Test fun hole9_eachStateOffersItsOwnButtons() {
        val owner = Owner()
        openBackendPage(owner)
        compose.runOnIdle { assertEquals(listOf("refresh"), owner.events) }
        fun tap(id: Int) { text(string(id)).performScrollTo().performClick(); compose.waitForIdle() }

        show(owner, ShizukuManager.State.NOT_INSTALLED)
        tap(R.string.shizuku_install_btn); tap(R.string.shizuku_install_btn_axmanager); tap(R.string.shizuku_install_btn_sui)
        assertEquals(0, count(string(R.string.shizuku_open_btn)))
        show(owner, ShizukuManager.State.NOT_RUNNING)
        tap(R.string.shizuku_open_btn); tap(R.string.shizuku_recheck_btn)
        assertEquals(0, count(string(R.string.shizuku_install_btn)))
        show(owner, ShizukuManager.State.NEED_PERMISSION)
        tap(R.string.shizuku_grant_btn); tap(R.string.shizuku_open_btn)
        show(owner, ShizukuManager.State.NEED_PERMISSION, sui = true)
        assertEquals(0, count(string(R.string.shizuku_open_btn)))
        text(string(R.string.shizuku_grant_footer_sui)).performScrollTo().assertExists()
        compose.runOnIdle {
            assertEquals(
                listOf(
                    "refresh",
                    "install:${ShizukuBackend.SHIZUKU_GITHUB_URL}", "install:${ShizukuBackend.AXMANAGER_GITHUB_URL}",
                    "install:${ShizukuBackend.SUI_GITHUB_URL}",
                    "manager", "refresh", "authorize", "manager",
                ),
                owner.events,
            )
        }
    }

    // Hole 10: the command groups of the ready state

    @Test fun hole10_readyListsTheTwelveGroupsInOrderWithTheirDescriptions() {
        val owner = Owner()
        openBackendPage(owner)
        show(owner, ShizukuManager.State.NOT_RUNNING)
        assertEquals(0, count("package"))
        show(owner, ShizukuManager.State.READY, sui = true)
        assertEquals(0, count(string(R.string.shizuku_open_btn)))
        val names = listOf("package", "permission", "activity", "display", "settings", "user", "network", "input",
            "notification", "file", "device", "service")
        val descriptions = listOf(
            R.string.shizuku_cap_package_desc, R.string.shizuku_cap_permission_desc, R.string.shizuku_cap_activity_desc,
            R.string.shizuku_cap_display_desc, R.string.shizuku_cap_settings_desc, R.string.shizuku_cap_user_desc,
            R.string.shizuku_cap_network_desc, R.string.shizuku_cap_input_desc, R.string.shizuku_cap_notification_desc,
            R.string.shizuku_cap_file_desc, R.string.shizuku_cap_device_desc, R.string.shizuku_cap_service_desc,
        )
        val tops = names.mapIndexed { index, name ->
            val row = text(name).assertExists().top()
            val detail = text(string(descriptions[index])).assertExists().top()
            assertTrue("$name is above its description", row < detail)
            row
        }
        assertEquals(tops.sorted(), tops)
        assertEquals(12, tops.toSet().size)
        show(owner, ShizukuManager.State.READY)
        text(string(R.string.shizuku_open_btn)).assertExists()
        assertTrue(text(string(R.string.shizuku_open_btn)).top() < text("package").top())
    }

    // Holes 11 and 12: tool titles and the backend status on the permissions page

    private fun openPermissions(owner: Owner, onBackend: () -> Unit = {}) {
        compose.setContent {
            CompositionLocalProvider(LocalPermissionSettingsOwner provides owner) {
                SenkoTheme { OffloadPermissionScreen(onBack = {}, onOpenPrivilegedBackend = onBackend) }
            }
        }
    }

    @Test fun hole11_everyListedToolShowsItsTitle() {
        openPermissions(Owner())
        val titled = mapOf(
            "calendar" to R.string.perm_tool_calendar, "location" to R.string.perm_tool_location,
            "clipboard" to R.string.perm_tool_clipboard, "contacts" to R.string.perm_tool_contacts,
            "photos" to R.string.perm_tool_photos, "videos" to R.string.videos_perm_tool,
            "sensors" to R.string.perm_tool_sensors, "nfc" to R.string.perm_tool_nfc,
            "notification" to R.string.tasks_notification_access,
            OffloadPermissionManager.BROWSER_SCRIPT_TOOL to R.string.perm_tool_browser_script,
            // Titled by their apps' names since the fix (quirk 17).
            "images" to R.string.home_images_title, "documents" to R.string.office_documents_title,
            "slides" to R.string.office_tab_slides, "sheets" to R.string.office_tab_sheets,
        )
        val listed = OffloadPermissionManager.toolRegistry
            .filter { it.showInSettings && it.category != PermissionCategory.INTEGRATIONS }
        // Twelve tools, and the notification reader the registry lists since.
        assertEquals(13, listed.size)
        for (tool in listed) {
            val title = titled[tool.toolName]?.let { string(it) } ?: tool.displayName
            assertEquals(tool.toolName, 1, count(title))
        }
        assertEquals(emptyList<String>(), listed.map { it.toolName }.filterNot { it in titled })
    }

    @Test fun hole11_theBackendGroupAndItsChoiceAreTitledByTheBackendTool() {
        val owner = Owner()
        openPermissions(owner)
        val title = string(R.string.perm_tool_shizuku_cli)
        text(title).performScrollTo().assertExists()
        assertEquals(1, count(title))
        text(string(R.string.perm_agent_policy)).performScrollTo().performClick()
        compose.waitForIdle()
        inDialog(title).assertExists()
        inDialog(string(R.string.common_cancel)).performClick()
        // The dialog closes. (The same sentence stays on the page as the notification reader's explanation.)
        compose.waitUntil(5_000) { compose.onAllNodes(hasText(string(R.string.perm_policy_detail)) and hasAnyAncestor(isDialog())).fetchSemanticsNodes().isEmpty() }
        compose.waitForIdle()
        compose.runOnIdle { assertTrue(owner.events.isEmpty()) }
    }

    @Test fun hole12_theStatusRowNamesTheBackendStateAndOpensItsPage() {
        val owner = Owner()
        var opened = 0
        openPermissions(owner) { opened++ }
        val status = mapOf(
            ShizukuManager.State.NOT_INSTALLED to R.string.shizuku_state_not_installed,
            ShizukuManager.State.NOT_RUNNING to R.string.shizuku_state_not_running,
            ShizukuManager.State.NEED_PERMISSION to R.string.shizuku_state_need_permission,
            ShizukuManager.State.READY to R.string.shizuku_state_ready,
        )
        assertEquals(ShizukuManager.State.entries.toSet(), status.keys)
        for ((state, label) in status) {
            show(owner, state)
            text(string(label)).performScrollTo().assertExists()
            status.values.filter { it != label }.forEach { assertEquals(0, count(string(it))) }
        }
        text(string(R.string.perm_system_authorization)).performScrollTo().performClick()
        compose.runOnIdle {
            assertEquals(1, opened)
            assertNull(owner.events.firstOrNull())
        }
    }

    // S3: what is copied from these screens is marked sensitive

    private fun copied(): ClipData = compose.runOnIdle {
        activity.getSystemService(ClipboardManager::class.java).primaryClip!!
    }

    private fun isMarkedSensitive(clip: ClipData) =
        clip.description.extras?.getBoolean("android.content.extra.IS_SENSITIVE") == true

    @Test fun s3_copyJsonMarksTheClipSensitive() {
        val id = unique("made-up")
        openServices(services(service(id)))
        text(id).performClick()
        compose.waitForIdle()
        text(string(R.string.mcp_export_copy)).performScrollTo().performClick()
        compose.waitForIdle()
        val clip = copied()
        // The clip is the service with its header values, so the system must not preview it.
        assertTrue(clip.getItemAt(0).text.toString().contains("made-up-header-000"))
        assertTrue("the copied JSON is marked sensitive", isMarkedSensitive(clip))
    }

    @Test fun s3_aVariableRowsCopyMarksTheClipSensitive() {
        val name = "MADE_UP_" + UUID.randomUUID().toString().take(8).uppercase()
        val repository = EnvVarRepository(PrivateFiles(activity.applicationContext, File(scratch, unique("files")).apply { mkdirs() }))
        assertTrue(repository.add(name, "made-up-value-000"))
        try {
            compose.setContent { SenkoTheme { EnvironmentVariablesScreen(repository, onBack = {}) } }
            compose.onNodeWithContentDescription(string(R.string.common_copy)).performClick()
            compose.waitForIdle()
            val clip = copied()
            assertEquals("$name=made-up-value-000", clip.getItemAt(0).text.toString())
            assertTrue("the copied variable is marked sensitive", isMarkedSensitive(clip))
        } finally {
            repository.entries.value.forEach { repository.delete(it.id) }
        }
    }

    // S4: the file "Share JSON" hands over, and the sweep when the app starts

    @Test fun s4_shareJsonHandsOverAFileFromItsOwnSweptFolder() {
        val id = unique("made-up")
        val folder = SharedSecretFiles.folder(activity.cacheDir, SharedSecretFiles.Kind.Service)
        val earlier = File(folder, "made-up-earlier-mcp.json").apply { parentFile!!.mkdirs(); writeText("{}") }
        openServices(services(service(id)))
        text(id).performClick()
        compose.waitForIdle()
        text(string(R.string.mcp_export_share)).performScrollTo().performClick()
        try {
            val staged = File(folder, "$id-mcp.json")
            compose.waitUntil(5_000) { staged.exists() }
            assertTrue(staged.readText().contains("made-up-header-000"))
            assertFalse("the file of an earlier share is gone", earlier.exists())
            assertFalse("nothing is written straight into the shared folder any more", File(activity.cacheDir, "shared/$id-mcp.json").exists())
        } finally {
            // The system's share sheet is in front; close it and leave no file behind.
            shell("input keyevent KEYCODE_BACK")
            SharedSecretFiles.sweep(activity.cacheDir)
        }
    }

    @Test fun s4_theAppSweepsSharedSecretFilesWhenItStarts() {
        val app = activity.application as SenkoApp
        // This process's start has run the sweep (it runs off the main thread, so it may still be finishing).
        compose.waitUntil(20_000) { SenkoApp.SHARED_SECRET_FILE_SWEEP in app.finishedStartupWork }
        // What the start runs removes a file older than an hour and leaves a younger one: a share made just before
        // the process was restarted may still be read by its target.
        val cache = File(scratch, unique("cache"))
        val folder = SharedSecretFiles.folder(cache, SharedSecretFiles.Kind.Service).apply { mkdirs() }
        val now = System.currentTimeMillis()
        val stale = File(folder, "made-up-stale-mcp.json").apply { writeText("{}"); setLastModified(now - 2 * 60 * 60 * 1000L) }
        val fresh = File(folder, "made-up-fresh-mcp.json").apply { writeText("{}"); setLastModified(now - 60 * 1000L) }
        assertEquals(1, app.sweepSharedSecretFilesAtStart(cache))
        assertFalse(stale.exists())
        assertTrue(fresh.exists())
    }

    // S5: "Authorize" on a service that is not saved

    /**
     * Fills a new service with made-up OAuth fields and taps Authorize while the sign-in's local port is taken, so
     * the sign-in stops before a browser opens; by then the client secret is stored, as the sign-in needs it.
     */
    private fun authorizeAnUnsavedService(id: String) {
        openAdd()
        fields()[0].performTextReplacement(id)
        fields()[1].performTextReplacement("http://10.0.2.2:9")
        text(string(R.string.mcp_form_oauth_section)).performScrollTo().performClick()
        compose.waitForIdle()
        fields()[3].performScrollTo().performTextReplacement("made-up-client")
        fields()[4].performScrollTo().performTextReplacement("made-up-secret-000")
        fields()[5].performScrollTo().performTextReplacement("http://10.0.2.2:9/a")
        fields()[6].performScrollTo().performTextReplacement("http://10.0.2.2:9/t")
        ServerSocket().use { taken ->
            taken.bind(InetSocketAddress(InetAddress.getByName("127.0.0.1"), MCPOAuthController.LOOPBACK_PORT))
            text(string(R.string.mcp_form_oauth_authorize)).performScrollTo().performClick()
            compose.waitUntil(5_000) { MCPOAuthStore.clientSecret(activity, id) != null }
            // The sign-in has answered (it could not listen), so nothing is left running.
            compose.waitUntil(5_000) {
                compose.onAllNodes(hasText("callback listener", substring = true)).fetchSemanticsNodes().isNotEmpty()
            }
        }
        compose.runOnIdle { assertEquals("made-up-secret-000", MCPOAuthStore.clientSecret(activity, id)) }
    }

    @Test fun s5_cancellingAnUnsavedServiceAfterAuthorizeLeavesNoSecretBehind() {
        val id = unique("made-up")
        oauthIds += id
        val repository = services()
        openServices(repository)
        authorizeAnUnsavedService(id)
        text(string(R.string.cancel)).performScrollTo().performClick()
        inDialog(string(R.string.mcp_discard_confirm)).performClick()
        awaitGone(string(R.string.mcp_tab_import))
        compose.runOnIdle {
            assertTrue(repository.servers.value.isEmpty())
            assertNull("no secret under a name no service has", MCPOAuthStore.clientSecret(activity, id))
            assertNull(MCPOAuthStore.tokens(activity, id))
        }
    }

    @Test fun s5_dismissingAnUnsavedServiceWithBackAfterAuthorizeLeavesNoSecretBehind() {
        val id = unique("made-up")
        oauthIds += id
        openServices(services())
        authorizeAnUnsavedService(id)
        pressBack()
        // With a keyboard up, the first Back only closes the keyboard.
        if (count(string(R.string.mcp_discard_title)) == 0) pressBack()
        inDialog(string(R.string.mcp_discard_confirm)).performClick()
        awaitGone(string(R.string.mcp_tab_import))
        compose.runOnIdle { assertNull(MCPOAuthStore.clientSecret(activity, id)) }
    }

    @Test fun s5_savingAfterAuthorizeKeepsTheSecret() {
        val id = unique("made-up")
        oauthIds += id
        val repository = services()
        openServices(repository)
        authorizeAnUnsavedService(id)
        text(string(R.string.mcp_form_save)).performScrollTo().performClick()
        awaitGone(string(R.string.mcp_tab_import))
        compose.runOnIdle {
            assertEquals(listOf(id), repository.servers.value.map { it.id })
            assertEquals("made-up-secret-000", MCPOAuthStore.clientSecret(activity, id))
        }
    }

    // S6: deleting a service removes what the encrypted store holds for it

    @Test fun s6_deletingAServiceRemovesItsClientSecretAndItsTokens() {
        val id = unique("made-up")
        val kept = unique("made-up-kept")
        oauthIds += listOf(id, kept)
        for (name in listOf(id, kept)) {
            MCPOAuthStore.setClientSecret(activity, name, "made-up-secret-000")
            MCPOAuthStore.setTokens(activity, name, MCPOAuthStore.StoredTokens("made-up-access-token", "made-up-refresh", 0))
        }
        val repository = services(service(id, madeUpOauth), service(kept, madeUpOauth))
        openServices(repository)

        // Cancel on the question removes nothing.
        text(id).performClick()
        text(string(R.string.delete)).performScrollTo().performClick()
        inDialog(string(R.string.cancel)).performClick()
        awaitGone(string(R.string.mcp_delete_title, id))
        compose.runOnIdle {
            assertEquals("made-up-secret-000", MCPOAuthStore.clientSecret(activity, id))
            assertTrue(MCPOAuthStore.isAuthorized(activity, id))
        }

        // The form is still open after Cancel, so Delete is tapped there again.
        text(string(R.string.delete)).performScrollTo().performClick()
        inDialog(string(R.string.delete)).performClick()
        awaitGone(string(R.string.mcp_delete_title, id))
        compose.runOnIdle {
            assertEquals(listOf(kept), repository.servers.value.map { it.id })
            assertNull("the client secret is gone", MCPOAuthStore.clientSecret(activity, id))
            assertNull("the tokens are gone", MCPOAuthStore.tokens(activity, id))
            // The other service keeps its own.
            assertEquals("made-up-secret-000", MCPOAuthStore.clientSecret(activity, kept))
            assertTrue(MCPOAuthStore.isAuthorized(activity, kept))
        }
    }

    // S7: the list row shows an address or a command line without what may be a secret in it

    @Test fun s7_theRowShowsTheAddressWithoutUserInfoAndWithoutQueryValues() {
        val id = unique("made-up")
        openServices(services(MCPServerConfig(id = id, createdAt = 5L,
            url = "http://made-up-user:made-up-pass@10.0.2.2:9/mcp?api_key=made-up-key-000&v=1")))
        text("http://\u2022\u2022\u2022@10.0.2.2:9/mcp?api_key=\u2022\u2022\u2022&v=\u2022\u2022\u2022").assertExists()
        for (hidden in listOf("made-up-user", "made-up-pass", "made-up-key-000")) {
            assertTrue("'$hidden' is in no text, description, tag or state", isShownNowhere(hidden))
        }
    }

    @Test fun s7_theRowShowsTheCommandLineWithoutTheValuesOfSecretFlagsAndAssignments() {
        val id = unique("made-up")
        openServices(services(MCPServerConfig(id = id, createdAt = 5L, command = "made-up-command",
            args = listOf("--api-key", "made-up-arg-000", "--port", "80", "--token=made-up-arg-111", "MADE_UP=made-up-arg-222"))))
        text("made-up-command --api-key \u2022\u2022\u2022 --port 80 --token=\u2022\u2022\u2022 MADE_UP=\u2022\u2022\u2022").assertExists()
        for (hidden in listOf("made-up-arg-000", "made-up-arg-111", "made-up-arg-222")) {
            assertTrue("'$hidden' is in no text, description, tag or state", isShownNowhere(hidden))
        }
    }

    // The services file, or pasted JSON, that does not parse: what the repository logs

    private fun repositoryLog(): String {
        val output = InstrumentationRegistry.getInstrumentation().uiAutomation.executeShellCommand("logcat -d -s MCPRepository:V")
        return ParcelFileDescriptor.AutoCloseInputStream(output).use { String(it.readBytes()) }
    }

    @Test fun log_aServicesFileThatIsNotJsonIsLoggedWithoutItsText() {
        val directory = File(scratch, unique("files"))
        val file = File(directory, "senko-global/mcp-servers/servers.json")
        file.parentFile!!.mkdirs()
        val mark = "made-up-header-" + UUID.randomUUID()
        // Cut off in the middle of a header value, as a damaged or hand-edited file can be.
        file.writeText("{\"mcpServers\":{\"made-up\":{\"url\":\"http://10.0.2.2:9\",\"headers\":{\"X-Made-Up\":\"$mark\" oops")
        shell("logcat -c")
        val repository = MCPRepository(PrivateFiles(activity.applicationContext, directory))
        assertTrue(repository.servers.value.isEmpty())
        val log = repositoryLog()
        assertTrue("the failure is logged with its class: $log", log.contains("servers.json is not valid JSON: JSONException"))
        assertFalse("the file's text is not in the log", log.contains(mark))
        assertFalse(log.contains("X-Made-Up"))
    }

    @Test fun log_pastedJsonThatDoesNotParseIsLoggedWithoutItsText() {
        val repository = services()
        val mark = "made-up-pasted-" + UUID.randomUUID()
        shell("logcat -c")
        assertTrue(repository.importJSON("{\"mcpServers\":{\"made-up\":{\"env\":{\"MADE_UP\":\"$mark\" oops").isEmpty())
        // Text that is JSON but not an object fails in another place of the parser.
        assertTrue(repository.importJSON("\"$mark\"").isEmpty())
        val log = repositoryLog()
        assertEquals("both failures are logged: $log", 2, Regex("importJSON: not valid JSON: JSONException").findAll(log).count())
        assertFalse("the pasted text is not in the log", log.contains(mark))
        assertFalse(log.contains("MADE_UP"))
    }
}
