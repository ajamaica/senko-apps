package com.usesenko.app.ui.chat

// [Office 6 Task 7] The chat composer's visual pieces, moved out of ChatScreen, ChatScreenComposer
// and ChatComposerWidgets so the chat and the editors' Ask Senko panel (EditorChatPanel, through
// ChatComposerArea) draw the same composer. The stack itself (tiles / field / button row) stays in
// ChatScreen's Column and ChatComposerButtonRow.
// Only the look moved: the chat's behavior (swipe-to-send, slash and mention menus, paste folding,
// voice) stays where it was. iOS mirror: ChatComposerParts.swift.

import android.content.SharedPreferences
import androidx.compose.animation.animateColorAsState
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.InsertDriveFile
import androidx.compose.material.icons.filled.ArrowUpward
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Stop
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.style.Hyphens
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoGlyphSwap
import com.usesenko.app.ui.components.SenkoGlyphSwapStyle
import com.usesenko.app.ui.settings.KEY_FONT_CHAT_INPUT
import com.usesenko.app.ui.settings.fontScaleForLevel
import com.usesenko.app.ui.settings.getAppearancePrefs
import com.usesenko.app.ui.theme.ChatColors
import com.usesenko.app.ui.theme.LocalReduceMotion
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoMotion

// ─── Metrics ────────────────────────────────────────────────────────────────

/**
 * The chat composer's spacing and sizes, shared by the chat (ChatScreen's composer Column,
 * ChatComposerAttachmentStrip, ChatComposerButtonRow, the circles) and the editors' Ask Senko
 * panel, which reuses the chat's composer, so the two can't drift (Office 6 Task 7, fix round 2, N4).
 */
internal object ComposerMetrics {
    /** The composer's left and right gutter: tiles, typed text and the circles line up on it. */
    val gutter = 12.dp
    /** The button row's vertical padding. */
    val rowVerticalPadding = 10.dp
    /** A one-row composer's vertical padding ([LocalComposerInline]). */
    val inlineVerticalPadding = 4.dp
    /** The space above the composer's first row: 4 dp, 8 dp with attachment tiles. */
    val topInset = 4.dp
    val topInsetWithTiles = 8.dp
    /** Under the attachment tiles' strip. */
    val tilesGap = 6.dp
    /** The +, mic and send/stop circles. */
    val buttonSize = 48.dp
    /** Between the mic and Send. */
    val buttonGap = 8.dp
    /** The field's text padding (12 lines it up with the gutter; 7 slims the composer). */
    val fieldHorizontalPadding = 12.dp
    val fieldVerticalPadding = 7.dp
}

// ─── Surface ────────────────────────────────────────────────────────────────

/** Shared outlined paper surface; text, touch targets and composer layout stay with callers. */
internal fun Modifier.composerSurface(): Modifier = composed {
    // style: exception (Chat content: the composer and the controls built into it)
    val shape = RoundedCornerShape(20.dp)
    // style: exception (Chat content: the composer and the controls built into it)
    background(ChatColors.inputBg, shape).border(1.dp, ChatColors.inputBorder, shape)
}

// ─── Send / Enqueue / Stop ──────────────────────────────────────────────────

internal enum class ComposerSendState { SEND, SEND_DISABLED, ENQUEUE, STOP }

/**
 * The chat's 48-dp send circle (the send color, an arrow; dimmed and inert when disabled; "Add to
 * queue" while a reply streams) and stop circle (red, a white square). Mirrors iOS sendButton.
 * [stopColor]: red for the chat, Docs and Sheets; Slides passes ember (S4, additive).
 * [stopGlyphColor]: the square on it, white by default; Slides passes the card's paper in dark mode (S4, additive).
 */
@Composable
// style: exception (Chat content: the composer and the controls built into it)
internal fun ComposerSendButton(
    state: ComposerSendState,
    onSend: () -> Unit,
    onStop: () -> Unit,
    sendLabel: String = stringResource(R.string.send),
    enqueueLabel: String = stringResource(R.string.chat_composer_add_to_queue),
    stopLabel: String = stringResource(R.string.office_draft_stop),
    modifier: Modifier = Modifier,
    stopColor: Color = MaterialTheme.colorScheme.error,
    stopGlyphColor: Color = MaterialTheme.colorScheme.onError,
) {
    val stopping = state == ComposerSendState.STOP
    val enabled = state != ComposerSendState.SEND_DISABLED
    val reduceMotion = LocalReduceMotion.current
    // The arrow leaves in the tint it had, not in the one Stop's enabled state would give it (a plain holder: no state
    // written during composition).
    val lastEnabled = remember { booleanArrayOf(enabled) }
    if (!stopping) lastEnabled[0] = enabled
    val arrowEnabled = lastEnabled[0]
    val fill by animateColorAsState(
        targetValue = when {
            stopping -> stopColor
            enabled -> ChatColors.sendButton
            else -> ChatColors.sendButtonDisabled
        },
        animationSpec = SenkoMotion.spec(SenkoMotion.QUICK, reduceMotion),
        label = "Composer action fill",
    )
    val label = when (state) {
        ComposerSendState.STOP -> stopLabel
        ComposerSendState.ENQUEUE -> enqueueLabel
        else -> sendLabel
    }
    Box(
        modifier = modifier
            .size(ComposerMetrics.buttonSize)
            .background(fill, CircleShape)
            .clip(CircleShape)
            .clickable(enabled = enabled, onClick = if (stopping) onStop else onSend),
        contentAlignment = Alignment.Center,
    ) {
        SenkoGlyphSwap(
            on = stopping,
            modifier = Modifier.size(SenkoIconSize.control).semantics {
                contentDescription = label
                role = Role.Image
            },
            style = SenkoGlyphSwapStyle.Replace,
            off = {
                Icon(
                    imageVector = Icons.Default.ArrowUpward,
                    contentDescription = null,
                    modifier = Modifier.size(SenkoIconSize.control),
                    tint = if (arrowEnabled) ChatColors.background else ChatColors.primaryText.copy(alpha = 0.5f),
                )
            },
            onGlyph = {
                Icon(
                    imageVector = Icons.Default.Stop,
                    contentDescription = null,
                    modifier = Modifier.size(SenkoIconSize.control),
                    tint = stopGlyphColor,
                )
            },
        )
    }
}

// ─── Field ──────────────────────────────────────────────────────────────────

/**
 * The chat field's decoration: transparent borders and container, 12 × 7 dp padding (12 lines the
 * text up with the circles and tiles; 7 slims the composer), and [placeholder] while [value] is empty.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun ComposerFieldDecoration(
    value: String,
    innerTextField: @Composable () -> Unit,
    interactionSource: MutableInteractionSource,
    enabled: Boolean = true,
    placeholder: @Composable () -> Unit,
) {
    OutlinedTextFieldDefaults.DecorationBox(
        value = value,
        innerTextField = innerTextField,
        enabled = enabled,
        singleLine = false,
        visualTransformation = VisualTransformation.None,
        interactionSource = interactionSource,
        placeholder = placeholder,
        colors = OutlinedTextFieldDefaults.colors(
            focusedBorderColor = Color.Transparent,
            unfocusedBorderColor = Color.Transparent,
            focusedContainerColor = Color.Transparent,
            unfocusedContainerColor = Color.Transparent,
        ),
        contentPadding = PaddingValues(
            horizontal = ComposerMetrics.fieldHorizontalPadding,
            vertical = ComposerMetrics.fieldVerticalPadding,
        ),
    )
}

/** The chat field's text: bodyMedium at 16.5 sp × [fontScale], in onSurface. */
@Composable
internal fun composerTextStyle(fontScale: Float): TextStyle = MaterialTheme.typography.bodyMedium.copy(
    // style: exception (Chat content: the composer and the controls built into it)
    fontSize = 16.5.sp * fontScale,
    color = MaterialTheme.colorScheme.onSurface,
)

/**
 * The chat's input text size (Settings › Appearance › chat input: fontScaleForLevel of its level),
 * kept live: a change in Settings reaches an open composer.
 */
@Composable
internal fun rememberChatInputFontScale(): Float {
    val context = LocalContext.current
    val prefs = remember { getAppearancePrefs(context) }
    var level by remember { mutableIntStateOf(prefs.getInt(KEY_FONT_CHAT_INPUT, 0)) }
    DisposableEffect(prefs) {
        val listener = SharedPreferences.OnSharedPreferenceChangeListener { sp, key ->
            if (key == KEY_FONT_CHAT_INPUT) level = sp.getInt(key, 0)
        }
        prefs.registerOnSharedPreferenceChangeListener(listener)
        onDispose { prefs.unregisterOnSharedPreferenceChangeListener(listener) }
    }
    return fontScaleForLevel(level)
}

// ─── Attachment tile ────────────────────────────────────────────────────────

/**
 * One 64-dp tile, iOS UserAttachmentList parity: a thumbnail ([image] when the caller loads it
 * itself, else [thumbnail]), or a file [icon] over its [name]; and the remove badge, a 20-dp circle
 * spilling half past the tile's top-right corner (the outer box is 72 × 70 dp so it isn't clipped).
 * [note], when given, is a small line under the tile. [modifier] is the tile's, [removeModifier]
 * the badge's.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun ComposerAttachmentTile(
    thumbnail: ImageBitmap?,
    icon: ImageVector?,
    name: String,
    note: String? = null,
    removeLabel: String,
    onRemove: () -> Unit,
    onClick: () -> Unit = {},
    modifier: Modifier = Modifier,
    removeModifier: Modifier = Modifier,
    onLongClick: (() -> Unit)? = null,
    image: (@Composable (Modifier) -> Unit)? = null,
) {
    // style: exception (Chat content: the composer and the controls built into it)
    val shape = RoundedCornerShape(8.dp)
    val tile: @Composable () -> Unit = {
        Box(Modifier.size(width = 72.dp, height = 70.dp)) {
            Box(
                modifier = Modifier
                    .align(Alignment.BottomStart)
                    .then(modifier)
                    .size(64.dp)
                    .clip(shape)
                    .combinedClickable(onClick = onClick, onLongClick = onLongClick),
            ) {
                val imageModifier = Modifier
                    .matchParentSize()
                    .clip(shape)
                    // style: exception (Chat content: the composer and the controls built into it)
                    .border(1.dp, ChatColors.thumbnailBorder, shape)
                when {
                    image != null -> image(imageModifier)
                    thumbnail != null -> Image(
                        bitmap = thumbnail,
                        contentDescription = name,
                        contentScale = ContentScale.Crop,
                        modifier = imageModifier,
                    )
                    else -> Column(
                        modifier = Modifier
                            .matchParentSize()
                            .background(MaterialTheme.colorScheme.surfaceVariant, shape)
                            // style: exception (Chat content: the composer and the controls built into it)
                            .border(1.dp, ChatColors.thumbnailBorder, shape),
                        verticalArrangement = Arrangement.Center,
                        horizontalAlignment = Alignment.CenterHorizontally,
                    ) {
                        Icon(
                            imageVector = icon ?: Icons.AutoMirrored.Filled.InsertDriveFile,
                            contentDescription = null,
                            modifier = Modifier.size(SenkoIconSize.control),
                            tint = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                        Spacer(Modifier.height(2.dp))
                        Text(
                            text = name,
                            style = MaterialTheme.typography.labelSmall,
                            // style: exception (Chat content: the composer and the controls built into it)
                            fontSize = 9.sp,
                            color = MaterialTheme.colorScheme.onSurface,
                            maxLines = 2,
                            textAlign = TextAlign.Center,
                            modifier = Modifier.padding(horizontal = 4.dp),
                        )
                    }
                }
            }
            Box(
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .then(removeModifier)
                    .size(20.dp)
                    .background(MaterialTheme.colorScheme.surface, CircleShape)
                    // style: exception (Chat content: the composer and the controls built into it)
                    .border(0.5.dp, ChatColors.thumbnailBorder, CircleShape)
                    .clip(CircleShape)
                    .clickable(onClick = onRemove),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    imageVector = Icons.Default.Close,
                    contentDescription = removeLabel,
                    modifier = Modifier.size(SenkoIconSize.small),
                    tint = MaterialTheme.colorScheme.onSurface.copy(alpha = 0.7f),
                )
            }
        }
    }
    if (note == null) {
        tile()
        return
    }
    Column(Modifier.width(72.dp)) {
        tile()
        Text(
            text = note,
            style = MaterialTheme.typography.labelSmall.copy(
                // style: exception (Chat content: the composer and the controls built into it)
                fontSize = 10.sp,
                // style: exception (Chat content: the composer and the controls built into it)
                lineHeight = 12.sp,
                hyphens = Hyphens.Auto,
                lineBreak = LineBreak.Paragraph,
            ),
            color = ChatColors.secondaryText,
            modifier = Modifier.padding(top = 2.dp),
        )
    }
}
