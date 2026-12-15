package com.usesenko.app.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.theme.SenkoIconSize

/** Marks a chat Senko started itself; the mark is the Senko mark, never a sparkle. */
@Composable
fun ProactiveTag(modifier: Modifier = Modifier) {
    val description = stringResource(R.string.proactive_tag_a11y)
    Row(
        modifier = modifier
            .background(MaterialTheme.colorScheme.primary.copy(alpha = 0.12f), RoundedCornerShape(50))
            .padding(horizontal = 6.dp, vertical = 2.dp)
            .semantics(mergeDescendants = true) { contentDescription = description },
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Icon(painterResource(R.drawable.senko_mark), contentDescription = null, modifier = Modifier.size(SenkoIconSize.small),
            tint = MaterialTheme.colorScheme.primary)
        Text(stringResource(R.string.proactive_tag), style = MaterialTheme.typography.labelSmall,
            maxLines = 1, fontWeight = FontWeight.SemiBold, color = MaterialTheme.colorScheme.primary)
    }
}
