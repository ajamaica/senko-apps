package com.usesenko.app.ui.chat.blocks.document

import com.usesenko.app.ui.components.senkoCard
import android.content.Context
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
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
import androidx.compose.material.icons.filled.Description
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import androidx.compose.material.icons.automirrored.filled.OpenInNew
import com.usesenko.app.office.OfficeLinks
import com.usesenko.app.office.editor.OfficeEditorActivity
import com.usesenko.app.ui.chat.blocks.CardErrorLine
import com.usesenko.app.ui.chat.blocks.RichBlockRenderer
import com.usesenko.app.ui.chat.blocks.RichCardActions
import com.usesenko.app.ui.chat.blocks.rememberRichCardActions
import kotlinx.coroutines.launch
import com.usesenko.app.ui.theme.SenkoIconSize

object DocumentBlockRenderer : RichBlockRenderer {
    override val language = com.usesenko.app.office.core.DocsCard.LANGUAGE
    override val maxBytes = DocumentBlock.MAX_BYTES
    /** The card's fixed height (README "Card"). */
    const val HEIGHT_DP = 132
    @Composable override fun Render(body: String): Boolean = DocumentCard(body)
}

/** What the card's Open does, kept apart from the view. iOS mirror: DocumentBlockModel. */
object DocumentBlockModel {
    /**
     * In a chat: the card's `openURL` action with the `senko://` link (the chat routes a `.docx`
     * in Documents to the editor). Outside a chat (no message), the editor opens directly.
     */
    suspend fun open(context: Context, block: DocumentBlock, actions: RichCardActions, inChat: Boolean) {
        if (inChat) {
            actions.open(block.link)
        } else {
            OfficeLinks.cardDocument(context, block.path)?.let { context.startActivity(OfficeEditorActivity.intent(context, it)) }
        }
    }
}

/**
 * Inline ```document card: the document's icon, title, up to 3 lines of preview, "N words" and
 * Open (src/shared/blocks/document/README.md "Card"). Returns false when [body] is not a valid
 * block, so the chat renders it as code.
 */
@Composable
fun DocumentCard(body: String, modifier: Modifier = Modifier): Boolean {
    val block = remember(body) { DocumentBlock.parse(body) } ?: return false
    val actions = rememberRichCardActions(DocumentBlockRenderer.language)
    val inChat = com.usesenko.app.ui.chat.LocalShardId.current?.messageId != null
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val description = stringResource(R.string.office_card_description, block.title)
    val hint = stringResource(R.string.office_card_open_hint)
    val open: () -> Unit = { scope.launch { DocumentBlockModel.open(context, block, actions, inChat) } }
    Column(
        modifier.fillMaxWidth().padding(bottom = 8.dp).height(DocumentBlockRenderer.HEIGHT_DP.dp)
            .senkoCard().padding(12.dp)
            .semantics(mergeDescendants = false) { contentDescription = description }
            .testTag("document.card"),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Row(Modifier.height(22.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Filled.Description, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(SenkoIconSize.control))
            Spacer(Modifier.width(8.dp))
            Text(block.title, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        Text(
            block.preview.orEmpty(), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
            maxLines = 3, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f).fillMaxWidth(),
        )
        Row(Modifier.fillMaxWidth().heightIn(min = 32.dp), verticalAlignment = Alignment.CenterVertically) {
            wordsText(block.words)?.let {
                Text(it, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                Spacer(Modifier.width(8.dp))
            }
            Column(Modifier.weight(1f)) { CardErrorLine(actions.lastError) }
            SenkoActionButton(
                stringResource(R.string.office_card_open), Icons.AutoMirrored.Filled.OpenInNew, open,
                kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, enabled = !actions.busy,
                modifier = Modifier.testTag("document.card.open").semantics { onClick(hint) { open(); true } },
            )
        }
    }
    return true
}

/** "N words" ("1 word" for one); null hides the line. */
@Composable
private fun wordsText(words: Int?): String? = words?.let { pluralStringResource(R.plurals.office_card_words, it, it) }
