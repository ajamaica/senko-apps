package com.usesenko.app.ui.chat

import androidx.compose.material.icons.outlined.Flag
import com.usesenko.app.ui.report.ContentReportDraft
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBars
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.ArrowForward
import androidx.compose.material.icons.filled.Bolt
import androidx.compose.material.icons.filled.BugReport
import androidx.compose.material.icons.filled.Build
import androidx.compose.material.icons.filled.Compress
import androidx.compose.material.icons.filled.DataUsage
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Description
import androidx.compose.material.icons.filled.Extension
import androidx.compose.material.icons.filled.Language
import androidx.compose.material.icons.filled.Menu
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.Psychology
import androidx.compose.material.icons.filled.Terminal
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material.icons.outlined.Forum
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.CenterAlignedTopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.material.icons.automirrored.filled.VolumeOff
import androidx.compose.material.icons.automirrored.filled.VolumeUp
import androidx.compose.ui.platform.LocalContext
import com.usesenko.app.speech.VoiceOutputState
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.theme.SenkoIconSize
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.usesenko.app.BuildConfig
import com.usesenko.app.R
import com.usesenko.app.suggestions.SessionSource
import com.usesenko.app.ui.components.ProactiveTag
import com.usesenko.app.ui.chat.screen.ChatMenu
import com.usesenko.app.ui.chat.screen.ChatMenuEntry
import com.usesenko.app.ui.chat.screen.ChatMenuItem
import com.usesenko.app.ui.chat.screen.ChatMenuState
import com.usesenko.app.ui.chat.screen.ComposerChromeRules
import com.usesenko.app.ui.chat.screen.MenuEffect
import com.usesenko.app.ui.chat.screen.TopBarNavigation
import com.usesenko.app.ui.components.SenkoCircleButton
import com.usesenko.app.ui.components.SenkoMenuDivider
import com.usesenko.app.ui.theme.ChatColors
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.components.SenkoMenuTrailing
import com.usesenko.app.ui.components.SenkoMenuTone

/** Where the top bar's menu can send the user. */
internal class ChatTopBarActions(
    val onBack: () -> Unit,
    val onToggleSidebar: (() -> Unit)?,
    val onNewChat: () -> Unit,
    val onOpenTerminal: () -> Unit,
    val onBrowseChatFiles: () -> Unit,
)

/**
 * The chat's top bar: "Senko" over the model (tap to pick another), the speaker button, the leading
 * back arrow or sidebar toggle, and the "…" options sheet built from [ChatMenu].
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun ChatTopBar(
    ui: ChatScreenUi,
    viewModel: ChatViewModel,
    chrome: ScreenChrome,
    isTwoPane: Boolean,
    sidebarCollapsed: Boolean,
    hasSkills: Boolean,
    hasMcps: Boolean,
    hasMemory: Boolean,
    actions: ChatTopBarActions,
) {
    val modelName by viewModel.modelName.collectAsState()
    val sessionTitle by viewModel.sessionTitle.collectAsState()
    val title = ChatMenu.title(sessionTitle)
    val activeEntryId by viewModel.activeEntryId.collectAsState()
    val sessionSource by viewModel.sessionSource.collectAsState()
    var chatMenuOpen by ui.chatMenu
    CenterAlignedTopAppBar(
        title = {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Column(
                    Modifier.weight(1f, fill = false).padding(horizontal = 8.dp).heightIn(min = 48.dp).clickable { ui.modelPicker.value = true },
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text(title, Modifier.weight(1f, fill = false), maxLines = 1, overflow = TextOverflow.Ellipsis,
                            style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.SemiBold)
                        if (SessionSource.isProactive(sessionSource)) ProactiveTag()
                    }
                    Text(
                        ChatMenu.subtitle(modelName) ?: stringResource(R.string.chat_topbar_choose_model),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
                ChatSpeaker(activeEntryId)
            }
        },
        navigationIcon = { TopBarNavigationIcon(TopBarNavigation.of(isTwoPane, actions.onToggleSidebar != null, sidebarCollapsed), actions) },
        actions = {
            Box {
                SenkoCircleButton(
                    icon = Icons.Default.MoreVert,
                    description = stringResource(R.string.webpreview_more),
                    onClick = { ComposerChromeRules.openChatMenu(viewModel.showSlashMenu.value, chrome) },
                )
                if (chatMenuOpen) {
                    ChatOptionsSheet(onDismiss = { chatMenuOpen = false }) {
                        ChatMenuContent(ui, viewModel, hasSkills, hasMcps, hasMemory, actions)
                    }
                }
            }
        },
        windowInsets = WindowInsets.statusBars,
        colors = TopAppBarDefaults.topAppBarColors(
            containerColor = ChatColors.background.copy(alpha = 0.92f),
            scrolledContainerColor = ChatColors.background.copy(alpha = 0.92f),
        ),
        // Sized for the two-row title (T-topbar-model-row-clip, T-android-topbar-shrink); grows with the
        // font scale, which a fixed height clipped at the largest sizes.
        expandedHeight = topBarHeight(),
    )
}

/** The speaker beside the title while spoken replies are on; it opens their controls. */
@Composable
private fun ChatSpeaker(activeEntryId: String?) {
    val context = LocalContext.current
    LaunchedEffect(Unit) { VoiceOutputState.init(context) }
    val enabled by VoiceOutputState.isEnabled.collectAsState()
    val muted by VoiceOutputState.isMuted.collectAsState()
    var controls by remember { mutableStateOf(false) }
    if (enabled) {
        SenkoIconButton(
            icon = if (muted) Icons.AutoMirrored.Filled.VolumeOff else Icons.AutoMirrored.Filled.VolumeUp,
            contentDescription = stringResource(R.string.chat_options_spoken_replies_settings),
            onClick = { controls = true },
        )
    }
    if (controls) SpokenRepliesSheet(activeEntryId, onDismiss = { controls = false })
}

/** Both title rows' line heights plus the bar's vertical padding, never below the standard 68 dp. */
@Composable
private fun topBarHeight(): Dp {
    val typography = MaterialTheme.typography
    val rows = with(LocalDensity.current) {
        typography.titleLarge.lineHeight.toDp() + typography.bodySmall.lineHeight.toDp()
    }
    return maxOf(68.dp, rows + 16.dp)
}

@Composable
private fun TopBarNavigationIcon(navigation: TopBarNavigation, actions: ChatTopBarActions) {
    when (navigation) {
        TopBarNavigation.Back -> SenkoCircleButton(
            icon = Icons.AutoMirrored.Filled.ArrowBack,
            description = stringResource(R.string.common_back),
            onClick = actions.onBack,
        )
        // One glyph for both states; the label says what a tap does. The bar is 4 dp taller than the
        // session list's, so the icon is lifted 2 dp onto the list's baseline and drawn at the large
        // icon token (24 dp; it was 28 before Style 1.0) to match the list's icons (T-android-split-toggle-align).
        is TopBarNavigation.Sidebar -> SenkoIconButton(Icons.Filled.Menu, stringResource(if (navigation.collapsed) R.string.chat_show_sidebar else R.string.chat_hide_sidebar), onClick = { actions.onToggleSidebar?.invoke() }, selected = null, modifier = Modifier.offset(y = (-2).dp), iconSize = SenkoIconSize.large)
        TopBarNavigation.Empty -> Unit
    }
}

@Composable
private fun ColumnScope.ChatMenuContent(
    ui: ChatScreenUi,
    viewModel: ChatViewModel,
    hasSkills: Boolean,
    hasMcps: Boolean,
    hasMemory: Boolean,
    actions: ChatTopBarActions,
) {
    val inputText by viewModel.inputText.collectAsState()
    val attachments by viewModel.attachments.collectAsState()
    val sharedDraft by viewModel.hasInjectedShareContent.collectAsState()
    val streaming by viewModel.isStreaming.collectAsState()
    val messages by viewModel.messages.collectAsState()
    val memoryEnabled by viewModel.memoryEnabled.collectAsState()
    val showEnhancedCache by viewModel.showEnhancedCacheToggle.collectAsState()
    val enhancedCacheOn by viewModel.enhancedCacheEnabled.collectAsState()
    val showFastMode by viewModel.showFastModeToggle.collectAsState()
    val fastModeOn by viewModel.fastModeEnabled.collectAsState()
    val autoCompactOn by viewModel.autoCompactEnabled.collectAsState()
    val state = ChatMenuState(
        sharedDraft = sharedDraft,
        hasDraftContent = inputText.isNotBlank() || attachments.isNotEmpty(),
        streaming = streaming,
        hasSkills = hasSkills,
        hasMcps = hasMcps,
        hasMemory = hasMemory,
        memoryEnabled = memoryEnabled,
        showEnhancedCache = showEnhancedCache,
        enhancedCacheOn = enhancedCacheOn,
        showFastMode = showFastMode,
        fastModeOn = fastModeOn,
        autoCompactOn = autoCompactOn,
        debugBuild = BuildConfig.DEBUG,
        hasReply = !streaming && ContentReportTargets.latestReply(messages) != null,
    )
    val run: (List<MenuEffect>) -> Unit = { effects -> effects.forEach { applyMenuEffect(it, ui, viewModel, actions) } }
    MenuEntries(ChatMenu.entries(state), state, run, cacheConfirmed = { viewModel.isEnhancedCacheConfirmed() })
}

@Composable
private fun MenuEntries(entries: List<ChatMenuEntry>, state: ChatMenuState, run: (List<MenuEffect>) -> Unit, cacheConfirmed: () -> Boolean) {
    for (entry in entries) {
        when (entry) {
            ChatMenuEntry.Divider -> SenkoMenuDivider()
            ChatMenuEntry.OnThisPhoneHeading -> ChatMenuHeading(stringResource(R.string.chat_menu_on_this_phone))
            is ChatMenuEntry.Section -> {
                val title = when (entry.kind) {
                    ChatMenuEntry.Section.Kind.CHAT_DETAILS -> R.string.chat_menu_chat_details
                    ChatMenuEntry.Section.Kind.ADVANCED -> R.string.settings_advanced
                }
                ChatOptionsSection(stringResource(title)) { MenuEntries(entry.entries, state, run, cacheConfirmed) }
            }
            is ChatMenuEntry.Item -> MenuRow(entry.item, state, run, cacheConfirmed)
        }
    }
}

/** Label, glyph and whether the row draws in the error colour. */
private data class RowLook(val label: Int, val icon: ImageVector, val destructive: Boolean = false)

private fun look(item: ChatMenuItem): RowLook? = when (item) {
    ChatMenuItem.SPOKEN_REPLIES -> null
    ChatMenuItem.MOVE_DRAFT -> RowLook(R.string.chat_menu_move_draft, Icons.AutoMirrored.Filled.ArrowForward)
    ChatMenuItem.CHANGE_MODEL -> RowLook(R.string.chat_menu_change_model, Icons.Default.Tune)
    ChatMenuItem.NEW_CHAT -> RowLook(R.string.chat_menu_new_chat, Icons.Outlined.Forum)
    ChatMenuItem.OPEN_TERMINAL -> RowLook(R.string.chat_menu_open_terminal, Icons.Default.Terminal)
    ChatMenuItem.OPEN_BROWSER -> RowLook(R.string.chat_menu_open_browser, Icons.Default.Language)
    ChatMenuItem.BROWSE_FILES -> RowLook(R.string.chat_menu_browse_chat_files, Icons.Default.Description)
    ChatMenuItem.SKILLS -> RowLook(R.string.session_skills_title, Icons.Default.Build)
    ChatMenuItem.MCPS -> RowLook(R.string.session_mcps_title, Icons.Default.Extension)
    ChatMenuItem.MEMORY -> RowLook(R.string.session_memory_title, Icons.Default.Psychology)
    ChatMenuItem.TOKEN_USAGE -> RowLook(R.string.usage_title, Icons.Default.DataUsage)
    ChatMenuItem.ENHANCED_CACHE -> RowLook(R.string.chat_menu_enhanced_cache, Icons.Default.Bolt)
    ChatMenuItem.FAST_MODE -> RowLook(R.string.chat_menu_fast_mode, Icons.Default.Bolt)
    ChatMenuItem.AUTO_COMPACT -> RowLook(R.string.chat_menu_auto_compact, Icons.Default.Compress)
    ChatMenuItem.REPORT_REPLY -> RowLook(R.string.report_reply_menu, Icons.Outlined.Flag)
    ChatMenuItem.DEBUG_CRASH -> RowLook(R.string.debug_trigger_crash_menu, Icons.Default.BugReport, destructive = true)
    ChatMenuItem.CLEAR_CHAT -> RowLook(R.string.chat_menu_clear_chat, Icons.Default.Delete, destructive = true)
}

@Composable
private fun MenuRow(item: ChatMenuItem, state: ChatMenuState, run: (List<MenuEffect>) -> Unit, cacheConfirmed: () -> Boolean) {
    val look = look(item)
    if (look == null) {
        SpokenRepliesToggle()
        return
    }
    val checked = ChatMenu.checked(item, state)
    SenkoMenuItem(
        stringResource(look.label),
        onClick = { run(ChatMenu.tap(item, state, cacheConfirmed())) },
        icon = look.icon,
        tone = if (look.destructive) SenkoMenuTone.Destructive else SenkoMenuTone.Default,
        trailing = checked?.let { on -> SenkoMenuTrailing.Switch(on) { run(ChatMenu.switched(item, it, state, cacheConfirmed())) } },
    )
}

private fun applyMenuEffect(effect: MenuEffect, ui: ChatScreenUi, viewModel: ChatViewModel, actions: ChatTopBarActions) {
    when (effect) {
        MenuEffect.CloseMenu -> ui.chatMenu.value = false
        is MenuEffect.SetEnhancedCache -> viewModel.setEnhancedCacheEnabled(effect.on)
        is MenuEffect.SetFastMode -> viewModel.setFastModeEnabled(effect.on)
        is MenuEffect.SetAutoCompact -> viewModel.setAutoCompactEnabled(effect.on)
        // Lets the user check that ACRA and the native crash log still write their files (T287).
        MenuEffect.Crash -> throw RuntimeException("Debug crash triggered by user (T287)")
        is MenuEffect.Open -> when (effect.target) {
            MenuEffect.Target.MOVE_SHEET -> ui.moveSheet.value = true
            MenuEffect.Target.MODEL_PICKER -> ui.modelPicker.value = true
            MenuEffect.Target.NEW_CHAT -> actions.onNewChat()
            MenuEffect.Target.NEW_CHAT_STOP_DIALOG -> ui.newChatStopDialog.value = true
            MenuEffect.Target.TERMINAL -> actions.onOpenTerminal()
            MenuEffect.Target.BROWSER -> viewModel.toggleBrowserSheet()
            MenuEffect.Target.FILES -> actions.onBrowseChatFiles()
            MenuEffect.Target.SKILLS_SHEET -> ui.skillsSheet.value = true
            MenuEffect.Target.MCPS_SHEET -> ui.mcpsSheet.value = true
            MenuEffect.Target.MEMORY_SHEET -> viewModel.toggleMemorySheet()
            MenuEffect.Target.TOKEN_USAGE_SHEET -> ui.tokenUsageSheet.value = true
            MenuEffect.Target.ENHANCED_CACHE_DIALOG -> ui.enhancedCacheDialog.value = true
            MenuEffect.Target.CLEAR_CHAT_DIALOG -> ui.clearChatDialog.value = true
            MenuEffect.Target.REPORT_REPLY_SHEET -> ContentReportTargets.latestReply(viewModel.messages.value)?.let {
                ui.contentReport.value = ContentReportDraft(ContentReportDraft.Kind.TEXT, content = it, model = viewModel.modelName.value)
            }
        }
    }
}

