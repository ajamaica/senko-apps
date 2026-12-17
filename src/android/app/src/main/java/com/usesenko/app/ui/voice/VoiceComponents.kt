package com.usesenko.app.ui.voice

import com.usesenko.app.ui.components.SenkoCloseButton
import com.usesenko.app.ui.components.SenkoNavigationBar
import android.view.ViewGroup
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import android.view.WindowManager
import androidx.compose.animation.core.*
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.DialogWindowProvider
import androidx.core.view.WindowCompat
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoCircleButton
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoSearchField
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.LocalChatPalette
import com.usesenko.app.ui.theme.SenkoMotion
import com.usesenko.app.ui.theme.senkoSpec
import com.usesenko.app.ui.theme.SenkoIconSize

/**
 * Voice follows the app theme (SenkoTheme, including the in-app theme_mode override):
 * paper background, card bubbles, ink text and the ember primary accent.
 */
internal object VoiceColors {
    val background: Color @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.background
    val bubble: Color @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.surfaceContainer
    val raised: Color @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.surfaceContainerHigh
    val text: Color @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.onSurface
    val secondary: Color @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.onSurfaceVariant
    val faint: Color @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.6f)
    val accent: Color @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.primary
    val onAccent: Color @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.onPrimary
    /** Hairline border around glass bubbles and buttons. */
    val line: Color @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.outlineVariant
    /** Border on the composer bubble that will take the next turn. */
    val lineStrong: Color @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.outline
}

/** Full-screen, edge-to-edge window on the theme background; system-bar icons follow the theme. */
@Composable
internal fun VoiceWindow(onDismiss: () -> Unit, content: @Composable () -> Unit) {
    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false, dismissOnBackPress = false, dismissOnClickOutside = false),
    ) {
        val window = (LocalView.current.parent as? DialogWindowProvider)?.window
        val lightBars = !LocalChatPalette.current.isDark
        SideEffect {
            window ?: return@SideEffect
            window.setLayout(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
            window.setDimAmount(0f)
            @Suppress("DEPRECATION")
            window.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE)
            // Without this flag the system paints its own background behind the bars.
            window.addFlags(WindowManager.LayoutParams.FLAG_DRAWS_SYSTEM_BAR_BACKGROUNDS)
            WindowCompat.setDecorFitsSystemWindows(window, false)
            @Suppress("DEPRECATION")
            window.statusBarColor = android.graphics.Color.TRANSPARENT
            @Suppress("DEPRECATION")
            window.navigationBarColor = android.graphics.Color.TRANSPARENT
            WindowCompat.getInsetsController(window, window.decorView).apply {
                isAppearanceLightStatusBars = lightBars
                isAppearanceLightNavigationBars = lightBars
            }
        }
        Surface(Modifier.fillMaxSize(), color = VoiceColors.background, contentColor = VoiceColors.text) { content() }
    }
}

@Composable
internal fun VoiceTopBar(title: String, onClose: () -> Unit, back: Boolean = false, menu: @Composable ColumnScope.(close: () -> Unit) -> Unit) {
    var open by remember { mutableStateOf(false) }
    SenkoNavigationBar(
        title = { Text(title) },
        navigationIcon = {
            if (back) SenkoCircleButton(Icons.AutoMirrored.Outlined.ArrowBack, stringResource(R.string.common_back),
                onClose, Modifier.testTag("voice.notes.back"))
            else SenkoCloseButton(onClose, Modifier.testTag("voice.close"))
        },
    ) {
        Box {
            SenkoCircleButton(Icons.Outlined.MoreHoriz, stringResource(R.string.voice_more), { open = true }, Modifier.testTag("voice.menu"))
            SenkoMenu(expanded = open, onDismissRequest = { open = false }, alignEnd = true) { menu { open = false } }
        }
    }
}

internal data class VoiceTab(val mode: VoiceMode, val label: String, val icon: ImageVector, val tag: String)

/** Floating capsule tab bar; the selected tab sits in a raised inner capsule, tinted with the accent. */
@Composable
internal fun VoiceTabBar(tabs: List<VoiceTab>, selected: VoiceMode, onSelect: (VoiceMode) -> Unit, modifier: Modifier = Modifier) {
    com.usesenko.app.ui.components.SenkoModeControl(
        modes = tabs.map { com.usesenko.app.ui.components.SuiteMode(it.mode, it.label, it.icon, it.tag) },
        selection = selected, onSelect = onSelect, modifier = modifier.widthIn(max = 420.dp),
    )
}

internal enum class MicState { IDLE, LISTENING, STOP, BUSY }

/** The big round accent mic. Listening shows a pause glyph inside a ring that follows the input level. */
@Composable
// style: exception (Camera and media overlays: Voice's record control, like the camera shutter, with its ring drawn from the live input level)
internal fun VoiceMicButton(state: MicState, levels: List<Float>, enabled: Boolean, onClick: () -> Unit, modifier: Modifier = Modifier,
    identifier: String = "voice.mic", description: String? = null) {
    val level = levels.takeLast(4).maxOrNull()?.coerceIn(0f, 1f) ?: 0f
    val ring = animateFloatAsState(if (state == MicState.LISTENING) 1.08f + level * 0.35f else 1f, senkoSpec(SenkoMotion.STANDARD), label = "micRing")
    val label = description ?: stringResource(if (state == MicState.IDLE) R.string.voice_start else R.string.voice_stop_listening)
    Box(modifier.size(96.dp), contentAlignment = Alignment.Center) {
        if (state == MicState.LISTENING) Box(Modifier.size(64.dp).graphicsLayer { scaleX = ring.value; scaleY = ring.value }.clip(CircleShape).background(VoiceColors.accent.copy(alpha = 0.28f)))
        Box(
            Modifier.size(64.dp).clip(CircleShape).background(if (enabled) VoiceColors.accent else VoiceColors.accent.copy(alpha = 0.4f))
                .clickable(enabled = enabled, role = Role.Button, onClickLabel = label, onClick = onClick)
                .semantics { contentDescription = label }.testTag(identifier),
            contentAlignment = Alignment.Center,
        ) {
            when (state) {
                MicState.STOP -> Icon(Icons.Outlined.Stop, null, Modifier.size(SenkoIconSize.large), tint = VoiceColors.onAccent)
                MicState.IDLE -> Icon(Icons.Outlined.Mic, null, Modifier.size(SenkoIconSize.display), tint = VoiceColors.onAccent)
                MicState.LISTENING -> Icon(Icons.Outlined.Pause, null, Modifier.size(SenkoIconSize.large), tint = VoiceColors.onAccent)
                // style: exception (Camera and media overlays: the record control's busy ring, sized to the 64 dp control)
                MicState.BUSY -> CircularProgressIndicator(Modifier.size(30.dp), color = VoiceColors.onAccent, strokeWidth = 3.dp)
            }
        }
    }
}

/** "Japanese ⌃⌄": a language label that opens the picker. */
@Composable
internal fun VoiceLanguageLabel(label: String, enabled: Boolean, onClick: () -> Unit, modifier: Modifier = Modifier, description: String? = null) {
    Row(
        modifier.heightIn(min = 40.dp).clip(RoundedCornerShape(SenkoRadius.md)).clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .then(if (description != null) Modifier.semantics { contentDescription = description } else Modifier),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Text(label, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold, color = if (enabled) VoiceColors.text else VoiceColors.secondary,
            maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
        Icon(Icons.Outlined.UnfoldMore, null, Modifier.size(SenkoIconSize.inline), tint = VoiceColors.secondary)
    }
}

/** Glass pill with a language label, for Notes and Senko. */
@Composable
internal fun VoiceLanguagePill(label: String, enabled: Boolean, onClick: () -> Unit, description: String) {
    Box(Modifier.clip(CircleShape).background(VoiceColors.bubble).border(SenkoBorder.hairline, VoiceColors.line, CircleShape).padding(horizontal = 14.dp)) {
        VoiceLanguageLabel(label, enabled, onClick, description = description)
    }
}

/** Searchable list of languages offered in Voice. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun VoiceLanguagePicker(selected: String, languages: List<String>, label: (String) -> String, onPick: (String) -> Unit, onDismiss: () -> Unit) {
    var query by remember { mutableStateOf("") }
    val filtered = remember(query, languages) {
        languages.map { it to label(it) }.filter { (tag, text) -> VoiceLanguageCatalog.matches(tag, query, text) }
    }
    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true), containerColor = VoiceColors.bubble) {
        Column(Modifier.fillMaxWidth().fillMaxHeight(0.9f)) {
            Text(stringResource(R.string.voice_choose_language), Modifier.padding(horizontal = 24.dp), style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.SemiBold)
            SenkoSearchField(query, { query = it }, stringResource(R.string.voice_search_languages),
                Modifier.padding(horizontal = 16.dp, vertical = 12.dp), testTag = "voice.languageSearch")
            LazyColumn(Modifier.fillMaxWidth().weight(1f), contentPadding = PaddingValues(bottom = 24.dp)) {
                items(filtered, key = { it.first }) { (tag, text) ->
                    val isSelected = tag == selected
                    Row(
                        Modifier.fillMaxWidth().heightIn(min = 52.dp).clickable(role = Role.Button) { onPick(tag) }
                            .semantics { this.selected = isSelected }.padding(horizontal = 24.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(text, Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge, color = if (isSelected) VoiceColors.accent else VoiceColors.text)
                        if (isSelected) Icon(Icons.Outlined.Check, null, tint = VoiceColors.accent)
                    }
                }
            }
        }
    }
}
