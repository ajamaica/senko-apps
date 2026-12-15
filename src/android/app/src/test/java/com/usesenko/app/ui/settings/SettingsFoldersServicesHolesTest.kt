package com.usesenko.app.ui.settings

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Launch
import androidx.compose.material.icons.outlined.Apps
import androidx.compose.material.icons.outlined.Dns
import androidx.compose.material.icons.outlined.Fullscreen
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.outlined.Notifications
import androidx.compose.material.icons.outlined.Person
import androidx.compose.material.icons.outlined.PhoneAndroid
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material.icons.outlined.TouchApp
import androidx.compose.material.icons.outlined.Wifi
import androidx.compose.material.icons.outlined.Extension
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.Psychology
import com.usesenko.app.R
import com.usesenko.app.data.MountedFoldersStore
import com.usesenko.app.data.normalizedMountName
import com.usesenko.app.data.repository.MCPRepository.MCPServerConfig
import com.usesenko.app.mcp.oauth.MCPOAuthConfig
import com.usesenko.app.offload.ShizukuManager
import java.lang.reflect.Method
import java.lang.reflect.Modifier
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Contract around the holes described in
 * docs/cleanroom/android/settings-folders-services-holes.md.
 *
 * Holes 3, 4, 9, 10, 11 and 12 are plain code and are run here. The other
 * holes are composable code, which a JVM test cannot run;
 * SettingsFoldersServicesHolesUiTest (instrumented) drives those. The
 * `contract_` tests pin what the holes must fit into: the callable surface of
 * the ten files, the resources the holes name, and the behaviour of the state
 * owners the holes call.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class SettingsFoldersServicesHolesTest {

    // The callable surface of the ten files, as the JVM sees it. A
    // composable's own parameters come before the composer the compiler adds;
    // a Color is a long; a callback is a FunctionN.

    private fun surface(className: String): List<String> =
        Class.forName(className).declaredMethods
            .filter { Modifier.isPublic(it.modifiers) && Modifier.isStatic(it.modifiers) && !it.isSynthetic }
            .filterNot { it.name.contains("\$lambda") }
            .map(::describe)
            .sorted()

    private fun describe(method: Method): String {
        val own = method.parameterTypes.map { it.simpleName }.takeWhile { it != "Composer" }
        val composable = method.parameterTypes.any { it.simpleName == "Composer" }
        return (if (composable) "@Composable " else "") + method.name.substringBefore('-') +
            own.joinToString(", ", "(", ")") + ": " + method.returnType.simpleName
    }

    private val pkg = "com.usesenko.app.ui.settings"

    @Test fun contract_theFolderFilesExposeExactlyThisSurface() {
        assertEquals(
            listOf(
                "@Composable MountedFoldersScreen(MountedFoldersStore, Function0, Function1): void",
                "@Composable mountAccessLabel(Entry): String",
                "@Composable mountSubtitle(Entry): String",
                "defaultMountName(Uri): String",
                "mountNameForDocumentId(String): String",
            ),
            surface("$pkg.MountedFoldersScreenKt"),
        )
        assertEquals(
            listOf("@Composable MountDetailScreen(MountedFoldersStore, String, Function0, Function0): void"),
            surface("$pkg.MountDetailScreenKt"),
        )
        assertEquals(
            listOf(
                "@Composable FolderAccessPill(String, long): void",
                "@Composable FolderHeaderIcon(ImageVector): void",
                "@Composable SharedFolderAccessPill(boolean): void",
                "@Composable SharedFoldersScreen(Function0, Function1): void",
            ),
            surface("$pkg.SharedFoldersScreenKt"),
        )
    }

    @Test fun contract_theServiceFilesExposeExactlyThisSurface() {
        assertEquals(
            listOf(
                "@Composable MCPImportTab(Function1, Function1, Function0): void",
                "@Composable MCPIntegrationsScreen(MCPRepository, Function0, EnvVarRepository): void",
                "mapToLines(Map, String): String",
                "parseKeyValueLines(String, char): Map",
                "serviceRowSummary(MCPServerConfig): String",
            ),
            surface("$pkg.MCPIntegrationsScreenKt"),
        )
        assertEquals(
            listOf("@Composable IntegrationsScreen(EnvVarRepository, SkillRepository, Function0, Function0): void"),
            surface("$pkg.IntegrationsScreenKt"),
        )
        assertEquals(
            listOf(
                "@Composable EnvVarFormSheet(EnvVarDraft, Function1, Function2, Function1, Function0): void",
                "@Composable EnvironmentVariablesScreen(EnvVarRepository, Function0): void",
            ),
            surface("$pkg.EnvironmentVariablesPageKt"),
        )
    }

    @Test fun contract_thePermissionFilesExposeExactlyThisSurface() {
        assertEquals(
            listOf(
                "@Composable ShizukuPermissionScreen(Function0): void",
                "getShizukuCapabilities(): List",
            ),
            surface("$pkg.ShizukuPermissionScreenKt"),
        )
        assertEquals(
            listOf("@Composable OffloadPermissionScreen(Function0, Function0): void"),
            surface("$pkg.OffloadPermissionScreenKt"),
        )
        assertEquals(
            listOf("@Composable AppLockSettingsScreen(Function0): void"),
            surface("$pkg.AppLockSettingsScreenKt"),
        )
        // CorrectionPrivacyPage.kt compiles to this class name; the navigation host imports the function.
        assertEquals(
            listOf("@Composable SystemPermissionsScreen(Function0): void"),
            surface("$pkg.SystemPermissionsScreenKt"),
        )
    }

    // The resources the hole entries name.

    @Test fun contract_theStringsTheHolesNameExist() {
        val ids = listOf(
            // hole 3
            R.string.shared_folder_name_shared, R.string.shared_folder_name_skills,
            R.string.shared_folder_name_memory,
            // hole 5
            R.string.mcp_add, R.string.mcp_edit, R.string.mcp_tab_form, R.string.mcp_tab_import,
            R.string.common_close,
            // hole 6
            R.string.mcp_form_oauth_section, R.string.mcp_form_oauth_authorized,
            // hole 8
            R.string.env_var_form_add_title, R.string.env_var_form_edit_title, R.string.env_var_field_name,
            R.string.env_var_field_value, R.string.env_var_field_note, R.string.env_var_field_note_placeholder,
            R.string.env_var_error_invalid_key, R.string.env_var_error_duplicate, R.string.env_var_add,
            R.string.common_save, R.string.common_cancel,
            // hole 9
            R.string.shizuku_state_not_installed, R.string.shizuku_state_not_running,
            R.string.shizuku_state_need_permission, R.string.shizuku_state_ready,
            R.string.shizuku_state_not_installed_subtitle, R.string.shizuku_state_not_running_subtitle,
            R.string.shizuku_state_need_permission_subtitle, R.string.shizuku_badge_not_installed,
            R.string.shizuku_badge_not_running, R.string.shizuku_badge_need_permission,
            R.string.shizuku_badge_ready,
            // hole 10
            R.string.shizuku_cap_package_desc, R.string.shizuku_cap_permission_desc,
            R.string.shizuku_cap_activity_desc, R.string.shizuku_cap_display_desc,
            R.string.shizuku_cap_settings_desc, R.string.shizuku_cap_user_desc,
            R.string.shizuku_cap_network_desc, R.string.shizuku_cap_input_desc,
            R.string.shizuku_cap_notification_desc, R.string.shizuku_cap_file_desc,
            R.string.shizuku_cap_device_desc, R.string.shizuku_cap_service_desc,
            // hole 11
            R.string.perm_tool_calendar, R.string.perm_tool_location, R.string.perm_tool_clipboard,
            R.string.perm_tool_contacts, R.string.perm_tool_photos, R.string.videos_perm_tool,
            R.string.perm_tool_sensors, R.string.perm_tool_nfc, R.string.perm_tool_shizuku_cli,
        )
        assertTrue(ids.all { it != 0 })
        assertEquals(ids.size, ids.toSet().size)
    }

    // Hole 3: the fixed folders

    @Test fun hole3_theThreeFoldersInOrderWithEveryField() {
        val rows = SharedFolderRegistry.entries
        assertEquals(3, rows.size)
        assertEquals(
            SharedFolderEntry("shared", R.string.shared_folder_name_shared, "/var/senko/shared", true,
                Icons.Outlined.Folder),
            rows[0],
        )
        assertEquals(
            SharedFolderEntry("skills", R.string.shared_folder_name_skills, "/var/senko/skills", false,
                Icons.Outlined.Extension),
            rows[1],
        )
        assertEquals(
            SharedFolderEntry("memory", R.string.shared_folder_name_memory, "/var/senko/memory", false,
                Icons.Outlined.Psychology),
            rows[2],
        )
    }

    @Test fun hole3_theListIsBuiltOnceAndFindReadsIt() {
        assertSame(SharedFolderRegistry.entries, SharedFolderRegistry.entries)
        assertSame(SharedFolderRegistry.entries[1], SharedFolderRegistry.find("skills"))
        assertNull(SharedFolderRegistry.find("Shared"))
    }

    // Hole 4: MCPDraft.config

    private val http = 0
    private val sse = 1
    private val stdio = 2

    @Test fun hole4_aNewUrlServiceIsTrimmedAndCarriesOnlyUrlFields() {
        val draft = MCPDraft(
            name = "  made-up \n", transport = http, url = "\n http://10.0.2.2:9 \t",
            headers = "X-One: 1\n  X-Two :  two words \nbroken\n: no key\nX-One: 3\nX-Empty:",
            note = "  first line\nsecond line \n",
            command = "ignored-command", args = "ignored args", env = "IGNORED=1", startupTimeout = "30",
        )
        val config = draft.config(now = { 77L })
        assertEquals("made-up", config.id)
        assertTrue(config.enabled)
        assertEquals(77L, config.createdAt)
        assertEquals("http://10.0.2.2:9", config.url)
        assertEquals(listOf("X-One" to "3", "X-Two" to "two words", "X-Empty" to ""), config.headers.toList())
        assertEquals("first line\nsecond line", config.note)
        assertNull(config.command)
        assertEquals(emptyList<String>(), config.args)
        assertEquals(emptyMap<String, String>(), config.env)
        assertNull(config.startupTimeoutSeconds)
        assertNull(config.oauth)
        assertFalse(config.isStdio)
    }

    @Test fun hole4_sseGivesTheSameServiceAsHttp() {
        val draft = MCPDraft(name = "made-up", url = "http://10.0.2.2:9", headers = "A: 1", note = "n")
        assertEquals(draft.copy(transport = http).config { 1L }, draft.copy(transport = sse).config { 1L })
    }

    @Test fun hole4_blankOptionalTextBecomesAbsent() {
        val config = MCPDraft(name = "made-up", url = "http://10.0.2.2:9", note = " \n\t ", headers = " \n ")
            .config { 1L }
        assertNull(config.note)
        assertEquals(emptyMap<String, String>(), config.headers)
        // A blank address is "no address" (the form refuses it before this is called).
        assertNull(MCPDraft(name = "made-up", url = "  ").config { 1L }.url)
    }

    @Test fun hole4_oauthIsKeptOnlyWhenIdAndBothEndpointsAreGiven() {
        val full = MCPDraft(
            name = "made-up", url = "http://10.0.2.2:9",
            oauthClientId = " made-up-client \n", oauthClientSecret = " made-up-secret ",
            oauthAuthEndpoint = " http://10.0.2.2:9/authorize ", oauthTokenEndpoint = "\thttp://10.0.2.2:9/token\n",
            oauthScopes = "  read  write ",
        )
        assertEquals(
            MCPOAuthConfig(
                mode = "static", clientId = "made-up-client",
                authorizationEndpoint = "http://10.0.2.2:9/authorize", tokenEndpoint = "http://10.0.2.2:9/token",
                scopes = "read  write", redirectUri = null,
            ),
            full.config { 1L }.oauth,
        )
        assertNull(full.copy(oauthScopes = " \n ").config { 1L }.oauth!!.scopes)
        assertNull(full.copy(oauthClientId = "  ").config { 1L }.oauth)
        assertNull(full.copy(oauthAuthEndpoint = "").config { 1L }.oauth)
        assertNull(full.copy(oauthTokenEndpoint = "\n").config { 1L }.oauth)
        // The secret is never part of the service that is saved, exported or shown.
        assertFalse(full.config { 1L }.toString().contains("made-up-secret"))
    }

    @Test fun hole4_aCommandServiceIsTrimmedAndCarriesOnlyCommandFields() {
        val draft = MCPDraft(
            name = " made-up-local ", transport = stdio, command = "  made-up-command \n",
            args = "  --one\ttwo\nthree   four ", env = " A = 1 \nbroken\n=none\nB=x=y\nA=2",
            startupTimeout = " 45 ", note = "",
            url = "http://10.0.2.2:9", headers = "X-One: 1",
            oauthClientId = "c", oauthAuthEndpoint = "a", oauthTokenEndpoint = "t", oauthScopes = "s",
        )
        val config = draft.config { 5L }
        assertEquals("made-up-local", config.id)
        assertEquals("made-up-command", config.command)
        assertEquals(listOf("--one", "two", "three", "four"), config.args)
        assertEquals(listOf("A" to "2", "B" to "x=y"), config.env.toList())
        assertEquals(45, config.startupTimeoutSeconds)
        assertNull(config.url)
        assertEquals(emptyMap<String, String>(), config.headers)
        assertNull(config.oauth)
        assertNull(config.note)
        assertTrue(config.isStdio)
        assertNull(draft.copy(startupTimeout = "4x").config { 5L }.startupTimeoutSeconds)
        assertNull(draft.copy(startupTimeout = " ").config { 5L }.startupTimeoutSeconds)
        assertEquals(emptyList<String>(), draft.copy(args = " \n\t ").config { 5L }.args)
    }

    @Test fun hole4_anEditKeepsIdentitySwitchAndCreationTime() {
        val original = MCPServerConfig(id = "kept-id", enabled = false, createdAt = 9L, url = "http://10.0.2.2:9")
        val config = MCPDraft.from(original, "").copy(name = "typed over", note = "new")
            .config { error("an edit must not ask for the time") }
        assertEquals("kept-id", config.id)
        assertFalse(config.enabled)
        assertEquals(9L, config.createdAt)
        assertEquals("new", config.note)
    }

    @Test fun hole4_longAndOddNamesAreKeptWhole() {
        val long = "n".repeat(5_000)
        assertEquals(long, MCPDraft(name = " $long ", url = "u").config { 1L }.id)
        assertEquals("two words", MCPDraft(name = " two words ", url = "u").config { 1L }.id)
        assertEquals("two\nlines", MCPDraft(name = "\ntwo\nlines\n", url = "u").config { 1L }.id)
        val longUrl = "http://10.0.2.2:9/" + "p".repeat(5_000)
        assertEquals(longUrl, MCPDraft(name = "n", url = longUrl).config { 1L }.url)
    }

    @Test fun hole4_theTimeIsReadOnceForANewService() {
        var reads = 0
        MCPDraft(name = "made-up", url = "u").config { reads++; 3L }
        assertEquals(1, reads)
    }

    // Holes 9, 11 and 12: private lookups, reached by the names the kept calls use.

    private fun lookup(owner: String, name: String, argument: Any): Int {
        val type = if (argument is String) String::class.java else ShizukuManager.State::class.java
        val method = Class.forName("$pkg.$owner").getDeclaredMethod(name, type)
        assertTrue("$name must stay private", Modifier.isPrivate(method.modifiers))
        method.isAccessible = true
        return method.invoke(null, argument) as Int
    }

    private val notInstalled = ShizukuManager.State.NOT_INSTALLED
    private val notRunning = ShizukuManager.State.NOT_RUNNING
    private val needPermission = ShizukuManager.State.NEED_PERMISSION
    private val ready = ShizukuManager.State.READY

    @Test fun hole9_titleSubtitleAndBadgeOfEveryState() {
        val file = "ShizukuPermissionScreenKt"
        assertEquals(4, ShizukuManager.State.entries.size)
        assertEquals(
            listOf(
                R.string.shizuku_state_not_installed, R.string.shizuku_state_not_running,
                R.string.shizuku_state_need_permission, R.string.shizuku_state_ready,
            ),
            listOf(notInstalled, notRunning, needPermission, ready).map { lookup(file, "stateTitle", it) },
        )
        assertEquals(
            listOf(
                R.string.shizuku_state_not_installed_subtitle, R.string.shizuku_state_not_running_subtitle,
                R.string.shizuku_state_need_permission_subtitle,
            ),
            // The page never asks for the ready state here: its explanation carries live numbers.
            listOf(notInstalled, notRunning, needPermission).map { lookup(file, "stateSubtitle", it) },
        )
        // The ready one is the format the page fills with the version and the user id (fixed after the rewrite, 15).
        assertEquals(R.string.shizuku_ready_subtitle, lookup(file, "stateSubtitle", ready))
        assertEquals(
            listOf(
                R.string.shizuku_badge_not_installed, R.string.shizuku_badge_not_running,
                R.string.shizuku_badge_need_permission, R.string.shizuku_badge_ready,
            ),
            listOf(notInstalled, notRunning, needPermission, ready).map { lookup(file, "stateBadge", it) },
        )
    }

    @Test fun hole11_titleResourceOfEveryToolAndNoneForTheRest() {
        val file = "OffloadPermissionScreenKt"
        val expected = mapOf(
            "calendar" to R.string.perm_tool_calendar,
            "location" to R.string.perm_tool_location,
            "clipboard" to R.string.perm_tool_clipboard,
            "contacts" to R.string.perm_tool_contacts,
            "photos" to R.string.perm_tool_photos,
            "videos" to R.string.videos_perm_tool,
            "sensors" to R.string.perm_tool_sensors,
            "nfc" to R.string.perm_tool_nfc,
            "shizuku_cli" to R.string.perm_tool_shizuku_cli,
            // The four office and image tools are titled by their apps' names (fixed after the rewrite, 17).
            "images" to R.string.home_images_title,
            "documents" to R.string.office_documents_title,
            "slides" to R.string.office_tab_slides,
            "sheets" to R.string.office_tab_sheets,
        )
        for ((tool, title) in expected) assertEquals(tool, title, lookup(file, "toolTitleRes", tool))
        for (tool in listOf("", "Calendar", " calendar", "made-up")) {
            assertEquals(tool, 0, lookup(file, "toolTitleRes", tool))
        }
    }

    @Test fun hole12_statusOfEveryBackendState() {
        assertEquals(
            listOf(
                R.string.shizuku_state_not_installed, R.string.shizuku_state_not_running,
                R.string.shizuku_state_need_permission, R.string.shizuku_state_ready,
            ),
            listOf(notInstalled, notRunning, needPermission, ready)
                .map { lookup("OffloadPermissionScreenKt", "shizukuStatusRes", it) },
        )
    }

    // Hole 10: the command groups

    @Test fun hole10_twelveGroupsInOrderWithDescriptionAndIcon() {
        assertEquals(
            listOf(
                ShizukuCapability("package", R.string.shizuku_cap_package_desc, Icons.Outlined.Apps),
                ShizukuCapability("permission", R.string.shizuku_cap_permission_desc, Icons.Outlined.Lock),
                ShizukuCapability("activity", R.string.shizuku_cap_activity_desc, Icons.AutoMirrored.Outlined.Launch),
                ShizukuCapability("display", R.string.shizuku_cap_display_desc, Icons.Outlined.Fullscreen),
                ShizukuCapability("settings", R.string.shizuku_cap_settings_desc, Icons.Outlined.Settings),
                ShizukuCapability("user", R.string.shizuku_cap_user_desc, Icons.Outlined.Person),
                ShizukuCapability("network", R.string.shizuku_cap_network_desc, Icons.Outlined.Wifi),
                ShizukuCapability("input", R.string.shizuku_cap_input_desc, Icons.Outlined.TouchApp),
                ShizukuCapability("notification", R.string.shizuku_cap_notification_desc, Icons.Outlined.Notifications),
                ShizukuCapability("file", R.string.shizuku_cap_file_desc, Icons.Outlined.Folder),
                ShizukuCapability("device", R.string.shizuku_cap_device_desc, Icons.Outlined.PhoneAndroid),
                ShizukuCapability("service", R.string.shizuku_cap_service_desc, Icons.Outlined.Dns),
            ),
            ShizukuCapabilities,
        )
        assertSame(ShizukuCapabilities, ShizukuCapabilities)
    }

    // State owners the composable holes call.

    private val folder = MountedFoldersStore.Entry(
        id = "folder-id", name = "Made Up", sourceDisplayName = "Made Up", treeUri = "content://made-up/tree/1",
    )

    @Test fun contract_folderNamesAreTrimmedCutAt64AndOtherwiseKept() {
        assertEquals("Made Up", normalizedMountName("\n  Made Up \t"))
        assertEquals("x".repeat(64), normalizedMountName("x".repeat(300)))
        // A line break inside a name becomes one space (fixed after the rewrite, quirk 4).
        assertEquals("a b", normalizedMountName("a\nb"))
        assertEquals("a b", normalizedMountName("a \r\n\n b"))
        assertEquals("a b", normalizedMountName("a b"))
        for (refused in listOf("", " \n ", ".", " .. ", "a/b", "a\u0000b")) assertNull(normalizedMountName(refused))
    }

    @Test fun contract_theReadOnlySwitchWritesOnlyOnSaveAndOnlyWhenItChanged() = runTest {
        val calls = mutableListOf<String>()
        val rename: suspend (String, String) -> Boolean = { id, name -> calls += "rename:$id:$name"; true }
        val write: suspend (String, Boolean) -> Boolean = { id, allow -> calls += "write:$id:$allow"; true }
        assertTrue(saveFolderDraft(folder, folder.name, true, rename, write))
        assertEquals(emptyList<String>(), calls)
        assertTrue(saveFolderDraft(folder, folder.name, false, rename, write))
        assertEquals(listOf("write:folder-id:false"), calls)
        calls.clear()
        assertTrue(saveFolderDraft(folder.copy(userAllowWrite = false), " Renamed ", true, rename, write))
        assertEquals(listOf("rename:folder-id:Renamed", "write:folder-id:true"), calls)
    }

    @Test fun contract_aNewFolderDraftAllowsChangesAndConnectsOnce() = runTest {
        val draft = AddFolderDraft("content://made-up/tree/1", "Made Up")
        assertEquals("Made Up", draft.name)
        assertTrue(draft.allowWrite)
        assertFalse(draft.busy)
        assertNull(draft.error)
        var adds = 0
        var connected = 0
        draft.connect(this, "failed", add = { adds++; folder }, onConnected = { connected++ })
        assertTrue(draft.busy)
        runCurrent()
        assertEquals(1, adds)
        assertEquals(1, connected)
        assertFalse(draft.busy)
        assertNull(draft.error)
        draft.connect(this, "failed", add = { throw IllegalStateException("made-up") }, onConnected = { connected++ })
        runCurrent()
        assertEquals("failed", draft.error)
        assertEquals(1, connected)
    }

    @Test fun contract_theServiceFormRefusesAMissingNameThenAMissingAddress() {
        assertEquals(R.string.mcp_form_error_no_name, MCPDraft().validationError())
        assertEquals(R.string.mcp_form_error_no_name, MCPDraft(name = " \n ", url = "u").validationError())
        assertEquals(R.string.mcp_form_error_no_transport, MCPDraft(name = "n", url = " \n").validationError())
        assertEquals(
            R.string.mcp_form_error_no_transport,
            MCPDraft(name = "n", transport = stdio, url = "u", command = " ").validationError(),
        )
        assertNull(MCPDraft(name = "n", transport = sse, url = "u").validationError())
        assertNull(MCPDraft(name = "n", transport = stdio, command = "c").validationError())
        // No length and no shape of the address are checked.
        assertNull(MCPDraft(name = "n".repeat(5_000), url = "not an address").validationError())
    }

    @Test fun contract_anEditFormIsFilledFromTheStoredService() {
        val url = MCPServerConfig(
            id = "made-up", note = "n", url = "http://10.0.2.2:9", headers = linkedMapOf("A" to "1", "B" to "two"),
            oauth = MCPOAuthConfig(clientId = "c", authorizationEndpoint = "a", tokenEndpoint = "t", scopes = "s"),
        )
        val draft = MCPDraft.from(url, "made-up-secret")
        assertSame(url, draft.original)
        assertEquals("made-up", draft.name)
        assertEquals(http, draft.transport)
        assertEquals("A: 1\nB: two", draft.headers)
        assertEquals(listOf("c", "made-up-secret", "a", "t", "s"),
            listOf(draft.oauthClientId, draft.oauthClientSecret, draft.oauthAuthEndpoint, draft.oauthTokenEndpoint,
                draft.oauthScopes))
        val command = MCPServerConfig(
            id = "local", command = "run", args = listOf("--a", "b"), env = linkedMapOf("K" to "v", "L" to "w"),
            startupTimeoutSeconds = 12,
        )
        val local = MCPDraft.from(command, "")
        assertEquals(stdio, local.transport)
        assertEquals("run", local.command)
        assertEquals("--a b", local.args)
        assertEquals("K=v\nL=w", local.env)
        assertEquals("12", local.startupTimeout)
        assertEquals(MCPDraft(), MCPDraft.from(null, ""))
    }

    @Test fun contract_savingAUrlServiceWithoutOauthClearsTheStoredSecret() {
        val draft = MCPDraft(name = "made-up", url = "u", oauthClientSecret = "made-up-secret")
        val secrets = mutableListOf<Pair<String, String?>>()
        assertTrue(draft.save(draft.config { 1L }, { id, value -> secrets += id to value }, add = { true },
            update = { error("a new service is added") }))
        assertEquals(listOf<Pair<String, String?>>("made-up" to null), secrets)
        val withOauth = draft.copy(oauthClientId = "c", oauthAuthEndpoint = "a", oauthTokenEndpoint = "t",
            oauthClientSecret = "  ")
        secrets.clear()
        withOauth.save(withOauth.config { 1L }, { id, value -> secrets += id to value }, add = { true },
            update = { true })
        assertEquals(listOf<Pair<String, String?>>("made-up" to null), secrets)
    }

    @Test fun contract_keyValueTextRoundTrips() {
        assertEquals(mapOf("A" to "b:c"), parseKeyValueLines("A: b:c", ':'))
        assertEquals(emptyMap<String, String>(), parseKeyValueLines("no separator\n:x\n   ", ':'))
        assertEquals("", mapToLines(null, "="))
        assertEquals("", mapToLines(emptyMap(), "="))
        val text = mapToLines(linkedMapOf("A" to "1", "B" to "2"), ": ")
        assertEquals(linkedMapOf("A" to "1", "B" to "2"), parseKeyValueLines(text, ':'))
    }

    @Test fun contract_aVariableDraftHandsItsTextOverUnchanged() {
        val calls = mutableListOf<List<String>>()
        val draft = EnvVarDraft(key = " MADE_UP \n", value = " made-up value \n", note = " n ")
        assertTrue(draft.save(add = { k, v, n -> calls += listOf(k, v, n); true },
            update = { _, _, _, _ -> error("a new variable is added") }))
        assertEquals(listOf(listOf(" MADE_UP \n", " made-up value \n", " n ")), calls)
        assertEquals(EnvVarDraft(), EnvVarDraft(entryId = null, key = "", value = "", note = ""))
    }
}
