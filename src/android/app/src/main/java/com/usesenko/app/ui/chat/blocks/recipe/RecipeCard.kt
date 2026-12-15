package com.usesenko.app.ui.chat.blocks.recipe

import com.usesenko.app.ui.components.SenkoCheckbox
import com.usesenko.app.ui.theme.ChatColors
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.OpenInBrowser
import androidx.compose.material.icons.filled.RestaurantMenu
import androidx.compose.material3.Checkbox
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.chat.blocks.CardErrorLine
import com.usesenko.app.ui.chat.blocks.RichBlockRenderer
import com.usesenko.app.ui.chat.blocks.RichCard
import com.usesenko.app.ui.components.SenkoCloseButton
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.chat.blocks.RichFullScreenDialog
import com.usesenko.app.ui.chat.blocks.rememberRichCardActions
import kotlinx.coroutines.launch
import com.usesenko.app.ui.theme.SenkoIconSize

object RecipeBlockRenderer : RichBlockRenderer {
    override val language = RecipeBlock.LANGUAGE
    override val maxBytes = RecipeBlock.MAX_BYTES
    @Composable override fun Render(body: String): Boolean = RecipeCard(body)
}

/** ```recipe card: summary and next step inline, ingredients and steps with local ticks full screen. */
@Composable
fun RecipeCard(body: String, modifier: Modifier = Modifier): Boolean {
    val block = remember(body) { RecipeBlock.parse(body) } ?: return false
    val context = LocalContext.current
    val model = remember(body) { RecipeTickModel(block, body, RecipeTicks.get(context)) }
    val actions = rememberRichCardActions(RecipeBlockRenderer.language)
    val scope = rememberCoroutineScope()
    var fullScreen by remember { mutableStateOf(false) }

    RichCard(
        openLabel = stringResource(R.string.chat_recipe_open),
        bodyHeight = RecipeCardModel.cardHeightDp(block).dp,
        onOpen = { fullScreen = true },
        modifier = modifier,
    ) {
        Surface(color = ChatColors.secondaryBg, modifier = Modifier.matchParentSize()) {
            Column(Modifier.padding(horizontal = 12.dp, vertical = 6.dp)) {
                RecipeHeader(block, Modifier.height(40.dp))
                Text(
                    stringResource(R.string.chat_recipe_counts, block.ingredients.size, block.steps.size),
                    style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1, modifier = Modifier.height(20.dp),
                )
                if (block.steps.isNotEmpty()) {
                    val next = model.nextStep
                    Column(Modifier.height(44.dp)) {
                        if (next == null) {
                            Text(stringResource(R.string.chat_recipe_all_done), style = MaterialTheme.typography.bodySmall,
                                fontWeight = FontWeight.SemiBold)
                        } else {
                            Text(stringResource(R.string.chat_recipe_step_of, next + 1, block.steps.size),
                                style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.primary)
                            Text(block.steps[next], style = MaterialTheme.typography.bodySmall, maxLines = 2, overflow = TextOverflow.Ellipsis)
                        }
                    }
                }
            }
        }
    }
    if (fullScreen) {
        RichFullScreenDialog(onDismiss = { fullScreen = false }) {
            Row(Modifier.fillMaxWidth().padding(start = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                RecipeHeader(block, Modifier.weight(1f))
                SenkoCloseButton({ fullScreen = false }, Modifier.padding(SenkoSpace.s8), description = stringResource(R.string.chat_recipe_close))
            }
            LazyColumn(Modifier.weight(1f).fillMaxWidth(), contentPadding = PaddingValues(vertical = 8.dp)) {
                if (block.ingredients.isNotEmpty()) {
                    item { SectionTitle(stringResource(R.string.chat_recipe_ingredients)) }
                    items(block.ingredients.size) { i ->
                        TickRow(block.ingredients[i], model.ingredientDone(i), number = null) { model.toggleIngredient(i) }
                    }
                }
                if (block.steps.isNotEmpty()) {
                    item {
                        SectionTitle(stringResource(R.string.chat_recipe_steps) + "  ${model.doneSteps}/${block.steps.size}")
                    }
                    items(block.steps.size) { j ->
                        TickRow(block.steps[j], model.stepDone(j), number = j + 1) { model.toggleStep(j) }
                    }
                }
            }
            CardErrorLine(actions.lastError)
            block.sourceUrl?.let { url ->
                SenkoActionButton(
                    stringResource(R.string.chat_recipe_source), Icons.Default.OpenInBrowser,
                    // The dialog covers the chat, so close it first; a failure then shows on the next open.
                    onClick = { fullScreen = false; scope.launch { actions.open(url) } },
                    kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact,
                    modifier = Modifier.padding(horizontal = SenkoSpace.s16, vertical = SenkoSpace.s16),
                )
            }
        }
    }
    return true
}

@Composable
private fun RecipeHeader(block: RecipeBlock, modifier: Modifier = Modifier) {
    Row(modifier, verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Default.RestaurantMenu, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.size(SenkoIconSize.control))
        Spacer(Modifier.width(8.dp))
        Column {
            Text(block.title, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
            block.meta?.let {
                Text(it, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}

@Composable
private fun SectionTitle(text: String) {
    Text(text, style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.primary,
        modifier = Modifier.padding(start = 16.dp, top = 12.dp, bottom = 4.dp))
}

@Composable
private fun TickRow(text: String, done: Boolean, number: Int?, onToggle: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = 44.dp)
            .toggleable(value = done, role = Role.Checkbox, onValueChange = { onToggle() })
            .padding(horizontal = 4.dp, vertical = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        SenkoCheckbox(checked = done, onCheckedChange = null, modifier = Modifier.padding(horizontal = 8.dp))
        Text(
            if (number != null) "$number. $text" else text,
            style = MaterialTheme.typography.bodyMedium,
            textDecoration = if (done) TextDecoration.LineThrough else null,
            color = if (done) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.onSurface,
        )
    }
}
