package com.usesenko.app.ui.chat

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.EnterTransition
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.Icon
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
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.theme.LocalReduceMotion
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoMotion
import kotlinx.coroutines.delay

/** The shapes the empty chat hint takes, largest first; the keyboard leaves room for a smaller one. */
internal enum class ChatEmptyHintShape {
    /** Mark, title and line. */
    FULL,
    /** Mark and title. */
    MARK_AND_TITLE,
    /** The title alone. */
    TITLE,
    /** No room even for the title. */
    NONE;

    companion object {
        /**
         * The largest shape that fits in [room] above the composer. The heights are the shapes at the default
         * text size with their clear space; [fontScale] grows the text's share of them.
         */
        fun fitting(room: Dp, fontScale: Float): ChatEmptyHintShape {
            val scale = fontScale.coerceAtLeast(1f)
            return when {
                room >= (66 + 90 * scale).dp -> FULL
                room >= (66 + 32 * scale).dp -> MARK_AND_TITLE
                room >= (24 + 32 * scale).dp -> TITLE
                else -> NONE
            }
        }
    }
}

/**
 * A new chat's quiet invitation in place of an empty transcript. It never covers loading or a running
 * turn and ignores touches, so the composer stays the only control. Its pieces come in one after another,
 * and with the keyboard up it takes the largest shape the space above the composer has room for.
 */
@Composable
internal fun ChatEmptyHint(viewModel: ChatViewModel, modifier: Modifier = Modifier) {
    val messages by viewModel.uiMessages.collectAsState()
    val streaming by viewModel.isStreaming.collectAsState()
    val loaded by viewModel.sessionLoaded.collectAsState()
    BoxWithConstraints(modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        val reduceMotion = LocalReduceMotion.current
        val motion = if (reduceMotion) 0 else SenkoMotion.EMPHASIZED
        val shape = ChatEmptyHintShape.fitting(maxHeight, LocalDensity.current.fontScale)
        val shown = messages.isEmpty() && !streaming && loaded && shape != ChatEmptyHintShape.NONE
        // The pieces arrive once per showing; a change of shape does not replay it.
        var arrived by remember { mutableStateOf(false) }
        LaunchedEffect(shown) {
            if (shown && !reduceMotion) delay(SenkoMotion.QUICK.toLong())
            arrived = shown
        }
        // Lifts away as the first message arrives.
        AnimatedVisibility(shown,
            // The container is there at once; its pieces bring themselves in one after another.
            enter = EnterTransition.None,
            exit = fadeOut(SenkoMotion.tween(motion)) +
                slideOutVertically(SenkoMotion.tween(motion)) { if (reduceMotion) 0 else -it / 8 }) {
            // One shape gives way to the next as the keyboard comes and goes.
            AnimatedContent(shape, contentAlignment = Alignment.Center, label = "chatEmptyHintShape",
                transitionSpec = {
                    val swap = if (reduceMotion) 0 else SenkoMotion.STANDARD
                    fadeIn(SenkoMotion.tween(swap)) togetherWith fadeOut(SenkoMotion.tween(swap))
                }) { current ->
                Column(Modifier.widthIn(max = 420.dp).padding(horizontal = 32.dp),
                    horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    if (current == ChatEmptyHintShape.FULL || current == ChatEmptyHintShape.MARK_AND_TITLE) {
                        // The mark turns into place as it comes in.
                        val turn by animateFloatAsState(if (arrived) 1f else 0f, SenkoMotion.spec(SenkoMotion.ENTRANCE, reduceMotion), label = "chatEmptyHintMark")
                        Icon(painterResource(R.drawable.senko_mark), null,
                            Modifier.size(SenkoIconSize.display).graphicsLayer {
                                alpha = turn; rotationZ = -60f * (1f - turn)
                                scaleX = 0.8f + 0.2f * turn; scaleY = scaleX
                            }, tint = MaterialTheme.colorScheme.primary)
                    }
                    if (current != ChatEmptyHintShape.NONE) {
                        Text(stringResource(R.string.chat_empty_title), Modifier.arriving(arrived, order = 1, reduceMotion),
                            style = MaterialTheme.typography.titleLarge,
                            color = MaterialTheme.colorScheme.onSurface, textAlign = TextAlign.Center)
                    }
                    if (current == ChatEmptyHintShape.FULL) {
                        // Even lines, so a short last word such as "+." never wraps alone.
                        Text(stringResource(R.string.chat_empty_message), Modifier.widthIn(max = 260.dp).arriving(arrived, order = 2, reduceMotion),
                            style = MaterialTheme.typography.bodyMedium.copy(lineBreak = LineBreak.Heading),
                            color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center)
                    }
                }
            }
        }
    }
}

/** One piece of the hint coming in: it fades up into place, each piece a beat after the one above. */
@Composable
private fun Modifier.arriving(arrived: Boolean, order: Int, reduceMotion: Boolean): Modifier {
    val progress by animateFloatAsState(if (arrived) 1f else 0f,
        SenkoMotion.spec(SenkoMotion.ENTRANCE, reduceMotion, delayMillis = if (arrived) order * 80 else 0), label = "chatEmptyHintPiece")
    return graphicsLayer { alpha = progress; translationY = (1f - progress) * 10.dp.toPx() }
}
