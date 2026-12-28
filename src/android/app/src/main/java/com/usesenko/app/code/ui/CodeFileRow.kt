package com.usesenko.app.code.ui

import com.usesenko.app.code.core.CodeFileTreeState
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.AnimationVector1D
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.widthIn
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.unit.IntOffset
import kotlin.math.roundToInt
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.launch
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.DriveFileMove
import androidx.compose.material.icons.automirrored.outlined.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.outlined.NoteAdd
import androidx.compose.material.icons.outlined.CreateNewFolder
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.ExpandMore
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.expand
import androidx.compose.ui.semantics.collapse
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.components.detectSettleDrags
import com.usesenko.app.ui.components.SenkoMenuDivider
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.theme.LocalReduceMotion
import com.usesenko.app.ui.theme.SenkoSettle
import com.usesenko.app.ui.theme.senkoSettleTo
import com.usesenko.app.ui.direction.readingDelta
import com.usesenko.app.ui.editor.SuiteFileIcon
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.components.SenkoMenuTone

internal sealed interface RowAction {
    data class NewFile(val folder: String) : RowAction
    data class NewFolder(val folder: String) : RowAction
    data object Rename : RowAction
    data object Move : RowAction
    data object Delete : RowAction
}

/** One row: indent, a chevron for folders, the file-type icon ([SuiteFileIcon]) and the name; ignored entries dimmed. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun FileRow(row: CodeFileTreeState.Row, expanded: Boolean, active: Boolean, onTap: () -> Unit,
                    onAction: (RowAction) -> Unit) {
    var menu by remember { mutableStateOf(false) }
    val swipe = rememberRowSwipe(LocalReduceMotion.current)
    val entry = row.entry
    val folder = if (entry.dir) entry.path else entry.path.substringBeforeLast('/', "")
    val dimmed = entry.ignored || row.name.startsWith(".")
    val tint = if (active) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant
    val ignored = stringResource(R.string.code_files_ignored)
    val state = when {
        !entry.dir -> null
        expanded -> stringResource(R.string.code_files_expanded)
        else -> stringResource(R.string.code_files_collapsed)
    }
    Box(Modifier.height(IntrinsicSize.Min)) {
        // Swipe toward the start: Rename, Move and Delete wait behind the row.
        SwipeActions(swipe, Modifier.align(Alignment.CenterEnd).fillMaxHeight(), onAction)
        Row(Modifier.fillMaxWidth().heightIn(min = 48.dp)
            .rowSwipe(swipe)
            // Opaque first, then the active tint: a see-through row let Rename, Move and Delete show through it.
            .background(MaterialTheme.colorScheme.background)
            .then(if (active) Modifier.background(MaterialTheme.colorScheme.primary.copy(alpha = 0.12f)) else Modifier)
            .combinedClickable(onClick = { if (swipe.isOpen) swipe.close() else onTap() }, onLongClick = { menu = true },
                onLongClickLabel = stringResource(R.string.code_more))
            .semantics {
                selected = active
                contentDescription = row.name
                // A folder says Expanded or Collapsed (and offers the other as an action); Ignored follows.
                listOfNotNull(state, ignored.takeIf { entry.ignored }).takeIf { it.isNotEmpty() }?.let { stateDescription = it.joinToString(", ") }
                if (entry.dir) {
                    if (expanded) collapse { onTap(); true } else expand { onTap(); true }
                }
            }
            .testTag("code.files.row.${entry.path}")
            .padding(start = (12 + minOf(row.depth, 12) * 16).dp, end = 12.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Box(Modifier.width(16.dp)) {
                if (entry.dir) {
                    Icon(if (expanded) Icons.Outlined.ExpandMore else Icons.AutoMirrored.Outlined.KeyboardArrowRight, null,
                        Modifier.size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
            Icon(SuiteFileIcon.icon(row.name, entry.dir), null, Modifier.size(SenkoIconSize.control), tint = tint)
            Text(row.name, Modifier.weight(1f).alpha(if (dimmed) 0.6f else 1f), maxLines = 1, overflow = TextOverflow.MiddleEllipsis,
                style = MaterialTheme.typography.bodyLarge, fontStyle = if (dimmed) FontStyle.Italic else FontStyle.Normal,
                color = if (active) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface)
        }
        SenkoMenu(menu, { menu = false }, Modifier.testTag("code.files.menu")) {
            MenuItem(R.string.code_new_file, Icons.AutoMirrored.Outlined.NoteAdd, "code.files.menu.newFile") {
                menu = false; onAction(RowAction.NewFile(folder))
            }
            MenuItem(R.string.code_new_folder, Icons.Outlined.CreateNewFolder, "code.files.menu.newFolder") {
                menu = false; onAction(RowAction.NewFolder(folder))
            }
            MenuItem(R.string.code_rename, Icons.Outlined.Edit, "code.files.rename") { menu = false; onAction(RowAction.Rename) }
            MenuItem(R.string.code_files_move, Icons.AutoMirrored.Outlined.DriveFileMove, "code.files.move") { menu = false; onAction(RowAction.Move) }
            SenkoMenuDivider()
            SenkoMenuItem(
                stringResource(R.string.code_delete),
                onClick = { menu = false; onAction(RowAction.Delete) },
                modifier = Modifier.testTag("code.files.delete"),
                icon = Icons.Outlined.Delete,
                tone = SenkoMenuTone.Destructive,
            )
        }
    }
}

@Composable
internal fun MenuItem(label: Int, icon: ImageVector, tag: String, onClick: () -> Unit) {
    SenkoMenuItem(
        stringResource(label),
        onClick = onClick,
        modifier = Modifier.testTag(tag),
        icon = icon,
    )
}
/**
 * How far a row is swiped open (px, toward the start); [width] is the actions' width once measured. With Reduce Motion
 * ([still]) it snaps open and closed instead of sliding.
 */
internal class RowSwipe(val offset: Animatable<Float, AnimationVector1D>, val scope: CoroutineScope, var still: Boolean) {
    var width by mutableFloatStateOf(0f)
    /** Where the finger that holds the row has taken it, past the ends too; the row is drawn where the resistance leaves it. */
    private var finger: Float? = null
    val isOpen: Boolean get() = offset.value < 0f

    fun drag(delta: Float) {
        // A row that is still settling goes on from where it is drawn.
        val to = (finger ?: SenkoSettle.unresisted(offset.value, -width, 0f)) + delta
        finger = to
        scope.launch(start = CoroutineStart.UNDISPATCHED) { offset.snapTo(SenkoSettle.resisted(to, -width, 0f)) }
    }

    fun close() { move(0f) }
    fun settle(velocity: Float = 0f) { move(if (-(finger ?: offset.value) > width / 2) -width else 0f, velocity) }

    private fun move(to: Float, velocity: Float = 0f) {
        finger = null
        scope.launch {
            // The place alone picks the stop, so a flick can lead away from it: that speed would carry the row off.
            offset.senkoSettleTo(to, if ((to - offset.value) * velocity < 0f) 0f else velocity, still)
        }
    }
}

@Composable
internal fun rememberRowSwipe(still: Boolean): RowSwipe {
    val scope = rememberCoroutineScope()
    return remember { RowSwipe(Animatable(0f), scope, still) }.also { it.still = still }
}

/** The row follows a horizontal drag toward the start, resists past the actions' width and past closed, and settles open or closed. */
@Composable
internal fun Modifier.rowSwipe(swipe: RowSwipe): Modifier {
    val direction = LocalLayoutDirection.current
    // offset mirrors in right-to-left and the drag reports physical distances: readingDelta lines them up.
    return offset { IntOffset(swipe.offset.value.roundToInt(), 0) }
        .pointerInput(swipe, direction) {
            detectSettleDrags(
                Orientation.Horizontal,
                onCancel = { swipe.settle() },
                onRelease = { velocity -> swipe.settle(readingDelta(velocity, direction)) },
            ) { physical -> swipe.drag(readingDelta(physical, direction)) }
        }
}

/**
 * The swipe's actions, each with its icon and label. While the row covers them they are out of the semantics tree
 * (TalkBack reaches them through the row's hold menu), and they can't be tapped.
 */
@Composable
internal fun SwipeActions(swipe: RowSwipe, modifier: Modifier, onAction: (RowAction) -> Unit) {
    val hidden = !swipe.isOpen
    Row(modifier.onSizeChanged { swipe.width = it.width.toFloat() }.then(if (hidden) Modifier.clearAndSetSemantics {} else Modifier)) {
        SwipeAction(R.string.code_rename, Icons.Outlined.Edit, "code.files.swipe.rename", MaterialTheme.colorScheme.surfaceContainerHigh,
            MaterialTheme.colorScheme.onSurface) { swipe.close(); onAction(RowAction.Rename) }
        SwipeAction(R.string.code_files_move, Icons.AutoMirrored.Outlined.DriveFileMove, "code.files.swipe.move",
            MaterialTheme.colorScheme.surfaceContainerHighest, MaterialTheme.colorScheme.onSurface) { swipe.close(); onAction(RowAction.Move) }
        SwipeAction(R.string.code_delete, Icons.Outlined.Delete, "code.files.swipe.delete", MaterialTheme.colorScheme.error,
            MaterialTheme.colorScheme.onError) { swipe.close(); onAction(RowAction.Delete) }
    }
}

@Composable
internal fun SwipeAction(label: Int, icon: ImageVector, tag: String, container: Color, content: Color, onClick: () -> Unit) {
    Column(Modifier.fillMaxHeight().widthIn(min = 72.dp).background(container).clickable(onClick = onClick).testTag(tag)
        .padding(horizontal = 8.dp), verticalArrangement = Arrangement.Center, horizontalAlignment = Alignment.CenterHorizontally) {
        Icon(icon, null, Modifier.size(SenkoIconSize.control), tint = content)
        Text(stringResource(label), style = MaterialTheme.typography.labelSmall, color = content, maxLines = 1)
    }
}
