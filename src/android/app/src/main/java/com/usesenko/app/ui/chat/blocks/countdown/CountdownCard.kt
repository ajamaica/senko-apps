package com.usesenko.app.ui.chat.blocks.countdown

import androidx.compose.ui.graphics.Color
import com.usesenko.app.ui.components.senkoCard
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Event
import androidx.compose.material.icons.filled.Timer
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.chat.blocks.RichBlockRenderer
import com.usesenko.app.ui.theme.SenkoIconSize
import kotlinx.coroutines.delay
import java.time.Instant

object CountdownBlockRenderer : RichBlockRenderer {
    override val language = CountdownBlock.LANGUAGE
    override val maxBytes = CountdownBlock.MAX_BYTES
    @Composable override fun Render(body: String): Boolean = CountdownCard(body)
}

/** ```countdown card: live remaining time to `target`. No actions. Returns false when [body] is not a valid block. */
@Composable
fun CountdownCard(body: String, modifier: Modifier = Modifier): Boolean {
    val block = remember(body) { CountdownBlock.parse(body) } ?: return false
    var now by remember { mutableStateOf(Instant.now()) }
    // Ticks only while composed (on screen), and stops once the countdown has finished.
    LaunchedEffect(block) {
        while (true) {
            now = Instant.now()
            if (CountdownCardModel.remainingText(block, now) == null) break
            delay(1000 - now.toEpochMilli() % 1000)
        }
    }
    val remaining = CountdownCardModel.remainingText(block, now)
        ?: stringResource(if (block.kind == CountdownKind.TIMER) R.string.chat_countdown_times_up else R.string.chat_countdown_started)
    val targetText = remember(block) { CountdownCardModel.targetText(block) }

    // The card look is senkoCard; Surface stays for its content colour, its touch handling and its semantics.
    Surface(
        modifier.fillMaxWidth().padding(bottom = 8.dp).height(CountdownCardModel.cardHeightDp(block).dp).senkoCard().semantics(mergeDescendants = true) {},
        color = Color.Transparent,
        contentColor = MaterialTheme.colorScheme.onSurface,
    ) {
        Column(Modifier.padding(horizontal = 12.dp, vertical = 6.dp)) {
            Row(Modifier.height(24.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(
                    if (block.kind == CountdownKind.TIMER) Icons.Default.Timer else Icons.Default.Event,
                    contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(SenkoIconSize.control),
                )
                Spacer(Modifier.width(6.dp))
                Text(block.title, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold,
                    maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            Text(
                remaining,
                style = MaterialTheme.typography.headlineMedium.copy(fontFamily = FontFamily.Monospace),
                fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis,
                modifier = Modifier.height(44.dp).padding(top = 4.dp),
            )
            Text(targetText, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.height(18.dp))
            block.note?.let {
                Text(it, style = MaterialTheme.typography.labelMedium, maxLines = 1, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.height(18.dp))
            }
        }
    }
    return true
}
