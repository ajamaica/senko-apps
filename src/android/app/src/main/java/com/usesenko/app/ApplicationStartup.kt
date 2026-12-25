package com.usesenko.app

import android.app.Activity
import android.app.Application
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Bundle
import android.util.Log
import coil.ImageLoader
import coil.ImageLoaderFactory
import com.usesenko.app.agent.SoulStore
import com.usesenko.app.backup.LegacyRemoteCleanup
import com.usesenko.app.browser.BrowserTabPool
import com.usesenko.app.config.ConfigRegistry
import com.usesenko.app.config.SenkoConfigPermissionStore
import com.usesenko.app.config.audit.ConfigAuditLog
import com.usesenko.app.config.confirm.ConfigConfirmationGate
import com.usesenko.app.crash.CrashFrequencyDetector
import com.usesenko.app.crash.NativeCrashHandler
import com.usesenko.app.data.AutoCompactPrefs
import com.usesenko.app.data.EnvVarPrivacyStore
import com.usesenko.app.data.EnvVarRedactor
import com.usesenko.app.data.FastModePrefs
import com.usesenko.app.data.LegacyStorageMigration
import com.usesenko.app.data.MountedFoldersStore
import com.usesenko.app.data.db.AppDatabase
import com.usesenko.app.data.db.DatabaseVersionGuard
import com.usesenko.app.data.repository.*
import com.usesenko.app.debug.DebugServer
import com.usesenko.app.diagnostics.HangDetector
import com.usesenko.app.diagnostics.LaunchCycleBeacon
import com.usesenko.app.i18n.LocaleWrap
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.managed.SenkoApiClient
import com.usesenko.app.network.NetworkMonitor
import com.usesenko.app.notification.BackgroundTaskNotifier
import com.usesenko.app.notification.ConfigConfirmNotifier
import com.usesenko.app.offload.OffloadPermissionManager
import com.usesenko.app.offload.ShizukuManager
import com.usesenko.app.provider.ModelsDevApi
import com.usesenko.app.provider.local.LocalModelRuntime
import com.usesenko.app.sandbox.*
import com.usesenko.app.sandbox.offload.*
import com.usesenko.app.security.AppLock
import com.usesenko.app.service.SessionActivityTracker
import com.usesenko.app.service.SessionBadgeStore
import com.usesenko.app.speech.SpeechRecognitionManager
import com.usesenko.app.system.AppShortcuts
import com.usesenko.app.ui.SenkoImageFetcher
import com.usesenko.app.ui.chat.KatexWebViewPool
import com.usesenko.app.ui.markdown.KaTeXRendererCache
import com.usesenko.app.wait.WaitScheduler
import java.io.File
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import okhttp3.OkHttpClient
import org.acra.ACRA
import org.acra.ReportField
import org.acra.config.CoreConfigurationBuilder
import org.acra.data.StringFormat

/** Process wiring, implemented from the public startup contract and native fixtures. */
class SenkoApp : Application(), ImageLoaderFactory {
    companion object {
        /** The start's sweep of shared files that hold secrets, as [finishedStartupWork] names it. */
        const val SHARED_SECRET_FILE_SWEEP = "Shared secret file sweep"
    }
    var subsystemsInitialized = false
        private set
    var dbVersionDecision = DatabaseVersionGuard.Decision.PROCEED
        private set

    lateinit var database: AppDatabase
        private set
    lateinit var chatRepository: ChatRepository
        private set
    lateinit var providerRepository: ProviderRepository
        private set
    lateinit var envVarRepository: EnvVarRepository
        private set
    lateinit var skillRepository: SkillRepository
        private set
    lateinit var mcpRepository: MCPRepository
        private set
    lateinit var memoryRepository: MemoryRepository
        private set
    lateinit var webAppShortcutRepository: WebAppShortcutRepository
        private set
    lateinit var backgroundSettingsRepository: BackgroundSettingsRepository
        private set
    private lateinit var backgroundTaskNotifier: BackgroundTaskNotifier
    lateinit var mountedFoldersStore: MountedFoldersStore
        private set

    val chatRepositoryOrNull: ChatRepository?
        get() = if (::chatRepository.isInitialized) chatRepository else null
    val providerRepositoryOrNull: ProviderRepository?
        get() = if (::providerRepository.isInitialized) providerRepository else null
    val skillRepositoryOrNull: SkillRepository?
        get() = if (::skillRepository.isInitialized) skillRepository else null
    fun subsystemsReady() = subsystemsInitialized

    private var startedActivities = 0
    // Existing consumers expect true until the first observed lifecycle transition.
    private val foregroundState = MutableStateFlow(true)
    val isAppForegroundFlow: StateFlow<Boolean> = foregroundState.asStateFlow()
    fun isAppForeground() = startedActivities > 0

    val networkMonitor = NetworkMonitor()
    val sharedBrowserTabPool by lazy {
        BrowserTabPool(this).apply { setSession(LegacyStorageMigration.BROWSER_SESSION) }
    }
    val homeBrowserTabPool by lazy {
        BrowserTabPool(this).apply { setSession("senko-home-browser") }
    }
    private val backgroundWork = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    /** The names of the background jobs of the start that have run to their end. */
    internal val finishedStartupWork: MutableSet<String> = java.util.concurrent.ConcurrentHashMap.newKeySet()

    override fun attachBaseContext(base: Context) {
        runCatching { LegacyStorageMigration.run(base) }
        super.attachBaseContext(LocaleWrap.wrap(base))
        ACRA.init(this, CoreConfigurationBuilder()
            .withBuildConfigClass(BuildConfig::class.java)
            .withReportFormat(StringFormat.JSON)
            .withLogcatArguments(listOf("-t", "200", "-v", "time"))
            .withReportContent(ReportField.APP_VERSION_NAME, ReportField.APP_VERSION_CODE,
                ReportField.ANDROID_VERSION, ReportField.BUILD, ReportField.PHONE_MODEL,
                ReportField.BRAND, ReportField.STACK_TRACE, ReportField.LOGCAT))
    }

    override fun onCreate() {
        super.onCreate()
        if (ACRA.isACRASenderServiceProcess()) return

        AppLogger.primeContext(this)
        // The WebView profiles' delete list, safe mode included; profiles are deleted at the first use, not here (no WebView at start).
        com.usesenko.app.ui.preview.WebProfiles.init(this)
        com.usesenko.app.network.CredentialRedirects.prime(this)
        // Copies granted to outside apps by an earlier run go: none stays readable after a restart.
        Thread { runCatching { com.usesenko.app.ui.preview.PreviewShareCopies.clear(cacheDir) } }.start()
        FastModePrefs.prime(this)
        AutoCompactPrefs.prime(this)
        NativeCrashHandler.install(File(filesDir, "logs"))
        val previousHandler = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { thread, error ->
            try { Log.e("Senko", "Uncaught ${error.javaClass.name}: ${error.message}") }
            finally { previousHandler?.uncaughtException(thread, error) }
        }
        CrashFrequencyDetector.checkAtLaunch(this)
        if (CrashFrequencyDetector.isSafeMode()) return
        com.usesenko.app.webhooks.push.PushSetup.start(this)

        AppLogger.init(this)
        LaunchCycleBeacon.recordLaunch(this)
        HangDetector.start(this)
        dbVersionDecision = DatabaseVersionGuard.evaluate(this)
        if (dbVersionDecision != DatabaseVersionGuard.Decision.PROCEED) return

        initializeStorage()
        // Links the guest left in app folders before the runtime refused them: removed off the main
        // thread, after the skill repository has finished any interrupted import (initializeStorage),
        // so the two never work on skills/ at once. The first sandbox boot waits for this; host reads
        // before it never follow links.
        SandboxKernel.awaitLinkSweepBeforeBoot(backgroundWork.launch {
            try {
                // Once per app version; noBackupFilesDir is outside every mount and every backup.
                val sweep = SandboxKernel.sweepAppFolderLinksOncePerVersion(
                    filesDir, File(noBackupFilesDir, "link-sweep-version"), BuildConfig.VERSION_CODE.toString(),
                )
                // Counts only: which links, and where they pointed, stay out of the log.
                if (sweep != null && (sweep.removed > 0 || sweep.failed > 0)) {
                    AppLogger.warning("Sandbox", "Startup link sweep: removed ${sweep.removed}, failed ${sweep.failed}")
                }
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                AppLogger.warning("Sandbox", "Startup link sweep failed: ${error.javaClass.simpleName}")
            }
        })
        initializeSandbox()
        registerTools()
        // A presentation's chat in the chat list reopens its deck with Ask Senko's panel (phase 3).
        com.usesenko.app.decks.ask.SlidesEditorDocuments.register(this)
        // A spreadsheet's chat reopens its spreadsheet with the panel too (Task 10).
        com.usesenko.app.office.sheets.ask.SheetsEditorDocuments.register(this)
        // A Word document's chat reopens its document with the panel (phase 5).
        com.usesenko.app.office.docs.ask.DocsEditorDocuments.register(this)
        // An image's chat reopens its image in Photos with the panel (phase 4).
        com.usesenko.app.images.ask.ImagesEditorDocuments.register(this)
        // A video project's chat reopens its project in Videos with the panel (phase 4).
        com.usesenko.app.videos.ask.VideosEditorDocuments.register(this)
        // A Code project's chat reopens its project on the Senko tab (Code phase 3).
        if (com.usesenko.app.code.core.CodeFeature.isEnabled) com.usesenko.app.code.senko.CodeEditorDocuments.register(this)
        // The Browser chat in the chat list opens the Home browser with the panel (spec 2026-11-25 §4.1).
        com.usesenko.app.browser.ask.BrowserEditorDocuments.register(com.usesenko.app.browser.ask.BrowserEditorDocuments::openHomeWithAsk)
        initializeNotifications()
        registerActivityLifecycleCallbacks(ProcessActivities())
        OffloadPermissionManager.init(this)
        SpeechRecognitionManager.init(this)
        providerRepository.refreshAllModelsIfNeeded(backgroundWork)
        // Parse the ~100k-entry cl100k vocabulary off the main thread so
        // offload ranking counts tokens like iOS. Counts estimate until then.
        backgroundWork.launch { com.usesenko.app.data.BPETokenizer.loadVocabularyFromAssets(this@SenkoApp) }
        observeSystemEnvironment()
        if (BuildConfig.DEBUG) DebugServer(this).start()
        runCatching { SenkoAppAlarmTransfer.run(this) }
        runCatching { LegacyRemoteCleanup.run(this) }
        // A shared service file holds header or environment values; none outlives the process that wrote it.
        safelyInBackground(SHARED_SECRET_FILE_SWEEP) { sweepSharedSecretFilesAtStart() }
        // No restore runs this early: what a restore left in the cache is from one that never finished.
        safelyInBackground("backup restore folder sweep") { com.usesenko.app.backup.BackupRestoreLimits.sweepRestoreFolders(cacheDir) }
        subsystemsInitialized = true
    }

    private fun initializeStorage() {
        database = AppDatabase.getInstance(this)
        chatRepository = ChatRepository(database.chatDao())
        AppLock.init(this)
        AppShortcuts.start(this, database.chatDao())
        // Which chats and saved apps still exist, for the WebView profile sweep at the first profile use.
        com.usesenko.app.ui.preview.WebProfiles.existingOwners = {
            database.chatDao().listSessions().mapTo(HashSet()) { com.usesenko.app.ui.preview.PageProfiles.forChat(it.id) } +
                webAppShortcutRepository.list().map { com.usesenko.app.ui.preview.PageProfiles.forApp(it.id) }
        }
        chatRepository.onSessionDeleted = {
            WaitScheduler.onSessionDeleted(this, it)
            // The chat's pages' WebView profile (their cookies and storage) goes with the chat.
            com.usesenko.app.ui.preview.PageProfiles.onChatDeleted(it)
        }
        providerRepository = ProviderRepository(this)
        envVarRepository = EnvVarRepository(this)
        skillRepository = SkillRepository(this)
        mcpRepository = MCPRepository(this)
        memoryRepository = MemoryRepository(File(filesDir, "senko-global/memory"))
        webAppShortcutRepository = WebAppShortcutRepository(database.webAppShortcutDao())
        WaitScheduler.rescheduleAll(this)
        SoulStore.ensureExists(this)
        SoulStore.refreshCache(this)
        SenkoConfigPermissionStore.init(this)
        ConfigAuditLog.init(this)
        ConfigRegistry.init(this, providerRepository, envVarRepository, chatRepository)
        ModelsDevApi.init(this)
    }

    private fun initializeSandbox() {
        RootfsManager.getInstance(this)
        ExecutionCoordinator.init(this)
        ExecutionCoordinator.envVarRepository = envVarRepository
        ExecutionCoordinator.managedEnvironment = { sessionId ->
            if (providerRepository.usesSenko(sessionId)) SenkoApiClient.get(this).typeSafeEnvironment()
            else emptyMap()
        }
        // A Code project's conversation owns its shell by its stored kind, whoever runs a command for it.
        ExecutionCoordinator.storedConversationOwnsShell = { sessionId ->
            chatRepository.getSession(sessionId)?.let { row ->
                row.documentRef?.let(com.usesenko.app.ui.editor.host.DocumentRef::fromJson)
                    ?.let { com.usesenko.app.ui.editor.host.EditorDocumentCatalog.ownsShell(it.kind) } ?: false
            }
        }
        EnvVarPrivacyStore.init(this)
        EnvVarRedactor.envVarRepository = envVarRepository
        networkMonitor.start(this)
        SandboxKernel.registerGlobalBindMounts(this)
        mountedFoldersStore = MountedFoldersStore(this)
        // Log lines name a connected folder by a label, never by its host path.
        com.usesenko.app.logging.LogPathRoots.connectedFolders = {
            mountedFoldersStore.entries.value.mapNotNull { it.resolvedHostPath } + SandboxKernel.connectedHostPaths()
        }
        SandboxKernel.mountedFoldersStore = mountedFoldersStore
        mountedFoldersStore.onChange = {
            // Also prepares the log labels again from the new host paths (see refreshConnectedFolders).
            SandboxKernel.refreshConnectedFolders(this, storeChanged = true)
        }
        SandboxKernel.applyMountedFoldersSnapshot(this)
    }

    private fun registerTools() {
        NativeOffloadServer.register("android-alarm", AlarmOffloadHandler(this))
        NativeOffloadServer.register("android-calendar", CalendarOffloadHandler(this))
        NativeOffloadServer.register("android-clipboard", ClipboardOffloadHandler(this))
        NativeOffloadServer.register("android-contacts", ContactsOffloadHandler(this))
        NativeOffloadServer.register("android-device", DeviceOffloadHandler(this))
        NativeOffloadServer.register("android-location", LocationOffloadHandler(this))
        NativeOffloadServer.register("android-maps", MapsOffloadHandler(this))
        NativeOffloadServer.register("android-notification", NotificationOffloadHandler(this))
        NativeOffloadServer.register("android-open", OpenOffloadHandler(this))
        NativeOffloadServer.register("android-photos", PhotosOffloadHandler(this))
        NativeOffloadServer.register("android-player", PlayerOffloadHandler())
        NativeOffloadServer.register("android-speak", SpeakOffloadHandler(this))
        NativeOffloadServer.register("android-speech", SpeechOffloadHandler(this))
        NativeOffloadServer.register("android-weather", WeatherOffloadHandler(this))
        NativeOffloadServer.register("android-sensors", SensorsOffloadHandler(this))
        NativeOffloadServer.register("android-nfc", NfcOffloadHandler(this))
        NativeOffloadServer.register("senko-model-use", ModelUseOffloadHandler(this, providerRepository))
        NativeOffloadServer.register("senko-config", ConfigOffloadHandler())
        NativeOffloadServer.register("senko-browser-use", BrowserUseOffloadHandler(this))
        NativeOffloadServer.register("senko-sessions-cli", SessionsOffloadHandler(chatRepository))
        NativeOffloadServer.register("senko-scheduled", ScheduledTaskOffloadHandler(this))
        NativeOffloadServer.register("senko-wait", WaitOffloadHandler(this))
        NativeOffloadServer.register("senko-cards", com.usesenko.app.sandbox.offload.CardsOffloadHandler())
        NativeOffloadServer.register("senko-images", ImagesOffloadHandler(this))
        com.usesenko.app.sandbox.offload.CodeOffloadHandler.register(com.usesenko.app.code.core.CodeFeature.isEnabled, this, NativeOffloadServer::register)
        com.usesenko.app.sandbox.offload.MachinesOffloadHandler.register(com.usesenko.app.code.core.CodeFeature.isEnabled, this, NativeOffloadServer::register)
        NativeOffloadServer.register("senko-docs", DocsOffloadHandler(this))
        NativeOffloadServer.register("senko-slides", DecksOffloadHandler(this))
        NativeOffloadServer.register("senko-sheets", SheetsOffloadHandler(this))
        NativeOffloadServer.register("senko-videos", VideosOffloadHandler(this))
        NativeOffloadServer.register("senko-publish", com.usesenko.app.publish.PublishOffloadHandler(this))
        NativeOffloadServer.register("android-shizuku-cli", ShizukuOffloadHandler(this))
        ShizukuManager.init(this)
        if (BuildConfig.DEBUG) NativeOffloadServer.register("senko-debug", DebugOffloadHandler(this))
    }

    private fun initializeNotifications() {
        SessionActivityTracker.init(this)
        SessionBadgeStore.init(this)
        reconcileInterruptedChats()
        backgroundSettingsRepository = BackgroundSettingsRepository(this)
        backgroundTaskNotifier = BackgroundTaskNotifier(
            this, chatRepository, backgroundSettingsRepository, ::isAppForeground)
        SessionActivityTracker.setCompletionListener { sessionId, failed ->
            backgroundTaskNotifier.notifyTaskCompleted(sessionId, failed)
            safelyInBackground("Suggestion replan") {
                com.usesenko.app.suggestions.SuggestionScheduler.recordRoutineUseFromSession(this, sessionId)
                com.usesenko.app.suggestions.SuggestionScheduler.replan(this)
            }
        }
        val confirmations = ConfigConfirmNotifier(this, backgroundSettingsRepository, ::isAppForeground)
        ConfigConfirmationGate.backgroundNotifier = confirmations::notifyIfBackgrounded
        ConfigConfirmationGate.cancelNotification = confirmations::cancel
    }

    /** What the start does to shared files that hold secrets: removes those old enough that no share is still reading them. */
    internal fun sweepSharedSecretFilesAtStart(cache: File = cacheDir): Int =
        com.usesenko.app.ui.settings.SharedSecretFiles.sweepAtStart(cache)

    private fun safelyInBackground(operation: String, work: suspend () -> Unit) {
        backgroundWork.launch {
            try { work(); finishedStartupWork += operation }
            catch (cancelled: CancellationException) { throw cancelled }
            catch (error: Exception) { AppLogger.warning("Application", "$operation failed: ${error.javaClass.simpleName}") }
        }
    }

    /** Rebuilds the suggestion alarms off the main thread: after a chat finishes and when the app is opened. */
    private fun replanSuggestions() = safelyInBackground("Suggestion replan") {
        com.usesenko.app.suggestions.SuggestionScheduler.replan(this)
    }

    private fun reconcileInterruptedChats() = safelyInBackground("Session reconciliation") {
        val interrupted = chatRepository.interruptedSessionIds()
        SessionBadgeStore.reconcileInterruptedSessions(interrupted - SessionActivityTracker.activeSessions.value)
    }

    private inner class ProcessActivities : ActivityLifecycleCallbacks {
        override fun onActivityStarted(activity: Activity) {
            startedActivities++
            foregroundState.value = true
            if (startedActivities == 1) {
                backgroundTaskNotifier.cancelAllCompletedNotifications()
                reconcileInterruptedChats()
                replanSuggestions()
                // Catches up a push registration that failed or whose token has changed.
                safelyInBackground("Push registration") {
                    com.usesenko.app.webhooks.push.PushSetup.sync(this@SenkoApp)
                }
                // A grant can be revoked in system settings while the app is away.
                safelyInBackground("Connected-folder refresh") {
                    SandboxKernel.refreshConnectedFolders(this@SenkoApp, storeChanged = false)
                }
            }
        }
        override fun onActivityResumed(activity: Activity) {
            safelyInBackground("Mounted-folder refresh") { mountedFoldersStore.refreshWritability() }
        }
        override fun onActivityStopped(activity: Activity) {
            startedActivities = (startedActivities - 1).coerceAtLeast(0)
            if (startedActivities == 0) {
                foregroundState.value = false
                ConfigConfirmationGate.notifyPending()
                safelyInBackground("Sandbox checkpoint") {
                    if (SandboxKernel.isBooted) SandboxKernel.runtime.checkpoint()
                }
            }
        }
        override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) = Unit
        override fun onActivityPaused(activity: Activity) = Unit
        override fun onActivitySaveInstanceState(activity: Activity, outState: Bundle) = Unit
        override fun onActivityDestroyed(activity: Activity) = Unit
    }

    private fun observeSystemEnvironment() {
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                when (intent.action) {
                    Intent.ACTION_TIMEZONE_CHANGED -> safelyInBackground("Timezone update") {
                        ExecutionCoordinator.broadcastTimezoneChange()
                    }
                    "android.intent.action.PROXY_CHANGE" -> safelyInBackground("Proxy update") {
                        ExecutionCoordinator.broadcastProxyChange()
                    }
                }
            }
        }
        // Both actions are protected system broadcasts; this registration works on API 28+.
        registerReceiver(receiver, IntentFilter().apply {
            addAction(Intent.ACTION_TIMEZONE_CHANGED)
            addAction("android.intent.action.PROXY_CHANGE")
        })
    }

    override fun newImageLoader(): ImageLoader = ImageLoader.Builder(this)
        .components {
            add(SenkoImageFetcher.Factory())
            add(SenkoImageFetcher.UriFactory())
            add(SenkoImageFetcher.MtimeKeyer())
            add(SenkoImageFetcher.StringMtimeKeyer())
        }
        .okHttpClient {
            OkHttpClient.Builder().addInterceptor { chain ->
                val request = chain.request()
                val outgoing = if (request.header("User-Agent") == null) request.newBuilder()
                    .header("User-Agent", "Senko/${BuildConfig.VERSION_NAME} (Android; +https://senko.computer)")
                    .build() else request
                chain.proceed(outgoing)
            }.build()
        }.build()

    override fun onTrimMemory(level: Int) {
        super.onTrimMemory(level)
        when (level) {
            10, 15, 40, 60, 80 -> {
                LocalModelRuntime.release("Android memory trim $level")
                KatexWebViewPool.evictAll()
                KaTeXRendererCache.evictAll()
                if (level == 80) KatexWebViewPool.releaseWebView()
            }
        }
    }

    override fun onTerminate() {
        LaunchCycleBeacon.recordCleanExit(this)
        super.onTerminate()
    }
}
