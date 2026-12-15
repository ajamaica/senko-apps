package com.usesenko.app.ui.chat

import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp

// Tool status colours. Tool glyphs stay neutral; Senko's one accent (ember, the theme's primary)
// is spent on what needs attention: a failed or timed-out tool.
internal val ToolCheckColor: Color
    @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.onSurfaceVariant
internal val ToolErrorColor: Color
    @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.primary
internal val ToolCancelColor: Color
    @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.onSurfaceVariant
internal val ToolMemoryAccent: Color
    @Composable @ReadOnlyComposable get() = MaterialTheme.colorScheme.onSurfaceVariant

/**
 * The conversation's and the composer's reading measure on a wide window: iOS AIChatView's 900 pt
 * in the regular size class (a point and a dp are the same physical size). Narrower windows are
 * unaffected, since it is only an upper bound.
 */
internal val CHAT_MAX_CONTENT_WIDTH = 900.dp

/**
 * What the streaming follow watches (see ChatScrollRules.followKey); a data class so any field
 * changing is a new value for distinctUntilChanged.
 */
internal data class ScrollFollowKey(
    val lastIndex: Int,
    val growth: Long,
    val toolBlockCount: Int,
    val awaiting: Boolean,
    val blockSig: Long,
)
