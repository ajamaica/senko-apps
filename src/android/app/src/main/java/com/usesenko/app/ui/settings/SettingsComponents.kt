package com.usesenko.app.ui.settings

import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.wrapContentWidth
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp

/**
 * Keep settings content readable and centred on tablets and the open Fold.
 * Used by the kit in `ui.settings.kit` and by any custom settings container.
 * Settings screens are built from `ui.settings.kit`.
 */
fun Modifier.settingsContentWidth(): Modifier = fillMaxWidth()
    .wrapContentWidth(Alignment.CenterHorizontally)
    .widthIn(max = 720.dp)
