package com.usesenko.app.ui.chat

import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.usesenko.app.R
import com.usesenko.app.ui.theme.ChatColors
import com.usesenko.app.ui.theme.LocalReduceMotion
import kotlinx.coroutines.delay

/**
 * Native inline progress uses staggered ping-pong cycles, including each cycle's delay. Reduced motion
 * shows the three dots at rest.
 */
@Composable
private fun ProgressDots(typing: Boolean) {
    val transition = if (LocalReduceMotion.current) null else rememberInfiniteTransition(label = "progress dots")
    for (position in 0..2) {
        val lift = transition?.animateFloat(
            initialValue = 0f,
            targetValue = if (typing) -6f else -3f,
            // Reduced motion never starts it.
            // style: exception (Motion: the dots loop in a wave while a reply is on its way; its period, stagger and curve)
            animationSpec = infiniteRepeatable(animation = tween(
                durationMillis = if (typing) 400 else 350,
                delayMillis = position * if (typing) 150 else 120,
                easing = if (typing) LinearEasing else FastOutSlowInEasing,
            ), repeatMode = RepeatMode.Reverse),
            label = "dot $position",
        )
        Text(
            text = ".",
            // style: exception (Chat content: the typing and streaming dots, sized to sit on the line they follow)
            fontSize = if (typing) 15.sp else 13.sp,
            fontWeight = if (typing) FontWeight.Bold else FontWeight.Medium,
            color = if (typing) ChatColors.tertiaryText else MaterialTheme.colorScheme.onSurface,
            // Read while drawing: a dot's lift redraws its layer, it does not recompose or re-place it.
            modifier = Modifier.graphicsLayer {
                val value = lift?.value ?: 0f
                translationY = if (typing) value else value.dp.toPx()
            },
        )
    }
}

@Composable
internal fun StreamingDotsText() {
    Row(verticalAlignment = Alignment.CenterVertically) { ProgressDots(typing = false) }
}

@Composable
internal fun TypingIndicator() {
    // (SenkoApp.onCreate via refreshCache); collectAsState makes Compose
    val soulMeta by com.usesenko.app.agent.SoulStore.cachedMetadata.collectAsState()
    val soulName = soulMeta.name.trim().ifEmpty { "Senko" }
    Row(Modifier.padding(top = 2.dp, bottom = 8.dp), verticalAlignment = Alignment.Bottom) {
        // style: exception (Chat content: the typing line at the foot of the conversation)
        Text(stringResource(R.string.chat_typing_indicator, soulName), fontSize = 15.sp, color = ChatColors.tertiaryText)
        ProgressDots(typing = true)
    }
}

@Composable
internal fun CompactProgressIndicator(
    progress: ChatViewModel.CompactProgress,
    onCancel: () -> Unit,
) {
    var elapsed by remember { mutableStateOf(0L) }
    LaunchedEffect(progress.startedAtMs) {
        while (true) {
            elapsed = (System.currentTimeMillis() - progress.startedAtMs) / 1000L
            delay(1000)
        }
    }
    val caption = if (progress.depth > 0) {
        stringResource(R.string.compact_progress_split, elapsed, progress.callsIssued, progress.callBudget)
    } else {
        stringResource(R.string.compact_progress, elapsed)
    }
    Row(Modifier.padding(horizontal = 12.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        // style: exception (Chat content: the Compacting line at the foot of the conversation)
        Text(caption, Modifier.weight(1f), fontSize = 14.sp, color = ChatColors.tertiaryText)
        Text(stringResource(R.string.cancel),
            Modifier.clickable(onClick = onCancel).padding(horizontal = 8.dp, vertical = 4.dp),
            // style: exception (Chat content: the Compacting line's Cancel at the foot of the conversation)
            fontSize = 14.sp, fontWeight = FontWeight.Medium, color = MaterialTheme.colorScheme.primary)
    }
}
