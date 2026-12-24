package com.usesenko.app.main

import android.content.Context
import android.content.SharedPreferences
import android.graphics.Color
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.enableEdgeToEdge
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.lifecycle.lifecycleScope
import androidx.navigation.NavHostController
import androidx.navigation.compose.rememberNavController
import com.usesenko.app.SenkoApp
import com.usesenko.app.ui.sessions.BootAnimation
import com.usesenko.app.ui.sessions.BootAnimationHost
import com.usesenko.app.deeplink.DeepLinkAction
import com.usesenko.app.ui.chat.OffloadPermissionHost
import com.usesenko.app.ui.components.InAppBrowserHost
import com.usesenko.app.ui.navigation.AppNavigation
import com.usesenko.app.ui.navigation.ShownChat
import com.usesenko.app.ui.settings.ConfigConfirmDialogHost
import com.usesenko.app.ui.settings.KEY_FONT_APP_BASE
import com.usesenko.app.ui.settings.KEY_KEEP_SCREEN_AWAKE
import com.usesenko.app.ui.settings.KEY_THEME_MODE
import com.usesenko.app.ui.settings.fontScaleForLevel
import com.usesenko.app.ui.settings.getAppearancePrefs
import com.usesenko.app.ui.theme.SenkoTheme
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.launch

internal data class Appearance(val themeMode: Int, val appBaseLevel: Int) {
    val fontScale: Float get() = fontScaleForLevel(appBaseLevel)

    fun isDark(systemDark: Boolean): Boolean = when (themeMode) {
        1 -> false
        2 -> true
        else -> systemDark
    }
}

private fun SharedPreferences.appearance() =
    Appearance(getInt(KEY_THEME_MODE, 0), getInt(KEY_FONT_APP_BASE, 0))

/** The saved appearance, kept current. [onKeepAwakeChanged] runs when that toggle changes. */
@Composable
internal fun rememberAppearance(context: Context, onKeepAwakeChanged: () -> Unit): Appearance {
    val prefs = remember(context) { getAppearancePrefs(context) }
    var appearance by remember(prefs) { mutableStateOf(prefs.appearance()) }
    val keepAwakeChanged by androidx.compose.runtime.rememberUpdatedState(onKeepAwakeChanged)
    DisposableEffect(prefs) {
        // SharedPreferences holds listeners weakly; this local keeps it alive until dispose.
        val onChange = SharedPreferences.OnSharedPreferenceChangeListener { changed, key ->
            appearance = changed.appearance()
            if (key == null || key == KEY_KEEP_SCREEN_AWAKE) keepAwakeChanged()
        }
        prefs.registerOnSharedPreferenceChangeListener(onChange)
        onDispose { prefs.unregisterOnSharedPreferenceChangeListener(onChange) }
    }
    return appearance
}

private const val SHOWN_CHAT_GAP_MS = 300L

/** Everything inside `setContent` once the Application is whole. */
@Composable
internal fun AppRoot(
    activity: ComponentActivity,
    app: SenkoApp,
    darkTheme: Boolean,
    fontScale: Float,
    launchAction: DeepLinkAction,
    bootLaunch: BootAnimation.Launch,
    launchScreenGone: Boolean,
    onNavController: (NavHostController) -> Unit,
    onChatChanged: (String?) -> Unit,
) {
    DisposableEffect(darkTheme) {
        // The light style would draw a grey scrim over the app's own background on Android 13+.
        val bars = if (darkTheme) {
            SystemBarStyle.dark(Color.TRANSPARENT)
        } else {
            SystemBarStyle.auto(Color.TRANSPARENT, Color.TRANSPARENT)
        }
        activity.enableEdgeToEdge(statusBarStyle = bars, navigationBarStyle = bars)
        onDispose { }
    }
    SenkoTheme(darkTheme = darkTheme, fontScale = fontScale) {
        val navController = rememberNavController()
        DisposableEffect(navController) {
            onNavController(navController)
            // The pane on display, not the route: a chat picked on Home stays on the session list route.
            // A gap is reported only if it lasts, so a recreation or a chat-to-chat switch, where the
            // next pane appears a frame later, doesn't release presence and restart the service.
            val mirror = activity.lifecycleScope.launch {
                ShownChat.id.collectLatest { id ->
                    if (id == null) delay(SHOWN_CHAT_GAP_MS)
                    onChatChanged(id)
                }
            }
            onDispose { mirror.cancel() }
        }
        BootAnimationHost(bootLaunch, onScreen = launchScreenGone) {
        InAppBrowserHost(activity) {
            AppNavigation(
                chatRepository = app.chatRepository,
                providerRepository = app.providerRepository,
                envVarRepository = app.envVarRepository,
                skillRepository = app.skillRepository,
                mcpRepository = app.mcpRepository,
                memoryRepository = app.memoryRepository,
                navController = navController,
                initialDeepLink = launchAction,
            )
        }
        }
        // After the host, so both draw over any screen.
        ConfigConfirmDialogHost()
        OffloadPermissionHost()
        com.usesenko.app.ui.peoplechat.PeopleChatHost()
    }
}
