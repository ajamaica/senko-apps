package com.usesenko.app.ui.chat

import android.graphics.Bitmap
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.InsertDriveFile
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Build
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Error
import androidx.compose.material.icons.filled.Keyboard
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material.icons.filled.Language
import androidx.compose.material.icons.filled.Mic
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import com.usesenko.app.R
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.ui.chat.messages.BoundedBitmap
import com.usesenko.app.ui.chat.screen.CircleLooks
import com.usesenko.app.ui.chat.screen.CircleTint
import com.usesenko.app.ui.chat.screen.ThinkingCapsule
import com.usesenko.app.ui.chat.screen.ThinkingCapsules
import com.usesenko.app.ui.chat.screen.ThumbnailInput
import com.usesenko.app.ui.chat.screen.ToolBar
import com.usesenko.app.ui.chat.screen.ToolThumbnailText
import com.usesenko.app.ui.theme.ChatColors
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import com.usesenko.app.ui.theme.SenkoIconSize

// The composer's small round controls and the floating tool bar above it. Decisions (looks,
// paging, preview text, capsule highlight) come from ui/chat/screen; these only draw them.

/** A pending attachment in the composer: a tile with a thumbnail (images) and a remove badge. */
@Composable
// style: exception (Chat content: the composer and the controls built into it)
internal fun AttachmentChip(
    attachment: InputAttachment,
    onRemove: () -> Unit,
    onClick: () -> Unit = {},
    onLongClick: (() -> Unit)? = null,
) {
    val preview: (@Composable (Modifier) -> Unit)? = if (!attachment.isImage) null else { m ->
        AsyncImage(model = attachment.uri, contentDescription = attachment.fileName, modifier = m, contentScale = ContentScale.Crop)
    }
    ComposerAttachmentTile(
        thumbnail = null,
        icon = Icons.AutoMirrored.Filled.InsertDriveFile,
        name = attachment.fileName,
        removeLabel = stringResource(R.string.common_remove),
        onRemove = onRemove,
        onClick = onClick,
        onLongClick = onLongClick,
        image = preview,
    )
}

@Composable
@ReadOnlyComposable
private fun CircleTint.color(): Color = when (this) {
    CircleTint.ICON_BG -> ChatColors.inputIconBg
    CircleTint.ICON_BORDER -> ChatColors.inputIconBorder
    CircleTint.TRANSPARENT -> Color.Transparent
    CircleTint.PRIMARY -> MaterialTheme.colorScheme.primary
    CircleTint.PRIMARY_WASH -> MaterialTheme.colorScheme.primary.copy(alpha = 0.15f)
    CircleTint.SEND -> ChatColors.sendButton
    CircleTint.SEND_WASH -> ChatColors.sendButton.copy(alpha = 0.12f)
    CircleTint.ON_SURFACE_VARIANT -> MaterialTheme.colorScheme.onSurfaceVariant
    CircleTint.ON_SURFACE_VARIANT_DISABLED -> MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = 0.38f)
}

/** Fill, hairline and hit shape shared by the composer's round buttons. */
private fun Modifier.composerCircle(fill: Color, outline: Color): Modifier =
    // style: exception (Chat content: the composer and the controls built into it)
    background(fill, CircleShape).border(0.5.dp, outline, CircleShape).clip(CircleShape)

/** The composer's 48-dp circle (+, the slash and Draft buttons). [active] makes it an on/off control. */
@Composable
// style: exception (Chat content: the composer and the controls built into it)
internal fun InputCircleButton(
    onClick: () -> Unit,
    active: Boolean? = null,
    enabled: Boolean = true,
    modifier: Modifier = Modifier,
    /** The button's spoken label, when [content] carries none (Draft with Senko's "Attach"). */
    contentDescription: String? = null,
    content: @Composable () -> Unit,
) {
    val (fill, outline) = CircleLooks.toggle(active)
    Box(
        modifier = modifier
            .size(ComposerMetrics.buttonSize)
            .semantics {
                active?.let { selected = it }
                contentDescription?.let { this.contentDescription = it }
            }
            .composerCircle(fill.color(), outline.color())
            .clickable(enabled = enabled, onClick = onClick),
        contentAlignment = Alignment.Center,
    ) { content() }
}

/**
 * The mic circle (iOS MicButton): outlined at rest, primary-washed while recording, a keyboard
 * glyph while the voice panel is up. [localeBadge] puts a small language code on its corner.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
// style: exception (Chat content: the composer and the controls built into it)
internal fun MicButton(
    isRecording: Boolean,
    localeBadge: String?,
    onClick: () -> Unit,
    onLongClick: (() -> Unit)? = null,
    isVoiceActive: Boolean = false,
    enabled: Boolean = true,
    modifier: Modifier = Modifier,
    voiceLabel: String = stringResource(R.string.chat_composer_voice_input),
    keyboardLabel: String = stringResource(R.string.chat_composer_switch_to_keyboard),
) {
    val look = CircleLooks.mic(recording = isRecording, enabled = enabled, voiceActive = isVoiceActive)
    val label = when (look.label) {
        CircleLooks.Mic.Label.KEYBOARD -> keyboardLabel
        CircleLooks.Mic.Label.STOP_RECORDING -> stringResource(R.string.chat_composer_stop_recording)
        CircleLooks.Mic.Label.VOICE -> voiceLabel
    }
    Box(
        modifier = modifier
            .size(ComposerMetrics.buttonSize)
            .composerCircle(look.background.color(), look.border.color())
            .combinedClickable(enabled = enabled, onClick = onClick, onLongClick = onLongClick),
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            if (look.keyboardGlyph) Icons.Default.Keyboard else Icons.Default.Mic,
            contentDescription = label,
            tint = look.tint.color(),
            modifier = Modifier.size(SenkoIconSize.control),
        )
        if (!localeBadge.isNullOrEmpty()) LocaleBadge(localeBadge)
    }
}

/** The speech language's short code on the mic circle's top-end corner. */
@Composable
private fun BoxScope.LocaleBadge(code: String) {
    Text(
        text = code,
        // style: exception (Chat content: the composer and the controls built into it)
        fontSize = 8.sp,
        fontWeight = FontWeight.Bold,
        color = MaterialTheme.colorScheme.primary,
        modifier = Modifier
            .align(Alignment.TopEnd)
            .padding(top = 2.dp, end = 2.dp)
            // style: exception (Chat content: the composer and the controls built into it)
            .background(Color.White, CircleShape)
            .padding(horizontal = 3.dp, vertical = 1.dp),
    )
}

// ─── Floating tool bar (iOS: thumbnail floating over a status capsule, with paging) ────────────

/**
 * The bar above the composer while tools run: a 100×65 preview of the shown tool rising over a
 * 38-dp status capsule (spinner or result glyph, title, page arrows). It follows the newest tool
 * unless the one on show is still running; taps open the shared tool sheet via [onOpenDetail].
 */
@Composable
internal fun FloatingToolStatusBar(
    toolBlocks: List<AssistantBlock>,
    onStop: (() -> Unit)? = null,
    modifier: Modifier = Modifier,
    onOpenTerminalWithCommand: (String) -> Unit = {},
    onOpenDetail: (String) -> Unit = {},
) {
    var page by remember { mutableIntStateOf(maxOf(toolBlocks.lastIndex, 0)) }
    LaunchedEffect(toolBlocks.lastIndex) {
        page = ToolBar.pageAfterGrowth(toolBlocks.map { it.toolStatus }, page)
    }
    val shown = toolBlocks.getOrNull(page) ?: return
    val previews = LocalToolPreviewEnabled.current
    val openShown = { onOpenDetail(shown.id) }

    Box(modifier.fillMaxWidth().padding(top = ToolBar.topPaddingDp(previews).dp)) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .height(ToolBar.BAR_DP.dp)
                .align(Alignment.BottomCenter)
                // style: exception (Chat content: the floating tool bar over the composer)
                .shadow(8.dp, RoundedCornerShape(10.dp), ambientColor = Color.Black.copy(alpha = 0.06f), spotColor = Color.Black.copy(alpha = 0.12f))
                // style: exception (Chat content: the floating tool bar over the composer)
                .background(ChatColors.inputBg, RoundedCornerShape(10.dp))
                // style: exception (Chat content: the floating tool bar over the composer)
                .border(0.5.dp, ChatColors.toolBorder, RoundedCornerShape(10.dp))
                .padding(start = ToolBar.startPaddingDp(previews).dp, end = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            ToolStatusGlyph(shown)
            Spacer(Modifier.width(6.dp))
            Text(
                text = ToolBar.title(shown),
                fontSize = scaledSp(13f),
                fontWeight = FontWeight.Medium,
                color = ChatColors.primaryText,
                maxLines = 1,
                modifier = Modifier.weight(1f).clickable(indication = null, interactionSource = remember { MutableInteractionSource() }) { openShown() },
                overflow = TextOverflow.Ellipsis,
            )
            ToolBar.pages(page, toolBlocks.size)?.let { pages ->
                ToolPager(
                    pages,
                    onBack = { page = ToolBar.step(page, -1, toolBlocks.size) },
                    onForward = { page = ToolBar.step(page, 1, toolBlocks.size) },
                )
            }
        }
        if (previews) {
            Box(Modifier.align(Alignment.TopStart).padding(start = ToolBar.THUMB_INSET_DP.dp)) {
                val borrowed = remember(shown.id, toolBlocks) { ToolBar.borrowedScreenshot(toolBlocks, shown) }
                ToolPreviewThumbnail(block = shown, toolAccent = toolAccentColor(shown.toolName), onClick = openShown, fallbackImagePath = borrowed)
            }
        }
    }
}

@Composable
private fun ToolStatusGlyph(block: AssistantBlock) {
    val glyph = ToolBar.glyph(block.toolStatus)
    if (glyph == ToolBar.Glyph.SPINNER) {
        // style: exception (Chat content: the floating tool bar's spinner)
        CircularProgressIndicator(modifier = Modifier.size(15.dp), color = toolAccentColor(block.toolName), strokeWidth = 1.5.dp)
        return
    }
    val (icon: ImageVector, tint: Color, label: String?) = when (glyph) {
        ToolBar.Glyph.DONE -> Triple(Icons.Default.CheckCircle, ToolCheckColor, stringResource(R.string.overlay_completion_completed))
        ToolBar.Glyph.FAILED -> Triple(Icons.Default.Error, ToolErrorColor, stringResource(R.string.overlay_completion_failed))
        ToolBar.Glyph.CANCELLED -> Triple(Icons.Default.Close, ToolCancelColor, stringResource(R.string.overlay_completion_cancelled))
        else -> Triple(Icons.Default.Build, MaterialTheme.colorScheme.onSurfaceVariant, null)
    }
    Icon(icon, contentDescription = label, tint = tint, modifier = Modifier.size(SenkoIconSize.inline))
}

/** The bar's page arrows around "n/total"; a disabled arrow is dimmed and inert. */
@Composable
private fun ToolPager(pages: ToolBar.Pages, onBack: () -> Unit, onForward: () -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        PagerArrow(
            icon = Icons.AutoMirrored.Filled.KeyboardArrowLeft,
            label = stringResource(R.string.chat_tool_previous),
            enabled = pages.canGoBack,
            onClick = onBack,
        )
        Text(pages.label, style = monoMedium(scaledSp(11f), MaterialTheme.colorScheme.onSurfaceVariant))
        PagerArrow(
            icon = Icons.AutoMirrored.Filled.KeyboardArrowRight,
            label = stringResource(R.string.common_next),
            enabled = pages.canGoForward,
            onClick = onForward,
        )
    }
}

@Composable
private fun PagerArrow(icon: ImageVector, label: String, enabled: Boolean, onClick: () -> Unit) {
    val tint = MaterialTheme.colorScheme.onSurface
    Icon(
        imageVector = icon,
        contentDescription = label,
        tint = if (enabled) tint else tint.copy(alpha = 0.25f),
        modifier = Modifier
            .size(SenkoIconSize.control)
            .clickable(
                enabled = enabled,
                indication = null,
                interactionSource = remember { MutableInteractionSource() },
            ) { if (enabled) onClick() },
    )
}

// ─── Tool preview thumbnail (iOS ToolPreviewThumbnail) ───────────────────────────────────────

/** The live preview of one tool: its output, diff, file text, memory, screenshot or icon. */
@Composable
internal fun ToolPreviewThumbnail(
    block: AssistantBlock,
    toolAccent: Color,
    onClick: () -> Unit,
    fallbackImagePath: String? = null,
) {
    val input = rememberThumbnailInput(block)
    val ribbon = ToolThumbnailText.showsResourceRibbon(block.toolName, block.toolStatus)
    val monitor = rememberSystemResourceMonitor(active = ribbon)
    // style: exception (Chat content: the tool preview thumbnail over the composer)
    val shape = RoundedCornerShape(8.dp)
    Box(
        modifier = Modifier
            .size(width = ToolBar.THUMB_WIDTH_DP.dp, height = ToolBar.THUMB_HEIGHT_DP.dp)
            // style: exception (Chat content: the tool preview thumbnail over the composer)
            .shadow(10.dp, shape, ambientColor = Color.Black.copy(alpha = 0.15f), spotColor = Color.Black.copy(alpha = 0.25f))
            .clip(shape)
            .background(if (ToolThumbnailText.isFileTool(block.toolName)) ChatColors.secondaryBg else ChatColors.codeBlockBg)
            // style: exception (Chat content: the tool preview thumbnail over the composer)
            .border(0.5.dp, ChatColors.thumbnailBorder, shape)
            .clickable(onClick = onClick),
    ) {
        when (block.toolName) {
            "shell_execute" -> ShellPreview(block, input, toolAccent)
            "file_edit" -> EditPreview(input, toolAccent)
            "file_read", "file_write" -> FilePreview(block, input, toolAccent)
            "memory_write", "memory_get" -> MemoryPreview(block, input, toolAccent)
            "read_image" -> PicturePreview(
                image = decodedImage(block.imageFilePath),
                label = stringResource(R.string.chat_tool_read_image),
                placeholder = toolIconFor(block.toolName),
                tint = toolAccent.copy(alpha = 0.6f),
            )
            "browser_use" -> {
                // While the tool runs, the live WebView frame; else its screenshot or the latest earlier one.
                val live = rememberBrowserLiveSnapshot(block)
                val saved = decodedImage(block.imageFilePath ?: fallbackImagePath)
                PicturePreview(
                    image = live ?: saved,
                    label = stringResource(R.string.chat_tool_browser_screenshot),
                    placeholder = Icons.Default.Language,
                    tint = toolAccent.copy(alpha = 0.6f),
                )
            }
            else -> OutputPreview(block, toolAccent)
        }
        if (ribbon) ResourceRibbon("${monitor.formattedCpu()}  ${monitor.formattedMem(compact = true)}")
    }
}

/**
 * The tool's input for its thumbnail. Finished input is parsed off the main thread once; until
 * that parse lands (and while the input streams) fields come from the raw text. The stale check
 * covers the frames after [block]'s input changed, because produceState keeps its last value.
 */
@Composable
private fun rememberThumbnailInput(block: AssistantBlock): ThumbnailInput {
    val raw = block.toolArgs
    val parses = ThumbnailInput.parses(block.toolStatus)
    val finished by produceState<ThumbnailInput?>(null, raw, parses) {
        value = if (parses) withContext(Dispatchers.Default) { ThumbnailInput.parsed(raw) } else null
    }
    val streamed = remember(raw) { ThumbnailInput.unparsed(raw) }
    return finished?.takeIf { it.isFor(raw) } ?: streamed
}

@Composable
private fun ShellPreview(block: AssistantBlock, input: ThumbnailInput, accent: Color) {
    Column(Modifier.padding(horizontal = 6.dp, vertical = 3.dp)) {
        // style: exception (Markdown and code: the tool preview thumbnail shows output, diff and file text)
        ThumbHeader("$ ${extractShellCommand(input.json, block)}", Color.White.copy(alpha = 0.6f))
        if (block.content.isNotEmpty()) ThumbTail(block.content, accent)
    }
}

@Composable
private fun EditPreview(input: ThumbnailInput, accent: Color) {
    val removed = input.text("old_string")
    val added = input.text("new_string")
    Column(Modifier.padding(horizontal = 6.dp, vertical = 5.dp)) {
        for ((isAdd, line) in ToolThumbnailText.diff(removed, added)) {
            Text(
                text = line,
                // style: exception (Markdown and code: the tool preview thumbnail shows output, diff and file text)
                fontSize = 5.sp,
                fontFamily = FontFamily.Monospace,
                // style: exception (Markdown and code: the tool preview thumbnail shows output, diff and file text)
                color = if (isAdd) Color(0xFF4ADE80) else Color(0xFFFF6B6B),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                // style: exception (Markdown and code: the tool preview thumbnail shows output, diff and file text)
                lineHeight = 6.sp,
            )
        }
        if (removed.isEmpty() && added.isEmpty()) ThumbIcon(toolIconFor("file_edit"), accent.copy(alpha = 0.5f), 20)
    }
}

@Composable
private fun FilePreview(block: AssistantBlock, input: ThumbnailInput, accent: Color) {
    val writing = block.toolName == "file_write"
    val header = ToolThumbnailText.fileName(input.text("path"))
        ?: stringResource(if (writing) R.string.chat_tool_write_file else R.string.chat_tool_read_file)
    val body = if (writing) ToolThumbnailText.writtenText(input.text("content"), null, block.content) else block.content
    Column(Modifier.padding(4.dp)) {
        ThumbHeader(header, ChatColors.secondaryText)
        if (body.isNotEmpty()) ThumbTail(body, accent)
    }
}

@Composable
private fun MemoryPreview(block: AssistantBlock, input: ThumbnailInput, accent: Color) {
    val memory = if (block.toolName == "memory_write") {
        ToolThumbnailText.writtenText(input.text("content"), null, block.content)
    } else {
        block.content
    }
    val keywords = input.text("keywords")
    val body = if (block.toolName == "memory_get" && keywords.isNotEmpty()) {
        stringResource(R.string.chat_tool_memory_keywords, keywords) + "\n" + memory
    } else {
        memory
    }
    Column(Modifier.padding(4.dp)) {
        ThumbHeader(block.toolName, ToolMemoryAccent.copy(alpha = 0.75f))
        if (body.isNotEmpty()) ThumbTail(body, accent)
    }
}

@Composable
private fun PicturePreview(image: Bitmap?, label: String, placeholder: ImageVector, tint: Color) {
    if (image != null) ThumbImage(image, label) else ThumbIcon(placeholder, tint, 24)
}

@Composable
private fun OutputPreview(block: AssistantBlock, accent: Color) {
    if (block.content.isEmpty()) {
        ThumbIcon(toolIconFor(block.toolName), accent.copy(alpha = 0.5f), 20)
        return
    }
    Column(Modifier.padding(horizontal = 6.dp, vertical = 5.dp)) { ThumbTail(block.content, accent) }
}

/**
 * A screenshot decoded off the main thread (multi-MB files decoded in composition stalled the
 * chat → preview transition), sampled down to the thumbnail.
 */
@Composable
private fun decodedImage(path: String?): Bitmap? {
    val (wantWidth, wantHeight) = with(LocalDensity.current) {
        ToolBar.THUMB_WIDTH_DP.dp.roundToPx() to ToolBar.THUMB_HEIGHT_DP.dp.roundToPx()
    }
    return rememberBoundedBitmap(BoundedBitmap.Request(listOfNotNull(path), wantWidth, wantHeight))
}

@Composable
private fun ThumbHeader(text: String, color: Color) {
    Text(
        text = text,
        // style: exception (Markdown and code: the tool preview thumbnail shows output, diff and file text)
        fontSize = 7.sp,
        // style: exception (Markdown and code: the tool preview thumbnail shows output, diff and file text)
        lineHeight = 8.sp,
        fontWeight = FontWeight.Bold,
        fontFamily = FontFamily.Monospace,
        color = color,
        maxLines = 1,
        overflow = TextOverflow.Ellipsis,
    )
}

@Composable
private fun ThumbTail(text: String, accent: Color) {
    Text(
        text = ToolThumbnailText.tail(text),
        // style: exception (Markdown and code: the tool preview thumbnail shows output, diff and file text)
        fontSize = 5.5.sp,
        fontFamily = FontFamily.Monospace,
        color = accent.copy(alpha = 0.85f),
        maxLines = ToolThumbnailText.TAIL_LINES,
        // style: exception (Markdown and code: the tool preview thumbnail shows output, diff and file text)
        lineHeight = 6.5.sp,
    )
}

@Composable
private fun ThumbIcon(icon: ImageVector, tint: Color, sizeDp: Int) {
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(sizeDp.dp))
    }
}

@Composable
private fun ThumbImage(image: Bitmap, label: String) {
    Image(bitmap = image.asImageBitmap(), contentDescription = label, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
}

/** A running shell command's live CPU / memory line along the thumbnail's bottom edge. */
@Composable
private fun BoxScope.ResourceRibbon(text: String) {
    Row(
        modifier = Modifier
            .align(Alignment.BottomCenter)
            .fillMaxWidth()
            .heightIn(max = 10.dp)
            // style: exception (Markdown and code: the tool preview thumbnail shows output, diff and file text)
            .clip(RoundedCornerShape(bottomStart = 8.dp, bottomEnd = 8.dp))
            // style: exception (Markdown and code: the tool preview thumbnail shows output, diff and file text)
            .background(Color.Black.copy(alpha = 0.6f))
            .padding(vertical = 1.dp),
        horizontalArrangement = Arrangement.Center,
    ) {
        // style: exception (Markdown and code: the tool preview thumbnail shows output, diff and file text)
        Text(text, style = monoMedium(5.sp, Color.White.copy(alpha = 0.8f), lineHeight = 8.sp))
    }
}

/** The bar's and the thumbnail's small figures: medium-weight monospace over the ambient text style. */
@Composable
private fun monoMedium(size: TextUnit, color: Color, lineHeight: TextUnit = TextUnit.Unspecified): TextStyle =
    LocalTextStyle.current.merge(
        TextStyle(color = color, fontSize = size, lineHeight = lineHeight, fontFamily = FontFamily.Monospace, fontWeight = FontWeight.Medium),
    )

// ─── Thinking level capsules (the /thinking row) ─────────────────────────────────────────────

/**
 * One capsule per level the current model reaches (iOS thinkingLevelPicker), scrolling sideways
 * when they do not fit. The chosen level is blue; a stored level above this model's top shows the
 * top capsule in orange with an up arrow. Tapping the highlighted capsule turns thinking off.
 */
@Composable
internal fun ThinkingLevelPicker(
    current: ThinkingLevel,
    availableLevels: List<ThinkingLevel>,
    onSelect: (ThinkingLevel) -> Unit,
) {
    // style: exception (Chat content: the composer's thinking-level capsule)
    val corner = RoundedCornerShape(6.dp)
    Row(
        modifier = Modifier
            .background(ChatColors.secondaryText.copy(alpha = 0.12f), corner)
            .clip(corner)
            .horizontalScroll(rememberScrollState()),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        for (capsule in ThinkingCapsules.of(current, availableLevels)) {
            ThinkingLevelCapsule(capsule) { onSelect(ThinkingCapsules.tapped(capsule)) }
        }
    }
}

@Composable
private fun ThinkingLevelCapsule(capsule: ThinkingCapsule, onTap: () -> Unit) {
    val context = LocalContext.current
    val fill = when {
        capsule.clamped -> MaterialTheme.colorScheme.primary.copy(alpha = 0.75f)
        capsule.highlighted -> ChatColors.thinking
        else -> Color.Transparent
    }
    // style: exception (Chat content: the composer's thinking-level capsule, white on the accent in both appearances)
    val ink = if (capsule.highlighted) Color.White else ChatColors.secondaryText
    Row(
        modifier = Modifier
            .background(fill)
            .clickable(onClick = onTap)
            .padding(horizontal = 6.dp, vertical = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text = capsule.level.localizedName(context),
            fontSize = scaledSp(11f),
            fontWeight = if (capsule.highlighted) FontWeight.Bold else FontWeight.Normal,
            color = ink,
        )
        if (capsule.clamped) Icon(Icons.Default.KeyboardArrowUp, contentDescription = null, tint = ink, modifier = Modifier.size(SenkoIconSize.small))
    }
}
