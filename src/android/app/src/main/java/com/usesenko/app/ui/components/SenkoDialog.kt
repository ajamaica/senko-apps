package com.usesenko.app.ui.components

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.BasicAlertDialog
import androidx.compose.material3.Surface
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.unit.Constraints
import com.usesenko.app.ui.theme.SenkoElevation
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType

data class SenkoDialogAction(
    val label: String,
    val icon: ImageVector,
    val kind: SenkoActionKind = SenkoActionKind.Secondary,
    val enabled: Boolean = true,
    val loading: Boolean = false,
    /** Replaces the default `senko-dialog-action.i` tag, for a caller whose tests already name the button. */
    val tag: String? = null,
    val onClick: () -> Unit,
)

/** Sizes of a [SenkoDialog]'s content. */
object SenkoDialogMetrics {
    /** The least width of a field that is a dialog's whole content (a format code): Material's least dialog width. */
    val fieldMinWidth = 280.dp
    /** A [SenkoDialogCard]'s width range: Material's dialog widths. */
    val cardMinWidth = 280.dp
    val cardMaxWidth = 560.dp
}

/**
 * A [SenkoDialog]'s card without a window of its own, for a caller that places the window itself (Slides' hinge-safe
 * dialog window): the same shape, fill, elevation, type and compact icon actions, end-aligned and wrapping. Action `i`
 * is tagged `senko-dialog-action.i` unless it names its own tag; with no [actions] no action row is drawn.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun SenkoDialogCard(
    title: String?,
    text: String?,
    actions: List<SenkoDialogAction>,
    modifier: Modifier = Modifier,
    content: (@Composable () -> Unit)? = null,
) {
    val colors = MaterialTheme.colorScheme
    Surface(
        modifier.widthIn(min = SenkoDialogMetrics.cardMinWidth, max = SenkoDialogMetrics.cardMaxWidth),
        shape = RoundedCornerShape(SenkoRadius.sheet), color = colors.surfaceContainer, contentColor = colors.onSurface,
        tonalElevation = SenkoElevation.dialog,
    ) {
        Column(Modifier.padding(SenkoSpace.s24), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s16)) {
            if (title != null) Text(title, style = SenkoType.headline, color = colors.onSurface)
            if (text != null) Text(text, style = SenkoType.body, color = colors.onSurfaceVariant)
            content?.invoke()
            if (actions.isNotEmpty()) SenkoDialogActions(actions, Modifier.fillMaxWidth().padding(top = SenkoSpace.s8))
        }
    }
}

/**
 * The answers, end-aligned: on one row, start to end, when they fit side by side; otherwise stacked one per row in the
 * same order (so the primary, given last, is at the bottom), each measured against the whole width so a long label
 * wraps inside its capsule instead of being cut.
 */
@Composable
private fun SenkoDialogActions(actions: List<SenkoDialogAction>, modifier: Modifier = Modifier) {
    Layout(content = {
        actions.forEachIndexed { index, action ->
            SenkoActionButton(action.label, action.icon, action.onClick, action.kind, SenkoActionSize.Compact,
                enabled = action.enabled, loading = action.loading,
                modifier = Modifier.testTag(action.tag ?: "senko-dialog-action.$index"))
        }
    }, modifier = modifier) { measurables, constraints ->
        val gap = SenkoSpace.s8.roundToPx()
        val rowGap = SenkoSpace.s4.roundToPx()
        val items = measurables.map { it.measure(Constraints(maxWidth = constraints.maxWidth)) }
        val rowWidth = items.sumOf { it.width } + gap * (items.size - 1).coerceAtLeast(0)
        val sideBySide = !constraints.hasBoundedWidth || rowWidth <= constraints.maxWidth
        val natural = if (sideBySide) rowWidth else items.maxOfOrNull { it.width } ?: 0
        val width = (if (constraints.hasBoundedWidth) constraints.maxWidth else natural).coerceIn(constraints.minWidth, constraints.maxWidth)
        val height = (if (sideBySide) items.maxOfOrNull { it.height } ?: 0
            else items.sumOf { it.height } + rowGap * (items.size - 1).coerceAtLeast(0)).coerceIn(constraints.minHeight, constraints.maxHeight)
        layout(width, height) {
            if (sideBySide) {
                var x = width - rowWidth
                items.forEach { item -> item.placeRelative(x, (height - item.height) / 2); x += item.width + gap }
            } else {
                var y = 0
                items.forEach { item -> item.placeRelative(width - item.width, y); y += item.height + rowGap }
            }
        }
    }
}

/**
 * Senko Style 1.0 confirm dialog: a Material `AlertDialog` (radius 28, `dialog` elevation) whose actions are compact
 * [SenkoActionButton]s, each with an icon. Action `i` is tagged `senko-dialog-action.i` unless it names its own tag.
 * [content], when given, sits under [text]: the fields or choices the answer needs (a name, a language). It scrolls
 * itself if it can be long. [properties] are the window's (for a dialog that must not close on an outside tap).
 * With no [actions] (the answers are in [content]) no action row is drawn. A null [title] draws none: the message
 * ([text]) is the whole question or answer. [modifier] sizes the dialog (with
 * `usePlatformDefaultWidth = false` in [properties], a wide dialog for a long list).
 */
@OptIn(ExperimentalLayoutApi::class, androidx.compose.material3.ExperimentalMaterial3Api::class)
@Composable
fun SenkoDialog(
    title: String?,
    text: String?,
    actions: List<SenkoDialogAction>,
    onDismiss: () -> Unit,
    properties: DialogProperties = DialogProperties(),
    modifier: Modifier = Modifier,
    content: (@Composable () -> Unit)? = null,
) {
    val colors = MaterialTheme.colorScheme
    if (actions.isEmpty()) {
        // Same window, shape, fill and type as the AlertDialog below, without its button row.
        BasicAlertDialog(onDismissRequest = onDismiss, modifier = modifier, properties = properties) {
            SenkoDialogCard(title, text, actions, content = content)
        }
        return
    }
    AlertDialog(
        onDismissRequest = onDismiss,
        modifier = modifier,
        shape = RoundedCornerShape(SenkoRadius.sheet),
        containerColor = colors.surfaceContainer,
        tonalElevation = SenkoElevation.dialog,
        title = title?.let { { Text(it, style = SenkoType.headline, color = colors.onSurface) } },
        text = when {
            content == null -> text?.let { { Text(it, style = SenkoType.body, color = colors.onSurfaceVariant) } }
            else -> {
                {
                    Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s12)) {
                        if (text != null) Text(text, style = SenkoType.body, color = colors.onSurfaceVariant)
                        content()
                    }
                }
            }
        },
        properties = properties,
        confirmButton = { SenkoDialogActions(actions) },
    )
}
