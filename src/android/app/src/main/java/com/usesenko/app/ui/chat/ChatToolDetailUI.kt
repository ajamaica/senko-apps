package com.usesenko.app.ui.chat

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.material3.LocalTextStyle
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.ui.chat.core.ToolInputJson
import com.usesenko.app.ui.chat.messages.*
import com.usesenko.app.ui.direction.KeepLtr
import com.usesenko.app.ui.direction.mirrorInRtl
import com.usesenko.app.ui.direction.withContentDirection
import com.usesenko.app.ui.components.SenkoCircleButton
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.theme.ChatColors
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.util.linkifyUrls
import com.usesenko.app.ui.theme.SenkoIconSize

/*
 * "Senko Computer": the sheet a tool pill opens (iOS ToolLiveSheet). A top bar
 * (close, title, per-tool action), a body drawn per tool (terminal card, diff
 * card, editor card, browser page, image, plain output) and a bottom bar with
 * the call's status and paging through the turn's calls. What each part shows
 * is decided in ui/chat/messages/ToolSheetModel.
 */

/** Links in terminal output: the dark-theme ember, legible on the always-dark card. */
// style: exception (Terminal: link colour of terminal output on the always-dark card, the same in both appearances)
private val TerminalLinkColor = Color(0xFFFFAB7D)

/**
 * The tool sheet for [toolBlocks], starting at [initialIndex]. Docked (tablet
 * side panel) it fills its parent and Back closes it; otherwise it is a modal
 * bottom sheet at 85% height. An empty list closes it straight away.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun ToolDetailSheet(
    toolBlocks: List<AssistantBlock>,
    initialIndex: Int,
    onDismiss: () -> Unit,
    /** Null hides a shell call's "open in terminal" (no terminal to open, as in an editor's panel). */
    onOpenTerminalWithCommand: ((String) -> Unit)? = {},
    onOpenBrowserForUrl: (String) -> Unit = {},
    isDocked: Boolean = false,
) {
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    var index by remember(initialIndex) { mutableStateOf(ToolSheetPager.startIndex(initialIndex, toolBlocks.size)) }
    val block = toolBlocks.getOrNull(index)
    val dismiss by rememberUpdatedState(onDismiss)
    LaunchedEffect(block == null) { if (block == null) dismiss() }
    if (block == null) return
    val live = ToolStatusLook.isLive(block.toolStatus)

    val sheet: @Composable () -> Unit = {
        Column(
            Modifier
                .fillMaxWidth()
                .fillMaxHeight(if (isDocked) 1f else 0.85f)
                .background(ChatColors.secondaryBg),
        ) {
            val args = remember(block.toolArgs) { ToolArgs(block.toolArgs) }
            SheetTopBar(block, toolBlocks, args, isDocked, onDismiss, onOpenTerminalWithCommand, onOpenBrowserForUrl)
            HorizontalDivider(thickness = 1.dp, color = ChatColors.sheetHeaderBorder)
            // Per call: paging starts at the top and from the first reveal window.
            key(block.id) {
                val scroll = rememberScrollState()
                Box(Modifier.weight(1f).fillMaxWidth()) {
                    SheetBody(block, toolBlocks, args, live, scroll)
                }
            }
            // Steps from the live index (not the one drawn), so two taps in one frame move two pages.
            SheetBottomBar(block, live, index, toolBlocks.size) { step -> (index + step).takeIf { it in toolBlocks.indices }?.let { index = it } }
        }
    }
    if (isDocked) {
        BackHandler(onBack = onDismiss)
        sheet()
    } else {
        ModalBottomSheet(
            onDismissRequest = onDismiss,
            sheetState = sheetState,
            dragHandle = null,
            contentWindowInsets = { WindowInsets(0, 0, 0, 0) },
        ) {
            sheet()
        }
    }
}

/**
 * Close, title, and the per-tool action: open the command in the terminal
 * (closing the sheet first), open the page in the session browser, or copy the
 * output (the button shows a check for two seconds).
 */
@Composable
private fun SheetTopBar(
    block: AssistantBlock,
    blocks: List<AssistantBlock>,
    args: ToolArgs,
    isDocked: Boolean,
    onDismiss: () -> Unit,
    onOpenTerminal: ((String) -> Unit)?,
    onOpenBrowser: (String) -> Unit,
) {
    Row(
        modifier = Modifier.fillMaxWidth().background(ChatColors.sheetHeaderBg).padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        SenkoCircleButton(Icons.Default.Close, stringResource(R.string.common_close), { onDismiss() })
        Spacer(Modifier.weight(1f))
        Label(
            stringResource(if (isDocked) R.string.chat_tool_sheet_title_docked else R.string.chat_tool_sheet_title),
            15f,
            ChatColors.primaryText,
            weight = FontWeight.SemiBold,
        )
        Spacer(Modifier.weight(1f))
        val clipboard = LocalClipboardManager.current
        val scope = rememberCoroutineScope()
        val copyCheck = remember(block.id) { CopyCheck(ToolSheetAction.COPIED_MS) }
        val kind = ToolSheetAction.kind(block.toolName)
        if (kind == ToolSheetAction.Kind.TERMINAL && onOpenTerminal == null) return@Row
        SenkoCircleButton(
            if (copyCheck.shown) Icons.Default.Check else MessageIcons.sheetAction(kind),
            stringResource(MessageIcons.sheetActionLabel(kind)),
            onClick = {
            when (val tap = ToolSheetAction.tap(block, blocks, args)) {
                is ToolSheetAction.Tap.OpenTerminal -> {
                    AppLogger.info("ChatScreen", "opening terminal with prefill: ${com.usesenko.app.util.SecretRedaction.commandSummary(tap.command)}")
                    onDismiss()
                    onOpenTerminal?.invoke(tap.command)
                }
                is ToolSheetAction.Tap.OpenBrowser -> {
                    // Back into the session's browser pool, reusing a tab already on this page.
                    AppLogger.info("ChatScreen", "browser_use action → open in session pool: ${com.usesenko.app.util.SecretRedaction.address(tap.url).take(160)}")
                    onOpenBrowser(tap.url)
                }
                is ToolSheetAction.Tap.Copy -> {
                    clipboard.setText(AnnotatedString(tap.text))
                    copyCheck.copied(scope)
                }
                ToolSheetAction.Tap.Nothing -> Unit
            }
        })
    }
}

@Composable
private fun SheetBody(block: AssistantBlock, blocks: List<AssistantBlock>, args: ToolArgs, live: Boolean, scroll: ScrollState) {
    when (val body = ToolSheetBody.of(block, blocks, args, live)) {
        is ToolSheetBody.Shell -> TerminalCard(body.command, block.content, live, scroll)
        is ToolSheetBody.FileEdit -> DiffCard(body, live, scroll)
        is ToolSheetBody.Editor -> {
            val memory = body.glyph == ToolSheetBody.EditorGlyph.MEMORY
            val keywords = body.keywords?.let { stringResource(R.string.chat_tool_memory_keywords, it) + "\n\n" }.orEmpty()
            EditorCard(
                title = body.title,
                icon = MessageIcons.editor(body.glyph),
                iconTint = if (memory) ToolMemoryAccent.copy(alpha = 0.6f) else ChatColors.secondaryText,
                titleColor = if (memory) ToolMemoryAccent else ChatColors.primaryText,
                sizeColor = if (memory) ToolMemoryAccent.copy(alpha = 0.5f) else ChatColors.tertiaryText,
                bodyText = keywords + body.body,
                bodyColor = if (memory) ToolMemoryAccent.copy(alpha = 0.85f) else ChatColors.primaryText,
                isStreaming = live,
                scrollState = scroll,
                trailingText = body.trailing,
            )
        }
        is ToolSheetBody.Browser -> BrowserPage(block, blocks, body, live, scroll)
        is ToolSheetBody.Image -> ImageResult(body.path, block.content, scroll)
        ToolSheetBody.Generic -> PlainOutput(block, live, scroll)
    }
}

/**
 * The shell call as a dark terminal card (iOS ToolLiveSheet): "$ command" and
 * its output, selectable, links tappable. At least 4:3, filling the body; while
 * the command runs a CPU / memory ribbon is pinned to its bottom edge.
 */
@Composable
private fun TerminalCard(command: String, output: String, live: Boolean, scroll: ScrollState) {
    // Sampling runs only while the call does; a finished sheet left open shows no HUD.
    val monitor = rememberSystemResourceMonitor(active = live)
    BoxWithConstraints(Modifier.fillMaxSize().padding(horizontal = 12.dp).padding(top = 12.dp, bottom = 16.dp)) {
        val corner = RoundedCornerShape(SenkoRadius.md)
        Box(
            Modifier
                .fillMaxWidth()
                .fillMaxHeight()
                .heightIn(min = maxWidth * 3f / 4f)
                .clip(corner)
                .background(ChatColors.codeBlockBg)
                .border(width = SenkoBorder.hairline, color = ChatColors.codeBlockText.copy(alpha = 0.18f), shape = corner),
        ) {
            // Its own selection container, so a long-press here stays in this subtree.
            // A terminal: "$ command" and its output stay left-to-right in every direction (iOS ToolShellLines).
            SelectionContainer { KeepLtr {
                // The bottom reserve keeps the last line clear of the HUD ribbon (~22 dp).
                Column(Modifier.fillMaxWidth().verticalScroll(scroll).padding(14.dp).padding(bottom = if (live) 28.dp else 0.dp)) {
                    Label("$ $command", 13f, ChatColors.codeBlockText, weight = FontWeight.Bold, mono = true, lineHeight = 18f)
                    if (output.isNotEmpty()) {
                        val onUrl = LocalMarkdownUrlClickHandler.current
                        val text = remember(output, onUrl) {
                            if (onUrl == null) AnnotatedString(output)
                            else linkifyUrls(text = output, onClick = onUrl, linkColor = TerminalLinkColor)
                        }
                        Label(text, 13f, ChatColors.codeBlockText, mono = true, lineHeight = 18f)
                    }
                }
            } }
            if (live) ResourceRibbon(monitor)
        }
    }
}

@Composable
private fun androidx.compose.foundation.layout.BoxScope.ResourceRibbon(monitor: SystemResourceMonitor) {
    Row(
        modifier = Modifier.align(Alignment.BottomCenter).fillMaxWidth().background(ChatColors.codeBlockBg).padding(vertical = 2.5.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp, Alignment.CenterHorizontally),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Label(monitor.formattedCpu(), 11f, ChatColors.codeBlockText, weight = FontWeight.Medium, mono = true)
        Label(monitor.formattedMem(), 11f, ChatColors.codeBlockText.copy(alpha = 0.7f), weight = FontWeight.Medium, mono = true)
    }
}

/**
 * A file edit as a bordered card (iOS ToolLiveSheet edit view): file name and
 * size, the removed and added lines as red / green ribbons, and once done an
 * "Edited <path>" footer with the result's "(…)" detail.
 */
@Composable
private fun DiffCard(edit: ToolSheetBody.FileEdit, live: Boolean, scroll: ScrollState) {
    // ChatColors.isDark follows the in-app theme override; isSystemInDarkTheme() would not.
    val dark = ChatColors.isDark
    val border = MaterialTheme.colorScheme.outlineVariant
    // style: exception (Markdown and code: diff line colours)
    val removedBg = if (dark) Color(0xFF4D1414) else Color(0xFFFFE5E5)
    // style: exception (Markdown and code: diff line colours)
    val removedInk = if (dark) Color(0xFFFF6666) else Color(0xFFCC1A1A)
    // style: exception (Markdown and code: diff line colours)
    val addedBg = if (dark) Color(0xFF144D14) else Color(0xFFE5FFE5)
    // style: exception (Markdown and code: diff line colours)
    val addedInk = if (dark) Color(0xFF66FF66) else Color(0xFF1A991A)
    val size = if (live) stringResource(R.string.chat_tool_size_streaming) else ToolSizes.diff(edit.byteCount)

    BoxWithConstraints(Modifier.fillMaxSize().padding(12.dp)) {
        val corner = RoundedCornerShape(SenkoRadius.md)
        // fillMaxHeight bounds the column so the ribbon scrolls instead of
        // spilling over the bottom bar.
        Column(
            Modifier
                .fillMaxWidth()
                .fillMaxHeight()
                .heightIn(min = maxWidth * 3f / 4f)
                .clip(corner)
                .background(MaterialTheme.colorScheme.surfaceContainer)
                .border(SenkoBorder.hairline, border, corner),
        ) {
            Row(
                Modifier.fillMaxWidth().background(ChatColors.secondaryBg).padding(horizontal = 12.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Icon(Icons.Default.EditNote, contentDescription = null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(SenkoIconSize.small))
                Spacer(Modifier.width(6.dp))
                Label(
                    edit.fileName.ifEmpty { "(file)" },
                    13f,
                    ChatColors.primaryText,
                    modifier = Modifier.weight(1f, fill = false),
                    weight = FontWeight.Medium,
                    mono = true,
                    maxLines = 1,
                    ellipsis = true,
                )
                Spacer(Modifier.width(6.dp))
                Label(
                    "($size)",
                    11f,
                    if (live) MaterialTheme.colorScheme.primary.copy(alpha = 0.8f) else ChatColors.tertiaryText,
                )
            }
            HorizontalDivider(thickness = 0.5.dp, color = border)
            SelectionContainer {
                Column(Modifier.fillMaxWidth().verticalScroll(scroll), verticalArrangement = Arrangement.spacedBy(0.dp)) {
                    for (line in DiffLines.of(edit.removed, edit.added)) {
                        Label(
                            line.text,
                            13f,
                            if (line.added) addedInk else removedInk,
                            modifier = Modifier .fillMaxWidth() .background(if (line.added) addedBg else removedBg) .padding(horizontal = 14.dp, vertical = 2.dp),
                            mono = true,
                            lineHeight = 17f,
                        )
                    }
                }
            }
            if (edit.showsFooter(live)) DiffFooter(edit, border)
        }
    }
}

@Composable
private fun ColumnScope.DiffFooter(edit: ToolSheetBody.FileEdit, border: Color) {
    Spacer(Modifier.weight(1f))
    HorizontalDivider(thickness = 0.5.dp, color = border)
    Column(Modifier.padding(horizontal = 14.dp, vertical = 10.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Label(stringResource(R.string.chat_tool_edited), 13f, ChatColors.primaryText, weight = FontWeight.SemiBold)
            if (edit.path.isNotEmpty()) {
                Spacer(Modifier.width(6.dp))
                Label(
                    edit.path,
                    12f,
                    ChatColors.secondaryText,
                    modifier = Modifier.weight(1f),
                    mono = true,
                    maxLines = 1,
                    ellipsis = true,
                )
            }
        }
        edit.resultDetail?.let {
            Label(it, 12f, ChatColors.tertiaryText, modifier = Modifier.padding(top = 2.dp))
        }
    }
}

/**
 * A browser call: action and URL capsules (tap the URL to copy it), the page
 * (live capture while running, else the newest saved screenshot of this or an
 * earlier browser call, decoded off the main thread), and the result text.
 */
@Composable
private fun BrowserPage(block: AssistantBlock, blocks: List<AssistantBlock>, page: ToolSheetBody.Browser, live: Boolean, scroll: ScrollState) {
    val liveFrame = rememberBrowserLiveSnapshot(block)
    val saved = rememberBoundedBitmap(BoundedBitmap.Request(page.screenshotPaths, sheetImageWidthPx(), 1))
    val picture = liveFrame ?: saved
    Column(Modifier.fillMaxSize().verticalScroll(scroll).padding(top = 12.dp, bottom = 16.dp)) {
        if (page.action.isNotEmpty() || page.pageUrl.isNotEmpty()) {
            Row(
                Modifier.fillMaxWidth().padding(horizontal = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                if (page.action.isNotEmpty()) {
                    Label(
                        page.action,
                        12f,
                        MaterialTheme.colorScheme.onPrimary,
                        modifier = Modifier .background(MaterialTheme.colorScheme.primary, CircleShape) .padding(horizontal = 10.dp, vertical = 2.dp),
                        weight = FontWeight.SemiBold,
                    )
                }
                if (page.pageUrl.isNotEmpty()) {
                    val clipboard = LocalClipboardManager.current
                    Label(
                        page.pageUrl,
                        12f,
                        MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier .weight(1f) .background(MaterialTheme.colorScheme.surfaceContainerHigh, CircleShape) .clip(CircleShape) .clickable { clipboard.setText(AnnotatedString(page.pageUrl)) } .padding(horizontal = 10.dp, vertical = 2.dp),
                        maxLines = 1,
                        ellipsis = true,
                    )
                }
            }
        }
        when {
            picture != null -> {
                Spacer(Modifier.height(12.dp))
                val corner = RoundedCornerShape(SenkoRadius.md)
                // aspectRatio makes the bitmap honour fillMaxWidth instead of its pixel size.
                Image(
                    bitmap = picture.asImageBitmap(),
                    contentDescription = stringResource(R.string.chat_tool_browser_screenshot),
                    contentScale = ContentScale.Fit,
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 12.dp)
                        .aspectRatio(picture.width.toFloat() / picture.height.coerceAtLeast(1))
                        .shadow(8.dp, corner)
                        .clip(corner),
                )
            }
            live -> {
                Spacer(Modifier.height(12.dp))
                PageLoading()
            }
        }
        if (block.content.isNotEmpty()) {
            Spacer(Modifier.height(12.dp))
            BrowserResult(block.content)
        }
    }
}

@Composable
private fun PageLoading() {
    Box(
        Modifier.fillMaxWidth().padding(horizontal = 12.dp).height(200.dp).clip(RoundedCornerShape(SenkoRadius.md)).background(ChatColors.secondaryBg),
        contentAlignment = Alignment.Center,
    ) {
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
            SenkoSpinner(color = ChatColors.link)
            Label(stringResource(R.string.chat_tool_loading), 12f, ChatColors.tertiaryText)
        }
    }
}

@Composable
private fun BrowserResult(text: String) {
    val corner = RoundedCornerShape(SenkoRadius.md)
    Column(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = 12.dp)
            .background(ChatColors.toolBg, corner)
            .border(SenkoBorder.hairline, ChatColors.toolBorder, corner),
    ) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Default.Language, contentDescription = null, tint = ChatColors.tertiaryText, modifier = Modifier.size(SenkoIconSize.small))
            Spacer(Modifier.width(6.dp))
            Label(stringResource(R.string.rootfs_result_section), 13f, ChatColors.secondaryText, weight = FontWeight.Medium)
        }
        HorizontalDivider(thickness = 0.5.dp, color = ChatColors.separator)
        Label(text, 13f, ChatColors.primaryText, modifier = Modifier.padding(14.dp), mono = true, lineHeight = 16f)
    }
}

/** The widest a sheet image is drawn, the size its decode aims for. Height follows the aspect ratio. */
@Composable
private fun sheetImageWidthPx(): Int =
    with(LocalDensity.current) { LocalConfiguration.current.screenWidthDp.dp.roundToPx() }

/** read_image: the image (decoded off the main thread, when the file exists) over the tool's text. */
@Composable
private fun ImageResult(path: String?, text: String, scroll: ScrollState) {
    val decoded = rememberBoundedBitmap(BoundedBitmap.Request(listOfNotNull(path), sheetImageWidthPx(), 1))
    Column(Modifier.fillMaxSize().background(ChatColors.background).verticalScroll(scroll).padding(16.dp)) {
        decoded?.let { image ->
            val corner = RoundedCornerShape(SenkoRadius.md)
            Image(
                bitmap = image.asImageBitmap(),
                contentDescription = null,
                contentScale = ContentScale.Fit,
                modifier = Modifier
                    .fillMaxWidth()
                    .aspectRatio(image.width.toFloat() / image.height.coerceAtLeast(1))
                    .clip(corner)
                    .border(SenkoBorder.hairline, ChatColors.separator, corner),
            )
            Spacer(Modifier.height(12.dp))
        }
        if (text.isNotEmpty()) {
            Label(text, 13f, ChatColors.primaryText, mono = true, lineHeight = 18f)
        }
    }
}

/** Any other tool: its output, revealed lazily and linkified; or a placeholder while there is none. */
@Composable
private fun PlainOutput(block: AssistantBlock, live: Boolean, scroll: ScrollState) {
    if (block.content.isNotEmpty()) {
        Column(Modifier.fillMaxSize().background(ChatColors.background).verticalScroll(scroll).padding(16.dp)) {
            SelectionContainer {
                LazyRevealToolText(bodyText = block.content, color = ChatColors.primaryText, scrollState = scroll, linkify = true)
            }
        }
        return
    }
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Icon(
                imageVector = toolIconFor(block.toolName),
                contentDescription = null,
                tint = toolAccentColor(block.toolName).copy(alpha = 0.3f),
                modifier = Modifier.size(SenkoIconSize.hero),
            )
            Spacer(Modifier.height(8.dp))
            Label(
                stringResource(if (live) R.string.chat_tool_running else R.string.chat_tool_no_output),
                14f,
                ChatColors.tertiaryText,
            )
        }
    }
}

/**
 * The status of the call shown (spinner while live, else its outcome glyph),
 * its "Senko is …" label and title, duration and start time; under it, paging
 * through the turn's calls (or "Live" while one runs).
 */
@Composable
private fun SheetBottomBar(block: AssistantBlock, live: Boolean, index: Int, count: Int, step: (Int) -> Unit) {
    val accent = toolAccentColor(block.toolName)
    Column(Modifier.fillMaxWidth().background(ChatColors.background).navigationBarsPadding()) {
        HorizontalDivider(thickness = 0.5.dp, color = ChatColors.separator)
        Row(
            Modifier.fillMaxWidth().padding(horizontal = 16.dp).padding(top = 10.dp, bottom = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (live) {
                SenkoSpinner(size = SenkoControl.Spinner.small, color = accent)
            } else {
                val status = ToolStatusLook.sheetStatus(block.toolStatus)
                Icon(
                    MessageIcons.sheetStatus(status.glyph),
                    contentDescription = stringResource(status.label),
                    tint = toolStatusColor(status.tint, accent),
                    modifier = Modifier.size(SenkoIconSize.control),
                )
            }
            Spacer(Modifier.width(8.dp))
            Column(Modifier.weight(1f)) {
                Label(
                    toolTitleLabel(block.toolName),
                    14f,
                    ChatColors.primaryText,
                    weight = FontWeight.SemiBold,
                    lineHeight = 16f,
                    maxLines = 1,
                    ellipsis = true,
                )
                Label(
                    block.toolTitle.ifEmpty { block.toolName },
                    12f,
                    ChatColors.secondaryText,
                    lineHeight = 14f,
                    maxLines = 1,
                    ellipsis = true,
                )
            }
            StepTiming(block, live)
        }
        if (ToolSheetPager.showsNavigation(count, live)) PagerRow(live, index, count, step)
    }
}

/** Duration over the step's HH:mm:ss start, where the user inspects one step. */
@Composable
private fun StepTiming(block: AssistantBlock, live: Boolean) {
    val duration = ToolSheetPager.showsDuration(block, live)
    val started = ToolSheetPager.showsStartTime(block)
    if (!duration && !started) return
    Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(1.dp)) {
        if (duration) {
            Label(formatToolDuration(block.durationMs), 11f, ChatColors.tertiaryText, mono = true)
        }
        if (started) {
            Label(formatStepTimestamp(block.startTimeMs), 9f, ChatColors.tertiaryText.copy(alpha = 0.75f), mono = true)
        }
    }
}

@Composable
private fun PagerRow(live: Boolean, index: Int, count: Int, step: (Int) -> Unit) {
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 24.dp).padding(bottom = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        val back = ToolSheetPager.canGoBack(index)
        val forward = ToolSheetPager.canGoForward(index, count)
        // The pager steps through the turn's calls in reading order (not media transport), so its glyphs mirror.
        SenkoIconButton(Icons.Default.SkipPrevious, stringResource(R.string.chat_tool_previous), { step(-1) }, selected = null, enabled = back,
            modifier = Modifier.mirrorInRtl())
        Spacer(Modifier.weight(1f))
        if (live) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                Box(Modifier.size(7.dp).background(MaterialTheme.colorScheme.primary, CircleShape))
                Label(stringResource(R.string.chat_tool_live), 13f, ChatColors.primaryText, weight = FontWeight.Medium)
            }
        } else {
            Label(ToolSheetPager.position(index, count), 13f, ChatColors.secondaryText, weight = FontWeight.Medium, mono = true)
        }
        Spacer(Modifier.weight(1f))
        SenkoIconButton(Icons.Default.SkipNext, stringResource(R.string.common_next), { step(1) }, selected = null, enabled = forward,
            modifier = Modifier.mirrorInRtl())
    }
}

/**
 * The command of a shell call, also while its input is still streaming (see
 * [ToolArgs.shellCommand]); "Shell command" when none can be found.
 */
internal fun extractShellCommand(args: org.json.JSONObject, block: AssistantBlock): String = ToolArgs.shellCommand(args, block)

/** String field [key] of tool input that may still be streaming (see [ToolInputJson.partialString]). */
internal fun extractPartialJsonString(key: String, json: String): String? = ToolInputJson.partialString(key, json)

/**
 * Long output revealed a window at a time ([ToolOutputReveal]): the shown part
 * is one Text (so a selection spans it), followed by "Load more" / "Load all".
 * The window also grows when the reader scrolls near its end; that is watched
 * on the scroll position, because the surrounding verticalScroll lays out all
 * children and a "footer is placed" trigger would fire at once.
 */
@Composable
private fun LazyRevealToolText(
    bodyText: String,
    color: Color,
    scrollState: ScrollState,
    modifier: Modifier = Modifier,
    linkify: Boolean = false,
) {
    val reveal = remember(bodyText) { ToolOutputReveal.of(bodyText) }
    val firstWindow = remember(reveal) { reveal.initial }
    // Output growing under a live tool keeps the window; different text starts from the first one.
    val generations = remember { RevealGeneration() }
    var revealed by remember(generations.of(bodyText)) { mutableIntStateOf(firstWindow) }
    val window = reveal.window(revealed, firstWindow)
    val shown = remember(reveal, window) { reveal.shown(window) }
    val onUrl = LocalMarkdownUrlClickHandler.current
    val text = remember(shown, onUrl, linkify) {
        if (linkify && onUrl != null) linkifyUrls(text = shown, onClick = onUrl) else AnnotatedString(shown)
    }
    val nearEnd by remember { derivedStateOf { ToolOutputReveal.nearEnd(scrollState.value, scrollState.maxValue) } }
    LaunchedEffect(nearEnd, window, reveal.total) {
        if (nearEnd && reveal.hasMore(window)) revealed = reveal.next(window)
    }
    Column(modifier) {
        // Tool output and memory text: each paragraph in its own direction (an English error stays on the left).
        Label(text, 13f, color, modifier = Modifier.fillMaxWidth(), mono = true, lineHeight = 18f,
            style = LocalTextStyle.current.withContentDirection())
        if (reveal.hasMore(window)) {
            Spacer(Modifier.height(10.dp))
            RevealFooter(reveal, window, color) { revealed = it }
        }
    }
}

/** "Load more" and "Load all" under the shown part; [onReveal] gets the new window. */
@Composable
private fun RevealFooter(reveal: ToolOutputReveal, window: Int, color: Color, onReveal: (Int) -> Unit) {
    Row(
        Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(20.dp, Alignment.CenterHorizontally),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        val more = reveal.moreLines(window)
        RevealLink(pluralStringResource(R.plurals.chat_tool_load_more_lines, more, more), color) { onReveal(reveal.next(window)) }
        RevealLink(stringResource(R.string.chat_tool_load_all, reveal.remainingLines(window)), color) { onReveal(reveal.total) }
    }
}

@Composable
private fun RevealLink(label: String, color: Color, onClick: () -> Unit) {
    Label(label, 13f, color.copy(alpha = 0.9f), modifier = Modifier.clickable(onClick = onClick), weight = FontWeight.Medium)
}

/**
 * The editor card of file reads/writes and memory calls (iOS fileEditorContent
 * / memoryEditorContent): a header strip with icon, title and size, then the
 * monospaced body revealed lazily (or a spinner while the input streams in),
 * and an optional note under the card. Colours come from the caller (memory
 * tints the whole card).
 */
@Composable
private fun EditorCard(
    title: String,
    icon: ImageVector,
    iconTint: Color,
    titleColor: Color,
    sizeColor: Color,
    bodyText: String,
    bodyColor: Color,
    isStreaming: Boolean,
    scrollState: ScrollState,
    trailingText: String? = null,
) {
    val border = MaterialTheme.colorScheme.outlineVariant
    val corner = RoundedCornerShape(SenkoRadius.md)
    Column(Modifier.fillMaxSize().verticalScroll(scrollState).padding(horizontal = 12.dp, vertical = 12.dp)) {
        Column(Modifier.fillMaxWidth().clip(corner).background(MaterialTheme.colorScheme.surfaceContainer).border(SenkoBorder.hairline, border, corner)) {
            EditorHeader(title, icon, iconTint, titleColor, sizeColor, ToolSizes.editor(bodyText), isStreaming)
            HorizontalDivider(thickness = 0.5.dp, color = border)
            when {
                // A nested selection container gives the card its own registrar, so a
                // selection never spans the sheet and the chat list (two hierarchies).
                bodyText.isNotEmpty() -> SelectionContainer {
                    LazyRevealToolText(
                        bodyText = bodyText,
                        color = bodyColor,
                        scrollState = scrollState,
                        modifier = Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 14.dp),
                    )
                }
                isStreaming -> Box(Modifier.fillMaxWidth().padding(vertical = 32.dp), contentAlignment = Alignment.Center) {
                    SenkoSpinner(color = iconTint)
                }
            }
        }
        trailingText?.let {
            Spacer(Modifier.height(8.dp))
            Label(it, 12f, ChatColors.tertiaryText, modifier = Modifier.padding(horizontal = 4.dp))
        }
    }
}

@Composable
private fun EditorHeader(
    title: String,
    icon: ImageVector,
    iconTint: Color,
    titleColor: Color,
    sizeColor: Color,
    size: String?,
    isStreaming: Boolean,
) {
    val bar = Modifier
        .fillMaxWidth()
        .background(MaterialTheme.colorScheme.surfaceContainerHigh)
        .padding(horizontal = 14.dp, vertical = 10.dp)
    Row(bar, Arrangement.spacedBy(6.dp), Alignment.CenterVertically) {
        Icon(icon, null, Modifier.size(SenkoIconSize.inline), iconTint)
        Label(title, 13f, titleColor, Modifier.weight(1f), FontWeight.Medium, maxLines = 1, ellipsis = true)
        size?.let { EditorSizeLabel(it, isStreaming, sizeColor) }
    }
}

/** The editor header's size: "… received" in the accent while it streams, then "(size)". */
@Composable
private fun EditorSizeLabel(size: String, isStreaming: Boolean, settledColor: Color) {
    val (text, color) = if (isStreaming) {
        stringResource(R.string.chat_tool_size_received, size) to MaterialTheme.colorScheme.primary.copy(alpha = 0.8f)
    } else {
        "($size)" to settledColor
    }
    Label(text, 11f, color)
}
