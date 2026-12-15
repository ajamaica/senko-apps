package com.usesenko.app.security

import android.app.Activity
import android.app.Application
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.DocumentsContract
import android.util.TypedValue
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import androidx.annotation.VisibleForTesting
import com.usesenko.app.R
import com.usesenko.app.widget.ArtifactsWidgetProvider
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import java.util.WeakHashMap

/**
 * Requires the device's biometrics or screen lock to open Senko. The lock screen goes on top of
 * whichever Senko activity starts, so a deep link, share or notification can't get around it,
 * and an opaque cover hides that activity until then and in the app switcher.
 */
object AppLock {
    private const val PREFS = "app_lock"
    private const val KEY_ENABLED = "enabled"
    private const val KEY_IDLE_SECONDS = "idle_seconds"

    /** The "Lock after" choices, in seconds, as on iOS. */
    val idleOptions = listOf(AppLockState.LOCK_ON_EXIT, 30, 60, 300, 600, 900, 3600, AppLockState.NEVER)

    private lateinit var appContext: Context
    private lateinit var state: AppLockState
    private val main = Handler(Looper.getMainLooper())
    private val covers = WeakHashMap<Activity, View>()
    private var lockScreenLaunching = false
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val heldUntilUnlock = ArrayDeque<() -> Unit>()
    private var startedActivities = 0

    private val _enabled = MutableStateFlow(false)
    val enabled: StateFlow<Boolean> = _enabled.asStateFlow()

    private val _locked = MutableStateFlow(false)
    val locked: StateFlow<Boolean> = _locked.asStateFlow()

    private val _unlocking = MutableStateFlow(false)
    val unlocking: StateFlow<Boolean> = _unlocking.asStateFlow()

    private fun prefs(context: Context) = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun isEnabled(context: Context): Boolean = prefs(context).getBoolean(KEY_ENABLED, false)

    fun idleSeconds(context: Context): Int = prefs(context).getInt(KEY_IDLE_SECONDS, AppLockState.LOCK_ON_EXIT)

    fun setIdleSeconds(context: Context, seconds: Int) {
        prefs(context).edit().putInt(KEY_IDLE_SECONDS, seconds).apply()
    }

    fun init(app: Application) {
        appContext = app
        state = AppLockState({ isEnabled(app) }, { idleSeconds(app) }, SystemClock::elapsedRealtime)
        _enabled.value = isEnabled(app)
        _locked.value = state.isLocked
        app.registerActivityLifecycleCallbacks(callbacks)
    }

    /** For a caller that can run with no activity started, or before [init]: the Files provider. */
    fun isLockDue(context: Context): Boolean = if (::state.isInitialized) state.isLockDue else isEnabled(context)

    /** Turning the lock on proves the user can pass it first, so it can't lock them out. */
    suspend fun setEnabled(context: Context, value: Boolean): Boolean {
        // Turning the lock off needs the owner too, or anyone holding the unlocked phone could.
        if (!DeviceAuth.authenticate(context, context.getString(R.string.app_lock_unlock_reason))) return false
        prefs(context).edit().putBoolean(KEY_ENABLED, value).apply()
        if (value) state.noteUnlock() else state.noteDisabled()
        _enabled.value = value
        publish()
        ArtifactsWidgetProvider.refresh(context)
        return true
    }

    fun noteUnlock() {
        state.noteUnlock()
        publish()
    }

    /** Runs here, not on the lock screen: a relaunch can destroy that screen mid-prompt. */
    fun requestUnlock(context: Context) {
        if (_unlocking.value) return
        _unlocking.value = true
        scope.launch {
            try {
                if (DeviceAuth.authenticate(context, context.getString(R.string.app_lock_unlock_reason))) noteUnlock()
            } finally {
                _unlocking.value = false
            }
        }
    }

    /** Runs [action] now, or after unlock: nothing may start the mic or camera behind the lock. */
    fun whenUnlocked(action: () -> Unit) {
        if (!::state.isInitialized || !state.refreshed(startedActivities > 0)) action() else heldUntilUnlock.addLast(action)
    }

    private fun publish() {
        _locked.value = state.isLocked
        appContext.contentResolver.notifyChange(DocumentsContract.buildRootsUri("${appContext.packageName}.documents"), null)
        if (state.isLocked) return
        while (heldUntilUnlock.isNotEmpty()) heldUntilUnlock.removeFirst().invoke()
    }

    private fun isLockUi(activity: Activity) = activity is AppLockActivity || activity is DeviceAuthActivity

    private fun addCover(activity: Activity) {
        if (covers.containsKey(activity)) return
        val background = TypedValue()
        activity.theme.resolveAttribute(android.R.attr.colorBackground, background, true)
        val cover = View(activity).apply {
            setBackgroundColor(background.data)
            isClickable = true
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
        }
        (activity.window.decorView as ViewGroup).addView(
            cover, ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT),
        )
        covers[activity] = cover
    }

    private fun removeCover(activity: Activity) {
        covers.remove(activity)?.let { (it.parent as? ViewGroup)?.removeView(it) }
    }

    /**
     * The cover can't reach a dialog's own window, and a dialog can show chat text. Before
     * Android 13 the only way to keep it out of the app switcher also blocks screenshots.
     */
    private fun hideFromRecents(activity: Activity, hide: Boolean) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            activity.setRecentsScreenshotEnabled(!hide)
        } else if (hide) {
            activity.window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        } else {
            activity.window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
        }
    }

    /**
     * Called for any Senko screen in front while locked, so nothing can take the lock away: a
     * relaunch with CLEAR_TASK or to the singleTask MainActivity destroys what's above it.
     */
    private fun showLock(activity: Activity) {
        if (lockScreenLaunching) return
        lockScreenLaunching = true
        activity.startActivity(Intent(activity, AppLockActivity::class.java))
    }

    /** Locks now, as coming back after the timeout would. */
    @VisibleForTesting
    fun lockForTesting() {
        state = AppLockState({ isEnabled(appContext) }, { idleSeconds(appContext) }, SystemClock::elapsedRealtime)
        publish()
    }

    private val callbacks = object : Application.ActivityLifecycleCallbacks {
        override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) {}

        override fun onActivityStarted(activity: Activity) {
            startedActivities++
            if (isLockUi(activity)) return
            if (state.refreshed(foreground = true)) {
                addCover(activity)
                showLock(activity)
            }
            if (_locked.value != state.isLocked) publish()
        }

        override fun onActivityResumed(activity: Activity) {
            if (activity is AppLockActivity) lockScreenLaunching = false
            if (isLockUi(activity)) return
            if (state.isLocked) {
                addCover(activity)
                showLock(activity)
            } else {
                removeCover(activity)
            }
            hideFromRecents(activity, isEnabled(activity))
        }

        override fun onActivityPaused(activity: Activity) {
            if (!isLockUi(activity) && isEnabled(activity) && !activity.isChangingConfigurations) addCover(activity)
        }

        override fun onActivityStopped(activity: Activity) {
            startedActivities--
            if (startedActivities == 0 && !activity.isChangingConfigurations) state.noteBackgrounded()
        }

        override fun onActivitySaveInstanceState(activity: Activity, outState: Bundle) {}

        override fun onActivityDestroyed(activity: Activity) {
            covers.remove(activity)
        }
    }
}
