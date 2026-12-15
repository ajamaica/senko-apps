package com.usesenko.app.ui.components

import androidx.compose.foundation.layout.size
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.Dp
import com.usesenko.app.R
import com.usesenko.app.ui.theme.SenkoIconSize

/** The ember Senko mark at a token size: for every Senko action, recommendation and answer (never sparkles). */
@Composable
fun SenkoMark(
    size: Dp = SenkoIconSize.control,
    tint: Color = MaterialTheme.colorScheme.primary,
    modifier: Modifier = Modifier,
) {
    Icon(painterResource(R.drawable.senko_mark), null, modifier.size(size), tint = tint)
}
