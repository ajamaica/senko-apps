@file:JvmName("AppNavigationKt")

package com.usesenko.app.ui.navigation

import androidx.compose.animation.AnimatedContentTransitionScope
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.ui.Modifier
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.withResumed
import androidx.navigation.NavBackStackEntry
import androidx.navigation.NavHostController
import androidx.navigation.NavType
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.dialog
import androidx.navigation.navArgument
import com.usesenko.app.SenkoApp
import com.usesenko.app.backup.BackupHistory
import com.usesenko.app.data.repository.*
import com.usesenko.app.deeplink.DeepLinkAction
import com.usesenko.app.deeplink.DeepLinkCoordinator
import com.usesenko.app.main.MainDeepLinks
import com.usesenko.app.suggestions.SuggestionRoute
import com.usesenko.app.suggestions.SuggestionTap
import com.usesenko.app.webhooks.WebhookTap
import com.usesenko.app.ui.theme.LocalReduceMotion
import com.usesenko.app.ui.theme.SenkoMotion
import com.usesenko.app.ui.scheduled.TaskEditorPrefill
import com.usesenko.app.diagnostics.HangDetector
import com.usesenko.app.diagnostics.LaunchCycleBeacon
import com.usesenko.app.crash.CrashFrequencyDetector
import com.usesenko.app.share.ShareCoordinator
import com.usesenko.app.sandbox.RootfsManager
import com.usesenko.app.sandbox.TerminalSession
import com.usesenko.app.ui.sandbox.*
import com.usesenko.app.ui.scheduled.ScheduledTaskEditScreen
import com.usesenko.app.ui.scheduled.ScheduledTaskRunsScreen
import com.usesenko.app.ui.scheduled.ScheduledTasksScreen
import com.usesenko.app.ui.settings.*
import com.usesenko.app.ui.webhooks.WebhookTaskEditScreen
import com.usesenko.app.ui.settings.backup.BackupAndRestoreScreen
import com.usesenko.app.ui.settings.backup.BackupHistoryDetailScreen
import com.usesenko.app.ui.onboarding.OnboardingModelSelectionScreen
import com.usesenko.app.ui.terminal.TerminalScreen
import java.io.File
import java.util.UUID
import kotlinx.coroutines.flow.first

/** Preview selection intentionally survives dismissal, as does a supplied browser. */
object FilePreviewHolder {
    var currentItem: FileItem? = null
    var fileBrowserViewModel: FileBrowserViewModel? = null
}

// A screen arrives over the emphasized duration, the one it replaces leaves over the standard one.
private const val ARRIVAL_MS = SenkoMotion.EMPHASIZED
private const val DEPARTURE_MS = SenkoMotion.STANDARD
private const val REDUCED_MOTION_FADE_MS = SenkoMotion.QUICK

private fun requiredText(name: String) = navArgument(name) { type = NavType.StringType }
private fun optionalText(name: String) = navArgument(name) {
    type = NavType.StringType
    nullable = true
    defaultValue = null
}
private fun NavBackStackEntry.text(name: String): String = requireNotNull(arguments?.getString(name))

private suspend fun preferredStartupRoute(
    context: android.content.Context,
    chats: ChatRepository,
    providers: ProviderRepository,
): String? {
    if (HangDetector.shouldForceHomeOnLaunch(context) ||
        CrashFrequencyDetector.shouldForceHomeOnLaunch(context) ||
        LaunchCycleBeacon.shouldForceHomeOnLaunch()) return null
    val preference = getAppearancePrefs(context).getInt(KEY_LAUNCH_SESSION, 3)
    if (preference == 3) return null
    val latest = chats.observeSessions().first().maxByOrNull { it.updatedAt }
    if (latest == null && providers.instances.isEmpty()) return null
    val session = when {
        preference == 2 -> "__new__${UUID.randomUUID()}"
        latest == null -> return null
        preference == 1 -> latest.id
        System.currentTimeMillis() - latest.updatedAt < 15 * 60_000L -> latest.id
        else -> "__new__${UUID.randomUUID()}"
    }
    return Routes.chat(session)
}

@Composable
fun AppNavigation(
    chatRepository: ChatRepository,
    providerRepository: ProviderRepository,
    envVarRepository: EnvVarRepository?,
    skillRepository: SkillRepository?,
    mcpRepository: MCPRepository?,
    memoryRepository: MemoryRepository?,
    navController: NavHostController,
    initialDeepLink: DeepLinkAction?,
) {
    val context = LocalContext.current
    val back: () -> Unit = { navController.safePopBackStack(); Unit }
    val open: (String) -> Unit = { navController.safeNavigate(it) }
    val preview: (FileItem) -> Unit = { item ->
        // A document or spreadsheet in Documents opens in its editor, as a chat link to it does.
        if (!PreviewOpenInApp.openLibraryFile(context, item)) {
            FilePreviewHolder.currentItem = item
            open(Routes.FILE_PREVIEW)
        }
    }
    val browse: (FileBrowserViewModel) -> Unit = { browser ->
        FilePreviewHolder.fileBrowserViewModel = browser
        open(Routes.FILE_BROWSER)
    }
    val openSession: (String) -> Unit = { open(Routes.chat(it)) }

    // Keep the initial destination stable across recompositions. These actions
    // enter chat directly, without putting Home beneath the new conversation.
    val initialDraftId = remember { newDraftSessionId() }
    val initialRoute = remember {
        when (initialDeepLink) {
            DeepLinkAction.NewChat, DeepLinkAction.NewVoiceChat, DeepLinkAction.NewCameraChat -> Routes.chat(initialDraftId)
            is DeepLinkAction.NewPromptChat -> DeepLinkCoordinator.promptDraftRoute(initialDeepLink.text, fromOutside = true)
            is DeepLinkAction.NewTaskChat -> DeepLinkCoordinator.taskDraftRoute(initialDeepLink.taskId)
            is DeepLinkAction.OpenHtmlPreview -> Routes.chat(initialDeepLink.sessionId)
            else -> Routes.SESSION_LIST
        }
    }

    LaunchedEffect(Unit) {
        // The start destination resumes after this effect starts, and forward navigation needs a
        // resumed entry, so a link followed at once was dropped and a cold link landed on Home.
        suspend fun follow(route: String) =
            navController.currentBackStackEntryFlow.first().lifecycle.withResumed { open(route) }
        when (val action = initialDeepLink) {
            DeepLinkAction.NewVoiceChat -> DeepLinkCoordinator.setPendingChatAction(DeepLinkCoordinator.ChatAction.START_VOICE, initialDraftId)
            DeepLinkAction.NewCameraChat -> DeepLinkCoordinator.setPendingChatAction(DeepLinkCoordinator.ChatAction.OPEN_CAMERA, initialDraftId)
            is DeepLinkAction.OpenArtifact -> DeepLinkCoordinator.openArtifact(action.id)
            is DeepLinkAction.CreateEnvironmentVariable -> {
                DeepLinkCoordinator.setPendingEnvVarCreate(action.key, action.value, action.note)
                follow(Routes.ENV_VARS)
            }
            is DeepLinkAction.OpenSettingsScreen -> follow(action.route)
            DeepLinkAction.OpenPermissionSettings -> follow(Routes.PERMISSIONS)
            is DeepLinkAction.OpenSession -> openSession(action.sessionId)
            is DeepLinkAction.OpenTerminal -> {
                com.usesenko.app.sandbox.TerminalStartFolder.pending = action.directory
                follow(Routes.terminal(initCommand = action.initCommand))
            }
            is DeepLinkAction.OpenHtmlPreview -> DeepLinkCoordinator.setPendingHtmlPreview(action.sessionId, action.resourcePath, action.title)
            // The app starts at Home as usual; the link resolves off the main thread, then navigates.
            is DeepLinkAction.Suggestion -> when (val route = SuggestionTap.resolve(context, action)) {
                is SuggestionRoute.SendNewChat -> follow(MainDeepLinks.sendingDraftRoute(route.prompt, send = true))
                is SuggestionRoute.DraftNewChat -> follow(MainDeepLinks.sendingDraftRoute(route.prompt, send = false))
                is SuggestionRoute.OpenSession -> follow(Routes.chat(route.id))
                is SuggestionRoute.RoutineEditor -> {
                    TaskEditorPrefill.pending = MainDeepLinks.routineTask(route)
                    follow(Routes.scheduledTaskEdit())
                }
                SuggestionRoute.Home -> Unit
            }
            is DeepLinkAction.Webhook -> MainDeepLinks.followWebhook(
                WebhookTap.resolve(context, action.webhookId, action.eventId, trusted = false),
            ) { route, _ -> follow(route) }
            is DeepLinkAction.JoinGroupChat -> com.usesenko.app.peoplechat.PeopleChatStore.get(context).openInvite(action.code)
            else -> Unit
        }
        if (initialDeepLink == null || initialDeepLink == DeepLinkAction.Unknown) {
            preferredStartupRoute(context, chatRepository, providerRepository)?.let { navController.navigate(it) }
        }
        // Start collecting after preference resolution, so a cold share cannot
        // insert a second draft underneath the restored conversation.
        ShareCoordinator.bufferVersion.collect { version ->
            if (version > 0 && navController.currentDestination?.route == Routes.SESSION_LIST) {
                navController.navigate(Routes.chat("__new__${UUID.randomUUID()}"))
            }
        }
    }

    // Reduced motion: screens cross-fade in place. Still transitions, so predictive back keeps seeking them.
    val reduceMotion = LocalReduceMotion.current
    NavHost(
        navController = navController,
        startDestination = initialRoute,
        modifier = Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background),
        enterTransition = {
            if (reduceMotion) SenkoMotion.fadeIn(REDUCED_MOTION_FADE_MS) else
                slideIntoContainer(AnimatedContentTransitionScope.SlideDirection.Start, SenkoMotion.tween(ARRIVAL_MS)) +
                    SenkoMotion.fadeIn(ARRIVAL_MS)
        },
        exitTransition = {
            if (reduceMotion) SenkoMotion.fadeOut(REDUCED_MOTION_FADE_MS) else
                slideOutOfContainer(AnimatedContentTransitionScope.SlideDirection.Start, SenkoMotion.tween(DEPARTURE_MS)) +
                    SenkoMotion.fadeOut(DEPARTURE_MS)
        },
        popEnterTransition = {
            if (reduceMotion) SenkoMotion.fadeIn(REDUCED_MOTION_FADE_MS) else
                slideIntoContainer(AnimatedContentTransitionScope.SlideDirection.End, SenkoMotion.tween(ARRIVAL_MS)) +
                    SenkoMotion.fadeIn(ARRIVAL_MS)
        },
        popExitTransition = {
            if (reduceMotion) SenkoMotion.fadeOut(REDUCED_MOTION_FADE_MS) else
                slideOutOfContainer(AnimatedContentTransitionScope.SlideDirection.End, SenkoMotion.tween(DEPARTURE_MS)) +
                    SenkoMotion.fadeOut(DEPARTURE_MS)
        },
    ) {
        composable(Routes.SESSION_LIST) {
            ChatSplitScaffoldRoute(null, navController, chatRepository, providerRepository,
                memoryRepository, skillRepository, mcpRepository)
        }
        composable(Routes.CHAT, arguments = listOf(requiredText("sessionId"))) { entry ->
            ChatSplitScaffoldRoute(entry.text("sessionId"), navController, chatRepository, providerRepository,
                memoryRepository, skillRepository, mcpRepository)
        }
        composable(Routes.SETTINGS) {
            SettingsScreen(onBack = back, onNavigate = { open(it.appRoute()) })
        }
        composable(Routes.PROVIDER_LIST) {
            ProviderListScreen(providerRepository, back, { open(Routes.ADD_PROVIDER) },
                { open(Routes.providerDetail(it)) }, { open(Routes.shadowVoiceDetail(it)) },
                onLocalModels = { open(Routes.LOCAL_MODELS) })
        }
        composable(Routes.LOCAL_MODELS) { LocalModelsScreen(providerRepository, back) }
        composable(Routes.ADD_PROVIDER) { AddProviderScreen(providerRepository, back, back) }
        composable(Routes.CONNECT_OPENAI) { AddProviderScreen(providerRepository, back, back, connectOpenAI = true) }
        composable(Routes.PROVIDER_DETAIL, arguments = listOf(requiredText("instanceId"))) { entry ->
            val id = entry.text("instanceId")
            val config by providerRepository.config.collectAsState()
            if (config.instances.any { it.id == id && it.providerType == com.usesenko.app.data.model.ProviderType.onDevice }) {
                LocalModelsScreen(providerRepository, back)
                return@composable
            }
            ProviderDetailScreen(id, providerRepository, back,
                onModelEntryClick = { open(Routes.modelEntryDetail(id, it)) },
                onAddCustomModel = { open(Routes.addCustomModel(id)) },
                onVoiceServiceClick = { open(Routes.shadowVoiceDetail(it)) })
        }
        composable(Routes.SHADOW_VOICE_DETAIL, arguments = listOf(requiredText("instanceId"))) { entry ->
            ShadowVoiceDetailScreen(entry.text("instanceId"), providerRepository, back)
        }
        composable(Routes.MODEL_ENTRY_DETAIL, arguments = listOf(requiredText("instanceId"), requiredText("entryId"))) { entry ->
            ModelEntryDetailScreen(entry.text("instanceId"), entry.text("entryId"), providerRepository, back)
        }
        composable(Routes.ADD_CUSTOM_MODEL, arguments = listOf(requiredText("instanceId"))) { entry ->
            AddCustomModelScreen(entry.text("instanceId"), providerRepository, back)
        }
        composable(Routes.MODEL_GROUPS) {
            ModelGroupsScreen(providerRepository, back, { open(Routes.modelGroupDetail(it)) },
                { open(Routes.ADD_MODELS_TO_AGENT_LOOP) }, { open(Routes.ADD_GROUPS_TO_AGENT_LOOP) })
        }
        composable(Routes.MODEL_GROUP_DETAIL, arguments = listOf(requiredText("groupId"))) { entry ->
            val id = entry.text("groupId")
            ModelGroupDetailScreen(id, providerRepository, back, { open(Routes.addModelsToGroup(id)) })
        }
        composable(Routes.ADD_MODELS_TO_GROUP, arguments = listOf(requiredText("groupId"))) { entry ->
            AddModelsToGroupScreen(entry.text("groupId"), providerRepository, back)
        }
        composable(Routes.ADD_MODELS_TO_AGENT_LOOP) { AddAgentLoopModelsScreen(providerRepository, back) }
        composable(Routes.ADD_GROUPS_TO_AGENT_LOOP) { AddAgentLoopGroupsScreen(providerRepository, back) }
        composable(Routes.AGENT_LOOP_MODELS) { LaunchedEffect(Unit) { navController.popBackStack() } }
        composable(Routes.STORAGE) {
            StorageManagementScreen(chatRepository.dao, back, { open(Routes.ROOTFS_MANAGEMENT) },
                { open(Routes.sessionStorageDetail(it)) })
        }
        composable(Routes.SESSION_STORAGE_DETAIL, arguments = listOf(requiredText("sessionId"))) { entry ->
            SessionStorageDetailScreen(entry.text("sessionId"), chatRepository.dao, back) { path ->
                browse(FileBrowserViewModel(File(path), rootLabel = context.getString(com.usesenko.app.R.string.storage_session_files_root),
                    displayLinuxPrefix = "/var/senko"))
            }
        }
        composable(Routes.BACKUP) {
            BackupAndRestoreScreen(back) { open("${Routes.BACKUP_HISTORY_DETAIL}/$it") }
        }
        composable("${Routes.BACKUP_HISTORY_DETAIL}/{recordId}", arguments = listOf(requiredText("recordId"))) { entry ->
            val id = entry.text("recordId")
            val history = remember(context) { BackupHistory.get(context) }
            // Keep the displayed record through its exit transition. Removing
            // it must not turn that outgoing screen into a second Back action.
            val record = remember(history, id) { history.records().firstOrNull { it.id == id } }
            if (record == null) {
                LaunchedEffect(entry) {
                    if (navController.currentBackStackEntry == entry) navController.popBackStack()
                }
            } else {
                BackupHistoryDetailScreen(record, back, onRemove = { history.remove(id); back() })
            }
        }
        composable(Routes.ROOTFS_MANAGEMENT) {
            RootfsManagementScreen(back, { open(Routes.FILE_BROWSER) },
                { open(Routes.mirrorCategoryDetail(it.key)) })
        }
        composable(Routes.MIRROR_CATEGORY_DETAIL, arguments = listOf(requiredText("categoryKey"))) { entry ->
            MirrorCatalog.categoryFromKey(entry.text("categoryKey"))?.let { MirrorCategoryDetailScreen(it, back) }
        }
        composable(Routes.FILE_BROWSER) {
            val browser = remember {
                FilePreviewHolder.fileBrowserViewModel ?: FileBrowserViewModel(
                    RootfsManager.getInstance(context).rootfsDir, rootLabel = "/", linuxRootPath = "/",
                    appContext = context.applicationContext)
            }
            FileBrowserScreen(browser, back, preview)
        }
        composable(Routes.CHAT_FILES, arguments = listOf(optionalText("sessionId"))) { entry ->
            val session = entry.arguments?.getString("sessionId")
            val browser = remember(session) {
                val root = RootfsManager.getInstance(context).rootfsDir
                FileBrowserViewModel(root, initialPath = File(root, "var/senko"), rootLabel = "/",
                    linuxRootPath = "/", sessionId = session, appContext = context.applicationContext)
            }
            FileBrowserScreen(browser, back, preview)
        }
        dialog(Routes.FILE_PREVIEW, dialogProperties = DialogProperties(
            usePlatformDefaultWidth = false, decorFitsSystemWindows = false,
        )) {
            FilePreviewHolder.currentItem?.let { FilePreviewScreen(it, back) }
        }
        composable(Routes.TERMINAL, arguments = listOf(optionalText("initCommand"), optionalText("sessionId"))) { entry ->
            val session = entry.arguments?.getString("sessionId")
            val terminal = remember { TerminalSession(context) }
            DisposableEffect(terminal) { onDispose { terminal.stop() } }
            TerminalScreen(terminal, back,
                onBrowseFiles = {
                    val root = RootfsManager.getInstance(context).rootfsDir
                    val directory = if (session == null) "root" else "var/senko"
                    browse(FileBrowserViewModel(root, initialPath = File(root, directory), rootLabel = "/", linuxRootPath = "/",
                        sessionId = session, appContext = context.applicationContext))
                },
                onDeviceEnvironment = { open(Routes.ROOTFS_MANAGEMENT) },
                initCommand = entry.arguments?.getString("initCommand"),
                sessionId = session,
                directory = remember { com.usesenko.app.sandbox.TerminalStartFolder.take() }.takeIf { session == null })
        }
        composable(Routes.ENV_VARS) { envVarRepository?.let { EnvironmentVariablesScreen(it, back) } }
        composable(Routes.INTEGRATIONS) {
            if (envVarRepository != null && skillRepository != null) {
                IntegrationsScreen(envVarRepository, skillRepository, back, { open(Routes.ENV_VARS) })
            }
        }
        if (com.usesenko.app.code.core.CodeFeature.isEnabled) {
            composable(Routes.BUILD_MACHINES) { com.usesenko.app.code.run.BuildMachinesRoute(back) }
        }
        composable(Routes.SKILLS) {
            skillRepository?.let {
                SkillsManagementScreen(it, back, { id -> open(Routes.skillDetail(id)) }, { open(Routes.SENKO_SKILLS_BROWSER) })
            }
        }
        composable(Routes.SKILL_DETAIL, arguments = listOf(requiredText("skillId"))) { entry ->
            skillRepository?.let {
                SkillDetailScreen(entry.text("skillId"), it, back, { id, path -> open(Routes.skillFile(id, path)) })
            }
        }
        composable(Routes.SKILL_FILE, arguments = listOf(requiredText("skillId"), requiredText("relativePath"))) { entry ->
            skillRepository?.let {
                SkillFileViewerScreen(entry.text("skillId"), entry.text("relativePath"), it, back)
            }
        }
        composable(Routes.SENKO_SKILLS_BROWSER) { skillRepository?.let { SenkoSkillsBrowserScreen(it, back) } }
        composable(Routes.MEMORY) {
            memoryRepository?.let { MemoryManagementScreen(it, back, { name, global -> open(Routes.memoryFileEdit(name, global)) }) }
        }
        composable(Routes.MEMORY_FILE_EDIT, arguments = listOf(requiredText("fileName"), navArgument("isGlobal") { type = NavType.BoolType })) { entry ->
            memoryRepository?.let { MemoryFileEditScreen(entry.text("fileName"), entry.arguments!!.getBoolean("isGlobal"), it, back) }
        }
        composable(Routes.MCP) { mcpRepository?.let { MCPIntegrationsScreen(it, back, envVarRepository) } }
        composable(Routes.SOUL) { SoulSettingsScreen(back) }
        composable(Routes.PERMISSIONS) { OffloadPermissionScreen(back, { open(Routes.SHIZUKU) }) }
        composable(Routes.SHIZUKU) { ShizukuPermissionScreen(back) }
        composable(Routes.SYSTEM_PERMISSIONS) { SystemPermissionsScreen(back) }
        composable(Routes.USAGE_STATS) {
            val config by providerRepository.config.collectAsState()
            UsageStatsScreen(chatRepository.dao, config, back)
        }
        composable(Routes.PUBLISHED_APPS) { entry ->
            val fromHome = remember(entry) { navController.previousBackStackEntry?.destination?.route == Routes.SESSION_LIST }
            com.usesenko.app.publish.PublishedAppsScreen(back, fromHome = fromHome)
        }
        composable(Routes.LOGS) { LogManagementScreen(back, { open(Routes.logDetail(it)) }) }
        composable(Routes.LOG_DETAIL, arguments = listOf(requiredText("fileName"))) { entry -> LogDetailScreen(entry.text("fileName"), back) }
        composable(Routes.APPEARANCE) { AppearanceScreen(back) }
        composable(Routes.CHAT_PREFERENCES) { ChatPreferencesScreen(back) }
        composable(Routes.BACKGROUND) { BackgroundSettingsScreen(back) }
        composable(Routes.APP_LOCK) { com.usesenko.app.ui.settings.AppLockSettingsScreen(back) }
        composable(Routes.ABOUT) { AboutScreen(back, { open(Routes.LICENSES) }) }
        composable(Routes.LICENSES) { LicensesScreen(back) }
        composable(Routes.ONBOARDING_MODELS) { OnboardingModelSelectionScreen(providerRepository, back) }
        composable(Routes.MOUNTED_FOLDERS) {
            val store = (context.applicationContext as SenkoApp).mountedFoldersStore
            MountedFoldersScreen(store, back, { open(Routes.mountedFoldersDetail(it)) })
        }
        composable(Routes.MOUNTED_FOLDERS_DETAIL, arguments = listOf(requiredText("mountId"))) { entry ->
            val store = (context.applicationContext as SenkoApp).mountedFoldersStore
            val id = entry.text("mountId")
            MountDetailScreen(store, id, back) {
                val mount = store.entries.value.firstOrNull { it.id == id }
                // The folder as the kernel would mount it now: grant held, address resolved now.
                // The path kept in the store file is not opened.
                mount?.let { com.usesenko.app.sandbox.SandboxKernel.connectedFolderHostPath(context, it.id) }
                    ?.let { browse(FileBrowserViewModel(File(it), rootLabel = mount.name)) }
            }
        }
        composable(Routes.SHARED_FOLDERS) { SharedFoldersScreen(back, { open(Routes.sharedFoldersDetail(it)) }) }
        composable(Routes.SHARED_FOLDERS_DETAIL, arguments = listOf(requiredText("folderId"))) { entry ->
            val id = entry.text("folderId")
            SharedFolderDetailScreen(id, back) {
                SharedFolderRegistry.find(id)?.let { folder ->
                    val root = RootfsManager.getInstance(context).rootfsDir
                    browse(FileBrowserViewModel(File(root, folder.linuxPath.removePrefix("/")),
                        rootLabel = context.getString(folder.nameRes), linuxRootPath = folder.linuxPath,
                        appContext = context.applicationContext))
                }
            }
        }
        composable(Routes.SCHEDULED_TASKS) {
            ScheduledTasksScreen(back, { open(Routes.scheduledTaskEdit(it)) }, { open(Routes.scheduledTaskRuns(it)) },
                { open(Routes.webhookTaskEdit(it)) })
        }
        composable(Routes.WEBHOOK_TASK_EDIT, arguments = listOf(optionalText("taskId"))) { entry ->
            WebhookTaskEditScreen(entry.arguments?.getString("taskId"), back, openSession, open)
        }
        composable(Routes.SCHEDULED_TASK_EDIT, arguments = listOf(optionalText("taskId"))) { entry ->
            ScheduledTaskEditScreen(entry.arguments?.getString("taskId"), back, openSession)
        }
        composable(Routes.SCHEDULED_TASK_RUNS, arguments = listOf(requiredText("taskId"))) { entry ->
            ScheduledTaskRunsScreen(entry.text("taskId"), back, openSession)
        }
    }
}
