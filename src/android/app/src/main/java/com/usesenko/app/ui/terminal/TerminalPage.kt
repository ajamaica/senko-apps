package com.usesenko.app.ui.terminal

import android.app.Activity
import android.content.ContextWrapper
import android.content.ClipboardManager
import android.content.res.Configuration
import androidx.core.view.WindowCompat
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.filled.KeyboardReturn
import androidx.compose.material.icons.automirrored.filled.KeyboardTab
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.Keyboard
import androidx.compose.material.icons.outlined.PauseCircle
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.usesenko.app.R
import com.usesenko.app.sandbox.TerminalOutput
import com.usesenko.app.sandbox.TerminalSession
import com.usesenko.app.terminal.RecordWebOpen
import com.usesenko.app.terminal.SenkoOpenUrlBroker
import com.usesenko.app.ui.components.RecordBrowserDialog
import com.usesenko.app.ui.components.SenkoCircleButton
import com.usesenko.app.ui.components.SenkoCircleColors
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.components.RecordChipList
import com.usesenko.app.ui.components.RecordLinkChips
import com.usesenko.app.ui.components.RecordRefusedNote
import com.usesenko.app.ui.preview.RecordProfiles
import com.usesenko.app.ui.components.UrlPreviewSheet
import com.usesenko.app.ui.terminal.canvas.TerminalInputView
import com.usesenko.app.ui.terminal.canvas.TerminalNativeViewCompose
import com.usesenko.app.ui.terminal.canvas.rememberTerminalInputController
import com.usesenko.app.ui.terminal.emulator.TerminalEmulator
import kotlinx.coroutines.delay
import com.usesenko.app.ui.direction.KeepLtr
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.components.SenkoMenuColors
import com.usesenko.app.ui.theme.SenkoIconSize

// Shared warm terminal palette; ANSI colors remain unchanged.
private val TerminalBg = com.usesenko.app.ui.terminal.emulator.TerminalPalette.defaultBackground
private val TerminalFg = com.usesenko.app.ui.terminal.emulator.TerminalPalette.defaultForeground
private val AccessoryBg = TerminalBg
private val AccButtonBg = TerminalFg.copy(alpha = 0.08f)
private val AccButtonActive = com.usesenko.app.ui.theme.NightScheme.primary
private val TopButtonBg = TerminalFg.copy(alpha = 0.08f)
private val TopButtonBorder = TerminalFg.copy(alpha = 0.2f)

/**
 * What an `init_command` types into a terminal for [sessionId]. A Code project's conversation (by its stored kind, a
 * store error counting as Code, also before its project opens after a relaunch) types nothing at all: its text came from
 * the agent. Every other terminal, a chat's or none (a link from outside, `SenkoNavigationHost`, a marker from a kept
 * terminal), types it as given; TerminalInput.prefill then cleans it where it is typed (no line break, never run).
 * iOS twin: LinuxTerminalViewModel.typedInitCommand.
 */
internal suspend fun typedInitCommand(command: String, sessionId: String?): String? {
    if (command.isEmpty()) return null
    // A terminal of no chat: main's TerminalInput.prefill makes it typed, never run.
    if (sessionId == null) return command
    return if (com.usesenko.app.sandbox.ExecutionCoordinator.ownsShell(sessionId)) null else command
}

@Composable
fun TerminalScreen(
    session: TerminalSession,
    onBack: () -> Unit,
    onBrowseFiles: () -> Unit,
    onDeviceEnvironment: () -> Unit,
    initCommand: String? = null,
    sessionId: String? = null,
    directory: String? = null,
) {
    val terminal = remember(session) { TerminalEmulator() }
    val applicationKeys by remember(terminal) { derivedStateOf { terminal.applicationCursorKeys } }
    TerminalSystemBarAppearance()
    val input = rememberTerminalInputController()
    val configuration = LocalConfiguration.current
    LaunchedEffect(input, configuration.keyboard, configuration.hardKeyboardHidden) {
        if (configuration.keyboard == Configuration.KEYBOARD_QWERTY &&
            configuration.hardKeyboardHidden == Configuration.HARDKEYBOARDHIDDEN_NO
        ) input.requestFocus()
    }
    val state by session.state.collectAsState()
    val cleared by session.clearVersion.collectAsState()
    val pending by SenkoOpenUrlBroker.pendingUrl.collectAsState()
    var preview by remember { mutableStateOf<String?>(null) }
    /** [preview] is a guest record's page in a private profile ([RecordWebOpen]). */
    var previewPrivate by remember { mutableStateOf(false) }
    /** With [previewPrivate]: the shared overflow profile. */
    var previewOverflow by remember { mutableStateOf(false) }
    /** A chip whose page can have no private profile: the user is asked whether to open it in the browser. */
    var askBrowser by remember { mutableStateOf<String?>(null) }
    /** Records' pages waiting for the user's tap where the WebView has no private profiles. */
    val recordChips = remember { mutableStateListOf<String>() }
    /** A private preview's "Open in browser": the in-app browser, with the user's cookies, on the user's tap. */
    var browserUrl by remember { mutableStateOf<String?>(null) }
    var commandSent by remember(session, initCommand) { mutableStateOf(false) }
    var control by remember { mutableStateOf(false) }
    val context = LocalContext.current
    val keyboardShown = WindowInsets.ime.getBottom(LocalDensity.current) > 0
    DisposableEffect(session) {
        SenkoOpenUrlBroker.setTerminalVisible(true)
        terminal.onResponse = session::sendRawBytes
        // The shell's output is parsed on the thread that reads it; this thread only draws the result.
        session.output = TerminalOutput(terminal::feed)
        if (!session.isRunning) session.start(sessionId, directory = directory)
        onDispose {
            input.clearFocus()
            session.stop()
            session.output = null
            SenkoOpenUrlBroker.setTerminalVisible(false)
        }
    }
    LaunchedEffect(pending) {
        pending?.let {
            // A record's web page never gets the user's cookies: a private preview, or only a chip the user taps.
            if (SenkoOpenUrlBroker.isWebScheme(it.scheme)) when (RecordWebOpen.mode(fromRecord = true, RecordWebOpen.opensPrivately(RecordProfiles.support(), RecordProfiles.hasRoom()))) {
                RecordWebOpen.Mode.ISOLATED -> { previewPrivate = true; previewOverflow = false; preview = it.toString() }
                else -> RecordChipList.add(recordChips, it.toString())
            }
            SenkoOpenUrlBroker.consume()
        }
    }
    LaunchedEffect(terminal, cleared) { if (cleared > 0) terminal.feed("\u001bc".toByteArray()) }
    LaunchedEffect(session, state, initCommand) {
        if (state == TerminalSession.State.RUNNING && initCommand != null && !commandSent) {
            delay(200)
            // A Code conversation's link types nothing (typedInitCommand); every other route's prefill is cleaned here,
            // where it is typed: it never presses Enter.
            typedInitCommand(initCommand, sessionId)
                ?.let { com.usesenko.app.sandbox.sessions.TerminalInput.prefill(it) }
                ?.let { session.sendRawBytes(it.toByteArray(Charsets.UTF_8)) }
            commandSent = true
        }
    }
    val write: (ByteArray) -> Unit = { bytes ->
        val single = bytes.singleOrNull()?.toInt()?.and(255)
        if (control && single != null && (single in 65..90 || single in 97..122)) {
            session.sendRawBytes(byteArrayOf((single and 31).toByte()))
            control = false
        } else {
            session.sendRawBytes(bytes)
        }
        terminal.scrollOffset = 0
    }
    Box(Modifier.fillMaxSize().background(TerminalBg)) {
        Column(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.systemBars.only(WindowInsetsSides.Horizontal + WindowInsetsSides.Bottom)).imePadding()) {
            TerminalHeading(
                close = { session.stop(); onBack() },
                browse = onBrowseFiles,
                environment = onDeviceEnvironment,
                clear = { session.sendRawBytes(byteArrayOf(21)); session.clearOutput() },
            )
            RecordRefusedNote(SenkoOpenUrlBroker.TERMINAL_KEY)
            RecordLinkChips(recordChips, browserSession = RecordWebOpen.chipSaysBrowserSession(RecordProfiles.support())) { url ->
                when (RecordWebOpen.chipOpen(RecordProfiles.support(), RecordProfiles.hasRoom())) {
                    RecordWebOpen.ChipOpen.PRIVATE -> { previewPrivate = true; previewOverflow = false; preview = url }
                    RecordWebOpen.ChipOpen.OVERFLOW -> { previewPrivate = true; previewOverflow = true; preview = url }
                    RecordWebOpen.ChipOpen.ASK_BROWSER -> askBrowser = url
                    RecordWebOpen.ChipOpen.SHARED_PREVIEW -> { previewPrivate = false; previewOverflow = false; preview = url }
                }
            }
            TerminalNativeViewCompose(
                emulator = terminal,
                modifier = Modifier.weight(1f).fillMaxWidth().padding(start = 16.dp, end = 16.dp, top = 16.dp),
                onResize = { columns, rows -> terminal.resize(columns, rows); session.setWindowSize(columns, rows) },
                onTap = { input.requestFocus() },
            )
            TerminalAccessoryRow(
                keyboardShown, control, applicationKeys,
                toggleKeyboard = { if (keyboardShown) input.clearFocus() else input.requestFocus() },
                paste = {
                    context.getSystemService(ClipboardManager::class.java).primaryClip?.let { clip ->
                        if (clip.itemCount > 0) {
                            session.sendRawBytes(com.usesenko.app.sandbox.sessions.TerminalInput.paste(
                                clip.getItemAt(0).coerceToText(context).toString(), bracketed = terminal.bracketedPaste))
                            terminal.scrollOffset = 0
                        }
                    }
                },
                toggleControl = { control = !control },
                write = { bytes -> session.sendRawBytes(bytes); terminal.scrollOffset = 0 },
            )
        }
        TerminalInputView(write, applicationKeys, Modifier.size(1.dp), input) { terminal.bracketedPaste }
    }
    preview?.let { url ->
        UrlPreviewSheet(url, fromRecord = true, isolated = previewPrivate, overflow = previewOverflow,
            onOpenInBrowser = { address -> preview = null; browserUrl = address }) { preview = null }
    }
    browserUrl?.let { address -> TerminalBrowser(address) { browserUrl = null } }
    askBrowser?.let { url -> RecordBrowserDialog(url, onOpen = { askBrowser = null; browserUrl = url }, onDismiss = { askBrowser = null }) }
}

/** The in-app browser over the terminal (Home's tabs, as the Home screen opens them), on [address]. */
@Composable
private fun TerminalBrowser(address: String, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val pool = (context.applicationContext as? com.usesenko.app.SenkoApp)?.homeBrowserTabPool
    if (pool == null) {
        LaunchedEffect(address) { com.usesenko.app.ui.preview.openExternalFromSheet(context, address); onDismiss() }
        return
    }
    remember(address) { pool.selectOrCreateTabForURL(address) }
    com.usesenko.app.ui.browser.BrowserSheet(tabPool = pool, onDismiss = onDismiss)
}

@Composable
private fun TerminalHeading(close: () -> Unit, browse: () -> Unit, environment: () -> Unit, clear: () -> Unit) {
    var menu by remember { mutableStateOf(false) }
    Row(
        Modifier.fillMaxWidth().windowInsetsPadding(WindowInsets.systemBars.only(WindowInsetsSides.Top))
            .padding(horizontal = 12.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        SenkoCircleButton(Icons.Default.Close, stringResource(R.string.common_close), close,
            // style: exception (Terminal: the close circle in the terminal's own dark palette)
            colors = SenkoCircleColors(TopButtonBg, TerminalFg, TopButtonBorder))
        Spacer(Modifier.weight(1f))
        Text(stringResource(R.string.home_terminal_title), color = TerminalFg, style = MaterialTheme.typography.titleMedium)
        Spacer(Modifier.weight(1f))
        Box {
            SenkoCircleButton(Icons.Default.MoreHoriz, stringResource(R.string.webpreview_more), { menu = true },
                // style: exception (Terminal: the ⋯ circle in the terminal's own dark palette)
                colors = SenkoCircleColors(TopButtonBg, TerminalFg, TopButtonBorder))
            // The terminal is dark in both appearances, so the menu takes its fill, edge and rows from the terminal palette.
            // 112 dp is the old Material menu's minimum: the rows set the width, as before (202 dp in English).
            SenkoMenu(menu, { menu = false }, alignEnd = true, minWidth = 112.dp,
                colors = SenkoMenuColors(fill = TerminalBg, edge = TopButtonBorder, label = TerminalFg, glyph = TerminalFg)) {
                SenkoMenuItem(stringResource(R.string.storage_browse_files), onClick = { menu = false; browse() }, icon = Icons.Default.FolderOpen)
                SenkoMenuItem(stringResource(R.string.terminal_device_environment), onClick = { menu = false; environment() }, icon = Icons.Default.Terminal)
                SenkoMenuItem(stringResource(R.string.terminal_clear), onClick = { menu = false; clear() }, icon = Icons.Default.Brush)
            }
        }
    }
}

@Composable
private fun TerminalAccessoryRow(
    keyboardShown: Boolean,
    control: Boolean,
    applicationCursorKeys: Boolean,
    toggleKeyboard: () -> Unit,
    paste: () -> Unit,
    toggleControl: () -> Unit,
    write: (ByteArray) -> Unit,
) {
    val scroll = rememberScrollState()
    // The key bar belongs to the terminal: arrow keys send physical cursor moves and the bar keeps its order in RTL.
    KeepLtr { Row(
        Modifier.fillMaxWidth().windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal))
            .background(AccessoryBg).drawWithContent {
            drawContent()
            drawLine(TerminalFg.copy(alpha = 0.12f), Offset.Zero, Offset(size.width, 0f), 1.dp.toPx())
        }.padding(horizontal = 12.dp, vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        TerminalKey(
            stringResource(if (keyboardShown) R.string.terminal_hide_keyboard else R.string.terminal_show_keyboard),
            image = if (keyboardShown) Icons.Default.KeyboardHide else Icons.Outlined.Keyboard,
            action = toggleKeyboard,
        )
        TerminalKey(stringResource(R.string.skill_import_tab_paste), image = Icons.Default.ContentPaste, action = paste)
        Box(Modifier.width(1.dp).height(22.dp).background(TerminalFg.copy(alpha = 0.12f)))
        Row(Modifier.weight(1f).drawWithContent {
            drawContent()
            if (scroll.maxValue > 0) {
                val contentWidth = size.width + scroll.maxValue
                val thumb = size.width * size.width / contentWidth
                val left = scroll.value * size.width / contentWidth
                val y = size.height + 3.dp.toPx()
                drawLine(TerminalFg.copy(alpha = 0.35f), Offset(left, y), Offset(left + thumb, y), 2.dp.toPx(), StrokeCap.Round)
            }
        }.horizontalScroll(scroll), horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
            TerminalKey("Esc", text = "esc") { write(byteArrayOf(27)) }
            TerminalKey(stringResource(R.string.terminal_key_tab), image = Icons.AutoMirrored.Filled.KeyboardTab) { write(byteArrayOf(9)) }
            TerminalKey("Ctrl", text = "ctrl", active = control, toggle = true, action = toggleControl)
            TerminalKey(stringResource(R.string.terminal_key_return), image = Icons.AutoMirrored.Filled.KeyboardReturn) { write(byteArrayOf(13)) }
            TerminalKey(stringResource(R.string.terminal_arrow_up), image = Icons.Default.KeyboardArrowUp) { write("\u001b${if (applicationCursorKeys) 'O' else '['}A".toByteArray()) }
            TerminalKey(stringResource(R.string.terminal_arrow_down), image = Icons.Default.KeyboardArrowDown) { write("\u001b${if (applicationCursorKeys) 'O' else '['}B".toByteArray()) }
            TerminalKey(stringResource(R.string.terminal_arrow_left), image = Icons.AutoMirrored.Filled.KeyboardArrowLeft) { write("\u001b${if (applicationCursorKeys) 'O' else '['}D".toByteArray()) }
            TerminalKey(stringResource(R.string.terminal_arrow_right), image = Icons.AutoMirrored.Filled.KeyboardArrowRight) { write("\u001b${if (applicationCursorKeys) 'O' else '['}C".toByteArray()) }
            TerminalKey("Ctrl+D", text = "EOF") { write(byteArrayOf(4)) }
            TerminalKey("Ctrl+Z", image = Icons.Outlined.PauseCircle) { write(byteArrayOf(26)) }
        }
        TerminalKey(stringResource(R.string.terminal_stop_command), image = Icons.Default.Stop) { write(byteArrayOf(3)) }
    } }
}

@Composable
private fun TerminalKey(
    label: String,
    text: String? = null,
    image: ImageVector? = null,
    active: Boolean = false,
    toggle: Boolean = false,
    action: () -> Unit,
) {
    val description = stringResource(if (active) R.string.terminal_control_on else R.string.terminal_control_off)
    Box(
        Modifier.size(48.dp).clip(RoundedCornerShape(SenkoRadius.md)).background(if (active) AccButtonActive else AccButtonBg)
            .semantics { contentDescription = label; if (toggle) { selected = active; stateDescription = description } }
            .clickable(role = Role.Button, onClick = action),
        contentAlignment = Alignment.Center,
    ) {
        val color = if (active) TerminalBg else TerminalFg
        // style: exception (Terminal: monospaced key caps keep their size in the key bar)
        if (text != null) Text(text, color = color, fontFamily = JetBrainsMonoFontFamily, fontSize = 14.sp, maxLines = 1)
        if (image != null) Icon(image, null, Modifier.size(SenkoIconSize.control), tint = color)
    }
}

/** The terminal surface is dark independently of the surrounding app theme. */
@Composable
private fun TerminalSystemBarAppearance() {
    val view = LocalView.current
    val context = LocalContext.current
    val activity = remember(context) {
        generateSequence(context) { (it as? ContextWrapper)?.baseContext }
            .filterIsInstance<Activity>().firstOrNull()
    }
    DisposableEffect(view, activity) {
        val controller = activity?.let { WindowCompat.getInsetsController(it.window, view) }
        val status = controller?.isAppearanceLightStatusBars
        val navigation = controller?.isAppearanceLightNavigationBars
        controller?.isAppearanceLightStatusBars = false
        controller?.isAppearanceLightNavigationBars = false
        onDispose {
            if (controller != null) {
                controller.isAppearanceLightStatusBars = status!!
                controller.isAppearanceLightNavigationBars = navigation!!
            }
        }
    }
}
