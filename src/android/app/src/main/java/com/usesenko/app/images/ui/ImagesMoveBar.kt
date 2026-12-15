package com.usesenko.app.images.ui

import com.usesenko.app.ui.components.SenkoIconTone
import com.usesenko.app.ui.components.SenkoMenuButton
import com.usesenko.app.ui.theme.SenkoType
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoCircleButton
import com.usesenko.app.ui.components.SenkoCircleTone
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoMenuDivider
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ArrowDropDown
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.automirrored.outlined.OpenInNew
import androidx.compose.material.icons.outlined.FilterCenterFocus
import androidx.compose.material.icons.outlined.Flip
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.outlined.LockOpen
import androidx.compose.material.icons.outlined.MoreHoriz
import androidx.compose.material.icons.outlined.Rotate90DegreesCw
import androidx.compose.material.icons.outlined.Straighten
import androidx.compose.material.icons.outlined.SwapVert
import androidx.compose.material.icons.outlined.Tonality
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import com.usesenko.app.ui.components.SenkoAskButton
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.images.ImageIdentity
import com.usesenko.app.images.ImageTransformTarget
import com.usesenko.app.images.ImagesModel
import com.usesenko.app.images.ImagesMoveAction
import com.usesenko.app.images.ImagesRect
import com.usesenko.app.images.ImagesState
import com.usesenko.app.images.activeLayer
import com.usesenko.app.images.canTransform
import com.usesenko.app.images.moveBox
import com.usesenko.app.images.moveLocked
import com.usesenko.app.images.transformTarget
import com.usesenko.app.images.transformTargets
import org.json.JSONObject
import com.usesenko.app.ui.direction.leftToRight
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.theme.SenkoIconSize

/**
 * Move's context bar for the selected layer: its kind and name (and the target, when Position & size picked its mask, an
 * alpha channel or the Quick Mask), one ⋯ menu of actions — Position & size…, Flip Horizontal/Vertical, Rotate 90°, and
 * Edit contents for Smart Objects — and the pending transform's ✕ (Esc) and ✓ (Enter). A locked layer says so and offers
 * no transforms. Compact layouts show it as one row above the tool strip; wide layouts put the same row at the top of the
 * panel, with a hint. iOS twin: ImagesMoveBar.swift (same ids).
 */
@Composable
internal fun ImagesMoveBar(state: ImagesState, model: ImagesModel, compact: Boolean, onPosition: () -> Unit) {
    val layer = state.activeLayer()
    Column(Modifier.fillMaxWidth().testTag("images.move.bar")
        .then(if (compact) Modifier.background(MaterialTheme.colorScheme.surface).padding(start = 16.dp, end = 8.dp) else Modifier)) {
        Row(Modifier.fillMaxWidth().heightIn(min = 56.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Title(state, layer, Modifier.weight(1f))
            // Ask Senko about this layer, with the selection on the panel's chip when there is one.
            SenkoAskButton(stringResource(R.string.deck_ask), { model.openAsk(withSelection = true) }, Modifier.testTag("images.move.ask"))
            Actions(state, model, layer, onPosition)
            if (state.pending != null) {
                SenkoCircleButton(Icons.Outlined.Close, stringResource(R.string.images_move_cancel), model::cancelPending, Modifier.testTag("images.move.cancel"), enabled = !state.busy)
                SenkoCircleButton(Icons.Outlined.Check, stringResource(R.string.images_move_commit), model::commitPending, Modifier.testTag("images.move.commit"),
                    enabled = !state.busy, tone = SenkoCircleTone.EmberDisc)
            }
        }
        if (!compact) Text(stringResource(if (state.pending != null) R.string.images_move_pending_hint else R.string.images_move_hint),
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

/**
 * Position & size opened: the identity and whether a transform was open then. The dialog's fields come from that box, so
 * it closes (and the model refuses its Apply) once either changes. Saved as plain values: the dialog survives rotation,
 * folding and crossing between the compact and wide layouts (the Editor holds it).
 */
internal data class ImagesMovePositionRequest(val identity: ImageIdentity?, val pending: Boolean) {
    companion object {
        val Saver: androidx.compose.runtime.saveable.Saver<ImagesMovePositionRequest?, Any> = listSaver<ImagesMovePositionRequest?, Any>(
            save = { r -> if (r == null) emptyList() else listOf(r.identity?.project?.toString() ?: "", r.identity?.session ?: 0L, r.identity?.revision ?: 0L, r.pending) },
            restore = { v ->
                if (v.isEmpty()) null else ImagesMovePositionRequest((v[0] as String).takeIf { it.isNotEmpty() }?.let {
                    ImageIdentity(java.util.UUID.fromString(it), v[1] as Long, v[2] as Long) }, v[3] as Boolean)
            })
        fun of(state: ImagesState) = ImagesMovePositionRequest(state.identity, state.pending != null)
    }
}

@Composable
private fun Title(state: ImagesState, layer: JSONObject?, modifier: Modifier) {
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    if (layer == null) {
        Text(stringResource(R.string.images_move_no_layer), modifier, style = MaterialTheme.typography.bodySmall, color = muted, maxLines = 2)
        return
    }
    val name = layer.optString("name")
    Column(modifier.testTag("images.move.layer")) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Icon(layerKindIcon(layer), null, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.primary)
            Text(titleText(state, name), style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold, maxLines = 1,
                overflow = TextOverflow.MiddleEllipsis)
        }
        if (state.moveLocked()) Row(Modifier.testTag("images.move.locked"), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            Icon(Icons.Outlined.Lock, null, Modifier.size(SenkoIconSize.inline), tint = muted)
            Text(stringResource(R.string.images_move_locked, name), style = MaterialTheme.typography.labelSmall, color = muted, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

/** "Layer 2", or "Layer 2 · Mask" while Position & size targets something other than the layer's pixels. */
@Composable
private fun titleText(state: ImagesState, name: String): String {
    val target = state.transformTarget()
    if (target == null || target.kind == "pixels") return name
    val part = when (target.kind) {
        "mask" -> stringResource(R.string.images_mask_view_mask)
        "quickMask" -> stringResource(R.string.images_quick_mask)
        else -> target.label
    }
    return stringResource(R.string.images_move_target_title, name, part)
}

@Composable
private fun Actions(state: ImagesState, model: ImagesModel, layer: JSONObject?, onPosition: () -> Unit) {
    var open by remember { mutableStateOf(false) }
    val transforms = !state.busy && state.canTransform()
    Box {
        SenkoIconButton(Icons.Outlined.MoreHoriz, stringResource(R.string.images_move_actions), { open = true }, selected = null,
            enabled = layer != null && !state.busy, modifier = Modifier.testTag("images.move.actions"), tone = SenkoIconTone.Ember)
        SenkoMenu(open, { open = false }) {
            @Composable fun item(label: Int, icon: androidx.compose.ui.graphics.vector.ImageVector, tag: String, enabled: Boolean, onClick: () -> Unit) =
                SenkoMenuItem(
                    stringResource(label),
                    onClick = { open = false; onClick() },
                    modifier = Modifier.testTag(tag),
                    icon = icon,
                    enabled = enabled,
                )
            item(R.string.images_move_position_menu, Icons.Outlined.Straighten, "images.move.position", transforms, onPosition)
            item(R.string.images_flip_horizontal, Icons.Outlined.Flip, "images.move.flipH", transforms) { model.transformLayer(ImagesMoveAction.FLIP_HORIZONTAL) }
            item(R.string.images_flip_vertical, Icons.Outlined.SwapVert, "images.move.flipV", transforms) { model.transformLayer(ImagesMoveAction.FLIP_VERTICAL) }
            item(R.string.images_move_rotate90, Icons.Outlined.Rotate90DegreesCw, "images.move.rotate90", transforms) { model.transformLayer(ImagesMoveAction.ROTATE_90) }
            if (layer?.optString("kind") == "Smart Object") {
                SenkoMenuDivider()
                item(R.string.images_edit_contents, Icons.AutoMirrored.Outlined.OpenInNew, "images.move.contents", !state.busy) {
                    model.run("layer.smartObjects.editContents", JSONObject().put("layer", layer.getLong("id")))
                }
            }
        }
    }
}

/**
 * Position & size's typed values: the target picked here ([targetKey], Move's own only on Apply), X, Y, width and height
 * in px with an aspect lock, and the angle in degrees. Plain strings, saved with [Saver] so they survive recreation.
 * iOS twin: ImagesMovePositionSheet's state.
 */
data class ImagesMovePositionDraft(val targetKey: String, val x: String, val y: String, val width: String, val height: String,
                                   val angle: String, val locked: Boolean, val aspect: Double) {
    fun setWidth(text: String) = copy(width = text, height = if (locked) number(text)?.takeIf { aspect > 0 }?.let { text(it / aspect) } ?: height else height)
    fun setHeight(text: String) = copy(height = text, width = if (locked) number(text)?.let { text(it * aspect) } ?: width else width)
    fun withLocked(value: Boolean) = copy(locked = value)
    /** Another target picked: its box fills the fields. */
    fun withTarget(key: String, rect: ImagesRect, angle: Double) = of(key, rect, angle).copy(locked = locked)
    /** The box and angle to apply; null until every field is a number and the size at least 1 × 1 px. */
    val values: Pair<ImagesRect, Double>? get() {
        val x = number(x) ?: return null; val y = number(y) ?: return null
        val w = number(width) ?: return null; val h = number(height) ?: return null; val a = number(angle) ?: return null
        return if (w >= 1 && h >= 1) ImagesRect(x, y, w, h) to a else null
    }

    companion object {
        fun of(key: String, rect: ImagesRect, angle: Double) = ImagesMovePositionDraft(key, text(rect.x), text(rect.y), text(rect.w), text(rect.h),
            text(angle), true, rect.w / maxOf(rect.h, 1e-9))
        /** Whole pixels as integers, fractions to one decimal. */
        fun text(value: Double): String {
            val rounded = Math.round(value * 10) / 10.0
            return if (rounded == Math.floor(rounded)) rounded.toLong().toString() else rounded.toString()
        }
        /** A finite number, with either decimal separator. */
        fun number(text: String): Double? = text.trim().replace(',', '.').toDoubleOrNull()?.takeIf { it.isFinite() }
        val Saver = listSaver<ImagesMovePositionDraft, Any>(
            save = { listOf(it.targetKey, it.x, it.y, it.width, it.height, it.angle, it.locked, it.aspect) },
            restore = { ImagesMovePositionDraft(it[0] as String, it[1] as String, it[2] as String, it[3] as String, it[4] as String, it[5] as String,
                it[6] as Boolean, it[7] as Double) })
    }
}

/** Position & size: the Move target's box in pixels and its angle, applied exactly as one step; the target picker lives here. */
@Composable
// style: exception (Style composition: composes SenkoDialog, SenkoFields and the editor kit's menu button; its lock is a local selectable Row around the system Switch, as Style has no switch row yet; draws no control look of its own)
internal fun ImagesMovePositionDialog(state: ImagesState, model: ImagesModel, request: ImagesMovePositionRequest, onDismiss: () -> Unit) {
    // The image (or its open transform) changed under the dialog: its fields no longer describe the box.
    val stale = state.identity != request.identity || (state.pending != null) != request.pending
    androidx.compose.runtime.LaunchedEffect(stale) { if (stale) onDismiss() }
    if (stale) return
    val opening = state.transformTarget()
    var draft by rememberSaveable(stateSaver = ImagesMovePositionDraft.Saver) {
        mutableStateOf(opening?.let { target -> state.moveBox(target).let { (rect, angle) -> ImagesMovePositionDraft.of(target.key, rect, angle) } }
            ?: ImagesMovePositionDraft("", "0", "0", "1", "1", "0", true, 1.0))
    }
    val targets = state.transformTargets()
    val target: ImageTransformTarget? = targets.firstOrNull { it.key == draft.targetKey } ?: opening
    val decimal = KeyboardOptions(keyboardType = KeyboardType.Decimal)
    // X, Y and the angle may be negative: a keyboard with a minus sign.
    val signed = KeyboardOptions(keyboardType = KeyboardType.Ascii)
    SenkoDialog(stringResource(R.string.images_move_position_title), null,
        listOf(
            SenkoDialogAction(stringResource(R.string.images_cancel), Icons.Outlined.Close, SenkoActionKind.Secondary, tag = "images.move.position.cancel",
                onClick = onDismiss),
            SenkoDialogAction(stringResource(R.string.images_apply), Icons.Outlined.Check, SenkoActionKind.Primary,
                enabled = draft.values != null && target != null && !state.busy, tag = "images.move.position.apply") {
                draft.values?.let { (rect, angle) -> model.applyPosition(rect, angle, target?.key ?: draft.targetKey, request.identity, request.pending) }
                onDismiss()
            },
        ),
        onDismiss = onDismiss,
    ) {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
            if (targets.size > 1 && target != null) {
                SenkoMenuButton(stringResource(R.string.images_move_target_title, stringResource(R.string.images_target), target.label), Icons.Outlined.ArrowDropDown,
                    modifier = Modifier.testTag("images.move.position.target")) { close ->
                    targets.forEach { option ->
                        SenkoMenuItem(
                            option.label,
                            onClick = { close(); state.moveBox(option).let { (rect, angle) -> draft = draft.withTarget(option.key, rect, angle) } },
                            icon = layerTargetIcon(option),
                            selected = option.key == target.key,
                        )
                    }
                }
            }
            val number = SenkoType.body.leftToRight()
            Row(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                SenkoField(stringResource(R.string.images_move_position_x), draft.x, { draft = draft.copy(x = it.take(12)) }, textStyle = number,
                    keyboardOptions = signed, trailing = imagesUnit("px"), modifier = Modifier.weight(1f).testTag("images.move.position.x"))
                SenkoField(stringResource(R.string.images_move_position_y), draft.y, { draft = draft.copy(y = it.take(12)) }, textStyle = number,
                    keyboardOptions = signed, trailing = imagesUnit("px"), modifier = Modifier.weight(1f).testTag("images.move.position.y"))
            }
            Row(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                SenkoField(stringResource(R.string.images_width), draft.width, { draft = draft.setWidth(it.take(12)) }, textStyle = number,
                    keyboardOptions = decimal, trailing = imagesUnit("px"), modifier = Modifier.weight(1f).testTag("images.move.position.width"))
                SenkoField(stringResource(R.string.images_height), draft.height, { draft = draft.setHeight(it.take(12)) }, textStyle = number,
                    keyboardOptions = decimal, trailing = imagesUnit("px"), modifier = Modifier.weight(1f).testTag("images.move.position.height"))
            }
            Row(Modifier.fillMaxWidth().heightIn(min = SenkoControl.hitArea).selectable(draft.locked, role = Role.Switch, onClick = { draft = draft.withLocked(!draft.locked) })
                .testTag("images.move.position.lock"), verticalAlignment = Alignment.CenterVertically) {
                Icon(if (draft.locked) Icons.Outlined.Lock else Icons.Outlined.LockOpen, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
                Spacer(Modifier.width(SenkoSpace.s12))
                Text(stringResource(R.string.images_keep_proportions), Modifier.weight(1f))
                Switch(draft.locked, null)
            }
            SenkoField(stringResource(R.string.images_angle_degrees), draft.angle, { draft = draft.copy(angle = it.take(12)) }, textStyle = number,
                keyboardOptions = signed, trailing = imagesUnit("°"), modifier = Modifier.fillMaxWidth().testTag("images.move.position.angle"))
            if (draft.values == null) Text(stringResource(R.string.images_move_position_invalid), color = MaterialTheme.colorScheme.error,
                style = SenkoType.footnote)
        }
    }
}

/** A transform target's glyph in the picker: the layer, its mask, an alpha channel or the Quick Mask. */
private fun layerTargetIcon(target: ImageTransformTarget) = when (target.kind) {
    "pixels" -> Icons.Outlined.Image
    "mask", "quickMask" -> Icons.Outlined.FilterCenterFocus
    else -> Icons.Outlined.Tonality
}
