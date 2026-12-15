package com.usesenko.app.code.senko.cards

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.HighlightOff
import androidx.compose.material.icons.outlined.SwipeVertical
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInWindow
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.res.vectorResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.usesenko.app.R
import com.usesenko.app.ui.components.senkoCard
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import com.usesenko.app.code.senko.CodeApprovalRequest
import com.usesenko.app.code.senko.CodeTrust
import kotlinx.coroutines.delay

/**
 * What Senko asks before doing it, on the tool row that wants it: what (the command exactly as it will run, whole, left to
 * right, every hidden character escaped by [CodeVisibleText]; or the file it would delete) and why (one line per thing
 * the check found, CodeTrust.explanation), then Deny and Allow. When it appears, the transcript brings its top (title
 * and command) on screen. Allow turns on only once the whole command has been on screen: a command taller than the
 * transcript is scrolled to its end first (a hint says so); Deny is always on. Once answered (or ended by the timeout, a
 * Stop, the app going to the background) it shows the answer and no buttons. Nothing here calls a command safe. iOS twin:
 * CodeApprovalCardView.swift.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun CodeApprovalCardView(card: CodeApprovalCard, waiting: Boolean, answer: (Boolean) -> Unit, onScreen: (Boolean) -> Unit = {}, reviewSignal: Int = 0) {
    val request = card.request
    val live = waiting && card.decision == null
    val shell = request.kind as? CodeApprovalRequest.Kind.Shell
    // Whether the command was read from its top to its end (a delete or a build machine has no command).
    val gate = remember(request) { CodeReadGate(hasCommand = shell != null) }
    val whole = gate.whole
    val requester = remember { BringIntoViewRequester() }
    val density = LocalDensity.current
    val reportShown by rememberUpdatedState(onScreen)
    var shown by remember { mutableStateOf(false) }
    DisposableEffect(request) { onDispose { if (shown) reportShown(false) } }
    // Its top on screen when it appears (the list may have followed the bottom first: asked again a moment later).
    LaunchedEffect(request, live, reviewSignal) {
        if (!live) return@LaunchedEffect
        val top = with(density) { Rect(0f, 0f, 1f, TOP_REGION.toPx()) }
        repeat(2) {
            delay(if (it == 0) 16 else 250)
            runCatching { requester.bringIntoView(top) }
        }
    }
    Column(
        Modifier.bringIntoViewRequester(requester).codeCardSurface(accent = live)
            .onGloballyPositioned { c ->
                visibleHeight(c)?.let { visible -> (visible > 0f).let { if (it != shown) { shown = it; reportShown(it) } } }
            }
            .testTag("code.card.approval"),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Row(verticalAlignment = Alignment.Top) {
            Icon(ImageVector.vectorResource(R.drawable.senko_mark), null, Modifier.padding(top = SenkoSpace.s2).size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.primary)
            Spacer(Modifier.width(8.dp))
            Text(title(request), Modifier.semantics { heading() }.testTag("code.approve.title"),
                style = MaterialTheme.typography.titleSmall.copy(textDirection = TextDirection.Ltr), color = MaterialTheme.colorScheme.onSurface)
        }
        // While Allow is off: the hint, by the title, where the person starts reading.
        if (live && !whole) {
            Row(Modifier.testTag("code.approve.more"), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Outlined.SwipeVertical, null, Modifier.size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.primary)
                Spacer(Modifier.width(6.dp))
                Text(stringResource(R.string.code_approve_scroll_hint), style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurface)
            }
        }
        if (shell != null) {
            val plain = remember(request) { CodeVisibleText.plain(request.detail) }
            CodeLeftToRight {
                Text(
                    CodeVisibleText.annotated(request.detail, MaterialTheme.colorScheme.primary),
                    Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surfaceContainerHigh, RoundedCornerShape(SenkoRadius.sm)).padding(SenkoSpace.s8)
                        .onGloballyPositioned { c -> edgesOnScreen(c)?.let { (top, end) -> gate.look(top, end) } }
                        .semantics { contentDescription = plain }
                        .testTag("code.approve.detail"),
                    // style: exception (Markdown and code: the shell command Senko asks to run, whole, in its monospaced 13 on 18 face)
                    fontFamily = FontFamily.Monospace, fontSize = 13.sp, lineHeight = 18.sp, color = MaterialTheme.colorScheme.onSurface,
                    style = MaterialTheme.typography.bodySmall.copy(textDirection = TextDirection.Ltr),
                    softWrap = true, overflow = TextOverflow.Clip,
                )
            }
            shell.risks.forEachIndexed { index, risk ->
                Text(stringResource(CodeTrust.explanation(risk)), Modifier.testTag("code.approve.risk.$index"),
                    style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurface)
            }
        }
        val decision = card.decision
        when {
            decision != null -> Row(Modifier.testTag("code.approve.decision"), verticalAlignment = Alignment.CenterVertically) {
                Icon(if (decision) Icons.Outlined.CheckCircle else Icons.Outlined.HighlightOff, null, Modifier.size(SenkoIconSize.inline),
                    tint = MaterialTheme.colorScheme.onSurfaceVariant)
                Spacer(Modifier.width(6.dp))
                Text(stringResource(if (decision) R.string.code_card_allowed else R.string.code_card_denied),
                    style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            waiting -> {
                CodeCardButtonRow {
                    CodeCardButton(CodeCardAction.APPROVE_DENY) { answer(false) }
                    CodeCardButton(CodeCardAction.APPROVE_ALLOW, primary = true, enabled = whole) { answer(true) }
                }
            }
            else -> Text(stringResource(R.string.code_card_waiting_earlier), style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

/** How much of the card the top region brought on screen covers: the title and the command's first lines. */
private val TOP_REGION = 160.dp

@Composable
private fun title(request: CodeApprovalRequest): String = when (val kind = request.kind) {
    is CodeApprovalRequest.Kind.Shell -> stringResource(R.string.code_approve_title_shell)
    is CodeApprovalRequest.Kind.DeleteFile -> stringResource(R.string.code_approve_title_delete, CodeVisibleText.plain(kind.path))
    is CodeApprovalRequest.Kind.BuildMachine -> stringResource(R.string.code_approve_title_build_machine, CodeVisibleText.plain(kind.label))
}

/** The part of [c] on screen (clipped by every container it is in, the transcript's included), in pixels; null when detached. */
private fun visibleHeight(c: LayoutCoordinates): Float? = if (!c.isAttached) null else c.boundsInWindow().height

/** Whether [c]'s top edge and its bottom edge are on screen now; null when none of it is. */
internal fun edgesOnScreen(c: LayoutCoordinates): Pair<Boolean, Boolean>? {
    if (!c.isAttached) return null
    val visible = c.boundsInWindow()
    if (visible.height <= 0f) return null
    val top = c.positionInWindow().y
    val bottom = top + c.size.height
    return (visible.top <= top + EDGE_SLOP) to (visible.bottom >= bottom - EDGE_SLOP)
}

private const val EDGE_SLOP = 1.5f

/**
 * Allow's gate on an approval card: the command counts as read once its top edge has been on screen and, after that, its
 * end. The list showing the card's end first (it follows the bottom as the card appears) isn't reading it. A request with
 * no command (a delete, a build machine) is read at once.
 */
class CodeReadGate(hasCommand: Boolean) {
    var topSeen by mutableStateOf(!hasCommand)
        private set
    var endSeen by mutableStateOf(!hasCommand)
        private set
    val whole: Boolean get() = topSeen && endSeen

    /** Where the command is now: [top] its top edge on screen, [end] its bottom edge on screen. */
    fun look(top: Boolean, end: Boolean) {
        if (top && !topSeen) topSeen = true
        if (end && topSeen && !endSeen) endSeen = true
    }
}

/**
 * While Senko waits for an answer and its card isn't on screen (another tab of the workspace, or the transcript scrolled
 * away from it): a bar that says so, with the request's start and end, and Review, which takes the person to the card.
 * iOS twin: CodeApprovalBanner in CodeApprovalCardView.swift.
 */
@Composable
// style: exception (Style composition: a senkoCard in its accent (ember) border, the command's start and end, and the card's Show action (SenkoActionButton); draws no control look of its own)
fun CodeApprovalBanner(request: CodeApprovalRequest, onReview: () -> Unit, modifier: Modifier = Modifier) {
    Row(
        modifier.padding(horizontal = SenkoSpace.s12, vertical = SenkoSpace.s6).fillMaxWidth()
            .senkoCard(accent = true)
            .padding(horizontal = SenkoSpace.s14, vertical = SenkoSpace.s8)
            .testTag("code.approve.banner"),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(ImageVector.vectorResource(R.drawable.senko_mark), null, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.primary)
        Spacer(Modifier.width(SenkoSpace.s10))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s2)) {
            Text(stringResource(R.string.code_card_waiting_answer), style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.onSurface)
            // Its start and its end, hidden characters escaped (the card shows all of it).
            CodeLeftToRight {
                Text(CodeVisibleText.annotated(request.detail, MaterialTheme.colorScheme.primary), style = SenkoType.caption.copy(fontFamily = FontFamily.Monospace),
                    maxLines = 2, overflow = TextOverflow.MiddleEllipsis, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
        Spacer(Modifier.width(SenkoSpace.s8))
        CodeCardButton(CodeCardAction.BANNER_SHOW, primary = true, onClick = onReview)
    }
}
