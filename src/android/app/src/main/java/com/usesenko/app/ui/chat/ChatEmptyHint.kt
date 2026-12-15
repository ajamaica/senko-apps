package com.usesenko.app.ui.chat

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideOutVertically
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
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.theme.SenkoIconSize

/**
 * A new chat's quiet invitation in place of an empty transcript. It never covers loading or a running
 * turn, ignores touches so the composer stays the only control, and hides when the space above the
 * composer is too short for it (keyboard up on a short screen).
 */
@Composable
internal fun ChatEmptyHint(viewModel: ChatViewModel, modifier: Modifier = Modifier) {
    val messages by viewModel.uiMessages.collectAsState()
    val streaming by viewModel.isStreaming.collectAsState()
    val loaded by viewModel.sessionLoaded.collectAsState()
    BoxWithConstraints(modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        val reduceMotion = com.usesenko.app.ui.theme.LocalReduceMotion.current
        val motion = if (reduceMotion) 0 else com.usesenko.app.ui.theme.SenkoMotion.EMPHASIZED
        // Lifts away as the first message arrives.
        AnimatedVisibility(messages.isEmpty() && !streaming && loaded && maxHeight > 300.dp,
            enter = fadeIn(com.usesenko.app.ui.theme.SenkoMotion.tween(motion)),
            exit = fadeOut(com.usesenko.app.ui.theme.SenkoMotion.tween(motion)) +
                slideOutVertically(com.usesenko.app.ui.theme.SenkoMotion.tween(motion)) { if (reduceMotion) 0 else -it / 8 }) {
            Column(Modifier.widthIn(max = 420.dp).padding(horizontal = 32.dp),
                horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Icon(painterResource(R.drawable.senko_mark), null, Modifier.size(SenkoIconSize.display), tint = MaterialTheme.colorScheme.primary)
                Text(stringResource(R.string.chat_empty_title), style = MaterialTheme.typography.titleLarge,
                    color = MaterialTheme.colorScheme.onSurface, textAlign = TextAlign.Center)
                // Even lines, so a short last word such as "+." never wraps alone.
                Text(stringResource(R.string.chat_empty_message), Modifier.widthIn(max = 260.dp),
                    style = MaterialTheme.typography.bodyMedium.copy(lineBreak = LineBreak.Heading),
                    color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center)
            }
        }
    }
}
