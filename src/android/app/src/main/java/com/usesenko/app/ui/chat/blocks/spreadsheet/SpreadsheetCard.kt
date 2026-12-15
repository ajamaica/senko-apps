package com.usesenko.app.ui.chat.blocks.spreadsheet

import com.usesenko.app.ui.components.senkoCard
import android.content.Context
import androidx.compose.foundation.background
import androidx.compose.foundation.border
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
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.TableChart
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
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
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoRadius
import androidx.compose.material.icons.automirrored.filled.OpenInNew
import com.usesenko.app.office.OfficeEnvironment
import com.usesenko.app.office.OfficeLinks
import com.usesenko.app.office.sheets.SheetsActivity
import com.usesenko.app.office.sheets.agent.SheetsCard
import com.usesenko.app.ui.chat.blocks.RichBlockRenderer
import java.io.File
import com.usesenko.app.ui.theme.SenkoIconSize

object SpreadsheetBlockRenderer : RichBlockRenderer {
    override val language = SheetsCard.LANGUAGE
    override val maxBytes = SheetsCard.MAX_BYTES
    @Composable override fun Render(body: String): Boolean = SpreadsheetCard(body)
}

/** What the card's Open does, kept apart from the view. */
object SpreadsheetBlockModel {
    /** The card's file, when it is still a spreadsheet directly in Documents (resolved, as chat links are). */
    fun file(context: Context, card: SheetsCard.Card): File? = file(OfficeEnvironment.documentsDir(context), card)

    fun file(documentsDir: File, card: SheetsCard.Card): File? {
        val name = SheetsCard.fileName(card.path) ?: return null
        return OfficeLinks.editableSheet(documentsDir, File(documentsDir, name))
    }

    /** Opens the file on the Sheets screen at the card's sheet; false when the file is gone. */
    fun open(context: Context, card: SheetsCard.Card): Boolean {
        val file = file(context, card) ?: return false
        context.startActivity(SheetsActivity.intent(context, file, card.sheet))
        return true
    }
}

/**
 * Inline ```spreadsheet card (R4): the file name, the sheet count, a small preview of the changed range (up to 5 by 4
 * cells) and Open, which shows the file in Sheets at that sheet. Returns false when [body] is not a valid block, so the
 * chat renders it as code.
 */
@Composable
fun SpreadsheetCard(body: String, modifier: Modifier = Modifier): Boolean {
    val card = remember(body) { SheetsCard.parse(body) } ?: return false
    val context = LocalContext.current
    var missing by remember(body) { mutableStateOf(false) }
    val colors = MaterialTheme.colorScheme
    val description = stringResource(R.string.sheets_card_description, card.title)
    val hint = stringResource(R.string.office_card_open_hint)
    val open: () -> Unit = { missing = !SpreadsheetBlockModel.open(context, card) }
    Column(
        modifier.fillMaxWidth().padding(bottom = 8.dp).senkoCard().padding(12.dp)
            .semantics(mergeDescendants = false) { contentDescription = description }
            .testTag("spreadsheet.card"),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Row(Modifier.height(22.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Outlined.TableChart, contentDescription = null, tint = colors.onSurfaceVariant, modifier = Modifier.size(SenkoIconSize.control))
            Spacer(Modifier.width(8.dp))
            Text(card.title, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold,
                maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
        }
        if (card.preview.isNotEmpty()) Preview(card.preview)
        Row(Modifier.fillMaxWidth().heightIn(min = 32.dp), verticalAlignment = Alignment.CenterVertically) {
            val detail = listOfNotNull(
                card.sheets?.let { pluralStringResource(R.plurals.sheets_card_sheets, it, it) },
                card.sheet?.let { sheet -> card.range?.let { "$sheet!$it" } ?: sheet },
            ).joinToString(" · ")
            Text(
                if (missing) stringResource(R.string.sheets_card_missing) else detail,
                style = MaterialTheme.typography.labelSmall,
                color = if (missing) colors.error else colors.onSurfaceVariant,
                maxLines = 2, overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f).testTag("spreadsheet.card.detail"),
            )
            Spacer(Modifier.width(8.dp))
            SenkoActionButton(
                stringResource(R.string.office_card_open), Icons.AutoMirrored.Filled.OpenInNew, open,
                kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact,
                modifier = Modifier.testTag("spreadsheet.card.open").semantics { onClick(hint) { open(); true } },
            )
        }
    }
    return true
}

/** The preview grid: hairline cells, the first row as a header. */
@Composable
private fun Preview(rows: List<List<String>>) {
    val colors = MaterialTheme.colorScheme
    val columns = rows.maxOf { it.size }
    Column(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(SenkoRadius.sm)).background(colors.surface)
            .border(SenkoBorder.regular, colors.outlineVariant, RoundedCornerShape(SenkoRadius.sm)).testTag("spreadsheet.card.preview"),
    ) {
        rows.forEachIndexed { r, row ->
            Row(Modifier.fillMaxWidth()) {
                for (c in 0 until columns) {
                    Text(
                        row.getOrNull(c).orEmpty(),
                        style = MaterialTheme.typography.labelSmall,
                        fontWeight = if (r == 0) FontWeight.SemiBold else FontWeight.Normal,
                        color = colors.onSurface,
                        maxLines = 1, overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f)
                            .background(if (r == 0) colors.surfaceContainerHigh else Color.Transparent)
                            .border(SenkoBorder.hairline, colors.outlineVariant)
                            .padding(horizontal = 6.dp, vertical = 3.dp),
                    )
                }
            }
        }
    }
}
