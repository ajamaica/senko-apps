package com.usesenko.app.ui.shell

import androidx.compose.runtime.Composable
import androidx.compose.runtime.SideEffect
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.core.view.WindowCompat
import com.usesenko.app.ui.theme.ChatColors

/**
 * The status and navigation bar icons follow Senko's own theme, also when it changes while the editor is open:
 * `enableEdgeToEdge` reads the system's theme once, when the activity starts.
 */
@Composable
internal fun ShellSystemBars() {
    val dark = ChatColors.isDark
    val view = LocalView.current
    val window = generateSequence(LocalContext.current) { (it as? android.content.ContextWrapper)?.baseContext }
        .filterIsInstance<android.app.Activity>().firstOrNull()?.window ?: return
    SideEffect {
        WindowCompat.getInsetsController(window, view).run {
            isAppearanceLightStatusBars = !dark
            isAppearanceLightNavigationBars = !dark
        }
    }
}
