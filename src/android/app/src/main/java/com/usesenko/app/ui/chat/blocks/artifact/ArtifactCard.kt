package com.usesenko.app.ui.chat.blocks.artifact

import androidx.compose.ui.graphics.Color
import com.usesenko.app.ui.components.senkoCard
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Article
import androidx.compose.material.icons.automirrored.filled.InsertDriveFile
import androidx.compose.material.icons.filled.AudioFile
import androidx.compose.material.icons.filled.Code
import androidx.compose.material.icons.filled.Image
import androidx.compose.material.icons.filled.Language
import androidx.compose.material.icons.filled.PictureAsPdf
import androidx.compose.material.icons.filled.VideoFile
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import androidx.compose.material.icons.automirrored.filled.OpenInNew
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.chat.blocks.CardErrorLine
import com.usesenko.app.ui.chat.blocks.RichBlockRenderer
import com.usesenko.app.ui.chat.blocks.rememberRichCardActions
import kotlinx.coroutines.launch
import com.usesenko.app.ui.theme.SenkoIconSize

object ArtifactBlockRenderer : RichBlockRenderer {
    override val language = ArtifactBlock.LANGUAGE
    override val maxBytes = ArtifactBlock.MAX_BYTES
    @Composable override fun Render(body: String): Boolean = ArtifactCard(body)
}

/** ```artifact card: link to a sandbox file or web page, opened like a tapped chat link (openURL). */
@Composable
fun ArtifactCard(body: String, modifier: Modifier = Modifier): Boolean {
    val block = remember(body) { ArtifactBlock.parse(body) } ?: return false
    val actions = rememberRichCardActions(ArtifactBlockRenderer.language)
    val scope = rememberCoroutineScope()

    // The card look is senkoCard; Surface stays for its content colour, its touch handling and its semantics.
    Surface(
        modifier.fillMaxWidth().padding(bottom = 8.dp).heightIn(min = ArtifactCardModel.cardHeightDp(block).dp).senkoCard(),
        color = Color.Transparent,
        contentColor = MaterialTheme.colorScheme.onSurface,
    ) {
        Column(Modifier.padding(horizontal = 12.dp, vertical = 6.dp)) {
            Row(Modifier.heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(block.kind.icon(), contentDescription = null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(SenkoIconSize.large))
                Spacer(Modifier.width(10.dp))
                Column(Modifier.weight(1f)) {
                    Text(block.title, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold,
                        maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(block.subtitle, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
                Spacer(Modifier.width(8.dp))
                SenkoActionButton(stringResource(R.string.chat_artifact_open), Icons.AutoMirrored.Filled.OpenInNew,
                    { scope.launch { actions.open(block.openUrl) } }, kind = SenkoActionKind.Secondary,
                    size = SenkoActionSize.Compact, enabled = !actions.busy)
            }
            block.description?.let {
                Text(it, style = MaterialTheme.typography.bodySmall, maxLines = 2, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.height(36.dp))
            }
            Box(Modifier.height(16.dp)) { CardErrorLine(actions.lastError) }
        }
    }
    return true
}

private fun ArtifactKind.icon(): ImageVector = when (this) {
    ArtifactKind.WEB -> Icons.Default.Language
    ArtifactKind.IMAGE -> Icons.Default.Image
    ArtifactKind.VIDEO -> Icons.Default.VideoFile
    ArtifactKind.AUDIO -> Icons.Default.AudioFile
    ArtifactKind.DOCUMENT -> Icons.Default.PictureAsPdf
    ArtifactKind.TEXT -> Icons.AutoMirrored.Filled.Article
    ArtifactKind.CODE -> Icons.Default.Code
    ArtifactKind.FILE -> Icons.AutoMirrored.Filled.InsertDriveFile
}
