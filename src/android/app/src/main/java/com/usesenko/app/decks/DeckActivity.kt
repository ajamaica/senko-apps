package com.usesenko.app.decks

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.lifecycle.ViewModelProvider
import androidx.compose.runtime.*
import androidx.window.layout.FoldingFeature
import androidx.window.layout.WindowInfoTracker
import com.usesenko.app.ui.theme.SenkoTheme
import com.usesenko.app.ui.settings.getThemeMode

class DeckActivity : ComponentActivity() {
    companion object {
        private const val EXTRA_PROJECT = "project"
        private const val EXTRA_ASK = "ask"
        /**
         * Slides on [project], or on the presentation already open in the shared model. With [ask] (a chat-list row of the
         * deck's chat, EditorDocumentCatalog) Ask Senko's panel opens at half once the deck has.
         */
        fun intent(context: android.content.Context, project: String? = null, ask: Boolean = false) =
            android.content.Intent(context, DeckActivity::class.java).putExtra(EXTRA_PROJECT, project).putExtra(EXTRA_ASK, ask)
    }
    /** The Meta+/ keyboard shortcuts helper lists the Slides shortcuts, one group per kind (spec §5.3). */
    override fun onProvideKeyboardShortcuts(data: MutableList<android.view.KeyboardShortcutGroup>, menu: android.view.Menu?, deviceId: Int) {
        super.onProvideKeyboardShortcuts(data, menu, deviceId)
        data.addAll(com.usesenko.app.decks.office.SlideKeys.helperGroups(this))
    }
    override fun onStart() {super.onStart();DeckModel.get(application).suspended=false}
    override fun onStop() {super.onStop();if(!isChangingConfigurations) DeckModel.get(application).suspendPlayback()}
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        val model = DeckModel.get(application)
        val project = intent.getStringExtra(EXTRA_PROJECT)
        if (project != null && savedInstanceState == null) {
            model.askWhenOpened = if (intent.getBooleanExtra(EXTRA_ASK, false)) project else null
            model.openID(project)
        }
        val themeMode = getThemeMode(this)
        setContent {
            var hinges by remember { mutableStateOf(emptyList<DeckLayout.Rect>()) }
            LaunchedEffect(this@DeckActivity) {
                WindowInfoTracker.getOrCreate(this@DeckActivity).windowLayoutInfo(this@DeckActivity).collect { info ->
                    hinges = info.displayFeatures.filterIsInstance<FoldingFeature>()
                        .filter { it.isSeparating || it.occlusionType == FoldingFeature.OcclusionType.FULL }
                        .map { DeckLayout.Rect(it.bounds.left,it.bounds.top,it.bounds.right,it.bounds.bottom) }
                }
            }
            val displays=remember { DeckExternalDisplay(this@DeckActivity,model) }
            DisposableEffect(model.presenting) {if(model.presenting) displays.start() else displays.stop();onDispose {displays.stop()}}
            val content: @Composable () -> Unit = {
                // enableEdgeToEdge follows the system night mode; the bar icons must follow Senko's own theme instead (spec §3.4).
                val dark = com.usesenko.app.ui.theme.ChatColors.isDark
                val view = androidx.compose.ui.platform.LocalView.current
                SideEffect {
                    androidx.core.view.WindowCompat.getInsetsController(window, view).run { isAppearanceLightStatusBars = !dark; isAppearanceLightNavigationBars = !dark }
                }
                CompositionLocalProvider(LocalDeckHinges provides hinges) {
                    DeckScreen(model,hinges) { finish() }
                    com.usesenko.app.ui.chat.OffloadPermissionHost()
                }
            }
            // Senko's own theme (Settings > Appearance), as Sheets: 1 light, 2 dark, otherwise SenkoTheme's default.
            when (themeMode) {
                1 -> SenkoTheme(darkTheme = false, content = content)
                2 -> SenkoTheme(darkTheme = true, content = content)
                else -> SenkoTheme(content = content)
            }
        }
    }
}
