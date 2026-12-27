package com.usesenko.app.ui.theme

import androidx.compose.foundation.lazy.LazyItemScope
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier

/**
 * The row pattern, for an item of a keyed lazy list: an added row fades in, a removed row fades out faster, and
 * the other rows move to their new places. Under reduced motion every change lands at once.
 */
@Composable
fun Modifier.senkoItemMotion(scope: LazyItemScope): Modifier = with(scope) {
    animateItem(
        fadeInSpec = senkoSpec(SenkoMotion.EMPHASIZED),
        placementSpec = senkoSpec(SenkoMotion.EMPHASIZED),
        fadeOutSpec = senkoSpec(SenkoMotion.STANDARD),
    )
}
