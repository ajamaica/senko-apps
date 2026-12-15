package com.usesenko.app.ui.components

import com.usesenko.app.ui.theme.SenkoIconSize
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.Alignment
import androidx.compose.material3.Icon
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import com.usesenko.app.ui.theme.LocalSenkoPalette
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import com.usesenko.app.ui.theme.SenkoOpacity

enum class SenkoTone { Success, Warning, Ember, Error, Neutral }


/**
 * Senko Style 1.0 status badge: a capsule, 8 by 3 padding (the spec's metric), the tone at 15% behind a `caption` emphasis
 * label in the tone. [icon] adds a 12 dp glyph in the tone before the label, for a badge whose direction or kind the
 * glyph carries (Code's commits to push ↑ and to pull ↓); the badge reads as one item.
 */
@Composable
fun SenkoBadge(text: String, tone: SenkoTone, modifier: Modifier = Modifier, icon: ImageVector? = null) {
    val colors = MaterialTheme.colorScheme
    val palette = LocalSenkoPalette.current
    val tint: Color = when (tone) {
        SenkoTone.Success -> palette.success
        SenkoTone.Warning -> palette.warning
        SenkoTone.Ember -> colors.primary
        SenkoTone.Error -> colors.error
        SenkoTone.Neutral -> colors.onSurfaceVariant
    }
    if (icon == null) {
        Text(
            text, style = SenkoType.emphasis(SenkoType.caption), color = tint, maxLines = 1,
            modifier = modifier.clip(CircleShape).background(tint.copy(alpha = SenkoOpacity.toneFill))
                .padding(horizontal = SenkoSpace.s8, vertical = 3.dp),
        )
        return
    }
    Row(
        modifier.clip(CircleShape).background(tint.copy(alpha = SenkoOpacity.toneFill)).semantics(mergeDescendants = true) {}
            .padding(horizontal = SenkoSpace.s8, vertical = 3.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, null, Modifier.size(SenkoIconSize.small).testTag("senko-badge-icon"), tint = tint)
        Spacer(Modifier.width(SenkoSpace.s4))
        Text(text, style = SenkoType.emphasis(SenkoType.caption), color = tint, maxLines = 1)
    }
}
