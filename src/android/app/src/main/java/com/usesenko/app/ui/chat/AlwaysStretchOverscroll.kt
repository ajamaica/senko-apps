package com.usesenko.app.ui.chat

import androidx.compose.foundation.OverscrollEffect
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.rememberScrollableState
import androidx.compose.foundation.gestures.scrollable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.overscroll
import androidx.compose.foundation.rememberOverscrollEffect
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier

/**
 * Keeps the edge stretch alive for a list whose content fits the viewport. Such
 * a list stops passing drags to its effect, so this box takes them instead.
 * [content] receives the effect, for the list inside to share.
 */
@Composable
fun AlwaysStretchOverscrollBox(modifier: Modifier = Modifier, content: @Composable (OverscrollEffect?) -> Unit) {
    val effect = rememberOverscrollEffect()
    // Consumes nothing: every drag is overflow, and the list's position never moves.
    val nothingToScroll = rememberScrollableState { 0f }
    val stretch = effect?.let {
        Modifier
            .scrollable(nothingToScroll, Orientation.Vertical, overscrollEffect = it)
            .overscroll(it)
    } ?: Modifier
    Box(modifier.fillMaxSize().then(stretch)) {
        content(effect)
    }
}
