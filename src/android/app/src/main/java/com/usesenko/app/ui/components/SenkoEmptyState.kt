package com.usesenko.app.ui.components

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/** Senko Style 1.0 empty library (moved from `SuiteEmptyState`): leading-aligned invitation, matching the approved suite mockups. */
@Composable
fun SenkoEmptyState(title: String, message: String, icon: ImageVector, modifier: Modifier = Modifier,
                    iconTint: Color? = null, actions: @Composable ColumnScope.() -> Unit) {
    BoxWithConstraints(modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        Column(Modifier.widthIn(max = 520.dp).fillMaxWidth().verticalScroll(rememberScrollState())
            .heightIn(min = maxHeight).padding(24.dp),
            horizontalAlignment = Alignment.Start, verticalArrangement = Arrangement.spacedBy(14.dp, Alignment.CenterVertically)) {
            // [iconTint]: the Senko mark wears primary (ember) on Senko's own surfaces.
            Icon(icon, null, Modifier.size(35.dp), tint = iconTint ?: MaterialTheme.colorScheme.onSurfaceVariant)
            Text(title, style = MaterialTheme.typography.headlineSmall.copy(fontSize = 23.sp), color = MaterialTheme.colorScheme.onSurface)
            Text(message, modifier = Modifier.widthIn(max = 300.dp), style = MaterialTheme.typography.bodyMedium.copy(lineHeight = 22.sp),
                color = MaterialTheme.colorScheme.onSurfaceVariant)
            actions()
        }
    }
}
