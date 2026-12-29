package com.usesenko.app.ui.chat

import android.graphics.Bitmap
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.layout.SubcomposeLayout
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.browser.BrowserTabPool
import com.usesenko.app.diagnostics.LaunchCycleBeacon
import com.usesenko.app.ui.chat.messages.*
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Delete
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.rememberSenkoConfirmation
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.ChatColors
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.unit.IntOffset
import kotlin.math.roundToInt
import com.usesenko.app.ui.direction.physicalPosition
import com.usesenko.app.ui.direction.startsOnRight
import com.usesenko.app.ui.theme.SenkoIconSize

/*
 * Smaller chat rows and overlays: the system-notice divider (with the compaction
 * summary sheet), the Resume banner, the swipe-to-send hint, and the live browser
 * preview the tool views share. Their rules are in ui/chat/messages/ChatNoticeRules.
 */

/** The session's browser tabs, for live page previews of running browser calls. */
internal val LocalBrowserTabPool = compositionLocalOf<BrowserTabPool?> { null }

/** Whether the composer's live tool preview is turned on. */
internal val LocalToolPreviewEnabled = compositionLocalOf { true }
/**
 * A system notice in the chat (compaction, memory, slash-command and fallback
 * notices): icon + label centred on one thin rule, iOS systemDividerRow. A
 * notice with a payload (a compaction summary) gets an info button opening it.
 *
 * The rules are placed by hand: the label is measured first and the two rules
 * get what is left, split evenly (`weight` segments collapsed to nothing here).
 *
 * @param onRevert offered on the summary sheet; only compaction can be reverted.
 */
@Composable
internal fun FallbackInfoBlock(block: AssistantBlock, onRevert: (() -> Unit)? = null) {
    val ink = ChatColors.secondaryText
    val rule = ChatColors.separator
    val withDetail = InfoDivider.hasDetail(block.toolArgs)
    var summaryOpen by remember(block.id) { mutableStateOf(false) }

    SubcomposeLayout(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 10.dp)) { constraints ->
        val width = constraints.maxWidth
        val gap = 8.dp.roundToPx()
        val thickness = 1.dp.roundToPx()
        val label = subcompose("label") {
            NoticeLabel(block, ink, withDetail) { summaryOpen = true }
        }.map { it.measure(Constraints(maxWidth = InfoDivider.labelMaxWidth(width))) }
        val labelWidth = label.maxOfOrNull { it.width } ?: 0
        val height = maxOf(label.maxOfOrNull { it.height } ?: 0, thickness)
        val spots = InfoDivider.layout(width, labelWidth, gap)
        val rules = subcompose("rules") {
            repeat(2) { Box(Modifier.background(rule).height(1.dp)) }
        }.map { it.measure(Constraints.fixed(spots.ruleWidth, thickness)) }
        layout(width, height) {
            val ruleY = (height - thickness) / 2
            rules.getOrNull(0)?.placeRelative(0, ruleY)
            var x = spots.labelX
            for (piece in label) {
                piece.placeRelative(x, (height - piece.height) / 2)
                x += piece.width
            }
            rules.getOrNull(1)?.placeRelative(spots.secondRuleX, ruleY)
        }
    }
    if (summaryOpen && withDetail) {
        CompactSummarySheet(summary = block.toolArgs, onDismiss = { summaryOpen = false }, onRevert = onRevert)
    }
}

/** The notice's centre: kind glyph, one-line label (shrinks first), info button. */
@Composable
private fun NoticeLabel(block: AssistantBlock, ink: Color, withDetail: Boolean, openSummary: () -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        Icon(
            imageVector = MessageIcons.notice(InfoDivider.glyph(block.toolName)),
            contentDescription = null,
            tint = ink,
            modifier = Modifier.size(SenkoIconSize.small),
        )
        Label(
            block.content,
            10f,
            ink,
            modifier = Modifier.weight(1f, fill = false),
            weight = FontWeight.Medium,
            maxLines = 1,
            ellipsis = true,
        )
        if (withDetail) {
            // The old 14 glyph's frame stays the touch area; the glyph is the small token inside it.
            Box(Modifier.size(14.dp).clickable(onClick = openSummary), contentAlignment = Alignment.Center) {
                Icon(
                    imageVector = Icons.Default.Info,
                    contentDescription = stringResource(R.string.chat_compact_show_full_summary),
                    tint = ink,
                    modifier = Modifier.size(SenkoIconSize.small),
                )
            }
        }
    }
}

/**
 * The full compaction summary (iOS CompactSummarySheet): selectable, with a
 * copy button and, when [onRevert] is given, "Revert Compact" behind a
 * confirmation. Confirming closes the dialog and the sheet, then reverts.
 */
@Composable
private fun CompactSummarySheet(summary: String, onDismiss: () -> Unit, onRevert: (() -> Unit)? = null) {
    val clipboard = LocalClipboardManager.current
    val copied = rememberSenkoConfirmation(stringResource(R.string.image_copied_toast))
    var confirming by remember { mutableStateOf(false) }
    StandardChatSheet(
        title = stringResource(R.string.chat_compact_summary_title),
        onDismiss = onDismiss,
        leadingAction = {
            SenkoIconButton(
                icon = Icons.Default.ContentCopy,
                contentDescription = stringResource(R.string.common_copy),
                onClick = {
                    clipboard.setText(AnnotatedString(summary))
                    copied.confirm()
                },
                confirmation = copied,
            )
        },
    ) {
        Column(Modifier.fillMaxSize()) {
            SelectionContainer(
                Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp, vertical = 12.dp),
            ) {
                Label(summary, 14f, ChatColors.primaryText, lineHeight = 20f)
            }
            if (onRevert != null) {
                HorizontalDivider(color = ChatColors.separator)
                SenkoActionButton(
                    label = stringResource(R.string.chat_compact_revert),
                    icon = Icons.Default.Refresh,
                    onClick = { confirming = true },
                    kind = SenkoActionKind.Destructive,
                    fillWidth = true,
                    modifier = Modifier.fillMaxWidth().padding(horizontal = SenkoSpace.s16, vertical = SenkoSpace.s8),
                )
            }
        }
    }
    if (confirming && onRevert != null) {
        SenkoDialog(
            title = stringResource(R.string.chat_compact_revert_dialog_title),
            text = stringResource(R.string.chat_compact_revert_dialog_body),
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.cancel), Icons.Outlined.Close, onClick = { confirming = false }),
                SenkoDialogAction(stringResource(R.string.logs_config_revert), Icons.Outlined.Delete, SenkoActionKind.Destructive) {
                    confirming = false
                    onDismiss()
                    onRevert()
                },
            ),
            onDismiss = { confirming = false },
        )
    }
}

/** [request] decoded off the main thread; a new request keeps the last picture until it lands. */
@Composable
internal fun rememberBoundedBitmap(request: BoundedBitmap.Request): Bitmap? {
    val image by produceState<Bitmap?>(null, request) {
        value = withContext(Dispatchers.IO) { request.decode() }
    }
    return image
}

/**
 * A running browser call's current page, re-captured every [intervalMs] from
 * the session's active tab (iOS ToolLiveSheet takeBrowserSnapshot), so actions
 * that save no screenshot (get_text, execute_js…) still preview something.
 * Null for other tools, for finished calls (they show their own screenshot;
 * capturing the tab then would paint the newest page over older calls) and
 * when the screen has no tab pool. A failed capture keeps the last frame.
 */
@Composable
internal fun rememberBrowserLiveSnapshot(block: AssistantBlock, intervalMs: Long = 3000L): Bitmap? {
    if (block.toolName != "browser_use" || !ToolStatusLook.isLive(block.toolStatus)) return null
    val pool = LocalBrowserTabPool.current ?: return null
    val frame by produceState<Bitmap?>(initialValue = null, block.id, pool) {
        pool.activeManager?.captureLiveSnapshot()?.let { value = it }
        while (true) {
            delay(intervalMs)
            pool.activeManager?.captureLiveSnapshot()?.let { value = it }
        }
    }
    return frame
}

/**
 * Under an interrupted agent turn that can continue (iOS resumeBanner). After a
 * crashed app cycle the text warns that resuming re-enters what crashed; the
 * button still resumes on the first tap, since tapping it is deliberate.
 */
@Composable
// style: exception (Chat content: the continue-this-turn offer under an interrupted reply; it stays in place and takes tokens)
internal fun ResumeBanner(onResume: () -> Unit) {
    val accent = MaterialTheme.colorScheme.primary
    val crashed = LaunchCycleBeacon.lastCycleWasCrash
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(vertical = 2.dp)
            // style: exception (Chat content: the resume row under an interrupted reply)
            .clip(RoundedCornerShape(10.dp))
            .background(accent.copy(alpha = 0.08f))
            .padding(horizontal = 10.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Row(Modifier.weight(1f), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Default.PlayArrow, contentDescription = null, tint = accent, modifier = Modifier.size(SenkoIconSize.small))
            Spacer(Modifier.width(6.dp))
            Label(
                stringResource(ResumeBannerText.message(crashed)),
                11f,
                if (crashed) MaterialTheme.colorScheme.error else ChatColors.secondaryText,
            )
        }
        ResumePill(accent, onResume)
    }
}

@Composable
private fun ResumePill(accent: Color, onResume: () -> Unit) {
    Row(
        modifier = Modifier
            .clip(RoundedCornerShape(50))
            .background(accent)
            .clickable(onClick = onResume)
            .padding(horizontal = 10.dp, vertical = 3.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        // style: exception (Chat content: the resume pill, white on the accent in both appearances)
        Icon(Icons.Default.PlayArrow, contentDescription = null, tint = Color.White, modifier = Modifier.size(SenkoIconSize.small))
        Spacer(Modifier.width(4.dp))
        // style: exception (Chat content: the resume pill, white on the accent in both appearances)
        Label(stringResource(R.string.resume_action), 11f, Color.White, weight = FontWeight.SemiBold)
    }
}

/**
 * The hint that follows the finger while the composer is dragged up to send
 * (iOS SwipeToSendHint): a send-arrow disc and a "Release to send" capsule that
 * fades in as the drag nears [armFraction]. Colours invert with the theme.
 *
 * @param progress drag distance as a fraction of the send threshold; nothing shows at 0.
 * @param location the fingertip in the parent's pixels; the hint floats [hoverAbovePx] above it.
 * @param arrowHalfPx half the disc's size, to centre the disc on the finger.
 * @param isEnqueue mid-stream the gesture queues the prompt, and the capsule says so.
 */
@Composable
internal fun SwipeToSendHint(
    progress: Float,
    armFraction: Float,
    location: Offset,
    hoverAbovePx: Float,
    arrowHalfPx: Float,
    isEnqueue: Boolean = false,
) {
    val look = SwipeHintLook.of(progress, armFraction, isEnqueue) ?: return
    val disc = ChatColors.sendButton
    val ink = ChatColors.background
    // The disc leads the row, so it sits on the right in RTL; the fingertip is physical, so place physically.
    val discOnRight = LocalLayoutDirection.current.startsOnRight
    Row(
        modifier = Modifier
            .physicalPosition { size ->
                val left = if (discOnRight) location.x + arrowHalfPx - size.width else location.x - arrowHalfPx
                IntOffset(left.roundToInt(), (location.y - hoverAbovePx - arrowHalfPx).roundToInt())
            }
            .graphicsLayer {
                alpha = look.rootAlpha
                scaleX = look.scale
                scaleY = look.scale
                transformOrigin = TransformOrigin(if (discOnRight) 1f else 0f, 0.5f)
            },
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        SwipeHintDisc(disc, ink)
        SwipeHintCapsule(stringResource(look.label), disc, ink, look.capsuleAlpha)
    }
}

@Composable
private fun SwipeHintDisc(fill: Color, ink: Color) {
    Box(Modifier.size(34.dp).background(fill, CircleShape), contentAlignment = Alignment.Center) {
        Icon(Icons.Default.ArrowUpward, contentDescription = null, tint = ink, modifier = Modifier.size(SenkoIconSize.control))
    }
}

@Composable
private fun SwipeHintCapsule(label: String, fill: Color, ink: Color, opacity: Float) {
    Box(
        modifier = Modifier
            .height(34.dp)
            .background(fill, RoundedCornerShape(50))
            .padding(horizontal = 14.dp)
            .graphicsLayer { alpha = opacity },
        contentAlignment = Alignment.Center,
    ) {
        Label(label, 13f, ink, weight = FontWeight.SemiBold)
    }
}
