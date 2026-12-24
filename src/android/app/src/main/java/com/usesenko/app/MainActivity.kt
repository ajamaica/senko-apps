package com.usesenko.app

import android.app.LocaleManager
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.LocaleList
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.annotation.VisibleForTesting
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.lifecycle.lifecycleScope
import androidx.navigation.NavHostController
import com.usesenko.app.data.db.DatabaseVersionGuard
import com.usesenko.app.deeplink.DeepLinkAction
import com.usesenko.app.deeplink.DeepLinkHandler
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.main.AppRoot
import com.usesenko.app.main.CrashZipSaver
import com.usesenko.app.main.MainDeepLinks
import com.usesenko.app.main.NewChatReturnRule
import com.usesenko.app.main.PermissionBridge
import com.usesenko.app.main.endHalfBuiltProcess
import com.usesenko.app.main.rememberAppearance
import com.usesenko.app.security.AppLock
import com.usesenko.app.service.SessionActivityTracker
import com.usesenko.app.ui.NewerDatabaseGuidanceScreen
import com.usesenko.app.ui.navigation.Routes
import com.usesenko.app.ui.navigation.safeNavigate
import com.usesenko.app.ui.settings.KEY_LANGUAGE
import com.usesenko.app.ui.settings.KEY_LAUNCH_SESSION
import com.usesenko.app.ui.settings.getAppearancePrefs
import com.usesenko.app.ui.settings.keepScreenAwakeEnabled
import java.util.UUID
import kotlinx.coroutines.launch

private const val TAG = "MainActivity"
private const val KEY_CURRENT_CHAT_SESSION_ID = "senko.current_chat_session_id"
private const val KEY_LAUNCH_LINK_FOLLOWED = "senko.launch_link_followed"
private const val LAUNCH_NEW_CHAT = 2
private const val LAUNCH_HOME = 3

class MainActivity : ComponentActivity() {
    private var navController: NavHostController? = null
    private val newChatReturn = NewChatReturnRule()

    @VisibleForTesting
    internal var currentChatSessionId: String? = null
        private set

    @VisibleForTesting
    internal var launchAction: DeepLinkAction = DeepLinkAction.Unknown
        private set

    /** What this launch is, for the launch animation: it plays only on a plain cold start that shows Home. */
    private fun bootLaunch(coldStart: Boolean) = com.usesenko.app.ui.sessions.BootAnimation.Launch(
        coldStart = coldStart,
        landsOnHome = launchAction == DeepLinkAction.Unknown,
        showsOnboarding = !getSharedPreferences("permission_welcome", 0).getBoolean("completed_v2", false),
        locked = AppLock.locked.value,
        reduceMotion = com.usesenko.app.ui.theme.reduceMotionEnabled(this),
        underTest = android.app.ActivityManager.isRunningInTestHarness() || android.app.ActivityManager.isUserAMonkey()
            || runCatching { Class.forName("androidx.test.platform.app.InstrumentationRegistry") }.isSuccess,
    )

    override fun attachBaseContext(newBase: Context) {
        super.attachBaseContext(com.usesenko.app.i18n.LocaleWrap.wrap(newBase))
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        setTheme(R.style.Theme_Senko)
        super.onCreate(savedInstanceState)
        // Debug builds only: the Code perf gate (`-e codeGateFixture senko`).
        com.usesenko.app.code.ui.CodeGateFixture.startIfAsked(this, intent)
        // Debug builds only: the group chat screens on made-up chats (`-e peopleChat chat`).
        com.usesenko.app.peoplechat.PeopleChatLaunch.startIfAsked(intent)

        // Registers a launcher, which must happen before STARTED on every path below.
        val crashZipSaver = CrashZipSaver(this)
        val senkoApp = application as? SenkoApp

        // Checked before the crash path: a newer database is not a crash, and the file is untouched.
        if (senkoApp?.dbVersionDecision == DatabaseVersionGuard.Decision.SHOW_NEWER_DB_GUIDANCE) {
            AppLogger.warning(TAG, "database is newer than this build, showing guidance")
            setContent { NewerDatabaseGuidanceScreen(onExit = { finishAndRemoveTask() }) }
            return
        }

        // Gated on subsystemsInitialized, not isSafeMode(): closing the dialog clears safe mode,
        // while the half-built Application lasts for the process. No repository exists here.
        if (senkoApp == null || !senkoApp.subsystemsInitialized) {
            val safeMode = com.usesenko.app.crash.CrashFrequencyDetector.isSafeMode()
            AppLogger.warning(TAG, "subsystems not initialized (safe mode: $safeMode), crash dialog only")
            com.usesenko.app.crash.CrashFrequencyDetector.maybeShowOnActivity(
                activity = this,
                onClosed = { endHalfBuiltProcess(this) },
                saveLauncher = crashZipSaver::save,
            )
            return
        }

        val restoredChatSessionId = savedInstanceState?.getString(KEY_CURRENT_CHAT_SESSION_ID)
            ?.takeUnless { com.usesenko.app.crash.CrashFrequencyDetector.shouldForceHomeOnLaunch(this) }
        // A configuration change left this chat present (see onDestroy). Adopt it, so the first
        // back-stack report either keeps it without a service restart or releases it.
        currentChatSessionId = savedInstanceState?.getString(KEY_CURRENT_CHAT_SESSION_ID)
            ?.takeIf { it in SessionActivityTracker.presentSessions.value }

        PermissionBridge(this).start()

        applySavedLanguage()
        // Channel names are frozen at creation; re-apply them in the current language.
        com.usesenko.app.notification.NotificationChannels.refreshAll(applicationContext)

        // Always, not only with the share extra: the record is what recovers a share whose
        // receiver could not start this Activity. Reading it clears it.
        com.usesenko.app.share.ShareCoordinator.processPendingShare(this)

        lifecycleScope.launch {
            SessionActivityTracker.activeSessions.collect { applyKeepScreenAwakeFlag(it.isNotEmpty()) }
        }

        if (BuildConfig.DEBUG) {
            com.usesenko.app.debug.DebugRPCHandler.currentActivity = java.lang.ref.WeakReference(this)
        }

        // A recreation keeps the original intent, and replaying it would redo the link's action.
        // One that came before the first composition, as applySavedLanguage can cause, followed
        // nothing yet, so the link still stands.
        val linkFollowed = savedInstanceState?.getBoolean(KEY_LAUNCH_LINK_FOLLOWED) == true
        launchAction = MainDeepLinks.launchAction(
            freshLaunch = if (linkFollowed) null else com.usesenko.app.system.VoiceStart.gate(
                DeepLinkHandler.parse(intent?.data), com.usesenko.app.system.VoiceStart.trusted(intent)),
            restoredChatSessionId = restoredChatSessionId,
        )

        val bootLaunch = bootLaunch(coldStart = savedInstanceState == null)
        // From Android 12 the system launch screen fades out over the app. The launch animation starts from the same
        // picture, so take the launch screen away in one step instead, and start once it has gone.
        val launchScreenGone = androidx.compose.runtime.mutableStateOf(android.os.Build.VERSION.SDK_INT < android.os.Build.VERSION_CODES.S)
        if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.S
            && com.usesenko.app.ui.sessions.BootAnimation.shouldPlay(bootLaunch)) {
            splashScreen.setOnExitAnimationListener { view ->
                view.remove()
                launchScreenGone.value = true
            }
        }
        setContent {
            val appearance = rememberAppearance(this) {
                applyKeepScreenAwakeFlag(SessionActivityTracker.activeSessions.value.isNotEmpty())
            }
            AppRoot(
                activity = this,
                app = senkoApp,
                darkTheme = appearance.isDark(systemDark = isSystemInDarkTheme()),
                fontScale = appearance.fontScale,
                launchAction = launchAction,
                bootLaunch = bootLaunch,
                launchScreenGone = launchScreenGone.value,
                onNavController = { navController = it },
                onChatChanged = ::mirrorCurrentChat,
            )
        }
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        currentChatSessionId?.let { outState.putString(KEY_CURRENT_CHAT_SESSION_ID, it) }
        outState.putBoolean(KEY_LAUNCH_LINK_FOLLOWED, navController != null)
    }

    override fun onStart() {
        super.onStart()
        if ((application as? SenkoApp)?.subsystemsInitialized == true) {
            // Deliver purchases interrupted before Senko recorded them, and approved pending payments.
            lifecycleScope.launch { com.usesenko.app.managed.SenkoPlayPurchases.get(this@MainActivity).recover() }
        }
        newChatReturn.onStarted()
    }

    @Suppress("OVERRIDE_DEPRECATION", "DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        newChatReturn.hold()
    }

    @Suppress("OVERRIDE_DEPRECATION", "DEPRECATION")
    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        newChatReturn.hold()
    }

    override fun onResume() {
        super.onResume()
        // safeNavigate needs a RESUMED destination, which the host reaches after this returns.
        if (newChatReturn.onResumed()) window.decorView.post(::openNewChatOnReturn)
    }

    private fun openNewChatOnReturn() {
        if (getAppearancePrefs(this).getInt(KEY_LAUNCH_SESSION, LAUNCH_HOME) != LAUNCH_NEW_CHAT) return
        AppLogger.info(TAG, "returned to the app, opening a new chat")
        navController?.safeNavigate(Routes.chat("__new__${UUID.randomUUID()}")) {
            popUpTo(Routes.SESSION_LIST)
        }
    }

    override fun onStop() {
        super.onStop()
        newChatReturn.onStopped(lockInFront = AppLock.locked.value)
    }

    override fun onDestroy() {
        // A recreation for a theme, font or size change shows the same chat again; releasing it
        // here would stop and restart the foreground service for nothing.
        if (!isChangingConfigurations) mirrorCurrentChat(null)
        super.onDestroy()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        // Before the link is followed, and only with data: tapping the launcher icon is a return.
        if (intent.data != null) newChatReturn.hold()
        if (intent.getBooleanExtra("shared_content", false)) {
            com.usesenko.app.share.ShareCoordinator.processPendingShare(this)
        }
        MainDeepLinks.handle(intent.data, navController, this, lifecycleScope, com.usesenko.app.system.VoiceStart.trusted(intent))
    }

    /** The foreground service reads this presence; it keeps the process alive at Home. */
    private fun mirrorCurrentChat(sessionId: String?) {
        // A recreation tears the old pane down before the new one shows the same chat; the new
        // Activity adopts it from saved state, so this one must not release it on the way out.
        if (isChangingConfigurations) return
        val previous = currentChatSessionId
        if (sessionId == previous) return
        previous?.let(SessionActivityTracker::setAbsent)
        sessionId?.let(SessionActivityTracker::setPresent)
        currentChatSessionId = sessionId
    }

    private fun applyKeepScreenAwakeFlag(hasActiveSession: Boolean) {
        val keepOn = hasActiveSession && keepScreenAwakeEnabled(this)
        val flag = WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
        if (keepOn) window.addFlags(flag) else window.clearFlags(flag)
        AppLogger.info(TAG, "keep screen on: $keepOn")
    }

    private fun applySavedLanguage() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        val tag = getAppearancePrefs(this).getString(KEY_LANGUAGE, "").orEmpty()
        val wanted = if (tag.isEmpty()) LocaleList.getEmptyLocaleList() else LocaleList.forLanguageTags(tag)
        val manager = getSystemService(LocaleManager::class.java)
        // Setting an equal list still recreates the Activity, which would loop.
        if (manager.applicationLocales.toLanguageTags() != wanted.toLanguageTags()) {
            manager.applicationLocales = wanted
        }
    }
}
