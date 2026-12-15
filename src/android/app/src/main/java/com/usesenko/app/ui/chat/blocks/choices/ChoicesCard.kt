package com.usesenko.app.ui.chat.blocks.choices

import com.usesenko.app.ui.components.senkoCard
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.CheckBox
import androidx.compose.material.icons.filled.CheckBoxOutlineBlank
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.chat.LocalShardId
import com.usesenko.app.ui.chat.blocks.CardErrorLine
import com.usesenko.app.ui.chat.blocks.RichBlockRenderer
import com.usesenko.app.ui.chat.blocks.rememberRichCardActions
import kotlinx.coroutines.launch
import com.usesenko.app.ui.theme.SenkoIconSize

object ChoicesBlockRenderer : RichBlockRenderer {
    override val language = "choices"
    override val maxBytes = ChoicesBlock.MAX_BYTES
    @Composable override fun Render(body: String): Boolean = ChoicesCard(body)
}

/** Quick-reply card for ```choices fences. Returns false (render as code) when the body is invalid. */
@Composable
fun ChoicesCard(body: String, modifier: Modifier = Modifier): Boolean {
    val block = remember(body) { ChoicesBlock.parse(body) } ?: return false
    val messageId = LocalShardId.current?.messageId
    val actions = rememberRichCardActions(ChoicesBlockRenderer.language)
    val currentActions by rememberUpdatedState(actions)
    val controller = remember(block, messageId) {
        ChoicesController(block, ChoicesLockStore.key(messageId, body)) { text -> currentActions.send(text) }
    }
    val scope = rememberCoroutineScope()

    Column(
        modifier.fillMaxWidth().padding(bottom = 8.dp).heightIn(min = ChoicesLayout.cardHeightDp(block).dp)
            .senkoCard()
            .padding(ChoicesLayout.PADDING.dp),
        verticalArrangement = Arrangement.spacedBy(ChoicesLayout.SPACING.dp),
    ) {
        block.prompt?.let { prompt ->
            Text(
                prompt,
                style = MaterialTheme.typography.titleSmall,
                maxLines = ChoicesLayout.MAX_PROMPT_LINES,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.fillMaxWidth().height(ChoicesLayout.promptHeightDp(prompt).dp),
            )
        }
        block.options.forEachIndexed { index, option ->
            ChoiceRow(
                label = option.label,
                chosen = index in controller.selected,
                multi = block.multi,
                locked = controller.locked,
                pending = !block.multi && index in controller.pending,
                enabled = !controller.locked && !controller.sending,
                onClick = { scope.launch { controller.tap(index) } },
            )
        }
        if (block.multi) {
            SenkoActionButton(
                stringResource(if (controller.locked) R.string.chat_choices_sent else R.string.chat_choices_send),
                if (controller.locked) Icons.Filled.Check else Icons.AutoMirrored.Filled.Send,
                { scope.launch { controller.sendSelected() } },
                size = SenkoActionSize.Compact,
                enabled = !controller.locked && controller.selected.isNotEmpty(),
                loading = controller.sending,
                fillWidth = true,
                modifier = Modifier.fillMaxWidth().heightIn(min = ChoicesLayout.SEND_HEIGHT.dp),
            )
        }
        Box(Modifier.fillMaxWidth().height(ChoicesLayout.ERROR_HEIGHT.dp)) { CardErrorLine(actions.lastError) }
    }
    return true
}

@Composable
private fun ChoiceRow(
    label: String,
    chosen: Boolean,
    multi: Boolean,
    locked: Boolean,
    pending: Boolean,
    enabled: Boolean,
    onClick: () -> Unit,
) {
    val accent = MaterialTheme.colorScheme.primary
    val shape = RoundedCornerShape(SenkoRadius.md)
    val dimmed = locked && !chosen
    val surface = Modifier
        .fillMaxWidth()
        .height(ChoicesLayout.ROW_HEIGHT.dp)
        // Applies to fill, border, glyph and text alike.
        .alpha(if (dimmed) 0.5f else 1f)
        .clip(shape)
        .background(if (chosen) accent.copy(alpha = 0.18f) else MaterialTheme.colorScheme.surface)
        .then(if (chosen) Modifier.border(SenkoBorder.strong, accent, shape) else Modifier)
        .semantics { selected = chosen }
        .clickable(enabled = enabled, role = if (multi) Role.Checkbox else Role.Button, onClick = onClick)
        .padding(horizontal = 12.dp)
    Row(surface, Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
        choiceGlyph(chosen = chosen, multi = multi, locked = locked)?.let { glyph ->
            Icon(glyph, null, Modifier.size(SenkoIconSize.control), accent)
        }
        Text(
            label,
            Modifier.weight(1f),
            color = if (chosen) accent else Color.Unspecified,
            overflow = TextOverflow.Ellipsis,
            maxLines = 1,
            style = MaterialTheme.typography.bodyMedium,
        )
        if (pending) SenkoSpinner(size = SenkoControl.Spinner.small)
    }
}

/** A multi-choice row's tick box; a single-choice row shows a check only once its answer is locked in. */
private fun choiceGlyph(chosen: Boolean, multi: Boolean, locked: Boolean): ImageVector? = when {
    multi -> if (chosen) Icons.Filled.CheckBox else Icons.Filled.CheckBoxOutlineBlank
    chosen && locked -> Icons.Filled.CheckCircle
    else -> null
}
