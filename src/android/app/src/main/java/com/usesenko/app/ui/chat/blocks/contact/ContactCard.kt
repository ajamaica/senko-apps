package com.usesenko.app.ui.chat.blocks.contact

import androidx.compose.ui.graphics.Color
import com.usesenko.app.ui.components.senkoCard
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Call
import androidx.compose.material.icons.filled.Directions
import androidx.compose.material.icons.filled.Email
import androidx.compose.material.icons.filled.Language
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.Place
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import com.usesenko.app.ui.chat.blocks.CardErrorLine
import com.usesenko.app.ui.chat.blocks.RichBlockRenderer
import com.usesenko.app.ui.chat.blocks.rememberRichCardActions
import kotlinx.coroutines.launch

object ContactBlockRenderer : RichBlockRenderer {
    override val language = ContactBlock.LANGUAGE
    override val maxBytes = ContactBlock.MAX_BYTES
    @Composable override fun Render(body: String): Boolean = ContactCard(body)
}

/** ```contact card: person or place with Call / Email / Directions / Website (openURL). Returns false when invalid. */
@Composable
fun ContactCard(body: String, modifier: Modifier = Modifier): Boolean {
    val block = remember(body) { ContactBlock.parse(body) } ?: return false
    val buttons = remember(block) { ContactCardModel.buttons(block) }
    val actions = rememberRichCardActions(ContactBlockRenderer.language)
    val scope = rememberCoroutineScope()

    // The card look is senkoCard; Surface stays for its content colour, its touch handling and its semantics.
    Surface(
        modifier.fillMaxWidth().padding(bottom = 8.dp).heightIn(min = ContactCardModel.cardHeightDp(block).dp).senkoCard(),
        color = Color.Transparent,
        contentColor = MaterialTheme.colorScheme.onSurface,
    ) {
        Column(Modifier.padding(horizontal = 12.dp, vertical = 6.dp)) {
            Row(Modifier.heightIn(min = 44.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(
                    if (block.kind == ContactKind.PERSON) Icons.Default.Person else Icons.Default.Place,
                    contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(SenkoIconSize.large),
                )
                Spacer(Modifier.width(8.dp))
                Column(Modifier.weight(1f)) {
                    Text(block.name, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold,
                        maxLines = 1, overflow = TextOverflow.Ellipsis)
                    block.subtitle?.let {
                        Text(it, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                            maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
            }
            block.address?.let {
                Text(it, style = MaterialTheme.typography.bodySmall, maxLines = 2, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.heightIn(min = 36.dp))
            }
            block.hours?.let {
                Text(it, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.heightIn(min = 18.dp))
            }
            if (buttons.isNotEmpty()) {
                // Three across while every label fits on one line in its third; otherwise (large text) stacked full
                // width in the same order, so no label breaks mid-word.
                val labelStyle = SenkoType.emphasis(SenkoType.caption)
                val measurer = rememberTextMeasurer()
                val labels = buttons.map { (button, _) -> button.iconAndLabel() }
                BoxWithConstraints(Modifier.fillMaxWidth()) {
                    val gap = SenkoSpace.s6
                    val share = (maxWidth - gap * (buttons.size - 1)) / buttons.size
                    // The dense compact capsule's chrome: 12 dp each side, the 18 dp icon and its 6 dp gap.
                    val chrome = SenkoSpace.s12 * 2 + SenkoIconSize.control + SenkoSpace.s6
                    val density = LocalDensity.current
                    // The widest label, measured once per label set, density and font scale (Density carries both).
                    val widest = remember(labels.map { it.second }, labelStyle, density.density, density.fontScale) {
                        labels.maxOf { (_, label) -> measurer.measure(label, labelStyle, maxLines = 1, softWrap = false).size.width }
                    }
                    val fits = with(density) { widest.toDp() } + chrome <= share
                    if (fits) {
                        Row(Modifier.fillMaxWidth().heightIn(min = 40.dp), horizontalArrangement = Arrangement.spacedBy(gap),
                            verticalAlignment = Alignment.CenterVertically) {
                            buttons.forEachIndexed { index, (_, url) ->
                                val (icon, label) = labels[index]
                                SenkoActionButton(
                                    label, icon, { scope.launch { actions.open(url) } },
                                    kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, enabled = !actions.busy,
                                    fillWidth = true, modifier = Modifier.weight(1f), dense = true,
                                )
                            }
                        }
                    } else {
                        Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(gap)) {
                            buttons.forEachIndexed { index, (_, url) ->
                                val (icon, label) = labels[index]
                                SenkoActionButton(
                                    label, icon, { scope.launch { actions.open(url) } },
                                    kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, enabled = !actions.busy,
                                    fillWidth = true, modifier = Modifier.fillMaxWidth(), dense = true,
                                )
                            }
                        }
                    }
                }
                Box(Modifier.heightIn(min = 16.dp)) { CardErrorLine(actions.lastError) }
            }
        }
    }
    return true
}

@Composable
private fun ContactButton.iconAndLabel(): Pair<ImageVector, String> = when (this) {
    ContactButton.CALL -> Icons.Default.Call to stringResource(R.string.chat_contact_call)
    ContactButton.EMAIL -> Icons.Default.Email to stringResource(R.string.chat_contact_email)
    ContactButton.DIRECTIONS -> Icons.Default.Directions to stringResource(R.string.chat_contact_directions)
    ContactButton.WEBSITE -> Icons.Default.Language to stringResource(R.string.chat_contact_website)
}
